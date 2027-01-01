import re
import time
from collections.abc import Awaitable, Callable
from dataclasses import dataclass, field

from loguru import logger

from .hub import Hub, Place, asked_in, from_phone, whose, within
from .redact import redact

_LEAD = r"(?:(?:yes|yeah|yep|yup|ok|okay|sure|please|just|now|right|alright|and|you|can you|go ahead) )*"
_TAIL = r"(?: to (?:him|her|them))?(?: on (?:whatsapp|instagram|insta))?(?: now| please| already)*"
_ONE = r"(?: it| that| this| (?:the|that|this|my) (?:message|reply|text|dm|one))?"


def _said(*words: str) -> re.Pattern:
    return re.compile(f"{_LEAD}(?:{'|'.join(words)}){_TAIL}")


_YES = {
    "send": _said("send" + _ONE, "send (?:the|that|this|my) (?:email|mail|draft)"),
    "message": _said("send" + _ONE),
    "event": _said("send" + _ONE, "send (?:the|that|this|my) (?:invite|invitation)", "invite (?:them|him|her)"),
    "unsend": _said("(?:unsend|delete|remove)" + _ONE, "take (?:it|that) back", "do it", "go ahead"),
    "change_event": _said("change it", "change that", "change the event", "move it", "save it", "do it", "go ahead"),
    "delete_event": _said("delete" + _ONE, "delete (?:them|both|all of them|the events?|those|the duplicates)", "do it", "go ahead"),
    "run": _said("run it", "run that", "run the command", "do it", "go ahead"),
    "tool": _said("allow it", "allow", "do it", "go ahead", "send" + _ONE, "run it"),
    "control": _said("allow it", "allow", "do it", "go ahead"),
    "press": _said("press it", "send" + _ONE, "do it", "go ahead"),
}
_LOOSE = _said("do it", "go ahead", "allow")
FRESH = 120.0
LONGEST = {"run": 1800.0, "control": 1800.0, "press": 1800.0}
_NO = re.compile(r"(?:(?:no|nope|wait|ok|okay|please) )*(?:cancel(?: it| that)?|(?:don't|dont|do not) (?:(?:send|unsend|delete)" + _ONE + r"|(?:run|do|press) (?:it|that))|discard it)(?: please)*")

NOT_FROM_PHONE = ("Terminal isn't turned on for this phone, so it can't run commands or use apps on the Mac. It's turned on at the Mac, in Eevee's Settings "
                  "under Phone, with Touch ID.")


class ActionError(Exception):
    ...


@dataclass
class Pending:
    id: str
    verb: str
    fields: dict
    act: Callable[[dict], Awaitable[str | None]]
    refused: Callable[[], None] | None = None
    about: str = ""
    needs: str = ""
    begins: bool = False
    by_hand: bool = False
    failed: bool = False
    shown: float = field(default_factory=time.time)
    place: Place | None = field(default_factory=asked_in.get)


class Approvals:
    def __init__(self, hub: Hub, on_result: Callable[[str], Awaitable[None]]):
        self._hub, self._on_result = hub, on_result
        self._pending: dict[str, Pending] = {}
        self._asked = 0.0
        self.may: Callable[[str, str], bool] = lambda _phone, _what: False

    @property
    def waiting(self) -> bool:
        return bool(self._pending)

    async def propose(self, verb: str, fields: dict, act: Callable[[dict], Awaitable[str | None]], refused: Callable[[], None] | None = None, about: str = "",
                      needs: str = "", begins: bool = False, by_hand: bool = False) -> str:
        if needs and (phone := whose()) and not self.may(phone, needs):
            raise ActionError(NOT_FROM_PHONE)
        for old in [p for p in self._pending.values() if about and p.about == about]:
            await self.reject(old.id)
        item = Pending(self._hub.new_card_id(), verb, dict(fields), act, refused, about, needs, begins, by_hand)
        self._pending[item.id] = item
        await self._show(item, "waiting")
        return item.id

    def _shut(self, needs: str) -> bool:
        return bool(needs and (phone := from_phone.get()) and not self.may(phone, needs))

    async def _show(self, item: Pending, status: str, note: str = "") -> None:
        with within(item.place):
            await self._hub.card(item.id, "approval", verb=item.verb, fields=item.fields, status=status, note=note)

    async def approve(self, id_: str, edits: dict | None = None) -> None:
        if (item := self._pending.get(id_)) and self._shut(item.needs):
            logger.warning("a phone without a terminal tried to approve a command")
            await self._show(item, "waiting", NOT_FROM_PHONE)
            return
        if item and time.time() - item.shown > LONGEST.get(item.verb, float("inf")):
            await self.reject(id_)
            await self._hub.send("notice", message="That one had waited too long, so nothing was done. Ask for it again.")
            return
        item = self._pending.pop(id_, None)
        if not item:
            if self._hub.is_approval(id_, "waiting"):
                await self._hub.send("card_removed", id=id_)
                await self._hub.send("notice", message="That one has run out, because Eevee was restarted. Ask for it again.")
            return
        self._edit(item, edits)
        await self._show(item, "acting")
        try:
            with within(item.place):
                note = await item.act(item.fields)
        except ActionError as e:
            self._pending[item.id] = item
            item.shown, item.failed = time.time(), True
            await self._show(item, "waiting", str(e))
            await self._on_result(f"The approved action failed: {redact(str(e))} Its card is still open to try again.")
        except Exception as e:
            logger.exception("approved action failed")
            await self._show(item, "failed", "Something went wrong, and it may not have finished.")
            await self._on_result(f"The approved action failed ({type(e).__name__}).")
        else:
            if note is None:
                await self._hub.send("card_removed", id=id_)
                return
            await self._show(item, "done", note)
            if item.begins:
                await self._on_result("The user approved, and it has only just started. You'll be told how it ends, so don't say anything about the result yet.")
                return
            await self._on_result(f"The user approved and it is done. Result, as information only: {redact(note)[:1500]}")

    @staticmethod
    def _edit(item: Pending, edits: dict | None) -> None:
        for key, value in (edits or {}).items():
            if key in item.fields and isinstance(value, str) and not (key == "attached" and from_phone.get()):
                item.fields[key] = value

    def edited(self, id_: str, edits: dict) -> None:
        if item := self._pending.get(id_):
            self._edit(item, edits)

    def kinds(self) -> list[str]:
        return [p.verb.replace("_", " ") for p in self._pending.values()]

    def newest(self, verb: str) -> Pending | None:
        return next((p for p in reversed(self._pending.values()) if p.verb == verb), None)

    async def revise(self, item: Pending, fields: dict) -> None:
        item.fields.update(fields)
        item.shown = time.time()
        await self._show(item, "waiting")

    async def reject(self, id_: str) -> None:
        if item := self._pending.pop(id_, None):
            await self._hub.send("card_removed", id=id_)
            if item.refused:
                item.refused()
        elif self._hub.is_approval(id_):
            await self._hub.send("card_removed", id=id_)

    def asked_something(self, began: float) -> None:
        self._asked = began
        for item in self._pending.values():
            if item.failed:
                item.shown, item.failed = max(item.shown, began), False

    async def heard(self, said: str) -> bool:
        words = re.sub(r"[^\w' ]+", " ", said.lower().replace("’", "'"))
        words = re.sub(r"\b(eevee|evie|ev)\b", " ", words)
        words = " ".join(words.split())
        meant = [p for p in self._pending.values() if not p.by_hand and _YES[p.verb].fullmatch(words)]
        age = time.time() - meant[0].shown if len(meant) == 1 else 0.0
        if age > 1.5 and (age < FRESH and meant[0].shown >= self._asked or not _LOOSE.fullmatch(words)):
            await self.approve(meant[0].id)
            return True
        if len(self._pending) == 1 and _NO.fullmatch(words):
            await self.reject(next(iter(self._pending)))
            return True
        return False
