import asyncio
import itertools
import json
import uuid
from collections.abc import Awaitable, Callable, Iterator
from contextlib import contextmanager
from contextvars import ContextVar
from dataclasses import dataclass
from typing import Any

from fastapi import WebSocket
from loguru import logger

from_phone: ContextVar[str] = ContextVar("from_phone", default="")
limited_to: ContextVar[str] = ContextVar("limited_to", default="")
PHONES, NOBODY = "phones:", "nobody"


@dataclass
class Place:
    talk: int | None = None


asked_in: ContextVar[Place | None] = ContextVar("asked_in", default=None)


def its_talk() -> int | None:
    return place.talk if (place := asked_in.get()) else None


@contextmanager
def within(place: Place | None) -> Iterator[None]:
    token = asked_in.set(place)
    try:
        yield
    finally:
        asked_in.reset(token)


def whose() -> str:
    return from_phone.get() or limited_to.get()
_FOR_PHONE = {
    "state", "user_text", "eevee_text", "eevee_done", "eevee_line", "say", "false_wake", "card", "card_removed", "talks", "talk", "talks_found", "talks_older", "notice", "error",
    "now_playing", "music_found", "mail_list", "mail_letter", "spending", "job_done", "alone_kept", "routines", "routine_drafted", "routine_talk", "talk_now", "models", "model_now", "room", "browse_seen",
}
_BOTH = {"card_removed", "talks", "job_done", "routines", "model_now"}
_WATCHED = {"approval", "task", "web"}
KEPT = 12


def _shareable(kind: str, data: dict) -> dict | None:
    if kind == "files":
        return None
    if kind != "show":
        return data
    blocks = []
    for block in data.get("blocks", []):
        if block.get("type") in ("pictures", "video"):
            if not (items := [i for i in block["items"] if not i.get("path")]):
                continue
            block = {**block, "items": items}
        blocks.append(block)
    return {**data, "blocks": blocks} if blocks else None


def without_files(event: dict) -> dict | None:
    if event["type"] == "card":
        data = _shareable(event.get("kind", ""), event.get("data", {}))
        return None if data is None else {**event, "data": data}
    if event["type"] == "talk" and event.get("shown"):
        return {**event, "shown": [{**one, "data": data} for one in event["shown"] if (data := _shareable(one["kind"], one["data"])) is not None]}
    return event


class Hub:

    def __init__(self):
        self._socket: WebSocket | None = None
        self._phones: dict[WebSocket, str] = {}
        self._cards: dict[str, dict] = {}
        self._ids = itertools.count(1)
        self._asked: dict[str, asyncio.Future] = {}
        self._of: dict[str, str] = {}
        self.state = "asleep"
        self.keeps: Callable[[str, str, dict], Awaitable[None]] | None = None
        self.may: Callable[[str, str], bool] = lambda _phone, _what: False

    def attach(self, socket: WebSocket) -> None:
        self._socket = socket

    def detach(self, socket: WebSocket) -> None:
        if self._socket is socket:
            self._socket = None

    def phones(self) -> list[str]:
        return list(self._phones.values())

    async def attach_phone(self, socket: WebSocket, id_: str = "") -> None:
        self._phones[socket] = id_
        for event in list(self._cards.values()):
            await self._tell(socket, event)

    def detach_phone(self, socket: WebSocket) -> None:
        self._phones.pop(socket, None)

    async def _tell(self, socket: WebSocket, event: dict) -> bool:
        if socket in self._phones and not self.may(self._phones[socket], "files") and (event := without_files(event)) is None:
            return True
        text = json.dumps(event, ensure_ascii=False).encode("utf-8", "replace").decode()
        try:
            await socket.send_text(text)
            return True
        except Exception as e:
            logger.debug(f"control channel gone: {e}")
            self.detach_phone(socket)
            self.detach(socket)
            return False

    async def send(self, type_: str, **data: Any) -> None:
        event = {"type": type_, **data}
        watched = type_ == "card" and data.get("kind") in _WATCHED
        if watched:
            self._cards.pop(data["id"], None)
            self._cards[data["id"]] = event
            while len(self._cards) > KEPT:
                self._cards.pop(next(iter(self._cards)))
        elif type_ == "card_removed":
            self._cards.pop(data.get("id"), None)
        phone = bool(from_phone.get()) and type_ in _FOR_PHONE
        reached = False
        if phone or watched or type_ in _BOTH:
            for socket in list(self._phones):
                reached |= await self._tell(socket, event)
        if self._socket and (not phone or type_ in _BOTH or watched and not reached):
            await self._tell(self._socket, event)

    async def tell_mac(self, type_: str, **data: Any) -> None:
        if self._socket:
            await self._tell(self._socket, {"type": type_, **data})

    async def ask(self, type_: str, timeout: float, **data: Any) -> dict | None:
        id_ = f"ask-{next(self._ids)}"
        self._asked[id_] = asyncio.get_running_loop().create_future()
        try:
            await self.send(type_, id=id_, **data)
            return await asyncio.wait_for(self._asked[id_], timeout)
        except TimeoutError:
            return None
        finally:
            del self._asked[id_]

    async def ask_phone(self, phone: str, type_: str, timeout: float, **data: Any) -> dict | None:
        socket = next((s for s, id_ in reversed(self._phones.items()) if id_ == phone), None)
        if socket is None:
            return None
        id_ = f"phone-{next(self._ids)}"
        self._of[id_] = phone
        self._asked[id_] = asyncio.get_running_loop().create_future()
        try:
            if not await self._tell(socket, {"type": type_, "id": id_, **data}):
                return None
            async with asyncio.timeout(timeout):
                while not self._asked[id_].done():
                    if socket not in self._phones:
                        return None
                    await asyncio.wait([self._asked[id_]], timeout=0.5)
            return self._asked[id_].result()
        except TimeoutError:
            return None
        finally:
            del self._asked[id_], self._of[id_]

    def is_approval(self, id_: str, status: str = "") -> bool:
        card = self._cards.get(id_)
        return card is None or card.get("kind") == "approval" and (not status or card["data"].get("status") == status)

    def answered(self, message: dict) -> None:
        id_ = str(message.get("id"))
        future = self._asked.get(id_)
        if future and not future.done() and self._of.get(id_, "") == from_phone.get():
            future.set_result(message)

    async def set_state(self, state: str) -> None:
        if state != self.state:
            self.state = state
            await self.send("state", state=state)

    def new_card_id(self) -> str:
        return f"card-{uuid.uuid4().hex[:10]}"

    async def card(self, id_: str, kind: str, **data: Any) -> None:
        await self.send("card", id=id_, kind=kind, data=data)
        if self.keeps:
            await self.keeps(id_, kind, data)
