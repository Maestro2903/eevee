import asyncio
import contextlib
import json
import os
import re
import sqlite3
import sys
import time
from collections.abc import Callable
from pathlib import Path

from loguru import logger

from .approvals import ActionError
from .chats import Pace, choose, plain, when
from .hub import Hub
from .news import New

LINK = [sys.executable, "-m", "eevee_brain.whatsapp_link"]
KEEP_DAYS = 60
MOST = 1 << 24


class WhatsApp:
    def __init__(self, hub: Hub, data_dir: str):
        self._hub, self._folder = hub, Path(data_dir) / "whatsapp"
        self._db: sqlite3.Connection | None = None
        self._process: asyncio.subprocess.Process | None = None
        self._reading: asyncio.Task | None = None
        self._asks: dict[str, asyncio.Future] = {}
        self._count = 0
        self.arrived: Callable[[New], None] | None = None
        self._pace = Pace(self._folder / "sent.json", "WhatsApp", hour=30, day=100)
        self.connected, self.name, self._qr, self._leaving = False, "", "", False

    @property
    def linked(self) -> bool:
        return (self._folder / "linked").exists()

    async def begin(self) -> None:
        if self.linked and not self._process:
            await self._start()
        await self._show()

    async def connect(self) -> None:
        if self.connected:
            return
        await self._end()
        if not self.linked:
            self._erase()
        await self._start()

    async def disconnect(self) -> None:
        if self.connected and self._process:
            self._leaving = True
            self._write(do="logout")
            with contextlib.suppress(TimeoutError):
                await asyncio.wait_for(self._process.wait(), 8)
        await self._end()
        self._erase()
        self._leaving = False
        await self._show()

    async def close(self) -> None:
        await self._end()

    async def _start(self) -> None:
        self._folder.mkdir(parents=True, exist_ok=True)
        self._folder.chmod(0o700)
        env = {k: v for k, v in os.environ.items() if k in ("HOME", "PATH", "TMPDIR", "LANG", "MallocSpaceEfficient")} | {"PYTHONPATH": str(Path(__file__).parent.parent)}
        self._process = await asyncio.create_subprocess_exec(
            *LINK, str(self._folder), env=env, limit=MOST,
            stdin=asyncio.subprocess.PIPE, stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.DEVNULL,
        )
        self._reading = asyncio.create_task(self._read(self._process))

    async def _end(self) -> None:
        process, self._process, self.connected, self._qr = self._process, None, False, ""
        if process and process.returncode is None:
            with contextlib.suppress(ProcessLookupError):
                process.terminate()
            await process.wait()
        if self._reading:
            self._reading.cancel()
            await asyncio.gather(self._reading, return_exceptions=True)
            self._reading = None
        for ask in self._asks.values():
            if not ask.done():
                ask.set_result({"problem": "closed"})
        self._asks.clear()

    def _erase(self) -> None:
        if self._db:
            self._db.close()
            self._db = None
        if self._folder.exists():
            for f in self._folder.iterdir():
                if f.name != "sent.json":
                    f.unlink()

    def _write(self, **what) -> None:
        if self._process and self._process.stdin:
            self._process.stdin.write((json.dumps(what) + "\n").encode())

    async def _show(self, problem: str = "") -> None:
        await self._hub.send("whatsapp", connected=self.connected, linked=self.linked, name=self.name, qr=self._qr, problem=problem)

    async def _read(self, process: asyncio.subprocess.Process) -> None:
        while line := await process.stdout.readline():
            try:
                await self._heard(json.loads(line))
            except (ValueError, KeyError, sqlite3.Error) as e:
                logger.warning(f"WhatsApp said something odd: {type(e).__name__}")
        if process is self._process and not self._leaving:
            code = await process.wait()
            logger.warning(f"WhatsApp's connection ended ({code})")
            was_asking, self._process, self.connected, self._qr = bool(self._qr), None, False, ""
            await self._show("The code ran out. Try again." if was_asking else "WhatsApp's connection stopped. Choose Connect to try again.")

    async def _heard(self, e: dict) -> None:
        match e["event"]:
            case "qr":
                self._qr = e["code"]
                await self._show()
            case "paired" if e["ok"]:
                (self._folder / "linked").touch()
            case "connected":
                (self._folder / "linked").touch()
                self.connected, self.name, self._qr = True, e["name"], ""
                await self._show()
            case "names":
                with self._store() as db:
                    db.executemany("insert into names values (?, ?) on conflict (chat) do update set name = excluded.name", [(k, v) for k, v in e["names"].items() if v])
            case "messages":
                self._keep(e["messages"])
                if e.get("live") and not e.get("quiet") and self.arrived:
                    for m in e["messages"]:
                        if not m["mine"] and m["at"] > time.time() - 120:
                            group = m["chat"].endswith("@g.us")
                            self.arrived(New("WhatsApp", m["chat"], self._named(m["chat"]), group, m["who"], m["text"]))
            case "sent":
                if (ask := self._asks.pop(e["ask"], None)) and not ask.done():
                    ask.set_result(e)
            case "logged_out" if not self._leaving:
                self.connected = False
                self._process = None
                self._erase()
                await self._show("WhatsApp signed Eevee out. Connect again if you'd like it back.")

    def _store(self) -> sqlite3.Connection:
        if not self._db:
            path = self._folder / "chats.db"
            self._db = sqlite3.connect(path)
            path.chmod(0o600)
            self._db.executescript(
                "create table if not exists names (chat text primary key, name text);"
                "create table if not exists messages (chat text, id text, who text, mine int, text text, at int, primary key (chat, id));"
            )
        return self._db

    def _keep(self, messages: list[dict]) -> None:
        oldest = time.time() - KEEP_DAYS * 86400
        with self._store() as db:
            db.executemany(
                "insert or replace into messages values (:chat, :id, :who, :mine, :text, :at)",
                [{**m, "mine": int(m["mine"])} for m in messages if m["at"] > oldest],
            )
            db.execute("delete from messages where at < ?", (oldest,))

    def _named(self, chat: str) -> str:
        found = self._store().execute("select name from names where chat = ?", (chat,)).fetchone()
        if not found:
            found = self._store().execute("select who from messages where chat = ? and not mine and who != '' order by at desc limit 1", (chat,)).fetchone() if not chat.endswith("@g.us") else None
        return found[0] if found else "a group" if chat.endswith("@g.us") else "+" + chat.split("@")[0]

    def find(self, person: str) -> list[tuple[str, str]]:
        self._ready()
        digits = re.sub(r"\D", "", person)
        db = self._store()
        known = {chat: name for chat, name in db.execute("select chat, name from names")}
        for (chat,) in db.execute("select distinct chat from messages"):
            known.setdefault(chat, self._named(chat))
        if len(digits) >= 7:
            return [(c, n) for c, n in known.items() if c.split("@")[0].endswith(digits)][:6]
        latest = dict(db.execute("select chat, max(at) from messages group by chat"))
        hits = choose(person, {c: [n] for c, n in known.items()}, latest)
        numbers = {plain(known[c]) for c in hits if c.endswith("@s.whatsapp.net")}
        hits = [c for c in hits if not (c.endswith("@lid") and plain(known[c]) in numbers)]
        shared = [plain(known[c]) for c in hits]
        return [(c, known[c] + (", a group" if c.endswith("@g.us") else f", number ending {c.split('@')[0][-4:]}" if shared.count(plain(known[c])) > 1 else "")) for c in hits]

    def read(self, chat: str, count: int = 15) -> list[dict]:
        self._ready()
        rows = self._store().execute("select who, mine, text, at from messages where chat = ? order by at desc limit ?", (chat, count)).fetchall()
        return [{"from": "the user" if mine else who or self._named(chat), "text": text, "at": when(at)} for who, mine, text, at in reversed(rows)]

    def sent(self, chat: str) -> list[str]:
        self._ready()
        ask = "select text from messages where mine and text not like '[%' and {} order by at desc limit 25"
        rows = self._store().execute(ask.format("chat = ?"), (chat,)).fetchall()
        if len(rows) < 6:
            rows += self._store().execute(ask.format("chat != ? and chat not like '%@g.us'"), (chat,)).fetchall()[:15]
        return [text[:400] for (text,) in reversed(rows)]

    def waiting(self, count: int = 8) -> list[dict]:
        self._ready()
        rows = self._store().execute(
            "select chat, who, text, max(at), mine from messages group by chat having not mine order by max(at) desc limit ?", (count,)).fetchall()
        return [{"chat": self._named(chat), "from": who or self._named(chat), "text": text[:500], "at": when(at)} for chat, who, text, at, _ in rows]

    async def send(self, chat: str, text: str) -> None:
        self._ready()
        self._pace.check()
        self._pace.count()
        done = await self._ask("send", "WhatsApp didn't send it.", to=chat, text=text)
        self._keep([{"chat": chat, "id": done["id"], "who": "", "mine": True, "text": text, "at": done["at"] or int(time.time())}])

    def people(self, count: int = 40) -> list[str]:
        if not self.linked:
            return []
        rows = self._store().execute(
            "select n.name from messages m join names n on n.chat = m.chat where m.chat not like '%@g.us' group by m.chat order by max(m.at) desc limit ?", (count,)).fetchall()
        return [name for (name,) in rows if name]

    def mine(self, chat: str) -> list[dict]:
        self._ready()
        rows = self._store().execute("select id, text, at from messages where chat = ? and mine order by at desc limit 30", (chat,)).fetchall()
        return [{"id": id_, "text": text, "at": at} for id_, text, at in reversed(rows)]

    async def unsend(self, chat: str, id_: str) -> None:
        self._ready()
        await self._ask("unsend", "WhatsApp didn't take it back.", to=chat, id=id_)
        with self._store() as db:
            db.execute("delete from messages where chat = ? and id = ?", (chat, id_))

    async def _ask(self, do: str, failed: str, **what) -> dict:
        self._count += 1
        key = str(self._count)
        ask = self._asks[key] = asyncio.get_running_loop().create_future()
        self._write(do=do, ask=key, **what)
        try:
            done = await asyncio.wait_for(ask, 40)
        except TimeoutError:
            self._asks.pop(key, None)
            raise ActionError("WhatsApp didn't confirm it. Check the chat before trying again, as it may have worked.") from None
        if done.get("problem"):
            raise ActionError(failed)
        return done

    def _ready(self) -> None:
        if not self.connected:
            raise ActionError("WhatsApp is still connecting. Try again in a moment." if self._process and self.linked else "WhatsApp isn't connected. It's in Settings, Accounts.")
