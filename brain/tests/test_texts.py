import asyncio
import json
import sqlite3
import time

import pytest

from eevee_brain import texts
from eevee_brain.approvals import ActionError
from eevee_brain.server import FROM_PHONE
from eevee_brain.texts import AFTER_2001, CODE, Texts, unpacked
from eevee_brain.thread import _PRIVATE
from test_brain import HELLO, Rig


class Hub:
    def __init__(self):
        self.sent = []

    async def send(self, type_, **data):
        self.sent.append((type_, data))


def body(text):
    raw = text.encode()
    size = bytes([len(raw)]) if len(raw) < 128 else b"\x81" + len(raw).to_bytes(2, "little")
    return b"\x04\x0bstreamtyped\x81\xe8\x03\x84\x01@\x84\x84\x84\x08NSString\x01\x94\x84\x01+" + size + raw + b"\x86\x84\x02iI\x01+later"


class Mac:
    def __init__(self, place, people=True):
        self.home = place / "Library"
        (self.home / "Messages").mkdir(parents=True)
        self.db = sqlite3.connect(self.home / "Messages" / "chat.db")
        self.db.executescript("""
            CREATE TABLE message(ROWID INTEGER PRIMARY KEY, text TEXT, attributedBody BLOB, is_from_me INT, date INT, handle_id INT, cache_has_attachments INT DEFAULT 0, associated_message_type INT DEFAULT 0, item_type INT DEFAULT 0, error INT DEFAULT 0);
            CREATE TABLE chat(ROWID INTEGER PRIMARY KEY, guid TEXT, style INT, display_name TEXT, chat_identifier TEXT);
            CREATE TABLE handle(ROWID INTEGER PRIMARY KEY, id TEXT);
            CREATE TABLE chat_message_join(chat_id INT, message_id INT, message_date INT);
            CREATE TABLE chat_handle_join(chat_id INT, handle_id INT);
            INSERT INTO handle VALUES (1, '+15550100001'), (2, '+15550100002'), (3, 'priya@example.com');
            INSERT INTO chat VALUES (1, 'any;-;+15550100001', 45, '', '+15550100001'), (2, 'any;+;chat77', 43, 'Trip', 'chat77'), (3, 'any;-;priya@example.com', 45, NULL, 'priya@example.com');
            INSERT INTO chat_handle_join VALUES (1, 1), (2, 1), (2, 2), (3, 3);
        """)
        if people:
            book = self.home / "Application Support" / "AddressBook" / "Sources" / "A"
            book.mkdir(parents=True)
            with sqlite3.connect(book / "AddressBook-v22.abcddb") as db:
                db.executescript("""
                    CREATE TABLE ZABCDRECORD(Z_PK INTEGER PRIMARY KEY, ZFIRSTNAME, ZLASTNAME, ZNICKNAME, ZORGANIZATION);
                    CREATE TABLE ZABCDPHONENUMBER(ZOWNER, ZFULLNUMBER); CREATE TABLE ZABCDEMAILADDRESS(ZOWNER, ZADDRESS);
                    INSERT INTO ZABCDRECORD VALUES (1, 'Mona', 'Rao', NULL, NULL), (2, 'Priya', NULL, NULL, NULL);
                    INSERT INTO ZABCDPHONENUMBER VALUES (1, '(555) 010-0001'); INSERT INTO ZABCDEMAILADDRESS VALUES (2, 'Priya@Example.com');
                """)
        self.hub = Hub()
        (place / "data").mkdir()
        self.t = Texts(self.hub, place / "data", self.home)

    def add(self, chat, text=None, mine=False, who=1, ago=60, raw=None, **more):
        at = int((time.time() - ago - AFTER_2001) * 1e9)
        cols = {"text": text, "attributedBody": raw, "is_from_me": int(mine), "date": at, "handle_id": 0 if mine else who, **more}
        id_ = self.db.execute(f"INSERT INTO message({', '.join(cols)}) VALUES ({', '.join('?' * len(cols))})", tuple(cols.values())).lastrowid
        self.db.execute("INSERT INTO chat_message_join VALUES (?, ?, ?)", (chat, id_, at))
        self.db.commit()
        return id_


async def test_texts_are_read_with_their_names(tmp_path):
    mac = Mac(tmp_path)
    mac.add(1, "Are you coming?", ago=300)
    mac.add(1, None, mine=True, ago=200, raw=body("On my way — " + "x" * 200))
    mac.add(1, "\ufffc", ago=150, cache_has_attachments=1)
    mac.add(1, "Loved “On my way”", ago=140, associated_message_type=2000)
    mac.add(1, "Your verification code is 482913", ago=100)
    mac.add(2, "Tickets booked", who=2, ago=90)
    mac.add(3, "Lunch?", who=3, ago=80)
    mac.add(3, "Yes", mine=True, ago=70)
    with pytest.raises(ActionError, match="off"):
        mac.t.find("Mona")
    await mac.t.turn(True)
    assert mac.t.find("mona") == [("1", "Mona Rao")] and mac.t.find("555 010 0001") == [("1", "Mona Rao")] and mac.t.find("trip") == [("2", "Trip, a group")]
    said = mac.t.read("1")
    assert [(m["from"], m["text"][:14]) for m in said] == [("Mona Rao", "Are you coming"), ("the user", "On my way — xx"), ("Mona Rao", "[a picture or "), ("Mona Rao", CODE[:14])]
    assert "482913" not in json.dumps([said, mac.t.waiting()])
    assert [w["chat"] for w in mac.t.waiting()] == ["Trip", "Mona Rao"] and mac.t.waiting()[0]["from"] == "+15550100002"
    assert mac.t.people() == ["Priya", "Mona Rao"] and mac.t.sent("3") == ["Yes"]
    await mac.t.close()


async def test_without_permission_it_says_what_to_do(tmp_path):
    mac = Mac(tmp_path)
    t = Texts(mac.hub, tmp_path / "data", tmp_path / "nowhere")
    await t.turn(True)
    assert mac.hub.sent[-1] == ("texts", {"on": True, "problem": t.problem}) and "Full Disk Access" in t.problem
    assert t.people() == []
    await t.turn(False)
    assert t.problem == "" and t._loop is None


async def test_sending_goes_to_the_right_chat_and_is_checked(tmp_path, monkeypatch):
    mac, went = Mac(tmp_path), []
    mac.add(1, "Hi")
    await mac.t.turn(True)

    async def script(guid, text):
        went.append((guid, text))
        mac.add(1, text, mine=True, ago=0, error=22 if "bad" in text else 0)

    monkeypatch.setattr(mac.t, "_script", script)
    await mac.t.send("1", 'Hi" & do shell script "x')
    assert went == [("any;-;+15550100001", 'Hi" & do shell script "x')]
    with pytest.raises(ActionError, match="couldn't deliver"):
        await mac.t.send("1", "bad")
    with pytest.raises(ActionError, match="isn't there"):
        await mac.t.send("99", "x")
    assert mac.t.send.__doc__ is None
    await mac.t.close()


async def test_new_texts_are_noticed_once(tmp_path, monkeypatch):
    monkeypatch.setattr(texts, "LOOKS", 0.02)
    mac, came = Mac(tmp_path), []
    mac.add(1, "old")
    mac.t.arrived = came.append
    await mac.t.turn(True)
    mac.add(1, "new one", ago=1)
    mac.add(1, "mine", mine=True, ago=1)
    mac.add(2, "from long ago", who=2, ago=90_000)
    for _ in range(100):
        await asyncio.sleep(0.02)
        if came:
            break
    await asyncio.sleep(0.1)
    assert [(n.app, n.who, n.text, n.group) for n in came] == [("Messages", "Mona Rao", "new one", False)]
    await mac.t.close()


def test_packed_text():
    assert unpacked(body("héllo \x01+ there")) == "héllo \x01+ there" and unpacked(body("y" * 300)) == "y" * 300
    for odd in (None, b"", b"\x04\x0bstreamtyped", b"\x04\x0bstreamtyped\x01+\x81\xff", b"\x04\x0bstreamtyped\x01+\x50abc", b"bplist00"):
        assert unpacked(odd) == ""


async def test_it_is_off_until_the_mac_turns_it_on():
    async with Rig([HELLO]) as rig:
        assert rig.kit.texts.on is False
    assert "texts" not in FROM_PHONE and "check_texts" in _PRIVATE
