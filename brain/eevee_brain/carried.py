import asyncio
import base64
import contextlib
import hashlib
import json
import math
import re
import secrets
import time
from collections.abc import Awaitable, Callable
from typing import Any

import httpx
from cryptography.exceptions import InvalidTag
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from loguru import logger

from .hub import without_files
from .knowledge import Knowledge

MOST_TEXT = 20_000
MOST_TURNS = 5_000
MOST_CARDS = 200
MOST_BYTES = 730_000
MOST_COUNT = 1 << 40
EVERY = 600.0
CARDS = {"show", "widget", "search", "github", "place", "songs"}
LOCK = re.compile(r"[A-Za-z0-9_-]{43}")
TALK = re.compile(r"[0-9a-f]{32}")
TURN = re.compile(r"[0-9a-f]{16}")
_CARD = re.compile(r"shown-[A-Za-z0-9-]{1,50}")
_STAMP = (
    "SELECT t.title || '|' || t.pinned || '|' || (SELECT COUNT(*) || '|' || COALESCE(MAX(id), 0) || '|' || COALESCE(SUM(LENGTH(text)), 0) FROM turns WHERE talk = t.id) "
    "|| '|' || (SELECT COUNT(*) || '|' || COALESCE(MAX(id), 0) || '|' || COALESCE(SUM(LENGTH(data)), 0) FROM shown WHERE talk = t.id) FROM talks t WHERE t.id = ?"
)


class Refused(Exception):
    pass


def _bytes(text: str) -> bytes:
    return base64.urlsafe_b64decode(text + "=" * (-len(text) % 4))


def tag(lock: str) -> str:
    return hashlib.sha256(b"eevee chat lock 1 " + _bytes(lock)).hexdigest()[:32]


def seal(lock: str, uid: str, doc: dict) -> str:
    nonce = secrets.token_bytes(12)
    body = AESGCM(_bytes(lock)).encrypt(nonce, json.dumps(doc, ensure_ascii=False).encode(), f"eevee chat 1 {uid}".encode())
    return base64.urlsafe_b64encode(nonce + body).decode().rstrip("=")


def unseal(lock: str, uid: str, sealed: Any) -> dict | None:
    try:
        raw = _bytes(sealed)
        doc = json.loads(AESGCM(_bytes(lock)).decrypt(raw[:12], raw[12:], f"eevee chat 1 {uid}".encode()))
    except (InvalidTag, ValueError, TypeError, RecursionError):
        return None
    return doc if isinstance(doc, dict) and doc.get("id") == uid else None


def _when(value: Any, now: float) -> float:
    good = isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value)
    return min(max(float(value), 0.0), now) if good else 0.0


def _said(value: Any, most: int) -> str:
    return value[:most].encode("utf-8", "replace").decode() if isinstance(value, str) else ""


def read(doc: dict, card: Callable[[Any], dict | None]) -> dict | None:
    now, turns, cards = time.time(), [], []
    touched = _when(doc.get("touched"), now)
    for t in doc["turns"][-MOST_TURNS:] if isinstance(doc.get("turns"), list) else []:
        if isinstance(t, dict) and isinstance(t.get("u"), str) and TURN.fullmatch(t["u"]) and t.get("who") in ("User", "Eevee") and (text := _said(t.get("text"), MOST_TEXT)).strip():
            turns.append({"u": t["u"], "who": t["who"], "text": text, "at": _when(t.get("at"), now) or touched})
    if not turns:
        return None
    for c in doc["cards"][:MOST_CARDS] if isinstance(doc.get("cards"), list) else []:
        if isinstance(c, dict) and isinstance(c.get("id"), str) and _CARD.fullmatch(c["id"]) and isinstance(c.get("after"), str) and c.get("kind") == "show":
            with contextlib.suppress(Exception):
                if data := card(c.get("data")):
                    cards.append({"id": c["id"], "after": c["after"], "data": _said(json.dumps(data, ensure_ascii=False), 200_000)})
    n = doc.get("n")
    return {"n": min(max(n, 0), MOST_COUNT) if isinstance(n, int) and not isinstance(n, bool) else 0, "title": " ".join(_said(doc.get("title"), 400).split())[:80] or turns[0]["text"][:60],
            "started": _when(doc.get("started"), now) or touched, "touched": touched, "pinned": doc.get("pinned") is True, "cut": doc.get("cut") is True, "turns": turns, "cards": cards}


class Chats:
    def __init__(self, url: str, access: str, lock: str, knowledge: Knowledge, clean: Callable[[str], str], card: Callable[[Any], dict | None],
                 changed: Callable[[list[int]], Awaitable[None]], renew: Callable[[], Awaitable[str]], hand: Callable[[str], Awaitable[None]]):
        self._url, self._lock, self._k, self._clean, self._card = url, lock, knowledge, clean, card
        self._changed, self._renew, self._hand = changed, renew, hand
        self._http = httpx.AsyncClient(timeout=30, headers={"Authorization": f"Bearer {access}"})
        self._going = asyncio.Lock()
        self._phones: list[dict[str, str]] = []
        self._told = self._turning = False
        self._refused: dict[str, str] = {}
        self._full: set[str] = set()
        self._warned = False
        self.filled: Callable[[], Awaitable[None]] | None = None
        self._poke, self._due, self._runner, self._tries = asyncio.Event(), None, None, 0

    @property
    def on(self) -> bool:
        return bool(self._phones) or self._turning

    async def match(self, phones: list[dict[str, str]]) -> None:
        def note() -> bool:
            before, now = set(json.loads(self._note("phones") or "[]")), {p["id"] for p in phones}
            with self._k._lock, self._k._db as db:
                if before - now:
                    db.execute("INSERT OR REPLACE INTO carried VALUES ('turning', '1')")
                if before != now:
                    db.execute("INSERT OR REPLACE INTO carried VALUES ('phones', ?)", (json.dumps(sorted(now)),))
                if now and not db.execute("SELECT 1 FROM carried WHERE name = 'used'").fetchone():
                    db.execute("DELETE FROM gone")
                    db.execute("INSERT INTO carried VALUES ('used', '1')")
                known = db.execute("SELECT value FROM carried WHERE name = 'lock'").fetchone()
                if now and known and known[0] != tag(self._lock):
                    db.execute("INSERT OR REPLACE INTO carried VALUES ('turning', '1')")
                elif now and not known:
                    db.execute("INSERT INTO carried VALUES ('lock', ?)", (tag(self._lock),))
            return self._note("turning") == "1"

        turning = await self._k.run(note)
        self._told = self._told and phones == self._phones
        self._phones, self._turning = phones, turning
        self.soon(0.3)

    def soon(self, secs: float = 4) -> None:
        if not self.on:
            return
        due = time.monotonic() + secs
        if self._due is None or due < self._due:
            self._due = due
            self._poke.set()
        if self._runner is None or self._runner.done():
            self._runner = asyncio.create_task(self._run())

    async def _run(self) -> None:
        while self._due is not None:
            if (wait := self._due - time.monotonic()) > 0:
                self._poke.clear()
                with contextlib.suppress(TimeoutError):
                    await asyncio.wait_for(self._poke.wait(), wait)
                continue
            self._due = None
            good = await self.sync()
            self._tries = 0 if good else self._tries + 1
            self.soon(EVERY if good else min(EVERY, 10 * 2 ** min(self._tries, 6)))

    async def close(self) -> None:
        self._due = None
        if self._runner:
            self._runner.cancel()
        await self._http.aclose()

    async def sync(self) -> bool:
        if not self.on:
            return False
        fresh: list[int] = []
        async with self._going:
            try:
                await self._sync(fresh)
                good = True
            except (httpx.HTTPError, ValueError, KeyError, TypeError, Refused) as e:
                logger.warning(f"the chats couldn't be matched with the relay: {type(e).__name__}")
                good = self._told = False
        if fresh:
            await self._changed(list(dict.fromkeys(fresh)))
        return good

    async def _sync(self, fresh: list[int]) -> None:
        phones, turning = self._phones, self._turning
        if not self._told:
            await self._ask("PUT", "/phones", {"phones": phones})
            self._told = phones is self._phones
        await self._pull(fresh)
        if turning:
            new = await self._renew()
            if not LOCK.fullmatch(new):
                raise Refused
            _, said = await self._ask("DELETE", "", lock=new)
            await self._k.run(self._anew, str(said.get("born", ""))[:64], tag(new))
            self._lock, self._refused = new, {}
            self._turning = self._note("turning") == "1"
            await self._hand(new)
        for _ in range(3):
            if not phones or not await self._push(fresh):
                break
            await self._pull(fresh)

    async def _ask(self, method: str, path: str, body: dict | None = None, lock: str = "", fine: tuple[int, ...] = (), **more: Any) -> tuple[int, dict]:
        reply = await self._http.request(method, f"{self._url}/chats{path}", headers={"X-Eevee-Lock": tag(lock or self._lock)}, **({"json": body} if body is not None else {}), **more)
        if reply.status_code not in fine:
            reply.raise_for_status()
        said = reply.json()
        return reply.status_code, said if isinstance(said, dict) else {}

    def _note(self, name: str) -> str:
        with self._k._lock:
            row = self._k._db.execute("SELECT value FROM carried WHERE name = ?", (name,)).fetchone()
        return row[0] if row else ""

    def _anew(self, born: str, lock: str = "") -> None:
        with self._k._lock, self._k._db as db:
            db.execute("UPDATE talks SET seq = 0, sent = ''")
            db.execute("UPDATE gone SET sent = 0")
            db.executemany("INSERT OR REPLACE INTO carried VALUES (?, ?)", [("after", "0"), ("born", born)])
            if lock:
                db.execute("INSERT OR REPLACE INTO carried VALUES ('lock', ?)", (lock,))
                db.execute("DELETE FROM carried WHERE name = 'turning'")

    async def _pull(self, fresh: list[int]) -> None:
        again = False
        while True:
            after, known = int(await self._k.run(self._note, "after") or 0), await self._k.run(self._note, "born")
            _, came = await self._ask("GET", "", params={"after": after})
            born = str(came["born"])[:64]
            if born != known:
                if again:
                    raise Refused
                again = True
                await self._k.run(self._anew, born)
                if after:
                    continue
            for item in came["items"]:
                uid, seq = str(item["id"]), int(item["seq"])
                if not after < seq < MOST_COUNT:
                    raise Refused
                after = seq
                if TALK.fullmatch(uid) and (talk := await self._k.run(self._take, uid, seq, item.get("sealed"))) is not None:
                    fresh.append(talk)
                await self._k.run(self._reached, seq)
            if not came.get("more"):
                return
            if not came["items"]:
                raise Refused

    def _reached(self, seq: int) -> None:
        with self._k._lock, self._k._db as db:
            db.execute("INSERT OR REPLACE INTO carried VALUES ('after', ?)", (str(seq),))

    def _take(self, uid: str, seq: int, sealed: Any) -> int | None:
        body = unseal(self._lock, uid, sealed)
        if body and body.get("gone") is True:
            return self._end(uid)
        try:
            doc = read(body, self._card) if body else None
        except Exception as e:
            logger.warning(f"a chat on the relay couldn't be read: {type(e).__name__}")
            doc = None
        with self._k._lock:
            row = self._k._db.execute("SELECT id, seq FROM talks WHERE uid = ?", (uid,)).fetchone()
            known = {u for (u,) in self._k._db.execute("SELECT uid FROM turns WHERE talk = ?", (row[0],))} if row else set()
        if doc and not (row and row[1] == seq):
            for t in doc["turns"]:
                if t["who"] == "Eevee" and t["u"] not in known:
                    t["text"] = self._clean(t["text"])
        with self._k._lock, self._k._db as db:
            row = db.execute("SELECT id, seq, turned, sent, title, pinned FROM talks WHERE uid = ?", (uid,)).fetchone()
            if db.execute("UPDATE gone SET sent = 0 WHERE uid = ?", (uid,)).rowcount or row and row[1] == seq:
                return None
            if not doc:
                db.execute("UPDATE talks SET seq = ?, sent = '' WHERE uid = ?", (seq, uid))
                return None
            return self._merge(db, uid, seq, doc, row)

    def _end(self, uid: str) -> int | None:
        with self._k._deleting():
            db = self._k._db
            row = db.execute("SELECT id FROM talks WHERE uid = ?", (uid,)).fetchone()
            db.execute("DELETE FROM talks WHERE uid = ?", (uid,))
            db.execute("INSERT OR REPLACE INTO gone VALUES (?, 1)", (uid,))
        return row[0] if row else None

    def _merge(self, db: Any, uid: str, seq: int, doc: dict, row: tuple | None) -> int | None:
        if row is None:
            talk, turned, waits = db.execute("INSERT INTO talks(title, started, touched, pinned, uid) VALUES (?, ?, ?, ?, ?)", (doc["title"], doc["started"], doc["touched"], int(doc["pinned"]), uid)).lastrowid, 0, False
        else:
            talk, turned = row[0], row[2]
            waits = db.execute(_STAMP, (talk,)).fetchone()[0] != row[3]
            if doc["n"] > turned and not waits:
                db.execute("UPDATE talks SET title = ?, pinned = ? WHERE id = ?", (doc["title"], int(doc["pinned"]), talk))
            db.execute("UPDATE talks SET touched = MAX(touched, ?) WHERE id = ?", (doc["touched"], talk))
        known, new = {u: i for i, u in db.execute("SELECT id, uid FROM turns WHERE talk = ?", (talk,))}, 0
        since = min(t["at"] for t in doc["turns"]) if doc["cut"] else -1
        extra = bool({u for u, at in db.execute("SELECT uid, at FROM turns WHERE talk = ?", (talk,)) if at > since} - {t["u"] for t in doc["turns"]})
        for t in doc["turns"]:
            if t["u"] not in known:
                known[t["u"]] = db.execute("INSERT INTO turns(talk, who, text, at, uid) VALUES (?, ?, ?, ?, ?)", (talk, t["who"], t["text"], t["at"], t["u"])).lastrowid
                new += 1
        for c in doc["cards"]:
            if c["after"] in known and not db.execute("SELECT 1 FROM shown WHERE card = ?", (c["id"],)).fetchone():
                db.execute("INSERT INTO shown(talk, card, after, kind, data) VALUES (?, ?, ?, 'show', ?)", (talk, c["id"], known[c["after"]], c["data"]))
                new += 1
        title, pinned = db.execute("SELECT title, pinned FROM talks WHERE id = ?", (talk,)).fetchone()
        same = not waits and not extra and (title, bool(pinned)) == (doc["title"], doc["pinned"])
        db.execute("UPDATE talks SET seq = ?, turned = ?, sent = ? WHERE id = ?", (seq, max(turned, doc["n"]), db.execute(_STAMP, (talk,)).fetchone()[0] if same else "", talk))
        return talk if new or row is None or (title, pinned) != (row[4], row[5]) else None

    def _waiting(self) -> list[int]:
        with self._k._lock:
            rows = self._k._db.execute("SELECT id, sent FROM talks WHERE EXISTS (SELECT 1 FROM turns WHERE talk = talks.id) ORDER BY touched DESC").fetchall()
            return [talk for talk, sent in rows if self._k._db.execute(_STAMP, (talk,)).fetchone()[0] != sent]

    def _ready(self, talk: int) -> tuple[str, int, str, dict] | None:
        with self._k._lock:
            db = self._k._db
            row = db.execute("SELECT uid, seq, turned, title, started, touched, pinned FROM talks WHERE id = ?", (talk,)).fetchone()
            if row is None:
                return None
            uid, seq, turned, title, started, touched, pinned = row
            doc = {"v": 1, "id": uid, "n": min(turned + 1, MOST_COUNT), "title": title, "started": started, "touched": touched, "pinned": bool(pinned)}
            return uid, seq, db.execute(_STAMP, (talk,)).fetchone()[0], self._doc(db, talk, doc)

    @staticmethod
    def _doc(db: Any, talk: int, doc: dict) -> dict:
        def size(what: Any) -> int:
            return len(json.dumps(what, ensure_ascii=False).encode()) + 2

        room, turns, cards, named = MOST_BYTES - size(doc) - 60, [], [], {}
        for i, u, who, text, at in db.execute("SELECT id, uid, who, text, at FROM turns WHERE talk = ? ORDER BY id DESC LIMIT ?", (talk, MOST_TURNS)):
            turn = {"u": u, "who": who, "text": text[:MOST_TEXT], "at": at}
            if (room := room - size(turn)) < 0:
                doc["cut"] = True
                break
            named[i] = u
            turns.insert(0, turn)
        for card, after, kind, data in db.execute("SELECT card, after, kind, data FROM shown WHERE talk = ? ORDER BY id DESC LIMIT ?", (talk, MOST_CARDS)):
            safe = without_files({"type": "card", "kind": kind, "data": json.loads(data)}) if kind in CARDS and after in named else None
            if safe and size(one := {"id": card, "after": named[after], "kind": kind, "data": safe["data"]}) <= room:
                room -= size(one)
                cards.insert(0, one)
        return {**doc, "turns": turns, "cards": cards}

    async def _push(self, fresh: list[int]) -> bool:
        clash = False
        for talk in await self._k.run(self._waiting):
            if (one := await self._k.run(self._ready, talk)) is None:
                continue
            uid, seq, stamp, doc = one
            if self._refused.get(uid) == f"{seq} {stamp}":
                continue
            status, said = await self._ask("PUT", f"/{uid}", {"sealed": seal(self._lock, uid, doc), "was": seq}, fine=(400, 409, 410, 413, 507))
            if status == 409:
                clash = True
            elif status == 410 and (body := unseal(self._lock, uid, said.get("sealed"))) and body.get("gone") is True:
                if (ended := await self._k.run(self._end, uid)) is not None:
                    fresh.append(ended)
            elif status != 200:
                logger.warning(f"a chat couldn't be kept on the relay: {status}")
                self._refused[uid] = f"{seq} {stamp}"
                if status == 507:
                    self._full.add(uid)
                    if not self._warned and self.filled:
                        self._warned = True
                        await self.filled()
            else:
                self._warned = self._warned and seq > 0
                await self._k.run(self._kept, talk, int(said["seq"]), doc["n"], stamp)
        for uid in await self._k.run(self._ended):
            _, said = await self._ask("PUT", f"/{uid}", {"sealed": seal(self._lock, uid, {"id": uid, "gone": True}), "was": 0, "gone": True}, fine=(507,))
            if "seq" not in said:
                continue
            await self._k.run(self._settled, uid, int(said["seq"]))
            if self._full:
                self._refused = {u: mark for u, mark in self._refused.items() if u not in self._full}
                self._full.clear()
                self.soon(1)
        return clash

    def _ended(self) -> list[str]:
        with self._k._lock:
            return [u for (u,) in self._k._db.execute("SELECT uid FROM gone WHERE sent = 0")]

    def _next(self, db: Any, seq: int) -> None:
        db.execute("UPDATE carried SET value = ? WHERE name = 'after' AND CAST(value AS INTEGER) = ?", (str(seq), seq - 1))

    def _settled(self, uid: str, seq: int) -> None:
        with self._k._lock, self._k._db as db:
            db.execute("UPDATE gone SET sent = 1 WHERE uid = ?", (uid,))
            self._next(db, seq)

    def _kept(self, talk: int, seq: int, turned: int, stamp: str) -> None:
        with self._k._lock, self._k._db as db:
            db.execute("UPDATE talks SET seq = ?, turned = ?, sent = ? WHERE id = ?", (seq, turned, stamp, talk))
            self._next(db, seq)
