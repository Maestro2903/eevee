import json
import unicodedata
from typing import Any

_BLANK = "\u3164\u115f\u1160\uffa0\u2800"
LAST = "This is your last step, so no tool will run any more. Say what you found or did so far, and what is missing."
CUT_CALL = "That was cut off before it was whole, so it wasn't done. Do it again, shorter."
AGAIN = "(You've done exactly this {n} times, with the same result. Try another way, or say what's in the way.)"


def last_call(messages: list[dict]) -> dict[str, Any]:
    content = messages[-1]["content"]
    content = [{"type": "text", "text": content}] if isinstance(content, str) else list(content)
    return {"messages": [*messages[:-1], {**messages[-1], "content": [*content, {"type": "text", "text": LAST}]}], "tool_choice": {"type": "none"}}


class Repeats:
    def __init__(self) -> None:
        self._last, self._times = "", 0

    def told(self, name: str, given: Any, result: Any) -> str:
        now = json.dumps([name, given, result], sort_keys=True, default=str)
        self._times = self._times + 1 if now == self._last else 1
        self._last = now
        return AGAIN.format(n=self._times) if self._times >= 3 else ""


def hidden(text: str) -> bool:
    def joins(i: int) -> bool:
        return text[i] in "\u200c\u200d" and 0 < i < len(text) - 1 and ord(text[i - 1]) > 0x2ff and ord(text[i + 1]) > 0x2ff
    return any(c in _BLANK or c not in "\n\t" and unicodedata.category(c) in ("Cc", "Cf", "Zl", "Zp", "Co", "Cn") and not joins(i) for i, c in enumerate(text))
