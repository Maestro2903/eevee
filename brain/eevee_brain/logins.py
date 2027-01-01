import asyncio
import base64
import contextlib
import hashlib
import json
import re
import secrets
import time
from collections.abc import Awaitable, Callable
from typing import Any

import httpx
from cryptography.exceptions import InvalidTag
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from loguru import logger

from .hub import NOBODY, PHONES
from .knowledge import Knowledge

EVERY = 600.0
FRESH = 60.0
LONGEST = 120.0
QUIET = 60.0
LOCK = re.compile(r"[A-Za-z0-9_-]{43}")
NAME = re.compile(r"[a-z0-9_-]{1,60}")
Kept = dict[str, str]


class Away(Exception):
    pass


def _bytes(text: str) -> bytes:
    return base64.urlsafe_b64decode(text + "=" * (-len(text) % 4))


def tag(lock: str) -> str:
    return hashlib.sha256(b"eevee login lock 1 " + _bytes(lock)).hexdigest()[:32]


def seal(lock: str, name: str, spec: dict, kept: Kept, n: int = 0) -> str:
    nonce = secrets.token_bytes(12)
    body = AESGCM(_bytes(lock)).encrypt(nonce, json.dumps({"n": n or int(time.time() * 1000), "spec": spec, "kept": kept}, ensure_ascii=False).encode(), f"eevee login 1 {name}".encode())
    return base64.urlsafe_b64encode(nonce + body).decode().rstrip("=")


def unseal(lock: str, name: str, sealed: Any) -> tuple[dict, Kept, int] | None:
    try:
        raw = _bytes(sealed)
        doc = json.loads(AESGCM(_bytes(lock)).decrypt(raw[:12], raw[12:], f"eevee login 1 {name}".encode()))
        return dict(doc["spec"]), {k: v for k, v in doc["kept"].items() if isinstance(v, str) and fits(name, k)}, int(doc["n"])
    except (InvalidTag, ValueError, TypeError, KeyError, AttributeError, RecursionError):
        return None


def fits(name: str, key: str) -> bool:
    return key == "tokens" if name == "spotify" else name.startswith("plug-") and "/tokens/" in key and len(key) <= 200


def _inside(text: str | None) -> dict:
    try:
        there = json.loads(text or "")
    except (ValueError, RecursionError):
        return {}
    return there if isinstance(there, dict) else {}


def held_until(text: str | None) -> float:
    there = _inside(text)
    lock = there.get("lock")
    until = lock.get("expires_at") if isinstance(lock, dict) else there.get("busy")
    try:
        return min(float(until), time.time() + LONGEST) if isinstance(until, (int, float)) and not isinstance(until, bool) else 0.0
    except OverflowError:
        return 0.0


def _is_held(text: str | None) -> bool:
    there = _inside(text)
    return isinstance(there.get("lock"), dict) or "busy" in there


def _items(said: dict) -> list[dict]:
    return [i for i in said.get("items") or [] if isinstance(i, dict) and isinstance(i.get("name"), str) and type(i.get("turn")) is int]


def _turn_of(said: dict) -> int:
    if type(said.get("turn")) is not int:
        raise Away("an odd answer")
    return said["turn"]


def _print(text: str | None) -> str:
    return hashlib.sha256((text or "").encode()).hexdigest()


class Logins:
    def __init__(self, url: str, access: str, lock: str, knowledge: Knowledge, came: Callable[[str, str, str], Awaitable[None]],
                 renew: Callable[[str], Awaitable[str]], hand: Callable[[str], Awaitable[None]]):
        self._url, self._lock, self._k, self._came, self._renew, self._hand = url, lock, knowledge, came, renew, hand
        self._http = httpx.AsyncClient(timeout=9, headers={"Authorization": f"Bearer {access}"})
        self._mine: dict[str, tuple[dict, Kept]] = {}
        self._left: dict[str, Kept] = {}
        self._whole: set[str] = set()
        self._rows: dict[str, tuple[int, dict, Kept, float]] = {}
        self._phones: list[dict[str, str]] = []
        self._told = False
        self._removals = 0
        self._turning = self._note("logins_turning") == "1"
        self._ours: dict[str, str] = json.loads(self._note("logins_ours") or "{}")
        self._seen: dict[str, int] = json.loads(self._note("logins_seen") or "{}")
        self._going = asyncio.Lock()
        self._holds: dict[tuple[str, str], tuple[str, float]] = {}
        self._docs: dict[str, Callable[..., dict]] = {}
        self._quiet = 0.0
        self.lone = False
        self._poke, self._due, self._runner, self._tries = asyncio.Event(), None, None, 0

    @property
    def on(self) -> bool:
        return bool(self._phones) or self._turning

    def _note(self, name: str) -> str:
        with self._k._lock:
            row = self._k._db.execute("SELECT value FROM carried WHERE name = ?", (name,)).fetchone()
        return row[0] if row else ""

    def _write(self, **notes: str) -> None:
        with self._k._lock, self._k._db as db:
            for name, value in notes.items():
                db.execute("INSERT OR REPLACE INTO carried VALUES (?, ?)", (name, value))

    def _mark(self, name: str, key: str, mark: str | None) -> None:
        slot = f"{name} {key}"
        if self._ours.get(slot) == mark:
            return
        if mark is None:
            self._ours.pop(slot, None)
        else:
            self._ours[slot] = mark
        self._write(logins_ours=json.dumps(self._ours))

    def _wins(self, name: str, key: str, theirs: str | None) -> bool:
        mark = self._ours.get(f"{name} {key}")
        return mark == "*" or mark is not None and mark == _print(theirs)

    def carry(self, name: str, meet: Callable[..., dict]) -> None:
        self._docs[name] = meet

    @property
    def lends(self) -> bool:
        return bool(self._phones)

    @property
    def borrowers(self) -> str:
        return PHONES + ",".join(sorted(p["id"] for p in self._phones)) if self._phones else NOBODY

    async def meet(self, name: str) -> bool:
        if not self.on or not self._phones:
            return False
        async with self._going:
            with contextlib.suppress(Away):
                for _ in range(4):
                    row = await self._row(name, True)
                    new = self._docs[name](row[1] if row else {})
                    if row and new == row[1] or await self._put(name, new, {}, row[0] if row else 0):
                        return True
        return False

    def held(self, name: str, key: str, text: str | None) -> bool:
        if held_until(text) <= time.time():
            return False
        mark, since = self._holds.get((name, key), ("", 0.0))
        if mark != _print(text):
            since = time.monotonic()
            self._holds[name, key] = (_print(text), since)
        return time.monotonic() - since < LONGEST

    def _eased(self, name: str, key: str, text: str | None) -> str | None:
        there = _inside(text)
        if isinstance(there.get("lock"), dict) and held_until(text) > time.time() and not self.held(name, key, text):
            return json.dumps({**there, "lock": {**there["lock"], "expires_at": 0}})
        return text

    def _same(self, name: str, key: str, text: str | None, expected: str | None) -> bool:
        return text == expected or text is not None and self._eased(name, key, text) == expected

    def match(self, phones: list[dict[str, str]]) -> None:
        before, now = set(json.loads(self._note("logins") or "[]")), {p["id"] for p in phones}
        if before != now:
            if before - now:
                self._turning, self._removals = True, self._removals + 1
            self._write(logins=json.dumps(sorted(now)), logins_turning="1" if self._turning else "")
        if phones != self._phones:
            self._phones, self._told = phones, False
        self.soon(0)

    def have(self, kind: str, all_: dict[str, tuple[dict, Kept]], *ours: tuple[str, str]) -> None:
        before = {n: d for n, d in self._mine.items() if n.split("-")[0] == kind}
        now = {n: (dict(spec), dict(kept)) for n, (spec, kept) in all_.items() if NAME.fullmatch(n)}
        for name in before.keys() - now.keys():
            self._left[name] = self._mine.pop(name)[1]
        for name, (spec, kept) in now.items():
            old = self._mine[name][1] if name in self._mine else self._left.pop(name, {})
            self._mine[name] = (spec, {**kept, **{k: v for k, v in old.items() if (name, k) not in ours}})
        for name, key in ours:
            self._mark(name, key, "*" if name in now else None)
        self._whole.add(kind)
        if ours or before != {n: self._mine[n] for n in now}:
            self.soon(0.5)

    def also(self, name: str, key: str, value: str | None) -> None:
        if name in self._mine:
            kept = self._mine[name][1]
            if value is None:
                kept.pop(key, None)
            else:
                kept[key] = value

    def soon(self, secs: float = 4) -> None:
        if not self.on or not asyncio._get_running_loop():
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
            try:
                good = await self.sync()
            except Exception as e:
                logger.warning(f"the accounts couldn't be matched with the relay: {type(e).__name__}")
                good = False
            self._tries = 0 if good else self._tries + 1
            self.soon(EVERY if good else min(EVERY, 5 * 2 ** min(self._tries, 7)))

    async def close(self) -> None:
        self._due = None
        if self._runner:
            self._runner.cancel()
        await self._http.aclose()

    async def _ask(self, method: str, path: str, body: dict | None = None, fine: tuple[int, ...] = ()) -> tuple[int, dict]:
        try:
            async with asyncio.timeout(4 if method == "GET" else 6):
                reply = await self._http.request(method, f"{self._url}/logins{path}", headers={"X-Eevee-Lock": tag(self._lock)}, **({"json": body} if body is not None else {}))
            said = reply.json()
        except (httpx.HTTPError, ValueError, TimeoutError) as e:
            self._quiet = time.monotonic() + QUIET
            raise Away(type(e).__name__) from None
        self._quiet = 0.0
        if reply.status_code != 200 and reply.status_code not in fine:
            raise Away(str(reply.status_code))
        return reply.status_code, said if isinstance(said, dict) else {}

    def _open(self, name: str, item: dict | None) -> tuple[dict, Kept] | None:
        inside = unseal(self._lock, name, item.get("sealed")) if item else None
        if inside is None:
            return None
        if inside[2] < self._seen.get(name, 0):
            logger.warning("the relay gave an older account than before, so it isn't used")
            return None
        if inside[2] > self._seen.get(name, 0):
            self._seen[name] = inside[2]
            self._write(logins_seen=json.dumps(self._seen))
        return inside[:2]

    async def _learn(self, name: str, kept: Kept) -> None:
        for key, value in kept.items():
            if self._wins(name, key, value):
                continue
            self._mark(name, key, None)
            mine = self._mine[name][1] if name in self._mine else self._left.setdefault(name, {})
            if value != mine.get(key):
                mine[key] = value
                if name in self._mine or name.startswith("plug-"):
                    await self._came(name, key, value)

    def _joined(self, name: str, kept: Kept) -> Kept:
        return {**self._mine[name][1], **{k: v for k, v in kept.items() if not self._wins(name, k, v)}}

    async def _row(self, name: str, now: bool = False) -> tuple[int, dict, Kept] | None:
        if not now and (row := self._rows.get(name)) and time.monotonic() - row[3] < FRESH:
            return row[:3]
        status, said = await self._ask("GET", f"/{name}", fine=(404,))
        inside = self._open(name, said) if status == 200 else None
        if inside is None:
            self._rows.pop(name, None)
            return (_turn_of(said), {}, {}) if status == 200 else None
        row = (_turn_of(said), *inside)
        self._rows[name] = (*row, time.monotonic())
        await self._learn(name, inside[1])
        return row

    async def _put(self, name: str, spec: dict, kept: Kept, was: int) -> bool:
        n = max(self._seen.get(name, 0) + 1, int(time.time() * 1000))
        status, said = await self._ask("PUT", f"/{name}", {"sealed": seal(self._lock, name, spec, kept, n), "was": was}, fine=(409,))
        if status == 409:
            self._rows.pop(name, None)
            return False
        turn = _turn_of(said)
        self._seen[name] = n
        self._write(logins_seen=json.dumps(self._seen))
        self._rows[name] = (turn, spec, kept, time.monotonic())
        return True

    async def get(self, name: str, key: str, now: bool = False) -> str | None:
        if name not in self._mine:
            return None
        if self.on:
            async with self._going:
                with contextlib.suppress(Away):
                    if time.monotonic() >= self._quiet and (row := await self._row(name, now)) and row[1] and name in self._mine:
                        return self._eased(name, key, self._joined(name, row[2]).get(key))
        return self._eased(name, key, self._mine[name][1].get(key)) if name in self._mine else None

    async def swap(self, name: str, key: str, expected: str | None, value: str | None) -> bool:
        async with self._going:
            if name not in self._mine:
                return False
            if not self.on:
                if self._mine[name][1].get(key) != expected:
                    return False
                self._set(name, key, value)
                return True
            new = value is not None and not _is_held(value)
            signs_in = new and _inside(expected).get("authorization_id") != _inside(value).get("authorization_id")
            ends = new and (_is_held(expected) or signs_in)
            self.lone = False
            for _ in range(3):
                try:
                    row = await self._row(name, True)
                except Away:
                    if name not in self._mine:
                        return False
                    if not self._same(name, key, self._mine[name][1].get(key), expected) or not ends and self._phones:
                        raise
                    there = _inside(value)
                    good = there.get("refresh") or isinstance(there.get("tokens"), dict) and there["tokens"].get("refresh_token")
                    if ends:
                        await self._keep(name, key, value, "*" if signs_in or not self._phones and good else _print(self._mine[name][1].get(key)))
                    else:
                        self.lone = True
                        self._set(name, key, value)
                    return True
                if name not in self._mine:
                    return False
                there = self._joined(name, row[2]) if row else dict(self._mine[name][1])
                if self._same(name, key, there.get(key), expected):
                    expected = there.get(key)
                if there.get(key) != expected and not (ends and there.get(key) == value):
                    return False
                if ends:
                    await self._keep(name, key, value, "*" if signs_in else _print(expected))
                kept = {k: v for k, v in {**there, key: value}.items() if v is not None}
                try:
                    done = await self._put(name, self._mine[name][0], kept, row[0] if row else 0)
                except Away:
                    if name in self._mine and not ends and self._phones:
                        raise
                    if name in self._mine and not ends:
                        self.lone = True
                        self._set(name, key, value)
                    self.soon(3)
                    return name in self._mine
                if name not in self._mine:
                    self.soon(1)
                    return False
                if done:
                    self._set(name, key, value)
                    self._mark(name, key, _print(value) if value is not None and not new else None)
                    return True
                if not ends:
                    return False
            self.soon(1)
            return True

    def undo(self, name: str, key: str, value: str | None) -> None:
        if name in self._mine:
            self._set(name, key, value)

    def _set(self, name: str, key: str, value: str | None) -> None:
        if value is None:
            self._mine[name][1].pop(key, None)
        else:
            self._mine[name][1][key] = value

    async def _keep(self, name: str, key: str, value: str | None, mark: str) -> None:
        self._mark(name, key, mark)
        self._set(name, key, value)
        await self._came(name, key, value or "")
        self.soon(3)

    async def sync(self) -> bool:
        if not self.on:
            return False
        async with self._going:
            try:
                await self._sync()
                return True
            except Away as e:
                logger.warning(f"the accounts couldn't be matched with the relay: {e}")
                self._told = False
                return False

    async def _turn(self) -> None:
        phones, removals = self._phones, self._removals
        await self._ask("PUT", "/phones", {"phones": phones})
        _, said = await self._ask("GET", "")
        busy = False
        for item in _items(said):
            name = item["name"]
            if inside := self._open(name, item):
                if name in self._docs:
                    self._docs[name](inside[0], True)
                await self._learn(name, inside[1])
                busy = busy or any(self.held(name, k, v) and not self._wins(name, k, v) for k, v in inside[1].items())
        if busy:
            raise Away("a sign-in is being renewed")
        new = base64.urlsafe_b64encode(secrets.token_bytes(32)).decode().rstrip("=")
        old, self._lock = self._lock, new
        try:
            await self._ask("PUT", "/phones", {"phones": phones, "was": _turn_of(said)})
        except Away:
            self._lock = old
            raise Away("no new lock yet") from None
        self._rows, self._seen, self._told = {}, {}, phones is self._phones
        self._write(logins_seen="{}")
        if await self._renew(new) != new:
            raise Away("the new lock wasn't kept")
        if removals == self._removals:
            self._turning = False
            self._write(logins_turning="")
        await self._hand(new)

    async def _sync(self) -> None:
        if self._turning:
            await self._turn()
        phones = self._phones
        if not self._told:
            await self._ask("PUT", "/phones", {"phones": phones})
            self._told = phones is self._phones
        if not phones:
            return
        _, said = await self._ask("GET", "")
        there = {i["name"]: i for i in _items(said)}
        for name in list(self._mine):
            item = there.get(name)
            inside = self._open(name, item)
            if inside:
                await self._learn(name, inside[1])
            if name not in self._mine:
                continue
            spec, kept = self._mine[name][0], self._joined(name, inside[1] if inside else {})
            marks = dict(self._ours)
            if inside != (spec, kept):
                if not await self._put(name, spec, kept, item["turn"] if item else 0):
                    self.soon(1)
                    continue
            else:
                self._rows[name] = (item["turn"], *inside, time.monotonic())
            for key, value in kept.items():
                slot = f"{name} {key}"
                if slot in marks and self._ours.get(slot) == marks[slot] and name in self._mine and self._mine[name][1].get(key) == value and not _is_held(value):
                    self._mark(name, key, None)
        for name in there.keys() - self._mine.keys():
            if name.split("-")[0] in self._whole:
                if inside := self._open(name, there[name]):
                    if any(self.held(name, k, v) for k, v in inside[1].items()):
                        self.soon(5)
                        continue
                    if name.startswith("plug-"):
                        await self._learn(name, inside[1])
                if name in self._mine:
                    self.soon(1)
                    continue
                if (await self._ask("DELETE", f"/{name}?was={there[name]['turn']}", fine=(409,)))[0] == 409:
                    self.soon(1)
                    continue
                self._rows.pop(name, None)
        for name, meet in self._docs.items():
            item = there.get(name)
            inside = self._open(name, item)
            try:
                new = meet(inside[0] if inside else {})
            except Exception:
                logger.exception(f"{name} couldn't be joined")
                continue
            if (not inside or new != inside[0]) and not await self._put(name, new, {}, item["turn"] if item else 0):
                self.soon(1)
