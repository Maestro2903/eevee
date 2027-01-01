import sqlite3
import time
from collections.abc import Iterator
from contextlib import contextmanager
from contextvars import ContextVar
from pathlib import Path
from typing import Any

from anthropic.types import Message
from anthropic.types.beta import BetaMessage
from loguru import logger

from . import minds, store
from .older import Fitted

PRICED = "2026-12-30"
DAYS = 30
CLAUDE_PRICES = {
    "claude-haiku-5-5": (0.10, 0.125, 0.01, 0.50),
    "claude-sonnet-5-6": (2, 2.50, 0.10, 10),
    "claude-sonnet-5-5": (2, 2.50, 0.10, 10),
    "claude-sonnet-5": (2, 2.50, 0.20, 10),
    "claude-opus-5-6": (4, 5, 0.20, 20),
    "claude-opus-5-5": (4, 5, 0.20, 20),
    "claude-opus-5": (5, 6.25, 0.50, 25),
    "claude-opus-4-8": (5, 6.25, 0.50, 25),
    "claude-opus-4-7": (5, 6.25, 0.50, 25),
    "claude-opus-4-6": (5, 6.25, 0.50, 25),
    "claude-fable-5-2": (8, 10, 0.20, 40),
    "claude-fable-5-1": (10, 12.50, 1, 50),
    "claude-fable-5": (10, 12.50, 1, 50),
    "claude-sonnet-4-6": (3, 3.75, 0.30, 15),
    "claude-haiku-4-5": (1, 1.25, 0.10, 5),
}
LONG = 100_000
SEARCH = 0.01
HEARING = (0.0048 + 0.0013) / 60
SPEAKING = 0.030 / 1000
ELEVEN_HEARING = (0.22 + 0.05) / 3600
ELEVEN_SPEAKING = 0.04 / 1000
_NAMES = {
    "claude-haiku-5-5": "Claude Haiku 5.5", "claude-sonnet-5-6": "Claude Sonnet 5.6", "claude-opus-5-6": "Claude Opus 5.6",
    "hearing": "Hearing you", "speaking": "Speaking", "search": "Web searches",
    "hearing-eleven": "Hearing you", "speaking-eleven": "Speaking",
}
_LISTED = {
    "claude-haiku-5-5": "$0.10 in, $0.50 out per million tokens", "claude-sonnet-5-6": "$2 in, $10 out per million tokens",
    "claude-opus-5-6": "$4 in, $20 out per million tokens", "search": "$0.01 each, by Claude",
    "hearing": "$0.0061 a minute, by Deepgram", "speaking": "$0.03 per 1,000 characters, by Deepgram",
    "hearing-eleven": "$0.27 an hour, by ElevenLabs", "speaking-eleven": "$0.04 per 1,000 characters, by ElevenLabs",
}
WORK = ("Talking", "Web search", "Background jobs", "Routines", "Tools", "Helpers", "Cloud agents", "Your screen", "Selected text", "Dictation", "Messages", "Using apps", "Browsing", "Interactive cards", "Remembering", "Other")

_doing: ContextVar[tuple[str, list[float] | None]] = ContextVar("doing", default=("Other", None))


@contextmanager
def paying_for(what: str, tally: list[float] | None = None) -> Iterator[None]:
    token = _doing.set((what, tally if tally is not None else _doing.get()[1]))
    try:
        yield
    finally:
        _doing.reset(token)


def price(model: str, new: int, kept: int, again: int, written: int) -> float | None:
    rates = CLAUDE_PRICES.get(model) or next((r for name, r in CLAUDE_PRICES.items() if model.startswith(name + "-20")), None)
    if rates is None:
        return None
    times = 5 if model.startswith("claude-haiku-5-5") and new + kept + again > LONG else 1
    return times * sum(n * rate for n, rate in zip((new, kept, again, written), rates, strict=True)) / 1e6


class Spending:
    def __init__(self, folder: Path):
        self._path = folder / "spending.db"
        _, self.repaired = store.opened(self._path, self._begin)

    def keep_copy(self) -> None:
        if store.due(self._path):
            store.copy(self._path)

    def _begin(self) -> None:
        self._path.touch(mode=0o600)
        self._db = sqlite3.connect(self._path, check_same_thread=False, isolation_level=None)
        self._db.execute(
            "CREATE TABLE IF NOT EXISTS spent(day TEXT, work TEXT, model TEXT, used REAL NOT NULL, cost REAL NOT NULL, unknown INTEGER NOT NULL DEFAULT 0, "
            "PRIMARY KEY(day, work, model))"
        )

    def _add(self, model: str, used: float, cost: float | None, work: str | None = None) -> None:
        now, tally = _doing.get()
        try:
            self._db.execute(
                "INSERT INTO spent VALUES(?,?,?,?,?,?) ON CONFLICT(day, work, model) DO UPDATE SET used=used+excluded.used, cost=cost+excluded.cost, "
                "unknown=unknown+excluded.unknown",
                (time.strftime("%Y-%m-%d"), work or now, model, used, cost or 0, cost is None),
            )
        except sqlite3.Error as e:
            logger.warning(f"couldn't count spending: {type(e).__name__}")
        if tally is not None and cost:
            tally.append(cost)

    def tokens(self, model: str, new: int, kept: int, again: int, written: int, work: str | None = None) -> None:
        if total := new + kept + again + written:
            self._add(model, total, price(model, new, kept, again, written), work)

    def minded(self, mind: str, model: str, used: dict[str, float], work: str | None = None) -> None:
        if total := used.get("new", 0) + used.get("again", 0) + used.get("written", 0):
            self._add(model, total, minds.cost(mind, model, used), work)

    def claude(self, reply: Message | BetaMessage) -> None:
        if not reply.model.startswith("claude-"):
            return
        used = reply.usage
        self.tokens(reply.model, used.input_tokens, used.cache_creation_input_tokens or 0, used.cache_read_input_tokens or 0, used.output_tokens)
        server = getattr(used, "server_tool_use", None)
        self.searched(getattr(server, "web_search_requests", 0) or 0)

    def searched(self, times: int, work: str | None = None) -> None:
        if times:
            self._add("search", times, times * SEARCH, work)

    def heard(self, seconds: float, by: str = "deepgram") -> None:
        if by == "mac":
            return
        self._add("hearing" if by == "deepgram" else "hearing-eleven", seconds, seconds * (HEARING if by == "deepgram" else ELEVEN_HEARING), "Talking")

    def said(self, characters: int, work: str = "Talking", by: str = "deepgram") -> None:
        if by == "mac":
            return
        self._add("speaking" if by == "deepgram" else "speaking-eleven", characters, characters * (SPEAKING if by == "deepgram" else ELEVEN_SPEAKING), work)

    def report(self) -> dict[str, Any]:
        first = time.strftime("%Y-%m-%d", time.localtime(time.time() - (DAYS - 1) * 86400))
        rows = self._db.execute("SELECT day, work, model, used, cost FROM spent WHERE day >= ? ORDER BY day", (first,)).fetchall()
        since = self._db.execute("SELECT min(day) FROM spent").fetchone()[0]
        unknown = self._db.execute("SELECT coalesce(sum(unknown), 0) FROM spent WHERE day >= ?", (first,)).fetchone()[0]
        others = {r[2] for r in rows} - set(_LISTED)
        return {
            "since": since or time.strftime("%Y-%m-%d"), "priced": PRICED, "unknown": unknown,
            "models": [{"id": m, "name": _NAMES.get(m, m), "price": _LISTED.get(m, "")} for m in [*_LISTED, *sorted(others)]],
            "work": list(WORK),
            "rows": [{"day": d, "work": w, "model": m, "used": u, "cost": c} for d, w, m, u, c in rows],
        }

    def summary(self) -> dict[str, Any]:
        report, today = self.report(), time.strftime("%Y-%m-%d")
        week = time.strftime("%Y-%m-%d", time.localtime(time.time() - 6 * 86400))
        rows = report["rows"]

        def by(key: str) -> dict[str, float]:
            out: dict[str, float] = {}
            for r in rows:
                name = _NAMES.get(r[key], r[key])
                out[name] = out.get(name, 0) + r["cost"]
            return {k: round(v, 4) for k, v in sorted(out.items(), key=lambda kv: -kv[1])}

        return {
            "dollars": {"today": round(sum(r["cost"] for r in rows if r["day"] == today), 4), "last 7 days": round(sum(r["cost"] for r in rows if r["day"] >= week), 4),
                        "last 30 days": round(sum(r["cost"] for r in rows), 4)},
            "last 30 days by model": by("model"), "last 30 days by work": by("work"), "counting since": report["since"],
            "note": "An estimate from public prices. The bills are with the companies whose keys are in Settings." + (" Some of it was on models whose price Eevee doesn't know, so the real total is higher." if report["unknown"] else ""),
        }

    def counted(self, **given: Any) -> "Counted":
        return Counted(self, **given)

    def close(self) -> None:
        self._db.close()


class Counted(Fitted):
    def __init__(self, spending: Spending, **given: Any):
        self._spending = spending
        super().__init__(**given)

    async def post(self, *given: Any, **named: Any) -> Any:
        reply = await super().post(*given, **named)
        if isinstance(reply, Message | BetaMessage):
            self._spending.claude(reply)
        return reply
