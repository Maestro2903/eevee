import asyncio
import contextlib
import fcntl
import os
import pty
import pwd
import signal
import struct
import subprocess
import sys
import termios
from collections.abc import Awaitable, Callable

KEPT = 256 * 1024
AHEAD = 384 * 1024
PIECE = 32 * 1024
ALONE_SECS = 30 * 60
_FULL, _PLAIN = b"\x1b[?1049h", b"\x1b[?1049l"
_BEGIN = "import fcntl,os,sys,termios; fcntl.ioctl(0,termios.TIOCSCTTY,0); s=sys.argv[1]; os.execv(s,['-'+os.path.basename(s)])"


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
        self._full = False
        self._send: Callable[[bytes], Awaitable[None]] | None = None
        self._sent = self._drawn = 0
        self._more = asyncio.Event()
        self._pump: asyncio.Task | None = None
        self._late: asyncio.TimerHandle | None = None
        self._reading = self._over = False
        self._last: asyncio.Task | None = None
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
        self._listen()

    async def attach(self, send: Callable[[bytes], Awaitable[None]], columns: int, rows: int) -> None:
        await self.detach()
        if self._late:
            self._late.cancel()
            self._late = None
        self._sent = self._drawn = 0
        self._out = bytearray((_FULL if self._full else b"") + self._kept)
        self._send = send
        self._more.set()
        self._pump = asyncio.create_task(self._pass_on())
        if self._full and self._size == (columns, rows):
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
        full, plain = data.rfind(_FULL), data.rfind(_PLAIN)
        if full != plain:
            self._full = full > plain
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
        self._loop.remove_writer(self._ours)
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
        with contextlib.suppress(OSError):
            os.killpg(self._process.pid, signal.SIGHUP)
        os.close(self._ours)
        try:
            await asyncio.to_thread(self._process.wait, 2)
        except subprocess.TimeoutExpired:
            with contextlib.suppress(OSError):
                os.killpg(self._process.pid, signal.SIGKILL)
            await asyncio.to_thread(self._process.wait)
        await self._ended()

    async def close(self) -> None:
        self.end()
        if self._last and self._last is not asyncio.current_task():
            await asyncio.gather(self._last, return_exceptions=True)
