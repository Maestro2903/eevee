import difflib
import re
import time
from collections import deque
from collections.abc import Callable

from .work import STOP

_WORD = re.compile(r"[^\W_]+(?:['’][^\W_]+)*")
AFTER = 2.5


def _plain(word: str) -> str:
    return re.sub(r"['’]", "", word).lower()


def _same(a: str, b: str) -> bool:
    return a == b or min(len(a), len(b)) > 3 and difflib.SequenceMatcher(None, a, b).ratio() >= 0.8


class OwnVoice:
    def __init__(self, clock: Callable[[], float] = time.monotonic):
        self._clock = clock
        self._said: deque[str] = deque(maxlen=70)
        self._speaking, self._ended = False, float("-inf")

    def says(self, text: str) -> None:
        self._said.extend(_plain(w) for w in _WORD.findall(text))

    def started(self) -> None:
        self._speaking = True

    def stopped(self) -> None:
        self._speaking, self._ended = False, self._clock()

    def without(self, text: str) -> str:
        since = self._clock() - self._ended
        if not self._said or not self._speaking and since > AFTER or STOP.fullmatch(text):
            return text
        found = list(_WORD.finditer(text))
        heard = [_plain(m.group()) for m in found]
        if not heard:
            return text
        own = self._own(heard)
        if own == len(heard):
            return ""
        rest = text[found[own].start():] if own else text
        return "" if own and len(heard) - own == 1 and not STOP.fullmatch(rest) else rest

    def _own(self, heard: list[str]) -> int:
        said, most = list(self._said), 0
        for start in range(len(said)):
            if not any(_same(w, said[start]) for w in heard[:3]):
                continue
            at, matched, last = start, 0, start
            for k, word in enumerate(heard, 1):
                near = next((i for i in range(at, min(at + 3, len(said))) if _same(word, said[i])), None)
                if near is not None:
                    at, last, matched = near + 1, near, matched + 1
                if near is None or k <= most:
                    continue
                enough = matched == k if k < 4 else matched >= 0.7 * k
                at_the_end = last >= len(said) - 2
                if enough and (self._speaking or at_the_end) and (k == len(heard) or k >= 4):
                    most = k
        return most


__all__ = ["OwnVoice"]
