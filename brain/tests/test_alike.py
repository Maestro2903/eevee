import asyncio
import base64
import json
import os
import random
from pathlib import Path

from eevee_brain.browser import may_open, names
from eevee_brain.carried import seal, tag, unseal
from eevee_brain.echo import OwnVoice
from eevee_brain.link import Seal, X25519PrivateKey, prove, public
from eevee_brain.routines import Routines

HERE = Path(__file__).parent / "alike"
LOCK = base64.urlsafe_b64encode(bytes(range(32))).decode().rstrip("=")
NOW = 1_800_000_000.0
DAY = 86_400.0
SAYS = [
    "You have nothing on your calendar today. The dentist is at four thirty tomorrow.", "It's eighty-two percent and charging, and the disk has forty gigabytes free.",
    "I can send the message to Asha now if you want.", "There are three new emails, one from Meera about the invoice and two from GitHub.",
    "The weather in Pune is thirty degrees with rain in the evening.",
]
ANSWERS = ["play some music", "okay send it", "no the other one", "what about tomorrow", "yes please", "stop", "never mind", "leave it", "eevee pause that", "yeah", "send the message", "tell me more about it", "what time is it"]
MISHEARD = {"calendar": "table", "dentist": "density", "invoice": "in voice", "charging": "charge in", "rain": "train", "message": "massage", "forty": "40", "thirty": "30"}
NAMED = [
    ("amazon.in", "look on amazon for a lamp"), ("www.amazon.in", "amazon"), ("smile.amazon.com", "amazon"), ("m.amazon.com", "amazon"), ("secretword.amazon.com", "amazon"), ("docs.google.com", "open google docs"),
    ("a.b.google.com", "google"), ("amazon.evil.com", "amazon"), ("evil.com", "amazon"), ("bbc.co.uk", "the bbc news"), ("news.bbc.co.uk", "bbc"), ("x.com", "x"), ("me.github.io", "my github page"), ("megithubio.github.io", "github"),
    ("hacker-news.com", "hacker news"), ("hackernews.com", "hacker news"), ("mazon.com", "amazon"), ("amazon.com.", "amazon"), ("AMAZON.com", "Amazon please"), ("notion.site", "notion"), ("translate.goog", "translate goog"), ("localhost", "localhost"), ("", "anything"),
]
OPENED = [
    ("https://shop.example/lamp", ["shop.example/lamp"], ""), ("https://shop.example/lamp?d=1", ["shop.example/lamp"], ""), ("shop.example", [], "look at shop"), ("https://example.com/", [], "open example"), ("https://example.com/?d=private", [], "open example"),
    ("https://example.com/a", [], "open example"), ("http://user:pw@example.com/", [], "open example"), ("https://example.com:8080/", [], "open example"), ("ftp://example.com/", [], "open example"), ("javascript:alert(1)", [], "alert"), ("https://www.shop.example/lamp/", ["shop.example/lamp"], ""),
]


def addresses():
    return {"names": [{"host": h, "said": s, "out": names(h, s)} for h, s in NAMED], "opens": [{"address": a, "known": k, "said": s, "out": may_open(a, set(k), s)} for a, k, s in OPENED]}


def echo():
    dice, out = random.Random(3), []
    for said in SAYS:
        words, heard = said.split(), list(ANSWERS)
        for _ in range(24):
            at = dice.randrange(len(words))
            text = " ".join(words[at:at + dice.randint(1, 7)])
            if dice.random() < 0.5:
                for a, b in MISHEARD.items():
                    text = text.replace(a, b)
            heard.append(f"{text} {dice.choice(ANSWERS)}" if dice.random() < 0.3 else text)
        for text in heard:
            for speaking, since in ((True, 0.0), (False, 0.5), (False, 2.0)):
                clock = [0.0]
                own = OwnVoice(clock=lambda clock=clock: clock[0])
                own.started()
                own.says(said)
                clock[0] = 10.0
                if not speaking:
                    own.stopped()
                    clock[0] += since
                out.append({"said": said, "heard": text, "speaking": speaking, "since": since, "out": own.theirs(text).strip()})
    return out


def plans():
    dice, ids = random.Random(5), [f"{n:x}" * 12 for n in range(1, 7)]
    when = [{"kind": "days", "days": [0, 1, 2, 3, 4, 5, 6], "at": "08:00"}, {"kind": "days", "days": [6, 2, 2, 9], "at": "7:05"}, {"kind": "month", "day": 31, "at": "09:00"}, {"kind": "hours", "every": 3, "at": "00:30"},
            {"kind": "once", "date": "2030-02-03", "at": "10:00"}, {"kind": "once", "date": "2020-02-03", "at": "10:00"}]
    odd = [None, 5, "x", {}, {"id": "short"}, {"id": ids[0], "what": "", "when": when[0]}, {"id": ids[1], "what": "x", "when": {"kind": "days", "days": [], "at": "08:00"}}, {"id": ids[2], "what": "x", "when": {"kind": "moon", "at": "08:00"}}, {"id": ids[3], "what": "x", "when": {"kind": "days", "days": [1], "at": "25:00"}}]
    told = ["Two meetings.", "“Quotes” and \"more\"", "Zeile\nzwei\ttab", "🌊 über", "x" * 620]
    docs = []
    for _ in range(30):
        rows = []
        for id_ in dice.sample(ids, dice.randint(0, 5)):
            changed = NOW - dice.choice([9, 5, 3, 1, 0, -2]) * DAY
            ran = NOW - dice.choice([8, 4, 2, 0.5]) * DAY
            row = {"id": id_, "name": dice.choice(["Morning", "  Two   words ", "", "é" * 80]), "what": dice.choice(["Tell me my calendar.", "Sum up my week, please, in short"]), "when": dice.choice(when), "on": dice.random() < 0.8,
                   "aloud": dice.random() < 0.5, "changed": changed, "ran": ran,
                   "runs": [{"at": ran - n * 3600, "how": dice.choice(["done", "quiet", "failed", "missed", "odd"]), "line": dice.choice(told), "body": dice.choice(["", "All of it", "Sum"] * 12 + ["y" * 3100]), "cost": dice.choice([0, 0.25]), "seen": dice.random() < 0.5} for n in range(dice.randint(0, 7))]}
            if dice.random() < 0.3:
                row["claim"] = {"due": ran + dice.choice([-DAY, 3600]), "by": "another", "until": NOW + dice.choice([-60, 200, 9000]), "tries": dice.choice([0, 2, 99])}
            if dice.random() < 0.2:
                row["why"] = "Paused, because nobody read it."
            if dice.random() < 0.3:
                row["mac"] = changed
            rows.append(row)
        if dice.random() < 0.3:
            rows.insert(0, dice.choice(odd))
        docs.append({"v": 1, "routines": rows, "gone": {dice.choice(ids): NOW - dice.choice([0.1, 4, 100]) * DAY} if dice.random() < 0.15 else {}})
    return docs


async def routines(tmp_path, docs):
    class Hub:
        async def send(self, *_a, **_data): ...

    async def voiced(_): ...

    one, out = Routines(Hub(), tmp_path, voiced, lambda: False, clock=lambda: NOW), []
    for doc in docs:
        out.append(json.loads(json.dumps(one.meet(json.loads(json.dumps(doc))))))
    await asyncio.sleep(0)
    return {"now": NOW, "docs": docs, "out": out}


def kept(name, now):
    at = HERE / f"{name}.json"
    if os.environ.get("EEVEE_WRITE"):
        at.write_text(json.dumps(now, ensure_ascii=False, separators=(",", ":")) + "\n")
    return json.loads(at.read_text())


def test_addresses_are_judged_as_written_down():
    assert addresses() == kept("addresses", addresses())


def test_its_own_voice_is_let_go_as_written_down():
    now = echo()
    for one, other in zip(now, kept("echo", now), strict=True):
        assert one == other


async def test_routines_are_joined_as_written_down(tmp_path):
    now = await routines(tmp_path, plans())
    for n, (one, other) in enumerate(zip(now["out"], kept("routines", now)["out"], strict=True)):
        assert one == other, n


def test_a_chat_is_locked_as_written_down():
    uid, doc = "ab" * 16, {"v": 1, "id": "ab" * 16, "n": 3, "title": "Der Turm ü", "started": 5.0, "touched": 9.0, "pinned": True, "turns": [{"u": "0" * 16, "who": "User", "text": "Remember the lighthouse 🌊", "at": 5.0}, {"u": "1" * 16, "who": "Eevee", "text": "I will.", "at": 6.0}], "cards": []}
    there = kept("chat", {"lock": LOCK, "tag": tag(LOCK), "id": uid, "doc": doc, "sealed": seal(LOCK, uid, doc)})
    assert tag(there["lock"]) == there["tag"] and unseal(there["lock"], there["id"], there["sealed"]) == there["doc"] == doc


def test_the_link_is_sealed_as_written_down():
    key, phone, mac = bytes(range(32)), *(X25519PrivateKey.from_private_bytes(bytes([n]) * 32) for n in (7, 9))
    up, down = (Seal(mine, public(theirs), key, public(phone), public(mac), is_phone=first) for mine, theirs, first in ((phone, mac, True), (mac, phone, False)))
    says = [b"\0" + json.dumps({"hello": "Pixel \u00fc \U0001f30a"}).encode(), b"\1" + bytes(1280), b"\0{}"]
    now = {
        "key": key.hex(), "id": "0011223344556677", "phone": {"own": (b"\7" * 32).hex(), "public": public(phone).hex()}, "mac": {"own": (b"\x09" * 32).hex(), "public": public(mac).hex()},
        "phoneProof": prove(key, b"phone", bytes.fromhex("0011223344556677"), public(phone)).hex(), "macProof": prove(key, b"mac", public(phone), public(mac)).hex(),
        "says": [s.hex() for s in says], "up": [up.seal(s).hex() for s in says], "down": [down.seal(s).hex() for s in says],
    }
    assert now == kept("link", now)
