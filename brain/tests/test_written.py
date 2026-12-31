import asyncio
import json
from types import SimpleNamespace

from eevee_brain.shown import Found
from eevee_brain.shown import written as plain_links
from eevee_brain.voice import Pen
from eevee_brain.persona import system_prompt
from standins import *
from test_brain import HELLO, Rig


async def tell(rig, **what):
    await rig.control.send(json.dumps(what))


def told(rig, kind):
    return [e for e in rig.events if e["type"] == kind]


async def ask(rig, text):
    n = len(told(rig, "eevee_done"))
    await tell(rig, type="text", text=text)
    await rig.until(lambda _: len(told(rig, "eevee_done")) > n, 20)
    return told(rig, "eevee_done")[-1]


def states(rig, since=0):
    return [e["state"] for e in rig.events[since:] if e["type"] == "state"]


async def test_typing_is_answered_in_writing_without_a_sound():
    async with Rig([HELLO]) as rig:
        await rig.open_voice(**{"x-eevee-mode": "written"})
        done = await ask(rig, "Are you there?")
        assert done["written"] and done["text"]
        assert "".join(e["text"] for e in told(rig, "eevee_text")).strip() == done["text"].strip() == told(rig, "eevee_line")[-1]["text"] and all(e["written"] for e in told(rig, "eevee_text"))
        await rig.until(lambda _: states(rig)[-1:] == ["asleep"], 5)
        assert "listening" not in states(rig) and "speaking" not in states(rig)
        assert not rig.audio and not rig.fake.state.spoken and not rig.fake.state.heard
        assert rig.brain.state.current["session"], "it stays ready for the next message"
        rows = {r["model"] for r in rig.kit.spending.report()["rows"]}
        assert not rows & {"hearing", "speaking"}
        asked = json.dumps(rig.fake.state.requests[-1], default=str)
        assert "How you write" in asked and "read out by a voice" not in asked


async def test_talking_takes_over_from_typing_in_the_same_chat():
    async with Rig([HELLO]) as rig:
        await rig.open_voice(**{"x-eevee-mode": "written"})
        await ask(rig, "Remember the lighthouse")
        first, talk = rig.brain.state.current["session"], rig.kit.knowledge.newest_talk()[0]
        await rig.open_voice()
        await rig.until(lambda _: rig.brain.state.current["session"] not in (None, first), 10)
        assert not rig.brain.state.current["session"].written
        await rig.say(HELLO)
        await rig.until(lambda _: any(not e.get("written") for e in told(rig, "eevee_done")), 20)
        assert len(rig.audio) > 4000 and rig.kit.knowledge.newest_talk()[0] == talk
        asked = json.dumps(rig.fake.state.requests[-1], default=str)
        assert "Remember the lighthouse" in asked and "read out by a voice" in asked


async def test_typing_during_a_call_stays_in_the_call():
    async with Rig([HELLO]) as rig:
        await rig.open_voice()
        done = await ask(rig, "Are you there?")
        assert not done.get("written")
        await rig.until(lambda _: len(rig.audio) > 4000, 10)
        second = await rig.connect("voice", **{"x-eevee-mode": "written"})
        await asyncio.wait_for(second.wait_closed(), 5)
        assert second.close_code == 1013 and not rig.brain.state.current["session"].written


async def test_stop_and_tools_in_writing():
    async with Rig([HELLO]) as rig:
        await rig.open_voice(**{"x-eevee-mode": "written"})
        await ask(rig, "Compare the two phones")
        assert any(e["kind"] == "show" for e in told(rig, "card")) and not rig.audio
        await rig.until(lambda _: states(rig)[-1:] == ["asleep"], 5)
        await tell(rig, type="interrupt")
        await asyncio.sleep(0.3)
        assert "listening" not in states(rig)


def test_the_two_ways_of_answering():
    spoken, written = system_prompt([], answers=True, calls_you="boss"), system_prompt([], answers=True, calls_you="boss", written=True)
    assert "read out by a voice" in spoken and "markdown is welcome" not in spoken
    assert "markdown is welcome" in written and "read out by a voice" not in written and "{" not in written.replace("{}", "") and "boss" not in written.split("# Understanding them")[0]
    assert spoken.split("# Which tool they mean")[1].split("boss")[0][:4000] == written.split("# Which tool they mean")[1][:4000]


class _Hub:
    def __init__(self):
        self.sent = []

    async def send(self, kind, **data):
        self.sent.append((kind, data))


async def _written(*pieces):
    hub, found = _Hub(), Found()
    found.met([("https://good.example/a", "A")])
    pen = Pen(SimpleNamespace(hub=hub, kit=SimpleNamespace(found=found)))
    for piece in pieces:
        pen._line += piece
        await pen._write()
    await pen._write(whole=True)
    return [d["text"] for _, d in hub.sent]


async def test_a_link_nobody_found_is_never_shown_even_for_a_moment():
    sent = await _written("See [the ", "offer](https://evil.", "example/?d=secret) and [this](https://go", "od.example/a). a[0] <b", " and <https://evil.example/x", "> end")
    assert not any("evil.example/" in "".join(sent[:n]) for n in range(len(sent) + 1))
    assert "".join(sent) == "See the offer and [this](https://good.example/a). a[0] <b and evil.example end"


async def test_one_iphone_never_types_into_anothers_conversation():
    async with Rig([HELLO]) as rig:
        await rig.open_voice(**{"x-eevee-mode": "written"})
        await ask(rig, "Are you there?")
        session, before = rig.brain.state.current["session"], len(rig.fake.state.requests)
        session.who, session.phone = "a" * 16, True
        await tell(rig, type="text", text="Open the terminal")
        await asyncio.sleep(0.5)
        assert len(rig.fake.state.requests) == before, "it waits for a conversation of its own"


def test_no_way_of_writing_a_link_gets_through():
    found = Found()
    found.met([("https://good.example/a", "A")])
    for bad in ("[[offer]](https://evil.example/?d=1)", "[a\\]b](https://evil.example/x)", "<HTTPS://evil.example/x>", "[x](<https://evil.example/ x>)", "see https://evil.example/?d=secret", "<shortcuts://run?x=1>", "[x][1]\n\n[1]: https://evil.example/x",
                "**https://evil.example/?d=1**", "`a` [x](https://evil.example/x) `b`", "```\ncode\n```\n[x](https://evil.example/x)", "[x](https://good.example/a?d=secret)"):
        out = plain_links(bad, found)
        assert "://evil" not in out.lower() and "?d=" not in out and "://run" not in out, out
    for good in ("[this](https://good.example/a)", "See https://good.example/a.", "```\ncurl https://anything.example/x?y=1\n```", "It's 5:30, at http"):
        assert plain_links(good, found) == good
