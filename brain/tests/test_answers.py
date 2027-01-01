import asyncio
import time

import pytest

from eevee_brain import answers
from eevee_brain.answers import CALLED, DONE, clean_name, line
from eevee_brain.persona import alone_prompt, system_prompt
from test_brain import Rig

WOKEN = {"X-Eevee-Woke": "yes"}


def lines(which, name="boss"):
    return {one.format(f", {name}" if name else "") for one in which}


async def said_aside(rig, which, secs=6, name="boss"):
    end = time.monotonic() + secs
    while time.monotonic() < end:
        if found := [t for t in rig.fake.state.spoken if t in lines(which, name)]:
            return found
        await asyncio.sleep(0.03)
    raise AssertionError(f"said only {rig.fake.state.spoken}")


def test_the_words():
    assert [clean_name(x) for x in ("boss", " Mr. O'Neil ", "<b>{0}", "", "அண்ணா")] == ["boss", "Mr O'Neil", "b", "", "அண்ணா"]
    many = [line(CALLED, "boss") for _ in range(40)]
    assert set(many) == lines(CALLED) and all(a != b for a, b in zip(many, many[1:]))
    assert line(DONE, "") in lines(DONE, "")


def test_what_it_is_told():
    aloud, silent = system_prompt([], answers=True, calls_you="boss"), system_prompt([], answers=False, calls_you="boss")
    assert "say so in two to five words" in aloud and "It's open, boss." in aloud and "without a word: no" not in aloud
    assert "without a word" in silent and "It's open, boss." not in silent and "{doing}" not in aloud + silent
    assert "two to five words" in alone_prompt("", [], True, "boss") and "two to five words" not in alone_prompt("", [])


async def test_it_answers_to_its_name():
    async with Rig(["Eevee."], idle=8) as rig:
        await rig.open_voice(**WOKEN)
        saying = asyncio.create_task(rig.say("Eevee.", tail=4))
        heard = await rig.until(lambda e: e["type"] == "user_text")
        await said_aside(rig, CALLED)
        while not rig.audio_at:
            await asyncio.sleep(0.01)
        print("answered", round(rig.audio_at - heard["at"], 2), "s after its name was heard")
        assert rig.audio_at - heard["at"] < 3
        await saying
        await asyncio.sleep(3)
        assert len([t for t in rig.fake.state.spoken if t in lines(CALLED)]) == 1
        assert rig.fake.state.requests == [] and len(rig.audio) > 10_000
        assert [e["text"] for e in rig.events if e["type"] == "eevee_text"] == [t for t in rig.fake.state.spoken if t in lines(CALLED)]


async def test_it_lets_a_question_come_straight_after_its_name():
    async with Rig(["Eevee, what's the weather in Tokyo?"], idle=8) as rig:
        await rig.open_voice(**WOKEN)
        await rig.say("Eevee, what's the weather in Tokyo?")
        await rig.until(lambda e: e["type"] == "eevee_done" and "Tokyo" in e["text"])
        assert not set(rig.fake.state.spoken) & (lines(CALLED) | lines(DONE))


async def test_it_can_be_told_to_stay_quiet():
    async with Rig(["Eevee."], idle=5, answers=False) as rig:
        await rig.open_voice(**WOKEN)
        await rig.say("Eevee.", tail=3)
        assert rig.fake.state.spoken == [] and not rig.audio


async def test_it_says_when_something_is_done(monkeypatch):
    monkeypatch.setattr(answers, "AFTER_WORK", 0.3)
    async with Rig(["Eevee, open chat."], idle=8, calls_you="chief") as rig:
        await rig.open_voice(**WOKEN)
        await rig.say("Eevee, open chat.")
        await rig.until(lambda e: e["type"] == "open_eevee")
        async with asyncio.timeout(15):
            while not set(rig.fake.state.spoken) - lines(CALLED, "chief"):
                await asyncio.sleep(0.05)


@pytest.mark.parametrize("did,failed,said", [(["open_app"], False, True), (["play_music"], False, False), (["open_app"], True, False)])
async def test_done_is_said_only_when_it_is(monkeypatch, did, failed, said):
    monkeypatch.setattr(answers, "AFTER_WORK", 0.01)
    told = []

    class Quiet:
        going = waiting = False

    class Session:
        written = False
        config = type("C", (), {"answers": True, "calls_you": "boss"})
        kit = type("K", (), {"aloud": True, "work": Quiet, "approvals": Quiet})
        bot_speaking, pieces = False, []

        async def aside(self, text):
            told.append(text)

    a = answers.Answers(Session())
    a.turn()
    a.begins()
    a.ended(did[0], {"error": "no"} if failed else {"opened": "x"})
    await asyncio.sleep(0.05)
    assert bool(told) is said
    a.turn()
    a.begins()
    a.ended("open_app", {})
    a.thinks(True)
    a.says()
    a.thinks(False)
    await asyncio.sleep(0.05)
    assert len(told) == said
