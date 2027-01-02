import asyncio
import codecs
import contextlib
import os
import queue
import re
import signal
import struct
import subprocess
import sys
import threading
import time
from collections.abc import Awaitable, Callable

from . import windows
from .here import WINDOWS

if not WINDOWS:
    import fcntl
    import pty
    import pwd
    import termios

KEPT = 256 * 1024
AHEAD = 384 * 1024
PIECE = 32 * 1024
ALONE_SECS = 30 * 60
_KEPT_MODES = (1049, 1, 1000, 1002, 1003, 1004, 1006, 2004)
_MODE = re.compile(rb"\x1bc|\x1b\[\?([\d;]{1,60})([hl])")
_HALF = re.compile(rb"\x1b(?:\[(?:\?[\d;]{0,60})?)?\Z")
_ASKS = re.compile(
    rb"\x1b\[[>=?]?[\d;]{0,20}c|\x1b\[\??[\d;]{0,20}n|\x1b\[>[\d;]{0,10}q|\x1b\[\?u|\x1b\[\??[\d;]{0,20}\$p|\x1b\[[\d;]{0,40}\*y|\x1b\[1[13-9]t|\x1b\[2[01]t|\x1b\[[01]?x|\x1bZ|\x05"
    rb"|\x1b\](?:4|5|1\d|2[12]|7501);[^\x07\x1b?]{0,500}+\?[^\x07\x1b]{0,1500}+(?:\x07|\x1b\\)|\x1b\](?:52;|1337;Report)[^\x07\x1b]{0,100000}+(?:\x07|\x1b\\)"
    rb"|\x1bP[+$]q[^\x07\x1b]{0,1000}+\x1b\\|\x1b_G(?=[^;\x1b]{0,200}a=q)[^\x1b]{0,100000}+\x1b\\")
_PICTURE = re.compile(rb"\x1b_G([^;\x1b]{0,200}+)")


def quiet(kept: bytes) -> bytes:
    return _PICTURE.sub(lambda m: b"\x1b_G" + b",".join([k for k in m[1].split(b",") if k and not k.startswith(b"q=")] + [b"q=2"]), _ASKS.sub(b"", kept))


_BEGIN = "import fcntl,os,signal,sys,termios; [signal.signal(s,0) for s in (1,2,3,13,15,18,20,21,22)]; fcntl.ioctl(0,termios.TIOCSCTTY,0); s=sys.argv[1]; os.execv(s,['-'+os.path.basename(s)])"


def surroundings() -> dict[str, str]:
    me = pwd.getpwuid(os.getuid())
    kept = {k: v for k, v in os.environ.items() if k in ("TMPDIR", "SSH_AUTH_SOCK", "LANG")}
    return {"LANG": "en_US.UTF-8", **kept, "HOME": me.pw_dir, "USER": me.pw_name, "LOGNAME": me.pw_name, "SHELL": program(),
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "TERM": "xterm-256color", "COLORTERM": "truecolor", "TERM_PROGRAM": "Eevee"}


def program() -> str:
    mine = pwd.getpwuid(os.getuid()).pw_shell
    return mine if os.access(mine, os.X_OK) else "/bin/zsh"


class Shell:
    def __init__(self, columns: int, rows: int, ended: Callable[[], Awaitable[None]]):
        self._ended = ended
        self._loop = asyncio.get_running_loop()
        self._size = (0, 0)
        self._kept, self._out, self._in = bytearray(), bytearray(), bytearray()
        self._modes: set[int] = set()
        self._half = b""
        self._send: Callable[[bytes], Awaitable[None]] | None = None
        self._sent = self._drawn = 0
        self._more = asyncio.Event()
        self._pump: asyncio.Task | None = None
        self._late: asyncio.TimerHandle | None = None
        self._reading = self._over = False
        self._last: asyncio.Task | None = None
        self._begin(columns, rows)
        self._listen()

    def _begin(self, columns: int, rows: int) -> None:
        self._ours, theirs = pty.openpty()
        try:
            self.resize(columns, rows)
            self._process = subprocess.Popen([sys.executable, "-I", "-S", "-c", _BEGIN, program()], stdin=theirs, stdout=theirs, stderr=theirs,
                                             start_new_session=True, cwd=pwd.getpwuid(os.getuid()).pw_dir, env=surroundings())
        except BaseException:
            os.close(self._ours)
            raise
        finally:
            os.close(theirs)
        os.set_blocking(self._ours, False)

    async def attach(self, send: Callable[[bytes], Awaitable[None]], columns: int, rows: int) -> None:
        await self.detach()
        if self._late:
            self._late.cancel()
            self._late = None
        self._sent = self._drawn = 0
        self._out = bytearray(b"".join(b"\x1b[?%dh" % m for m in _KEPT_MODES if m in self._modes) + quiet(bytes(self._kept)))
        self._send = send
        self._more.set()
        self._pump = asyncio.create_task(self._pass_on())
        if 1049 in self._modes and self._size == (columns, rows):
            self.resize(columns, rows - 1)
        self.resize(columns, rows)

    async def detach(self) -> None:
        self._send = None
        self._out.clear()
        if self._pump:
            self._pump.cancel()
            await asyncio.gather(self._pump, return_exceptions=True)
            self._pump = None
        if not self._over:
            self._listen()
            if self._late:
                self._late.cancel()
            self._late = self._loop.call_later(ALONE_SECS, self.end)

    def drawn(self, count: int) -> None:
        self._drawn = max(self._drawn, min(count, self._sent))
        self._more.set()
        self._listen()

    def resize(self, columns: int, rows: int) -> None:
        self._size = columns, rows = max(20, min(columns, 500)), max(5, min(rows, 300))
        self._resized(columns, rows)

    def _resized(self, columns: int, rows: int) -> None:
        with contextlib.suppress(OSError):
            fcntl.ioctl(self._ours, termios.TIOCSWINSZ, struct.pack("HHHH", rows, columns, 0, 0))

    def type(self, data: bytes) -> None:
        if not self._over:
            self._in += data
            self._write()

    def _listen(self) -> None:
        if not self._reading and not self._over and (self._send is None or self._sent + len(self._out) - self._drawn < AHEAD):
            self._reading = True
            self._loop.add_reader(self._ours, self._read)

    def _rest(self) -> None:
        if self._reading:
            self._reading = False
            self._loop.remove_reader(self._ours)

    def _read(self) -> None:
        try:
            data = os.read(self._ours, PIECE)
        except BlockingIOError:
            return
        except OSError:
            data = b""
        if not data:
            self.end()
            return
        self._came(data)

    def _came(self, data: bytes) -> None:
        self._note(data)
        self._kept += data
        if len(self._kept) > KEPT:
            del self._kept[: len(self._kept) - KEPT]
            if (line := self._kept.find(b"\n")) >= 0:
                del self._kept[: line + 1]
        if self._send:
            self._out += data
            self._more.set()
            if self._sent + len(self._out) - self._drawn >= AHEAD:
                self._rest()

    def _note(self, data: bytes) -> None:
        text = self._half + data
        for found in _MODE.finditer(text):
            if found[1] is None:
                self._modes.clear()
                continue
            these = {int(m) for m in found[1].split(b";") if m} & set(_KEPT_MODES)
            self._modes = self._modes | these if found[2] == b"h" else self._modes - these
        half = _HALF.search(text, max(0, len(text) - 70))
        self._half = half[0] if half else b""

    def _write(self) -> None:
        try:
            while self._in:
                del self._in[: os.write(self._ours, self._in[:1024])]
        except BlockingIOError:
            self._loop.add_writer(self._ours, self._write)
            return
        except OSError:
            self._in.clear()
        self._loop.remove_writer(self._ours)

    async def _pass_on(self) -> None:
        while self._send:
            await self._more.wait()
            self._more.clear()
            await asyncio.sleep(0.01)
            while self._out and self._send:
                piece = bytes(self._out[:PIECE])
                del self._out[:PIECE]
                self._sent += len(piece)
                await self._send(piece)

    def end(self) -> None:
        if self._over:
            return
        self._over = True
        self._rest()
        self._no_more()
        if self._late:
            self._late.cancel()
        self._last = asyncio.create_task(self._finish())

    async def _finish(self) -> None:
        for _ in range(20):
            if not self._out or not self._send:
                break
            await asyncio.sleep(0.02)
        if self._pump:
            self._pump.cancel()
        await self._stop()
        await self._ended()

    def _no_more(self) -> None:
        self._loop.remove_writer(self._ours)

    async def _stop(self) -> None:
        with contextlib.suppress(OSError):
            os.killpg(self._process.pid, signal.SIGHUP)
        os.close(self._ours)
        try:
            await asyncio.to_thread(self._process.wait, 2)
        except subprocess.TimeoutExpired:
            with contextlib.suppress(OSError):
                os.killpg(self._process.pid, signal.SIGKILL)
            await asyncio.to_thread(self._process.wait)

    async def close(self) -> None:
        self.end()
        if self._last and self._last is not asyncio.current_task():
            await asyncio.gather(self._last, return_exceptions=True)


class WindowsShell(Shell):
    def _begin(self, columns: int, rows: int) -> None:
        import winpty

        self.resize(columns, rows)
        self._pty = winpty.PTY(*self._size)
        program, around, home = windows.terminal()
        self._pty.spawn(program, cmdline=" -NoLogo", cwd=home, env="\0".join(f"{k}={v}" for k, v in around.items()) + "\0")
        self._job = windows.Job(self._pty.pid)
        self._go, self._typed = threading.Event(), queue.SimpleQueue()
        self._letters = codecs.getincrementaldecoder("utf-8")("replace")
        threading.Thread(target=self._reads, name="terminal-out", daemon=True).start()
        threading.Thread(target=self._writes, name="terminal-in", daemon=True).start()

    def _tell(self, what: Callable, *given) -> bool:
        try:
            self._loop.call_soon_threadsafe(what, *given)
        except RuntimeError:
            return False
        return True

    def _reads(self) -> None:
        while not self._over:
            self._go.wait()
            try:
                data = self._pty.read(blocking=True)
            except Exception:
                break
            if data and not self._tell(self._came, data.encode("utf-8", "replace")):
                return
            if not data:
                if not self._pty.isalive():
                    break
                time.sleep(0.01)
        self._tell(self.end)

    def _writes(self) -> None:
        while (text := self._typed.get()) is not None:
            with contextlib.suppress(Exception):
                self._pty.write(text)

    def _resized(self, columns: int, rows: int) -> None:
        with contextlib.suppress(Exception):
            self._pty.set_size(columns, rows)

    def _listen(self) -> None:
        if not self._reading and not self._over and (self._send is None or self._sent + len(self._out) - self._drawn < AHEAD):
            self._reading = True
            self._go.set()

    def _rest(self) -> None:
        self._reading = False
        self._go.clear()

    def _write(self) -> None:
        if text := self._letters.decode(bytes(self._in)):
            self._typed.put(text)
        self._in.clear()

    def _no_more(self) -> None:
        self._typed.put(None)
        self._go.set()

    async def _stop(self) -> None:
        self._job.end()
        with contextlib.suppress(Exception):
            self._pty.cancel_io()


def opened(columns: int, rows: int, ended: Callable[[], Awaitable[None]]) -> Shell:
    return (WindowsShell if WINDOWS else Shell)(columns, rows, ended)
