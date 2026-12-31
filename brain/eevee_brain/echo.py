import difflib
import re
import time
from collections import deque
from collections.abc import Callable
from functools import lru_cache

from .work import STOP

_WORD = re.compile(r"[^\W_]+(?:['’][^\W_]+)*")
_SIGNS = {"%": " percent ", "$": " dollars ", "₹": " rupees ", "€": " euros ", "£": " pounds ", "&": " and ", "+": " plus "}
_NUMBERS = dict(zip("zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen".split(), range(20)))
_NUMBERS |= dict(zip("twenty thirty forty fifty sixty seventy eighty ninety".split(), range(20, 100, 10))) | {"hundred": "00", "thousand": "000", "million": "000000", "lakh": "00000", "crore": "0000000", "point": ""}
_NUMBERS.pop("one")
_ANSWERS = {"yes", "yeah", "yep", "sure", "please", "no", "nope", "dont", "not", "never", "okay"}
_SHORT = {"its": "it", "im": "i", "youre": "you", "youve": "you", "theres": "there", "thats": "that", "whats": "what", "ive": "i", "ill": "i", "gonna": "going", "ok": "okay", "am": "", "pm": ""}
_QUICK = {"no", "nope", "wait", "stop", "hey", "what", "why", "louder", "quieter", "pause", "next", "skip"}
_NAME = {"eevee", "evie", "evee", "evy"}
AFTER = 2.5
TAIL = 1.1
SETTLING = 3.0
FAINT = 0.55


@lru_cache(4096)
def _same(a: str, b: str) -> bool:
    if a == b or a[0] == b[0] == "#":
        return True
    if min(len(a), len(b)) < 4 or abs(len(a) - len(b)) > 3:
        return False
    return difflib.SequenceMatcher(None, a, b).ratio() >= 0.74


def _plain(word: str) -> str:
    word = re.sub(r"['’]", "", word).lower()
    if word in _NUMBERS:
        return f"#{_NUMBERS[word]}"
    if m := re.fullmatch(r"(\d+)(?:am|pm|k)?", word):
        return f"#{m[1]}"
    return _SHORT.get(word, word)


def _words(text: str) -> list[tuple[str, int]]:
    for sign, name in _SIGNS.items():
        text = text.replace(sign, name)
    out: list[tuple[str, int]] = []
    for m in _WORD.finditer(text):
        word = _plain(m.group())
        if word and word[0] == "#" and out and out[-1][0][0] == "#":
            before, new = out[-1][0], word[1:]
            tens = re.search(r"[2-9]0$", before) and re.fullmatch("[1-9]", new)
            out[-1] = (before[:-1] + new if tens else before + ("." + new if new else ""), out[-1][1])
        elif word:
            out.append((word, m.start()))
    return out


class OwnVoice:
    def __init__(self, clock: Callable[[], float] = time.monotonic, far: bool = False):
        self._clock, self._after, self._tail = clock, AFTER + 1.5 if far else AFTER, TAIL + 1.0 if far else TAIL
        self._first: float | None = None
        self._said: deque[str] = deque(maxlen=110)
        self._speaking, self._ended = False, float("-inf")
        self.caught = 0

    def says(self, text: str) -> None:
        self._said.extend(w for w, _ in _words(text))

    def started(self) -> None:
        self._speaking = True
        if self._first is None:
            self._first = self._clock()

    def stopped(self) -> None:
        self._speaking, self._ended = False, self._clock()

    @property
    def near(self) -> bool:
        return self._speaking or self._clock() - self._ended <= self._after

    def theirs(self, text: str, sure: float = 1.0) -> str:
        rest = self.without(text)
        if not rest.strip() or not self._speaking or STOP.fullmatch(rest.strip()):
            return rest
        words = [w for w, _ in _words(rest)]
        if words and (words[0] in _NAME or words[0] in _QUICK):
            return rest
        settling = self._clock() - (self._first or 0) < SETTLING
        if len(words) < (3 if settling else 2) or sure < FAINT:
            self.caught += 1
            return ""
        return rest

    def without(self, text: str) -> str:
        if not self._said or not self.near or STOP.fullmatch(text):
            return text
        for sign, name in _SIGNS.items():
            text = text.replace(sign, name)
        found = _words(text)
        heard = [w for w, _ in found]
        if not heard or len(heard) == 1 and heard[0] in _QUICK and heard[0] not in list(self._said)[-12:]:
            return text
        if heard[0] in _ANSWERS and heard[0] not in list(self._said)[-40:] and (len(heard) > 2 or not self._speaking):
            return text
        own = self._own(heard)
        if own < len(heard) and heard[-1] not in _QUICK and self._sounds_like(heard[own:]):
            own = len(heard)
        if own == len(heard):
            self.caught += 1
            return ""
        if not own:
            return text
        self.caught += 1
        rest = text[found[own][1]:]
        return "" if len(heard) - own == 1 and not self.counts(rest) else rest

    @staticmethod
    def counts(text: str) -> bool:
        words = [_plain(m.group()) for m in _WORD.finditer(text)]
        return bool(STOP.fullmatch(text.strip())) or len(words) > 1 or bool(words) and words[0] in _QUICK

    def _window(self) -> list[str]:
        said = list(self._said)
        return said if self._speaking or self._just_ended else said[-24:]

    @property
    def _just_ended(self) -> bool:
        return self._clock() - self._ended <= self._tail

    def _own(self, heard: list[str]) -> int:
        said, n = self._window(), len(heard)
        most, live = 0, self._speaking
        if not live and n < 5 and not self._just_ended:
            return 0
        for start in range(len(said)):
            if not any(_same(w, said[start]) for w in heard[:3]):
                continue
            at, matched, missed, last = start, 0, 0, start
            for k, word in enumerate(heard, 1):
                near = next((i for i in range(at, min(at + 4, len(said))) if _same(word, said[i]) and (live or n > 4 or word[0] != "#" or word == said[i])), None)
                if near is None:
                    missed += 1
                    if missed > 3:
                        break
                else:
                    at, last, matched, missed = near + 1, near, matched + 1, 0
                if k <= most or missed and not (k == n and missed == 1 and k > 2 and word not in _QUICK):
                    continue
                needs = (k if k < 3 else k - 1 if k < 5 else 0.6 * k) if live else k if k < 5 else 0.75 * k
                if matched >= needs and (k == n or k >= 3) and (live or k > 4 or last - start < k and last >= len(said) - 2):
                    most = k
        return most

    def _sounds_like(self, heard: list[str]) -> bool:
        whole = "".join(w for w in heard if w[0] != "#")
        if len(heard) < 2 or len(whole) < 9 or not self._speaking and not self._just_ended:
            return False
        said, n = [w for w in self._window() if w[0] != "#"], len([w for w in heard if w[0] != "#"])
        for size in range(max(1, n - 2), n + 3):
            for start in range(max(1, len(said) - size + 1)) if self._speaking else [max(0, len(said) - size)]:
                part = "".join(said[start:start + size])
                if abs(len(part) - len(whole)) < 0.3 * len(whole):
                    match = difflib.SequenceMatcher(None, whole, part, autojunk=False)
                    if match.real_quick_ratio() > 0.78 and match.quick_ratio() > 0.78 and match.ratio() > 0.78:
                        return True
        return False


__all__ = ["OwnVoice"]
