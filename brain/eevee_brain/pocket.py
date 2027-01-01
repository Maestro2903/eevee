import asyncio
import contextlib
import json
from collections.abc import Callable
from pathlib import Path
from typing import Any

from loguru import logger

from . import reach, store
from .approvals import ActionError
from .hub import Hub, from_phone

MOST_AT_ONCE = 20
NOT_GIVEN = "Files isn't turned on for that phone. It's turned on here on the Mac, in Eevee's Settings under Phone, with Touch ID."
NOT_ON_ANDROID = "Eevee's app for Android can't do that yet. Say so in a few words."


class Pocket:
    def __init__(self, hub: Hub, data: Path):
        self._hub, self._kept = hub, data / "for the iPhone.json"
        self.paired: Callable[[], dict[str, str]] = dict
        self.may: Callable[[str, str], bool] = lambda _id, _what: False
        self.kind: Callable[[str], str] = lambda _id: "iphone"
        self._waiting: dict[str, list[str]] = {}
        with contextlib.suppress(OSError, ValueError, AttributeError):
            self._waiting = {str(k): [str(p) for p in v] for k, v in json.loads(self._kept.read_text()).items()}

    def _keep(self) -> None:
        with contextlib.suppress(OSError):
            store.write(self._kept, json.dumps(self._waiting))

    async def show(self, path: str) -> dict[str, Any]:
        phone = from_phone.get()
        file = await self._file(path)
        if not self.may(phone, "files"):
            raise ActionError(NOT_GIVEN)
        await self._hub.card(self._hub.new_card_id(), "place", file=file)
        reply = await self._hub.ask_phone(phone, "show_file", 6, file=file)
        if not reply:
            return {"card_on_their_iphone": file["name"], "note": "It's on a card there. They tap it to open it."}
        return {"open_on_their_iphone": file["name"]} if reply.get("ok") else {"card_on_their_iphone": file["name"], "note": str(reply.get("problem", ""))[:200]}

    async def give(self, paths: list[str]) -> dict[str, Any]:
        paired = self.paired()
        if not paired:
            raise ActionError("No phone has been added. That's in Settings, under Phone.")
        here = [p for p in self._hub.phones() if p in paired]
        phone = from_phone.get() or (here or [p for p in paired if self.may(p, "files")] or list(paired))[-1]
        if not self.may(phone, "files"):
            raise ActionError(NOT_GIVEN)
        files = [await self._file(p) for p in paths[:MOST_AT_ONCE]]
        if any(f["kind"] == "folder" for f in files):
            raise ActionError("A whole folder can't be copied. Name the files in it, or make a zip of it first.")
        if not files:
            raise ActionError("Nothing to copy.")
        name = paired.get(phone, "the phone")
        if phone not in here:
            self._hold(phone, [f["path"] for f in files])
            return {"waiting": [f["name"] for f in files], "note": f"{name} isn't connected. They're copied as soon as Eevee is open on it. Say so."}
        return await self._send(phone, files) | {"to": name}

    async def back(self, phone: str) -> None:
        paths = self._waiting.pop(phone, [])
        if not paths:
            return
        self._keep()
        files = []
        for p in paths:
            with contextlib.suppress(ActionError):
                files.append(await self._file(p))
        if files and self.may(phone, "files"):
            await asyncio.sleep(1)
            await self._send(phone, files)

    async def _send(self, phone: str, files: list[dict]) -> dict[str, Any]:
        reply = await self._hub.ask_phone(phone, "take_files", 30, files=files)
        names = [f["name"] for f in files]
        if reply is None:
            if phone not in self._hub.phones():
                self._hold(phone, [f["path"] for f in files])
                return {"waiting": names, "note": "The phone went away. They're copied when it's back."}
            return {"copying": names, "note": "It's on its way and still copying."}
        if not reply.get("ok"):
            raise ActionError(str(reply.get("problem") or "The phone couldn't take it.")[:200])
        logger.info("copied to the phone")
        return {"copied": names, "where": "On the phone, in Downloads, in the folder Eevee." if self.kind(phone) == "android" else "On the iPhone, in the Files app under On My iPhone, Eevee."}

    def _hold(self, phone: str, paths: list[str]) -> None:
        kept = self._waiting.setdefault(phone, [])
        kept += [p for p in paths if p not in kept]
        del kept[:-MOST_AT_ONCE]
        self._keep()

    @staticmethod
    async def _file(path: str) -> dict[str, Any]:
        full = await asyncio.to_thread(reach.place, path)
        if not (found := await asyncio.to_thread(reach.describe, full)):
            raise ActionError("That can't be shown on the phone.")
        return found
