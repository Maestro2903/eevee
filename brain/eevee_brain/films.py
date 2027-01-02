import asyncio
import contextlib
import json
import os
from typing import Any

from .approvals import ActionError
from .here import WINDOWS

REST = 180.0
PATIENCE = 30.0


class Films:

    def __init__(self, command: list[str] | None = None):
        program = os.environ.get("EEVEE_FILMS", "")
        self._command = command if command is not None else [program, "--films"] if program else []
        self.draws = bool(self._command) and (command is not None or not WINDOWS)
        self._process: asyncio.subprocess.Process | None = None
        self._reading: asyncio.Task | None = None
        self._asked: dict[int, asyncio.Future] = {}
        self._last = 0
        self._starting = asyncio.Lock()
        self._rest: asyncio.TimerHandle | None = None

    @property
    def here(self) -> bool:
        return bool(self._command)

    async def _start(self) -> asyncio.subprocess.Process:
        async with self._starting:
            if self._process is None or self._process.returncode is not None:
                self._process = await asyncio.create_subprocess_exec(*self._command, stdin=asyncio.subprocess.PIPE, stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.DEVNULL)
                self._reading = asyncio.create_task(self._read(self._process))
            return self._process

    async def _read(self, process: asyncio.subprocess.Process) -> None:
        with contextlib.suppress(asyncio.IncompleteReadError, OSError):
            while True:
                size = int.from_bytes(await process.stdout.readexactly(4))
                body = await process.stdout.readexactly(size)
                waits = self._asked.pop(int.from_bytes(body[:4]), None)
                if waits and not waits.done():
                    waits.set_result((body[4], body[5:]))
        if process is self._process:
            self._process = None
            left, self._asked = self._asked, {}
            for waits in left.values():
                if not waits.done():
                    waits.set_exception(ActionError("That couldn't be opened."))

    async def ask(self, do: str, path: str, **more: Any) -> Any:
        if not self._command:
            raise ActionError("Eevee on your Mac doesn't know how to do that yet.")
        try:
            process = await self._start()
        except OSError:
            raise ActionError("That couldn't be opened.") from None
        self._last = (self._last + 1) % 2**32
        id_, waits = self._last, asyncio.get_running_loop().create_future()
        self._asked[id_] = waits
        self._later()
        try:
            process.stdin.write(json.dumps({"id": id_, "do": do, "path": path, **more}).encode() + b"\n")
            async with asyncio.timeout(PATIENCE):
                await process.stdin.drain()
                kind, data = await waits
        except (TimeoutError, OSError):
            raise ActionError("That couldn't be opened.") from None
        finally:
            self._asked.pop(id_, None)
        if kind == 3:
            raise ActionError(data.decode(errors="replace"))
        return json.loads(data) if kind == 2 else data

    async def leave(self, path: str) -> None:
        if self._process and self._process.returncode is None:
            with contextlib.suppress(OSError):
                self._process.stdin.write(json.dumps({"id": 0, "do": "leave", "path": path}).encode() + b"\n")

    def _later(self) -> None:
        if self._rest:
            self._rest.cancel()
        self._rest = asyncio.get_running_loop().call_later(REST, self._doze)

    def _doze(self) -> None:
        if self._asked:
            self._later()
        elif self._process and self._process.returncode is None:
            self._process.stdin.close()
            self._process = None

    async def close(self) -> None:
        if self._rest:
            self._rest.cancel()
        if self._process and self._process.returncode is None:
            with contextlib.suppress(ProcessLookupError):
                self._process.kill()
            await self._process.wait()
        if self._reading:
            await asyncio.gather(self._reading, return_exceptions=True)
