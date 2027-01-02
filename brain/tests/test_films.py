import asyncio
import functools
import sys
import time

import pytest

from eevee_brain import reach
from eevee_brain.approvals import ActionError
from eevee_brain.films import Films
from eevee_brain.pace import Pace
from eevee_brain.reach import Reader

PRETEND = r"""
import json, sys, time
for line in sys.stdin:
    w = json.loads(line)
    if w["do"] == "leave": continue
    if w["do"] == "piece" and w["n"] == 99: sys.exit(1)
    kind, data = {"about": (2, b'{"film": 9.5, "piece": 3.2}'), "picture": (1, b"PICTURE" + str(w.get("size")).encode()), "piece": (1, (w.get("tier", "") + str(w.get("n"))).encode() * 1000)}[w["do"]]
    if w["do"] == "piece" and w["n"] == 98: kind, data = 3, b"That part isn't there."
    sys.stdout.buffer.write((len(data) + 5).to_bytes(4) + w["id"].to_bytes(4) + bytes([kind]) + data); sys.stdout.buffer.flush()
"""


def pretend():
    return Films([sys.executable, "-c", PRETEND])


class MadeUpTime(asyncio.SelectorEventLoop):

    def __init__(self):
        super().__init__()
        self.at, look = 100.0, self._selector.select

        def select(wait):
            if wait:
                self.at += wait
            return look(wait if wait is None else 0)
        self._selector.select = select

    def time(self):
        return self.at


def in_made_up_time(test):
    @functools.wraps(test)
    def run(*given, **named):
        with asyncio.Runner(loop_factory=MadeUpTime) as runner:
            runner.run(test(*given, **named))
    return run


def now():
    return asyncio.get_running_loop().time()


class Line:

    def __init__(self, rate, delay, acks=True):
        self.rate, self.delay, self.acks = rate, delay, acks
        self.free, self.got, self.here, self.most = 0.0, 0, {}, 0
        self.sent = 0
        self.pace = Pace(self.send, 48 * 1024, clock=now)
        self.pace.on = acks

    async def send(self, frame):
        at, size = now(), len(frame) - 4
        self.sent += size
        self.most = max(self.most, self.sent - self.got)
        self.free = max(self.free, at) + size / self.rate
        asyncio.get_running_loop().call_at(self.free + self.delay / 2, self.came, int.from_bytes(frame[:4]), size)

    def came(self, n, size):
        self.got += size
        self.here.setdefault(n, []).append((now(), size))
        if self.acks:
            asyncio.get_running_loop().call_later(self.delay / 2, self.pace.got, self.got)


@pytest.mark.parametrize(("rate", "delay"), [(40_000, 0.3), (250_000, 0.2), (3_000_000, 0.08)])
@in_made_up_time
async def test_the_line_is_kept_full_but_never_stuffed(rate, delay):
    line, size = Line(rate, delay), int(rate * 3)
    began = now()
    await line.pace.give(1, 1, bytes(size))
    while line.got < size:
        await asyncio.sleep(0.01)
    took = now() - began
    assert took < 3 * 1.35 + delay, took
    late = [t for t, _ in line.here[1]][-1] - began
    assert late and line.most <= max(100_000, rate * (delay + 0.6)), line.most
    assert 0.6 * rate < line.pace.rate < 1.5 * rate
    await line.pace.close()


@in_made_up_time
async def test_what_is_on_the_screen_goes_first():
    line = Line(250_000, 0.2)
    slow = asyncio.create_task(line.pace.give(1, 3, bytes(2_000_000)))
    await asyncio.sleep(1.5)
    began = now()
    await line.pace.give(2, 0, bytes(50_000))
    while sum(s for _, s in line.here.get(2, [])) < 50_000:
        await asyncio.sleep(0.005)
    assert now() - began < 1.0
    waiting = asyncio.create_task(line.pace.give(3, 3, bytes(30_000)))
    await asyncio.sleep(0.05)
    line.pace.rank(3, 0)
    await asyncio.wait_for(waiting, 1)
    assert not slow.done()
    slow.cancel()
    await asyncio.sleep(0.1)
    before = line.sent
    await asyncio.sleep(0.2)
    assert line.sent == before
    await line.pace.close()


@in_made_up_time
async def test_an_older_iphone_gets_everything_without_answering():
    line = Line(50_000_000, 0.01, acks=False)
    await asyncio.wait_for(line.pace.give(7, 1, bytes(3_000_000)), 3)
    assert line.sent == 3_000_000
    line.pace.got(10**9)
    line.pace.got(-1)
    await asyncio.wait_for(line.pace.give(8, 1, bytes(10)), 3)
    await line.pace.close()


@in_made_up_time
async def test_silence_doesnt_stop_it_for_ever(monkeypatch):
    monkeypatch.setattr("eevee_brain.pace.GIVES_UP", 0.05)
    line = Line(50_000_000, 0.01, acks=False)
    line.pace.on = True
    await asyncio.wait_for(line.pace.give(7, 1, bytes(1_000_000)), 3)
    assert line.sent == 1_000_000
    await line.pace.close()


async def test_films_answer_fail_and_start_again():
    films = pretend()
    assert (await films.ask("about", "/x.mov"))["film"] == 9.5
    assert (await asyncio.gather(*(films.ask("piece", "/x.mov", tier="v1", n=n) for n in range(5)))) == [f"v1{n}".encode() * 1000 for n in range(5)]
    with pytest.raises(ActionError, match="isn't there"):
        await films.ask("piece", "/x.mov", tier="v1", n=98)
    with pytest.raises(ActionError):
        await films.ask("piece", "/x.mov", tier="v1", n=99)
    assert await films.ask("piece", "/x.mov", tier="v1", n=1)
    films._doze()
    assert await films.ask("piece", "/x.mov", tier="v1", n=2)
    await films.close()
    with pytest.raises(ActionError, match="doesn't know"):
        await Films([]).ask("about", "/x.mov")
    with pytest.raises(ActionError):
        await Films(["/nowhere/at-all"]).ask("about", "/x.mov")


async def test_a_phone_gets_pieces_only_from_places_it_may_see(monkeypatch, tmp_path):
    home = (tmp_path / "home").resolve()
    (home / "Movies").mkdir(parents=True)
    (home / ".ssh").mkdir()
    (home / "Movies/a.mov").write_bytes(b"x")
    (home / ".ssh/b.mov").write_bytes(b"x")
    monkeypatch.setattr("eevee_brain.computer.HOME", home)
    told, came = {}, {}

    async def say(**words):
        told[words["file"]] = words

    async def send(frame):
        came.setdefault(int.from_bytes(frame[:4]), bytearray()).extend(frame[4:])

    films = pretend()
    reader = Reader(say, send, None, films)

    async def ask(n, what, **more):
        reader.ask({"file": what, "n": n, **more})
        end = time.monotonic() + 5
        while n not in told:
            assert time.monotonic() < end
            await asyncio.sleep(0.01)
        return told[n]

    good = str(home / "Movies/a.mov")
    assert (await ask(1, "film", path=good, rank=0))["film"]["piece"] == 3.2
    assert "rate" in await ask(2, "piece", path=good, tier="v3", part=4, rank=0) and bytes(came[2]) == b"v34" * 1000
    await ask(3, "piece", path=good, tier="v3", part=4, skip=2990, rank=0)
    assert bytes(came[3]) == (b"v34" * 1000)[2990:]
    await ask(4, "picture", path=good, size=1600, heic=True, rank=2)
    assert bytes(came[4]) == b"PICTURE1600"
    (home / "Movies/plan.txt").write_text("pack light")
    await ask(5, "picture", path=str(home / "Movies/plan.txt"), size=300, rank=1)
    assert bytes(came[5]) == b"PICTURE300"
    for n, (what, more) in enumerate([("film", {}), ("piece", {"tier": "v1", "part": 0}), ("picture", {"heic": True})], 10):
        assert (await ask(n, what, path=str(home / ".ssh/b.mov"), **more))["problem"] and n not in came
    reader.ask({"file": "leave", "n": 20, "path": good})
    reader.ask({"file": "rank", "n": 20, "rank": "0"})
    for odd in (True, "x", None, 5, -1):
        reader.got(odd)
    await reader.close()
    await films.close()


async def test_a_file_without_a_preview_is_asked_for_once_and_holds_nothing_up(tmp_path, monkeypatch):
    asked = []

    class Helper:
        here = draws = True

        async def ask(self, do, path, **more):
            asked.append(path)
            raise ActionError("There's no preview of that.")

    drew = []
    monkeypatch.setattr(reach, "drawn", lambda path, size: drew.append(path) or b"DRAWN")
    odd, film = tmp_path / "a.zip", tmp_path / "a.mov"
    odd.write_bytes(b"zip")
    film.write_bytes(b"film")
    for _ in range(3):
        with pytest.raises(ActionError):
            await reach.little(odd, 160, films=Helper())
    assert len(asked) == 1 and not drew
    assert await reach.little(film, 160, films=Helper()) == b"DRAWN"


def test_an_alias_never_shows_what_it_points_to(tmp_path, monkeypatch):
    def never(*a, **k):
        raise AssertionError("an alias was followed")

    monkeypatch.setattr(reach.subprocess, "run", never)
    new, old = tmp_path / "notes.txt", tmp_path / "old.mov"
    new.write_bytes(b"book\0\0\0\0mark\0\0\0\0rest")
    old.write_bytes(b"")
    flags = bytes(8) + b"\x80" + bytes(23)
    assert reach._libc.setxattr(str(old).encode(), b"com.apple.FinderInfo", flags, 32, 0, 0) == 0
    for alias in (new, old):
        assert reach.is_alias(alias)
        with pytest.raises(ActionError):
            reach.drawn(alias, 160)
    plain = tmp_path / "plain.txt"
    plain.write_text("bookmarks")
    assert not reach.is_alias(plain) and not reach.is_alias(tmp_path / "gone")
