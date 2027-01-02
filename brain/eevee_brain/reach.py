import asyncio
import base64
import contextlib
import ctypes
import hashlib
import os
import re
import shutil
import subprocess
import tempfile
import time
from collections import OrderedDict
from collections.abc import Awaitable, Callable
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from typing import Any

from . import computer
from .approvals import ActionError
from .films import Films
from .here import WINDOWS
from .pace import Pace

PIECE = 48 * 1024
MOST_READ = 2 * 1024 * 1024
MOST_SHOWN = 2000
AT_ONCE = 4
RANKS = 4
MOST_TAKEN = 1_000_000_000
FILMS = {".mp4", ".mov", ".m4v"}
SOUNDS = {".mp3", ".m4a", ".wav", ".aac", ".aiff", ".aif", ".flac"}
_libc = None if WINDOWS else ctypes.CDLL(None)
_SYSTEM = {"Recovery", "Preboot", "Update", "VM"}
_CLOUD = ("Library", "Mobile Documents", "com~apple~CloudDocs")
_SHUT = "macOS is keeping Eevee out of there. On your Mac, turn Eevee on in System Settings, Privacy & Security, Full Disk Access."


def reachable(path: Path) -> bool:
    if computer.is_private(path):
        return False
    for root in (computer.HOME, Path("/Volumes")):
        if path.is_relative_to(root):
            inside = path.relative_to(root).parts
            if root == computer.HOME and inside[:1] == ("Library",):
                if inside[:3] != _CLOUD:
                    return False
                inside = inside[3:]
            return not any(part.startswith(".") for part in inside)
    return False


def place(path: str) -> Path:
    full = computer.locate(path or "~")
    if not reachable(full):
        raise ActionError("That place stays on your Mac.")
    return full


def kind(path: Path) -> str:
    end = path.suffix.lower()
    return "picture" if end in computer.PICTURES else "film" if end in FILMS else "sound" if end in SOUNDS else "file"


def describe(path: Path) -> dict[str, Any] | None:
    try:
        real = path.resolve() if path.is_symlink() else path
        if not reachable(real):
            return None
        info = real.stat()
    except OSError:
        return None
    folder = real.is_dir() and path.suffix.lower() not in (".app", ".photoslibrary", ".bundle", ".framework")
    if not folder and not real.is_file():
        return None
    return {"name": path.name, "path": str(real), "kind": "folder" if folder else kind(path), "size": 0 if folder else info.st_size, "changed": info.st_mtime}


def inside(folder: Path) -> list[dict[str, Any]]:
    if not folder.is_dir():
        raise ActionError("That isn't a folder.")
    found = [d for p in folder.iterdir() if not p.name.startswith(".") and (d := describe(p))]
    found.sort(key=lambda d: (d["kind"] != "folder", d["name"].lower()))
    return found[:MOST_SHOWN]


def places() -> list[dict[str, str]]:
    out = [{"name": n or "Home", "path": str(computer.HOME / n)} for n in ("Desktop", "Documents", "Downloads", "Pictures", "Movies", "Music", "")]
    if (cloud := computer.HOME.joinpath(*_CLOUD)).is_dir():
        out.append({"name": "iCloud Drive", "path": str(cloud)})
    with contextlib.suppress(OSError):
        out += [{"name": p.name, "path": str(p)} for p in Path("/Volumes").iterdir() if not p.is_symlink() and not p.name.startswith(".") and p.name not in _SYSTEM and p.is_dir()]
    return [p for p in out if Path(p["path"]).is_dir()]


def is_alias(path: Path) -> bool:
    if WINDOWS:
        return path.suffix.lower() in (".lnk", ".url")
    info = ctypes.create_string_buffer(32)
    if _libc.getxattr(os.fsencode(path), b"com.apple.FinderInfo", info, 32, 0, 0) >= 10 and info.raw[8] & 0x80:
        return True
    try:
        with path.open("rb") as f:
            return f.read(16) in (b"book\0\0\0\0mark\0\0\0\0", b"book\0\0\0\0mark")
    except OSError:
        return False


def drawn(path: Path, size: int) -> bytes:
    if is_alias(path):
        raise ActionError("There's no preview of that.")
    with tempfile.TemporaryDirectory() as folder:
        source, out = path, Path(folder) / "out.jpg"
        if kind(path) != "picture":
            subprocess.run(["/usr/bin/qlmanage", "-t", "-s", str(size), "-o", folder, str(path)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=8)
            source = next(Path(folder).glob("*.png"), path)
            if source == path:
                raise ActionError("There's no preview of that.")
        done = subprocess.run(["/usr/bin/sips", "-s", "format", "jpeg", "-s", "formatOptions", "78", "-Z", str(size), str(source), "--out", str(out)],
                              stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=30)
        if done.returncode or not out.exists():
            raise ActionError("That picture couldn't be opened.")
        return out.read_bytes()


def part(path: Path, start: int, count: int) -> tuple[bytes, int]:
    if not path.is_file():
        raise ActionError("That isn't a file.")
    with path.open("rb") as f:
        size = os.fstat(f.fileno()).st_size
        f.seek(max(0, start))
        return f.read(max(0, min(count, MOST_READ))), size


def take(inbox: Path, words: dict[str, Any]) -> dict[str, Any]:
    token, total, at = str(words.get("to", "")), words.get("total"), words.get("at")
    if not re.fullmatch(r"[0-9a-f]{32}", token) or not isinstance(total, int) or not isinstance(at, int) or not 0 <= at <= total:
        raise ActionError("That couldn't be sent.")
    if total > MOST_TAKEN:
        raise ActionError("That file is too big to send. The most is 1 GB.")
    inbox.mkdir(parents=True, exist_ok=True)
    if shutil.disk_usage(inbox).free < total + 1_000_000_000:
        raise ActionError("There isn't enough room on your Mac.")
    try:
        data = base64.b64decode(str(words.get("data", "")), validate=True)
    except ValueError:
        raise ActionError("That couldn't be sent.") from None
    part = inbox / f".{token}.part"
    have = part.stat().st_size if part.exists() else 0
    if at != have or at + len(data) > total:
        return {"at": have}
    with part.open("ab") as f:
        f.write(data)
    if have + len(data) < total:
        return {"at": have + len(data)}
    name = re.sub(r"[/:\x00-\x1f]", "-", str(words.get("name", ""))).strip().lstrip(".")[-120:] or "From iPhone"
    stem, end = os.path.splitext(name)
    for n in range(1, 1000):
        path = inbox / (name if n == 1 else f"{stem} {n}{end}")
        try:
            os.link(part, path)
        except FileExistsError:
            continue
        part.unlink()
        return {"at": total, "path": str(path), "name": path.name}
    raise ActionError("That couldn't be kept.")


_small: OrderedDict[str, bytes] = OrderedDict()
_ROOM = 60_000_000
_none: OrderedDict[str, float] = OrderedDict()
_DRAWERS = ThreadPoolExecutor(2, "drawing")


async def little(path: Path, size: int, heic: bool = False, films: Films | None = None) -> bytes:
    info = await asyncio.to_thread(path.stat)
    key = hashlib.sha256(f"{path}|{info.st_mtime_ns}|{info.st_size}|{size}|{heic}".encode()).hexdigest()
    if key not in _small:
        if time.monotonic() < _none.get(key, 0):
            raise ActionError("There's no preview of that.")
        made, what = None, kind(path)
        try:
            if films and films.here and what != "sound" and not WINDOWS:
                try:
                    made = await films.ask("picture", str(path), size=size, heic=heic)
                except ActionError:
                    if what == "file":
                        raise
            _small[key] = made or await asyncio.get_running_loop().run_in_executor(_DRAWERS, drawn, path, size)
        except (ActionError, subprocess.TimeoutExpired) as e:
            _none[key] = time.monotonic() + 60
            while len(_none) > 2000:
                _none.popitem(last=False)
            raise e if isinstance(e, ActionError) else ActionError("There's no preview of that.") from None
        while len(_small) > 1 and sum(len(v) for v in _small.values()) > _ROOM:
            _small.popitem(last=False)
    if key in _small:
        _small.move_to_end(key)
    return _small[key]


def _rank(words: dict[str, Any]) -> int:
    rank = words.get("rank")
    return rank if isinstance(rank, int) and not isinstance(rank, bool) and 0 <= rank < RANKS else 1


class Reader:

    def __init__(self, say: Callable[..., Awaitable[None]], send: Callable[[bytes], Awaitable[None]], inbox: Path | None = None, films: Films | None = None):
        self._say, self._inbox, self._films = say, inbox, films or Films([])
        self._asked: dict[int, asyncio.Task] = {}
        self._pace = Pace(send, PIECE)
        self._ranks: dict[int, int] = {}
        self._rooms = {rank: asyncio.Semaphore(AT_ONCE) for rank in range(RANKS)}

    def got(self, total: Any) -> None:
        if isinstance(total, int) and not isinstance(total, bool):
            self._pace.got(total)

    def ask(self, words: dict[str, Any]) -> None:
        n = words.get("n")
        if not isinstance(n, int) or not 0 <= n < 2**32:
            return
        if words.get("file") == "stop":
            if task := self._asked.get(n):
                task.cancel()
        elif words.get("file") == "rank":
            if n in self._asked:
                self._ranks[n] = _rank(words)
                self._pace.rank(n, self._ranks[n])
        elif n not in self._asked and len(self._asked) < 300:
            self._asked[n] = asyncio.create_task(self._answer(n, words))
            self._ranks[n] = _rank(words)
            self._asked[n].add_done_callback(lambda _: (self._asked.pop(n, None), self._ranks.pop(n, None)))

    async def _answer(self, n: int, words: dict[str, Any]) -> None:
        def number(name: str, otherwise: int) -> int:
            return v if isinstance(v := words.get(name), int) and not isinstance(v, bool) else otherwise

        try:
            async with self._rooms[_rank(words)]:
                data, more = b"", {}
                match words.get("file"):
                    case "places":
                        more = {"items": await asyncio.to_thread(places)}
                    case "folder":
                        folder = await asyncio.to_thread(place, str(words.get("path", "")))
                        more = {"items": await asyncio.to_thread(inside, folder), "path": str(folder)}
                    case "about":
                        path = await asyncio.to_thread(place, str(words.get("path", "")))
                        more = {"items": [d for d in [await asyncio.to_thread(describe, path)] if d]}
                    case "find":
                        found = await computer.find(str(words.get("query", ""))[:200], 60)
                        more = {"items": [d for f in found if (d := await asyncio.to_thread(describe, Path(f["path"])))]}
                    case "picture":
                        path = await asyncio.to_thread(place, str(words.get("path", "")))
                        data = await little(path, max(64, min(number("size", 320), 3000)), words.get("heic") is True, self._films)
                        data = data[max(0, number("skip", 0)):]
                    case "film":
                        path = await asyncio.to_thread(place, str(words.get("path", "")))
                        more = {"film": await self._films.ask("about", str(path))}
                    case "piece":
                        path = await asyncio.to_thread(place, str(words.get("path", "")))
                        data = await self._films.ask("piece", str(path), tier=str(words.get("tier", ""))[:4], n=number("part", 0), near=number("near", 0))
                        data = data[max(0, number("skip", 0)):]
                    case "leave":
                        await self._films.leave(str(await asyncio.to_thread(place, str(words.get("path", "")))))
                    case "part":
                        path = await asyncio.to_thread(place, str(words.get("path", "")))
                        data, size = await asyncio.to_thread(part, path, number("start", 0), number("count", MOST_READ))
                        more = {"size": size}
                    case "put" if self._inbox:
                        more = await asyncio.to_thread(take, self._inbox, words)
                    case _:
                        raise ActionError("Eevee on your Mac doesn't know how to do that yet.")
            await self._pace.give(n, self._ranks.get(n, _rank(words)), data)
            await self._say(file=n, rate=int(self._pace.rate), **more)
        except ActionError as e:
            await self._say(file=n, problem=str(e))
        except PermissionError:
            await self._say(file=n, problem=_SHUT)
        except (OSError, subprocess.SubprocessError):
            await self._say(file=n, problem="That couldn't be opened.")

    async def close(self) -> None:
        tasks = list(self._asked.values())
        for t in tasks:
            t.cancel()
        await asyncio.gather(*tasks, return_exceptions=True)
        await self._pace.close()
