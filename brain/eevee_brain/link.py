import asyncio
import base64
import contextlib
import hmac
import json
import re
import secrets
import time
from collections.abc import Awaitable, Callable
from pathlib import Path
from typing import Any
from urllib.parse import quote

import websockets
from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey, X25519PublicKey
from cryptography.hazmat.primitives.ciphers.aead import ChaCha20Poly1305
from cryptography.hazmat.primitives.kdf.hkdf import HKDF
from loguru import logger

from .films import Films
from .hub import PHONES
from .reach import Reader
from .shell import Shell, opened

HELLO, REPLY, SEALED, UNKNOWN = 1, 2, 3, 4
WORDS, SOUND, SHELL, FILE = 0, 1, 2, 3
GIVEN = ("shell", "files", "keys", "google", "chats", "logins")
ALONE = ("keys", "google", "chats", "logins")
PAIR_SECS = 300
MOST_PHONES = 4
_URL = re.compile(r"https://[a-z0-9.-]+\.[a-z]{2,}|http://127\.0\.0\.1:\d+")


def b64(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def unb64(text: str) -> bytes:
    return base64.urlsafe_b64decode(text + "=" * (-len(text) % 4))


def prove(key: bytes, who: bytes, *parts: bytes) -> bytes:
    return hmac.digest(key, b"eevee link 1 " + who + b"".join(parts), "sha256")


class Seal:

    def __init__(self, mine: X25519PrivateKey, theirs: bytes, key: bytes, phone: bytes, mac: bytes, is_phone: bool):
        both = HKDF(hashes.SHA256(), 64, salt=key, info=b"eevee link 1 keys" + phone + mac).derive(mine.exchange(X25519PublicKey.from_public_bytes(theirs)))
        up, down = ChaCha20Poly1305(both[:32]), ChaCha20Poly1305(both[32:])
        self._out, self._in = (up, down) if is_phone else (down, up)
        self._sent = self._got = 0

    def seal(self, message: bytes) -> bytes:
        self._sent += 1
        return bytes([SEALED]) + self._out.encrypt(self._sent.to_bytes(12), message, None)

    def open(self, sealed: bytes) -> bytes:
        message = self._in.decrypt((self._got + 1).to_bytes(12), sealed[1:], None)
        self._got += 1
        return message


def public(key: X25519PrivateKey) -> bytes:
    return key.public_key().public_bytes_raw()


class Phone:

    def __init__(self, id_: str, seal: Seal, send: Callable[[bytes], Awaitable[None]], open_: Callable[[str, str, dict], Any],
                 shell: Callable[["Phone", dict | bytes], Awaitable[None]], may: Callable[[str], bool], inbox: Path | None = None, films: Films | None = None):
        self.id, self._seal, self._send, self._open, self._shell, self._may = id_, seal, send, open_, shell, may
        self.sure = False
        self._turn = asyncio.Lock()
        self._control: asyncio.Task | None = None
        self._voice: asyncio.Task | None = None
        self._to_control: Any = None
        self._joined = asyncio.Event()
        self._to_voice: Any = None
        self._over = asyncio.Event()
        self.files = Reader(self.say, lambda piece: self.tell(FILE, piece), inbox, films)

    @property
    def begun(self) -> bool:
        return self._control is not None

    async def tell(self, kind: int, data: bytes) -> None:
        async with self._turn:
            await self._send(self._seal.seal(bytes([kind]) + data))

    async def say(self, **words: Any) -> None:
        await self.tell(WORDS, json.dumps(words).encode())

    def read(self, sealed: bytes) -> bytes:
        message = self._seal.open(sealed)
        self.sure = True
        return message

    def begin(self) -> None:
        if self._control is None:
            self._control = asyncio.create_task(self._run_control())

    async def _run_control(self) -> None:
        with contextlib.suppress(websockets.WebSocketException, OSError):
            async with self._open("control", self.id, {}) as socket:
                self._to_control = socket
                self._joined.set()
                async for event in socket:
                    await self.tell(WORDS, b'{"event":' + event.encode() + b"}")

    async def _run_voice(self, called: str, over: asyncio.Event, last: asyncio.Task | None = None, talk: str = "") -> None:
        busy = False
        try:
            if last:
                await asyncio.wait([last])
            about = {"X-Eevee-Woke": called} if called in ("yes", "maybe") else {"X-Eevee-Mode": "written"} if called == "written" else {}
            if talk == "new" or talk.isdecimal():
                about["X-Eevee-Talk"] = talk[:20]
            async with self._open("voice", self.id, about) as socket:
                if over.is_set():
                    return
                self._to_voice = socket
                await self.say(voice="open")
                async for part in socket:
                    if isinstance(part, bytes):
                        await self.tell(SOUND, part)
                    else:
                        await self.say(voice=json.loads(part).get("type", ""))
                busy = socket.close_code == 1013
        except (websockets.WebSocketException, OSError) as e:
            busy = getattr(getattr(e, "rcvd", None), "code", 0) == 1013
        finally:
            self._to_voice = None
            with contextlib.suppress(Exception):
                await self.say(voice="busy" if busy else "closed")

    async def take(self, message: bytes) -> None:
        kind, data = message[0], message[1:]
        if kind == SOUND:
            if self._to_voice:
                with contextlib.suppress(websockets.WebSocketException):
                    await self._to_voice.send(data)
            return
        if kind == SHELL:
            await self._shell(self, data)
            return
        words = json.loads(data)
        match words.get("voice"):
            case "open" if self._voice is None or self._voice.done() or self._over.is_set():
                going = self._voice if self._voice and not self._voice.done() else None
                self._over = asyncio.Event()
                self._voice = asyncio.create_task(self._run_voice(str(words.get("called", "")), self._over, going, str(words.get("talk", ""))))
            case "close" if self._voice and not self._voice.done() and not self._over.is_set():
                self._over.set()
                if self._to_voice:
                    self._closing = asyncio.create_task(self._to_voice.close())
        if "got" in words:
            self.files.got(words["got"])
        elif "file" in words and (words["file"] == "put" or self._may("files")):
            self.files.ask(words)
        if "shell" in words:
            await self._shell(self, words)
        if isinstance(ask := words.get("ask"), dict):
            with contextlib.suppress(websockets.WebSocketException, TimeoutError):
                await asyncio.wait_for(self._joined.wait(), 3)
                await self._to_control.send(json.dumps(ask))

    async def leave(self) -> None:
        await self.files.close()
        tasks = [t for t in (self._voice, self._control) if t]
        for task in tasks:
            task.cancel()
        await asyncio.gather(*tasks, return_exceptions=True)


def kind(said: object) -> str:
    return "android" if said == "android" else "iphone"


class Link:

    def __init__(self, url: str, access: str, own: str, token: str, phones: str, changed: Callable[..., Awaitable[None]], named: str = "",
                 inbox: Path | None = None, expired: Callable[[], Awaitable[None]] | None = None, keys: Callable[[], Awaitable[dict]] | None = None):
        self._keys = keys
        self.url = url.rstrip("/") if _URL.fullmatch(url.rstrip("/")) else ""
        self._access, self._mac_key, self._token, self._changed, self._named = access, own, token, changed, named
        self._inbox = inbox
        self._films = Films()

        async def nobody() -> None: ...

        self._expired = expired or nobody
        self.port = 0
        self._paired: dict[str, dict] = {}
        with contextlib.suppress(ValueError, TypeError, KeyError):
            self._paired = {p["id"]: {"name": str(p["name"])[:60], "kind": kind(p.get("kind")), "key": unb64(p["key"]), **{g: p.get(g) is True for g in GIVEN}} for p in json.loads(phones or "[]")}
        self._pairing: dict[str, Any] | None = None
        self._here: dict[int, Phone] = {}
        self._shells: dict[str, Shell] = {}
        self._watched: dict[str, Phone] = {}
        self._socket: Any = None
        self._awake = asyncio.Event()
        self._awake.set()
        self._sooner = asyncio.Event()
        self._running: asyncio.Task | None = None
        self._late: asyncio.Task | None = None
        self.problem = ""
        self.google: dict[str, str] | None = None
        self.chats = ""
        self.logins = ""

    @property
    def ready(self) -> bool:
        return bool(self.url and self._access)

    def begin(self) -> None:
        if self.ready and (self._paired or self._pairing) and (self._running is None or self._running.done()):
            self._running = asyncio.create_task(self._run())

    def names(self) -> dict[str, str]:
        return {i: p["name"] for i, p in self._paired.items()}

    def kind(self, id_: str) -> str:
        return self._paired[id_]["kind"] if id_ in self._paired else "iphone"

    def may(self, id_: str, what: str) -> bool:
        if id_.startswith(PHONES):
            return all(self.may(i, "logins") and self.may(i, what) for i in id_.removeprefix(PHONES).split(","))
        return self._paired.get(id_, {}).get(what) is True

    def passes(self, only: str = "") -> list[dict[str, str]]:
        return [{"id": i, "pass": hmac.digest(p["key"], b"eevee jobs 1", "sha256").hex()} for i, p in self._paired.items() if not only or p[only]]

    async def report(self, keep: bool = False) -> None:
        on = {p.id for p in self._here.values() if p.sure}
        saved = {"saved": json.dumps([{"id": i, "name": p["name"], **({"kind": p["kind"]} if p["kind"] != "iphone" else {}), "key": b64(p["key"]), **{g: True for g in GIVEN if p[g]}} for i, p in self._paired.items()])} if keep else {}
        await self._changed(ready=self.ready, connected=self._socket is not None, problem=self.problem,
                            items=[{"id": i, "name": p["name"], "kind": p["kind"], "on": i in on, **{g: p[g] for g in GIVEN}, "open": i in self._shells} for i, p in self._paired.items()], **saved)

    async def pair(self, alone: bool = False) -> str:
        if not self.ready or len(self._paired) >= MOST_PHONES:
            return ""
        id_, key = secrets.token_hex(8), secrets.token_bytes(32)
        self._pairing = {"id": id_, "key": key, "until": time.monotonic() + PAIR_SECS, "alone": alone}
        if self._late:
            self._late.cancel()
        self._late = asyncio.create_task(self._forget_code(id_))
        self.begin()
        return f"eevee://pair?u={quote(self.url, safe='')}&a={quote(self._access, safe='')}&i={id_}&k={b64(key)}&n={quote(self._named or 'Mac', safe='')}"

    async def _forget_code(self, id_: str) -> None:
        await asyncio.sleep(PAIR_SECS)
        if self._pairing and self._pairing["id"] == id_:
            await self.unpair()

    async def unpair(self) -> None:
        self._pairing = None
        await self._expired()
        if not self._paired:
            await self.close()

    async def remove(self, id_: str) -> None:
        self._paired.pop(id_, None)
        await self._end_shell(id_)
        for slot, phone in list(self._here.items()):
            if phone.id == id_:
                await self._drop(slot)
        await self.report(keep=True)
        if not self._paired and not self._pairing:
            await self.close()

    async def give(self, id_: str, what: str, on: bool) -> None:
        if (known := self._paired.get(id_)) and what in GIVEN:
            known[what] = on
            if not on and what == "shell":
                await self._end_shell(id_)
            for phone in list(self._here.values()):
                if phone.id == id_ and phone.begun:
                    if not on and what == "files":
                        await phone.files.close()
                    await phone.say(given=self._given(id_))
                    await self._hand_keys(phone)
            await self.report(keep=True)

    def _given(self, id_: str) -> list[str]:
        return [g for g in GIVEN if self._paired[id_][g]]

    async def _end_shell(self, id_: str) -> None:
        if shell := self._shells.get(id_):
            await shell.close()

    async def _use_shell(self, phone: Phone, said: dict | bytes) -> None:
        known, shell = self._paired.get(phone.id), self._shells.get(phone.id)
        if not known or not known["shell"]:
            if isinstance(said, dict) and said["shell"] == "open":
                logger.warning("a phone without a terminal asked for one")
                await phone.say(shell="off")
            return
        mine = self._watched.get(phone.id) is phone
        if isinstance(said, bytes):
            if shell and mine:
                shell.type(said)
            return
        size = [n if isinstance(n := said.get(k), int) else d for k, d in (("columns", 80), ("rows", 24))]
        match said["shell"]:
            case "open":
                if shell is None:
                    async def ended(id_: str = phone.id) -> None:
                        self._shells.pop(id_, None)
                        if watching := self._watched.pop(id_, None):
                            with contextlib.suppress(Exception):
                                await watching.say(shell="closed")
                        await self.report()

                    shell = self._shells[phone.id] = opened(*size, ended)
                    logger.info("a phone opened a terminal")
                self._watched[phone.id] = phone
                await phone.say(shell="open")
                await shell.attach(lambda piece: phone.tell(SHELL, piece), *size)
                await self.report()
            case "size" if shell and mine:
                shell.resize(*size)
            case "drawn" if shell and mine and isinstance(n := said.get("n"), int):
                shell.drawn(n)
            case "leave" if shell and mine:
                del self._watched[phone.id]
                await shell.detach()
            case "end" if shell:
                await shell.close()

    async def close(self) -> None:
        for id_ in list(self._shells):
            await self._end_shell(id_)
        if self._late and self._late is not asyncio.current_task():
            self._late.cancel()
        if self._running:
            self._running.cancel()
            await asyncio.gather(self._running, return_exceptions=True)
            self._running = None
        await self._films.close()

    async def sleeps(self) -> None:
        self._awake.clear()
        if self._socket:
            await self._socket.close()

    async def wakes(self) -> None:
        self._awake.set()
        self._sooner.set()
        if self._socket:
            await self._socket.close()

    async def _run(self) -> None:
        wait = 1.0
        try:
            while self._paired or self._pairing:
                with contextlib.suppress(TimeoutError):
                    await asyncio.wait_for(self._awake.wait(), 120)
                self._awake.set()
                self._sooner.clear()
                try:
                    async with websockets.connect(
                        self.url.replace("http", "ws", 1) + "/link?role=mac", additional_headers={"Authorization": f"Bearer {self._mac_key}"},
                        max_size=2 * 1024 * 1024, ping_interval=30, ping_timeout=20, open_timeout=15,
                    ) as self._socket:
                        wait, self.problem = 1.0, ""
                        await self.report()
                        async for message in self._socket:
                            await self._from_relay(message)
                except websockets.InvalidStatus as e:
                    refused = e.response.status_code == 401
                    self.problem = "Cloudflare refused the key. Set the relay up again in Settings, under Models and keys." if refused else "Cloudflare isn't answering."
                    wait = max(wait, 60 if refused else 5)
                except (OSError, TimeoutError, websockets.WebSocketException) as e:
                    logger.debug(f"link lost: {type(e).__name__}")
                self._socket = None
                await self._empty()
                await self.report()
                if self._awake.is_set():
                    with contextlib.suppress(TimeoutError):
                        await asyncio.wait_for(self._sooner.wait(), wait)
                wait = min(wait * 2, 60)
        finally:
            self._socket = None
            await self._empty()

    async def _empty(self) -> None:
        for slot in list(self._here):
            await self._drop(slot, quiet=True)

    async def _drop(self, slot: int, quiet: bool = False) -> None:
        if phone := self._here.pop(slot, None):
            if self._watched.get(phone.id) is phone:
                del self._watched[phone.id]
                if shell := self._shells.get(phone.id):
                    await shell.detach()
            await phone.leave()
            if not quiet:
                await self.report()

    async def _from_relay(self, message: str | bytes) -> None:
        if isinstance(message, str):
            with contextlib.suppress(ValueError):
                said = json.loads(message)
                if isinstance(said, dict) and isinstance(said.get("phone"), int):
                    await self._drop(said["phone"])
            return
        if len(message) < 2:
            return
        slot, data = message[0], message[1:]
        try:
            if data[0] == HELLO:
                await self._greet(slot, data)
            elif data[0] == SEALED and (phone := self._here.get(slot)):
                was_sure = phone.sure
                inside = phone.read(data)
                if not was_sure:
                    await self._welcome(slot, phone, inside)
                elif phone.begun:
                    await phone.take(inside)
                elif self._pairing and phone.id == self._pairing["id"] and "new" in self._pairing and json.loads(inside[1:]).get("rekeyed") is True:
                    await self._settle(phone)
        except Exception as e:
            logger.warning(f"a phone sent something wrong: {type(e).__name__}")
            await self._drop(slot)

    def _key(self, id_: str) -> bytes | None:
        if known := self._paired.get(id_):
            return known["key"]
        if self._pairing and self._pairing["id"] == id_ and time.monotonic() < self._pairing["until"]:
            return self._pairing["key"]
        return None

    async def _greet(self, slot: int, data: bytes) -> None:
        if len(data) != 73:
            raise ValueError
        id_, theirs, proof = data[1:9], data[9:41], data[41:]
        key = self._key(id_.hex())
        if key is None or not hmac.compare_digest(proof, prove(key, b"phone", id_, theirs)):
            logger.warning("a phone that isn't paired tried to connect")
            await self._pass(slot, bytes([UNKNOWN]))
            return
        await self._drop(slot, quiet=True)
        mine = X25519PrivateKey.generate()
        seal = Seal(mine, theirs, key, theirs, public(mine), is_phone=False)
        self._here[slot] = Phone(id_.hex(), seal, lambda sealed: self._pass(slot, sealed), self._own, self._use_shell, lambda what: self.may(id_.hex(), what), self._inbox, self._films)
        await self._pass(slot, bytes([REPLY]) + public(mine) + prove(key, b"mac", theirs, public(mine)))

    async def _welcome(self, slot: int, phone: Phone, inside: bytes) -> None:
        words = json.loads(inside[1:]) if inside[0] == WORDS else {}
        name = " ".join(str(words.get("hello", "")).split())[:60] or {"android": "Android phone"}.get(words.get("kind"), "iPhone")
        for other, old in list(self._here.items()):
            if other != slot and old.id == phone.id:
                await self._drop(other, quiet=True)
        if self._pairing and phone.id == self._pairing["id"]:
            self._pairing.update(name=name, kind=kind(words.get("kind")), new=secrets.token_bytes(32))
            await phone.say(rekey=b64(self._pairing["new"]))
            return
        if phone.id not in self._paired:
            await self._drop(slot)
            return
        await phone.say(ready=True, mac=self._named, given=self._given(phone.id))
        await self._hand_keys(phone)
        phone.begin()
        await self.report()

    async def keys_again(self) -> None:
        for phone in [p for p in self._here.values() if p.sure]:
            await self._hand_keys(phone)

    async def _hand_keys(self, phone: Phone) -> None:
        if self._keys and self.may(phone.id, "keys"):
            await phone.say(keys=await self._keys(self.kind(phone.id)))
        if self.google and self.may(phone.id, "google"):
            await phone.say(google=self.google)
        if self.chats and self.may(phone.id, "chats"):
            await phone.say(chats=self.chats)
        if self.logins and self.may(phone.id, "logins"):
            await phone.say(logins=self.logins)

    async def hand_logins(self) -> None:
        for phone in list(self._here.values()):
            if phone.begun and self.may(phone.id, "logins"):
                await phone.say(logins=self.logins)

    async def hand_chats(self) -> None:
        for phone in list(self._here.values()):
            if phone.begun and self.may(phone.id, "chats"):
                await phone.say(chats=self.chats)

    async def _settle(self, phone: Phone) -> None:
        made, self._pairing = self._pairing, None
        assert made
        self._paired[made["id"]] = {"name": made["name"], "kind": made["kind"], "key": made["new"], **{g: made["alone"] and g in ALONE for g in GIVEN}}
        await self.report(keep=True)
        await phone.say(ready=True, mac=self._named, given=self._given(phone.id))
        await self._hand_keys(phone)
        phone.begin()

    async def _pass(self, slot: int, data: bytes) -> None:
        if self._socket:
            with contextlib.suppress(websockets.WebSocketException):
                await self._socket.send(bytes([slot]) + data)

    def _own(self, path: str, phone: str, headers: dict) -> Any:
        return websockets.connect(f"ws://127.0.0.1:{self.port}/{path}", max_size=None,
                                  additional_headers={"Authorization": f"Bearer {self._token}", "X-Eevee-Phone": phone, **headers})
