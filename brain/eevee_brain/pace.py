import asyncio
import time
from collections import deque
from collections.abc import Awaitable, Callable
from dataclasses import dataclass, field

LEAST, MOST = 16 * 1024, 4 * 1024 * 1024
FIRST = 96 * 1024
QUEUE = 0.25
FORGETS = 20.0
GIVES_UP = 30.0
SMALL = 64 * 1024


@dataclass
class _Load:
    n: int
    rank: int
    order: int
    data: bytes
    at: int = 0
    done: asyncio.Event = field(default_factory=asyncio.Event)
    failed: BaseException | None = None


@dataclass
class _Mark:
    end: int
    sent: float
    got: int
    got_at: float
    idle: bool


class Pace:

    def __init__(self, send: Callable[[bytes], Awaitable[None]], piece: int, clock: Callable[[], float] = time.monotonic):
        self._send, self._piece, self._now = send, piece, clock
        self.on = False
        self.rate = 0.0
        self._sent = self._got = 0
        self._got_at = 0.0
        self._marks: deque[_Mark] = deque()
        self._rates: deque[float] = deque(maxlen=10)
        self._trips: deque[tuple[float, float]] = deque()
        self._loads: list[_Load] = []
        self._order = 0
        self._more = asyncio.Event()
        self._running: asyncio.Task | None = None

    @property
    def low(self) -> float:
        return min((t for _, t in self._trips), default=0.0)

    @property
    def window(self) -> int:
        if not self.rate:
            return FIRST
        return int(max(LEAST, min(MOST, self.rate * min(1.2, self.low + QUEUE) + 2 * self.piece)))

    @property
    def piece(self) -> int:
        return self._piece if not self.rate or self.rate > 250_000 else self._piece // 3 if self.rate > 60_000 else self._piece // 6

    def got(self, total: int) -> None:
        if not self._got <= total <= self._sent:
            return
        self.on = True
        if total == self._got:
            return
        now, last = self._now(), None
        self._got = total
        while self._marks and self._marks[0].end <= total:
            last = self._marks.popleft()
        if last:
            trip = max(0.001, now - last.sent)
            self._trips.append((now, trip))
            while len(self._trips) > 1 and self._trips[0][0] < now - FORGETS:
                self._trips.popleft()
            rate = (total - last.got) / max(0.001, now - last.got_at)
            if not last.idle or rate > self.rate:
                self._rates.append(rate)
                self.rate = max(self._rates)
        self._got_at = now
        self._more.set()

    def rank(self, n: int, rank: int) -> None:
        for load in self._loads:
            if load.n == n:
                load.rank = rank
        self._more.set()

    async def give(self, n: int, rank: int, data: bytes) -> None:
        if not data:
            return
        self._order += 1
        load = _Load(n, rank, self._order, data)
        self._loads.append(load)
        self._more.set()
        if self._running is None or self._running.done():
            self._running = asyncio.create_task(self._run())
        try:
            await load.done.wait()
        finally:
            if load in self._loads:
                self._loads.remove(load)
        if load.failed:
            raise load.failed

    async def _run(self) -> None:
        while self._loads:
            self._more.clear()
            if self.on and self._sent - self._got + self.piece > self.window and self._sent > self._got:
                try:
                    await asyncio.wait_for(self._more.wait(), GIVES_UP)
                except TimeoutError:
                    self._got = self._sent
                    self._marks.clear()
                continue
            load = min(self._loads, key=lambda one: (one.rank, (len(one.data) - one.at) // SMALL, one.order))
            part = load.data[load.at : load.at + self.piece]
            load.at += len(part)
            over = load.at >= len(load.data)
            if over:
                self._loads.remove(load)
            now = self._now()
            if self._sent == self._got:
                self._got_at = now
            self._sent += len(part)
            self._marks.append(_Mark(self._sent, now, self._got, self._got_at, not self._loads))
            if not self.on and len(self._marks) > 1000:
                self._marks.popleft()
            try:
                await self._send(load.n.to_bytes(4) + part)
            except Exception as e:
                load.failed = e
                over = True
                if load in self._loads:
                    self._loads.remove(load)
            if over:
                load.done.set()

    async def close(self) -> None:
        if self._running:
            self._running.cancel()
            await asyncio.gather(self._running, return_exceptions=True)
