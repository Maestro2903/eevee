import asyncio
import contextlib
import re
import sqlite3
import time
from collections.abc import Callable
from contextlib import closing
from pathlib import Path

from loguru import logger

from .approvals import ActionError
from .chats import Pace, choose, plain, when
from .hub import Hub
from .news import _DIGITS, _SECRET, New

HOME = Path.home() / "Library"
AFTER_2001 = 978_307_200
LOOKS = 20.0
SENDING = 30.0
CODE = "[a code, which Eevee doesn't read]"
SEND = """on run argv
  tell application "Messages" to send (item 2 of argv) to chat id (item 1 of argv)
end run"""
_ROWS = (
    "SELECT m.ROWID, c.ROWID, m.text, m.attributedBody, m.is_from_me, m.date, COALESCE(h.id, ''), m.cache_has_attachments, m.associated_message_type, m.item_type, m.error "
    "FROM message m JOIN chat_message_join j ON j.message_id = m.ROWID JOIN chat c ON c.ROWID = j.chat_id LEFT JOIN handle h ON h.ROWID = m.handle_id WHERE "
)


def unpacked(raw: bytes | None) -> str:
    if not raw or not raw.startswith((b"\x04\x0bstreamtyped", b"\x04\x0btypedstream")):
        return ""
    order = "little" if raw[2:13] == b"streamtyped" else "big"
    at = raw.find(b"\x01+", 13)
    if at < 0 or at + 2 >= len(raw):
        return ""
    head, start = raw[at + 2], at + 3
    if head in (0x81, 0x82):
        wide = 2 if head == 0x81 else 4
        long, start = int.from_bytes(raw[start:start + wide], order), start + wide
    elif 0x80 <= head <= 0x91:
        return ""
    else:
        long = head
    return raw[start:start + long].decode("utf-8", "replace") if start + long <= len(raw) else ""


def number(handle: str) -> str:
    return handle.casefold() if "@" in handle else re.sub(r"\D", "", handle)[-10:]


def safe(text: str) -> str:
    return CODE if _SECRET.search(text) and _DIGITS.search(text) else text


class Texts:
    def __init__(self, hub: Hub, data_dir: Path, folder: Path = HOME):
        self._hub, self._file, self._people = hub, folder / "Messages" / "chat.db", folder / "Application Support" / "AddressBook"
        self._pace = Pace(data_dir / "texts-sent.json", "text", 30, 150)
        self.on, self.problem = False, ""
        self.arrived: Callable[[New], None] = lambda _: None
        self._names: tuple[float, dict[str, str]] = (0.0, {})
        self._last: int | None = None
        self._loop: asyncio.Task | None = None

    async def turn(self, on: bool) -> None:
        self.on, self.problem, self._last = on, "", None
        if on:
            try:
                self._last = await self._newest()
            except ActionError as e:
                self.problem = str(e)
        if on and (not self._loop or self._loop.done()):
            self._loop = asyncio.create_task(self._watch())
        elif not on and self._loop:
            self._loop.cancel()
            self._loop = None
        await self._hub.send("texts", on=self.on, problem=self.problem)

    async def _newest(self) -> int:
        return (await asyncio.to_thread(self._ask, "SELECT COALESCE(MAX(ROWID), 0) FROM message"))[0][0]

    async def close(self) -> None:
        if self._loop:
            self._loop.cancel()
            await asyncio.gather(self._loop, return_exceptions=True)

    def _open(self, path: Path) -> sqlite3.Connection:
        return sqlite3.connect(f"file:{path}?mode=ro", uri=True, timeout=5)

    def _ask(self, question: str, given: tuple = ()) -> list[tuple]:
        try:
            with closing(self._open(self._file)) as db:
                return db.execute(question, given).fetchall()
        except sqlite3.Error as e:
            if "no such" in str(e):
                logger.warning("this macOS keeps its messages in another way")
                raise ActionError("This version of macOS keeps messages in a way Eevee doesn't know yet.") from e
            raise ActionError("Eevee needs Full Disk Access to read your messages. Turn it on in System Settings, then reopen Eevee.") from e

    def _ready(self) -> None:
        if not self.on:
            raise ActionError("Reading texts is off. It's turned on in Settings, under Accounts.")

    def _known(self) -> dict[str, str]:
        at, names = self._names
        if time.time() - at < 600:
            return names
        names = {}
        for book in [*self._people.glob("Sources/*/AddressBook-v22.abcddb"), self._people / "AddressBook-v22.abcddb"]:
            with contextlib.suppress(sqlite3.Error), closing(self._open(book)) as db:
                for first, last, nick, firm, value in db.execute(
                    "SELECT r.ZFIRSTNAME, r.ZLASTNAME, r.ZNICKNAME, r.ZORGANIZATION, p.ZFULLNUMBER FROM ZABCDRECORD r JOIN ZABCDPHONENUMBER p ON p.ZOWNER = r.Z_PK "
                    "UNION ALL SELECT r.ZFIRSTNAME, r.ZLASTNAME, r.ZNICKNAME, r.ZORGANIZATION, e.ZADDRESS FROM ZABCDRECORD r JOIN ZABCDEMAILADDRESS e ON e.ZOWNER = r.Z_PK"):
                    if value and (name := " ".join(filter(None, (first, last))) or nick or firm):
                        names.setdefault(number(value), name)
        self._names = (time.time(), names)
        return names

    def _who(self, handle: str) -> str:
        return self._known().get(number(handle), handle) if handle else ""

    def _chats(self) -> dict[str, dict]:
        rows = self._ask(
            "SELECT c.ROWID, c.guid, c.style, COALESCE(c.display_name, ''), c.chat_identifier, (SELECT GROUP_CONCAT(h.id, '|') FROM chat_handle_join x JOIN handle h ON h.ROWID = x.handle_id WHERE x.chat_id = c.ROWID), "
            "(SELECT MAX(message_date) FROM chat_message_join WHERE chat_id = c.ROWID) FROM chat c")
        found = {}
        for id_, guid, style, title, mark, people, last in rows:
            if last:
                group, people = style == 43, (people or mark or "").split("|")
                found[str(id_)] = {"guid": guid, "group": group, "handles": people, "at": last, "name": title or (", ".join(self._who(p) for p in people[:4]) if group else self._who(people[0]))}
        return found

    def find(self, person: str) -> list[tuple[str, str]]:
        self._ready()
        there, digits = self._chats(), re.sub(r"\D", "", person)
        if len(digits) >= 7:
            hits = [c for c, x in there.items() if not x["group"] and any(number(h).endswith(digits[-10:]) for h in x["handles"])]
        else:
            hits = choose(person, {c: [x["name"]] for c, x in there.items()}, {c: x["at"] for c, x in there.items()})
        alone: dict[str, str] = {}
        for c in sorted(hits, key=lambda c: -there[c]["at"]):
            alone.setdefault(c if there[c]["group"] else plain(there[c]["name"]) + "|" + "|".join(sorted({number(h) for h in there[c]["handles"]})), c)
        hits = list(alone.values())[:6]
        named = [plain(there[c]["name"]) for c in hits]
        return [(c, there[c]["name"] + (", a group" if there[c]["group"] else f", number ending {number(there[c]['handles'][0])[-4:]}" if named.count(plain(there[c]["name"])) > 1 else "")) for c in hits]

    @staticmethod
    def _words(row: tuple) -> str:
        if row[8] or row[9]:
            return ""
        text = (row[2] or unpacked(row[3])).replace("\ufffc", "").strip()
        return safe(text)[:4000] or ("[a picture or file]" if row[7] else "")

    def _said(self, chat: str, count: int) -> list[tuple[str, bool, str, float]]:
        rows = self._ask(_ROWS + "c.ROWID = ? ORDER BY m.date DESC LIMIT ?", (int(chat), count * 2))
        return [(self._who(r[6]), bool(r[4]), text, r[5] / 1e9 + AFTER_2001) for r in rows if (text := self._words(r))][:count]

    def read(self, chat: str, count: int = 15) -> list[dict]:
        self._ready()
        return [{"from": "the user" if mine else who, "text": text, "at": when(at)} for who, mine, text, at in reversed(self._said(chat, count))]

    def sent(self, chat: str) -> list[str]:
        self._ready()
        return [text[:400] for _, mine, text, _ in reversed(self._said(chat, 60)) if mine and not text.startswith("[")][-25:]

    def waiting(self, count: int = 8) -> list[dict]:
        self._ready()
        out = []
        for chat, x in sorted(self._chats().items(), key=lambda c: -c[1]["at"])[:40]:
            last = self._said(chat, 1)
            if last and not last[0][1]:
                out.append({"chat": x["name"], "from": last[0][0], "text": last[0][2][:500], "at": when(last[0][3])})
            if len(out) == count:
                break
        return out

    def people(self, count: int = 40) -> list[str]:
        try:
            self._ready()
            return [x["name"] for x in sorted(self._chats().values(), key=lambda x: -x["at"]) if not x["group"] and not re.fullmatch(r"[\d+\s()-]+|\S+@\S+", x["name"])][:count]
        except ActionError:
            return []

    async def send(self, chat: str, text: str) -> None:
        self._ready()
        there = (await asyncio.to_thread(self._chats)).get(chat)
        if not there:
            raise ActionError("That chat isn't there any more.")
        self._pace.check()
        before = (await asyncio.to_thread(self._ask, "SELECT COALESCE(MAX(ROWID), 0) FROM message"))[0][0]
        await self._script(there["guid"], text)
        self._pace.count()
        for _ in range(12):
            new = await asyncio.to_thread(self._ask, _ROWS + "c.ROWID = ? AND m.is_from_me AND m.ROWID > ? ORDER BY m.ROWID DESC LIMIT 1", (int(chat), before))
            if new and new[0][10]:
                raise ActionError("Messages couldn't deliver it. It's in the chat, with a red mark to try again.")
            if new:
                return
            await asyncio.sleep(0.4)

    async def _script(self, guid: str, text: str) -> None:
        run = await asyncio.create_subprocess_exec("/usr/bin/osascript", "-e", SEND, "--", guid, text, stdin=asyncio.subprocess.DEVNULL, stdout=asyncio.subprocess.DEVNULL, stderr=asyncio.subprocess.PIPE)
        try:
            async with asyncio.timeout(SENDING):
                _, wrong = await run.communicate()
        except TimeoutError as e:
            with contextlib.suppress(ProcessLookupError):
                run.kill()
            raise ActionError("Messages didn't answer. It may have been sent all the same, so look before sending it again.") from e
        if run.returncode:
            if b"-1743" in wrong:
                raise ActionError("Eevee may not use Messages yet. Turn it on in System Settings, under Privacy & Security, Automation.")
            raise ActionError("Messages didn't send it.")

    async def _watch(self) -> None:
        while True:
            await asyncio.sleep(LOOKS)
            try:
                if self._last is None:
                    self._last = await self._newest()
                rows = await asyncio.to_thread(self._ask, _ROWS + "m.ROWID > ? ORDER BY m.ROWID LIMIT 50", (self._last,))
                if self.problem:
                    self.problem = ""
                    await self._hub.send("texts", on=True, problem="")
                there = await asyncio.to_thread(self._chats) if rows else {}
                for r in rows:
                    self._last = max(self._last, r[0])
                    if not r[4] and (text := self._words(r)) and (x := there.get(str(r[1]))) and time.time() - (r[5] / 1e9 + AFTER_2001) < 3600:
                        self.arrived(New("Messages", str(r[1]), x["name"], x["group"], self._who(r[6]), text))
            except ActionError as e:
                if self.problem != str(e):
                    self.problem = str(e)
                    await self._hub.send("texts", on=True, problem=self.problem)
            except Exception:
                logger.exception("looking for new texts failed")
