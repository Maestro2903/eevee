import asyncio
import random
import unicodedata
from typing import TYPE_CHECKING

if TYPE_CHECKING:
    from .voice import VoiceSession

CALLED = ("Yeah{}?", "I'm here{}.", "Go ahead{}.", "I'm listening{}.")
DONE = ("Done{}.", "That's done{}.", "All set{}.")
AFTER_NAME = 0.7
AFTER_WAKING = 2.5
AFTER_WORK = 0.6
AGAIN = 5.0
HEARD_ANYWAY = {"play_music", "control_music", "go_to_sleep", "teach", "lesson", "let_user_draw", "see_screen", "web_search"}
_last: dict[tuple, str] = {}


def clean_name(text: str) -> str:
    kept = "".join(c if unicodedata.category(c)[0] in "LM" or c in "'’-" else " " for c in text)
    return " ".join(kept.split())[:24].strip()


def line(lines: tuple[str, ...], name: str) -> str:
    chosen = _last[lines] = random.choice([one for one in lines if one != _last.get(lines)])
    return chosen.format(f", {name}" if name else "")


class Answers:
    def __init__(self, session: "VoiceSession"):
        self._s = session
        self._name: asyncio.Task | None = None
        self._work: asyncio.Task | None = None
        self._at = float("-inf")
        self._did: list[str] = []
        self._going = 0
        self._spoke = self._failed = self._thinks = self.voice = False

    @property
    def on(self) -> bool:
        return self._s.config.answers and not self._s.written

    def close(self) -> None:
        self._drop_name()
        self._drop_work()

    def _drop_name(self) -> None:
        if self._name:
            self._name.cancel()
            self._name = None

    def _drop_work(self) -> None:
        if self._work:
            self._work.cancel()
            self._work = None

    def woken(self) -> None:
        self._drop_name()
        self._name = asyncio.create_task(self._when_called(AFTER_WAKING, lambda: not self._s.said and not self._s.pieces))

    def heard(self, text: str) -> None:
        self._drop_name()
        self._drop_work()
        if self._s.surely_called(text):
            self._name = asyncio.create_task(self._when_called(AFTER_NAME, lambda: True))

    def called(self) -> None:
        self._drop_name()
        self._name = asyncio.create_task(self._when_called(0, lambda: True))

    async def _when_called(self, secs: float, still) -> None:
        await asyncio.sleep(secs)
        while self.voice:
            await asyncio.sleep(0.1)
        now = asyncio.get_running_loop().time()
        if not self.on or not still() or self._s.bot_speaking or self._thinks or self._going or now - self._at < AGAIN:
            return
        self._at = now
        await self._s.aside(line(CALLED, self._s.config.calls_you))

    def turn(self) -> None:
        self._drop_name()
        self._drop_work()
        self._did.clear()
        self._spoke = self._failed = False

    def begins(self) -> None:
        self._going += 1
        self._drop_work()

    def ended(self, name: str, result: object) -> None:
        self._going = max(0, self._going - 1)
        self._did.append(name)
        if isinstance(result, dict) and result.keys() & {"error", "stopped", "problem"}:
            self._failed = True
        self._settle()

    def thinks(self, on: bool) -> None:
        self._thinks = on
        if on:
            self._drop_work()
        else:
            self._settle()

    def says(self) -> None:
        self._spoke = True
        self._drop_work()

    def _settle(self) -> None:
        self._drop_work()
        if self._did and not (self._spoke or self._failed or self._going or self._thinks):
            self._work = asyncio.create_task(self._when_done())

    async def _when_done(self) -> None:
        await asyncio.sleep(AFTER_WORK)
        s = self._s
        did, self._did = self._did, []
        if not self.on or not s.kit.aloud or s.bot_speaking or s.pieces or s.kit.work.going or s.kit.approvals.waiting or HEARD_ANYWAY & set(did):
            return
        await s.aside(line(DONE, s.config.calls_you))
