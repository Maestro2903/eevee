import json
import re
import time
import unicodedata
from collections import Counter
from pathlib import Path

from loguru import logger

from .chats import SMALL
from .words import COMMON, SPOKEN

MOST = 50
TOKENS = 400
_TOPICS = {
    "music": re.compile(r"\b(play|song|songs|music|album|playlist|artist|singer|queue|spotify|listen to|resume|track|(?:change|switch) (?:it|this|that|the song) to)\b", re.IGNORECASE),
    "people": re.compile(r"\b(message|messages|messaged|whatsapp|instagram|insta|chat|chats|dm|text|reply|tell(?! me| us)|email|mail|send|unsend)\b", re.IGNORECASE),
    "files": re.compile(r"\b(folder|folders|file|files|project|document|directory)\b", re.IGNORECASE),
}
_SHARES = {
    "": {"people": 14, "files": 12},
    "music": {"music": 45},
    "people": {"people": 40, "files": 4},
    "files": {"files": 40, "people": 6},
}


def tidy(name: str) -> str:
    name = unicodedata.normalize("NFKC", name).translate(SMALL)
    name = " ".join(re.sub(r"[^A-Za-zÀ-ɏ0-9 '’.&-]", " ", name).split()).strip(" .-&")
    words = name.split()
    if not 3 <= len(name) <= 30 or len(words) > 3 or not re.search(r"[^\W\d]{3}", name) or all(w.lower() in COMMON for w in words):
        return ""
    return name.title() if name.islower() else name


def _newest(first: list[str], then: list[str], most: int = 80) -> list[str]:
    seen: dict[str, str] = {}
    for name in map(tidy, [*first, *then]):
        if name:
            seen.setdefault(name.lower(), name)
    return list(seen.values())[:most]


class Expect:
    def __init__(self, data_dir: str | Path):
        self._file = Path(data_dir) / "expected.json"
        self.on = True
        self.files: list[str] = []
        self.people: list[str] = []
        self.music: list[str] = []
        self._asked = 0.0
        try:
            kept = json.loads(self._file.read_text())
            self.music, self._asked = [str(n) for n in kept["music"]], float(kept["asked"])
            self.people = [str(n) for n in kept.get("people", [])]
        except (OSError, ValueError, KeyError, TypeError):
            pass

    def met(self, *names: str) -> None:
        people = _newest(list(names), self.people)
        if people != self.people:
            self.people = people
            self._keep()

    def forget_people(self) -> None:
        self.people = []
        self._keep()

    def played(self, *names: str) -> None:
        self.music = _newest(list(names), self.music)
        self._keep()

    def _keep(self) -> None:
        self._file.parent.mkdir(parents=True, exist_ok=True)
        self._file.touch(mode=0o600)
        self._file.write_text(json.dumps({"music": self.music, "people": self.people, "asked": self._asked}))

    async def look_through(self, spotify) -> None:
        if not self.on or not spotify.connected or time.time() - self._asked < 86400:
            return
        try:
            artists = Counter(await spotify.artists())
        except Exception as e:
            logger.info(f"couldn't look through the playlists: {type(e).__name__}")
            return
        logger.info(f"artists in the playlists: {len(artists)}")
        if artists:
            self._asked = time.time()
        self.music = _newest(self.music[:20], [name for name, _ in artists.most_common(60)])
        self._keep()

    @staticmethod
    def topic(text: str) -> str:
        found = [(m.start(), name) for name, pattern in _TOPICS.items() for m in pattern.finditer(text)]
        return max(found)[1] if found else ""

    def terms(self, topic: str, known: list[str]) -> list[str]:
        out, room = {SPOKEN.lower(): SPOKEN, "eevee": ""}, TOKENS
        wanted = list(known)[:25]
        if self.on:
            for kind, share in _SHARES[topic].items():
                wanted += getattr(self, kind)[:share]
        for name in wanted:
            cost = len(name) // 3 + 2
            if name.lower() not in out and len(out) < MOST and cost <= room:
                out[name.lower()] = name
                room -= cost
        return [name for name in out.values() if name]
