import asyncio
import contextlib
import json
from collections.abc import Awaitable, Callable
from pathlib import Path
from typing import Any

from loguru import logger

from . import store

SOON, FIRST, LONGEST = 2.0, 5.0, 600.0
Phones = list[dict[str, str]]


class Passes:
    def __init__(self, folder: Path, changed: Callable[[], Awaitable[None]]):
        self._file, self._changed = folder / "passes.json", changed
        self._ways: dict[str, Callable[[Phones], Awaitable[bool]]] = {}
        self._wanted: dict[str, Phones] = {}
        self._due: set[str] = set()
        self._late: set[str] = set()
        self._held: dict[str, dict[str, str]] = {}
        self._told: list[dict[str, Any]] = []
        self._poke, self._runner = asyncio.Event(), None
        with contextlib.suppress(OSError, ValueError, AttributeError):
            self._held = {str(what): {str(i): str(name) for i, name in phones.items()} for what, phones in json.loads(self._file.read_text()).items()}

    def through(self, what: str, tell: Callable[[Phones], Awaitable[bool]]) -> None:
        self._ways[what] = tell

    @property
    def leaving(self) -> list[dict[str, Any]]:
        out: dict[str, dict[str, Any]] = {}
        for what in sorted(self._late):
            wanted = {p["id"] for p in self._wanted.get(what, [])}
            for id_, name in self._held.get(what, {}).items():
                if id_ not in wanted:
                    out.setdefault(id_, {"id": id_, "name": name, "what": []})["what"].append(what)
        return list(out.values())

    def _hold(self, what: str, phones: dict[str, str]) -> None:
        if self._held.get(what, {}) != phones:
            self._held[what] = phones
            store.write(self._file, json.dumps(self._held))

    def match(self, wanted: dict[str, Phones], names: dict[str, str]) -> None:
        for what in self._ways.keys() & wanted.keys():
            self._wanted[what] = phones = wanted[what]
            self._due.add(what)
            held = self._held.get(what, {})
            self._hold(what, {**held, **{p["id"]: names.get(p["id"], held.get(p["id"], "iPhone")) for p in phones}})
        self.soon()

    def soon(self) -> None:
        if not self._due:
            return
        self._poke.set()
        if self._runner is None or self._runner.done():
            self._runner = asyncio.create_task(self._run())

    async def _tell(self, what: str) -> None:
        phones, good = self._wanted[what], False
        try:
            good = await self._ways[what](phones)
        except Exception as e:
            logger.warning(f"the relay couldn't be told which iPhones may use {what}: {type(e).__name__}")
        if not good:
            self._late.add(what)
        elif self._wanted[what] is phones:
            self._due.discard(what)
            self._late.discard(what)
            ids = {p["id"] for p in phones}
            self._hold(what, {i: name for i, name in self._held.get(what, {}).items() if i in ids})

    async def _say(self) -> None:
        if (now := self.leaving) != self._told:
            self._told = now
            await self._changed()

    async def _run(self) -> None:
        wait = FIRST
        while self._due:
            self._poke.clear()
            telling = {asyncio.create_task(self._tell(what)): what for what in sorted(self._due)}
            try:
                _, slow = await asyncio.wait(telling, timeout=SOON)
                if slow:
                    self._late |= {telling[one] for one in slow}
                    await self._say()
                    await asyncio.wait(slow)
            finally:
                for one in telling:
                    one.cancel()
            await self._say()
            if not self._due:
                return
            with contextlib.suppress(TimeoutError):
                await asyncio.wait_for(self._poke.wait(), wait)
            wait = FIRST if self._poke.is_set() else min(wait * 2, LONGEST)

    async def close(self) -> None:
        if self._runner:
            self._runner.cancel()
            await asyncio.gather(self._runner, return_exceptions=True)
