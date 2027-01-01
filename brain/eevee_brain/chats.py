import difflib
import json
import re
import time
import unicodedata
from pathlib import Path

from . import store
from .approvals import ActionError

SMALL = str.maketrans("ᴀʙᴄᴅᴇꜰғɢʜɪᴊᴋʟᴍɴᴏᴘǫʀꜱᴛᴜᴠᴡʏᴢ", "abcdeffghijklmnopqrstuvwyz")


def plain(name: str) -> str:
    name = re.sub("[\u0300-\u036f]", "", unicodedata.normalize("NFKD", name))
    return " ".join(re.findall(r"\w+", unicodedata.normalize("NFKC", name).lower().translate(SMALL)))


def run_on(name: str) -> str:
    return re.sub(r"[\W_]", "", re.sub(r"(?<=\w) (?:underscore|dot|full stop) (?=\w)", "", plain(name)))


def choose(person: str, known: dict[str, list[str]], latest: dict[str, float]) -> list[str]:
    want = plain(person)
    if not want:
        return []
    names = {chat: [plain(n) for n in all_ if plain(n)] for chat, all_ in known.items()}
    joined = run_on(person)
    for fits in (
        lambda n: n == want,
        lambda n: len(joined) > 3 and run_on(n) == joined,
        lambda n: set(want.split()) <= set(n.split()),
        lambda n: any(difflib.SequenceMatcher(None, want, part).ratio() >= 0.8 for part in [n, *n.split()]),
        lambda n: len(joined) > 5 and difflib.SequenceMatcher(None, joined, run_on(n)).ratio() >= 0.8,
    ):
        if hits := [chat for chat, all_ in names.items() if any(fits(n) for n in all_)]:
            return sorted(hits, key=lambda chat: -latest.get(chat, 0))[:6]
    return []


class Pace:

    def __init__(self, path: Path, name: str, hour: int, day: int):
        self._path, self._name, self._hour, self._day = path, name, hour, day

    def _sent(self) -> list[float]:
        try:
            return [t for t in json.loads(self._path.read_text()) if t > time.time() - 86400]
        except (OSError, ValueError, TypeError):
            return []

    def check(self) -> None:
        sent = self._sent()
        if sum(t > time.time() - 3600 for t in sent) >= self._hour:
            raise ActionError(f"That's {self._hour} {self._name} messages in an hour, which is Eevee's limit, to keep the account safe. Try again later.")
        if len(sent) >= self._day:
            raise ActionError(f"That's {self._day} {self._name} messages in a day, which is Eevee's limit, to keep the account safe. Try again tomorrow.")

    def count(self) -> None:
        store.write(self._path, json.dumps([*self._sent(), time.time()]))


def when(at: float) -> str:
    return time.strftime("%a %-d %b, %-I:%M %p", time.localtime(at))
