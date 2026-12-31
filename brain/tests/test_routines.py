import asyncio
import json
import time
from datetime import datetime

import pytest

from eevee_brain import routines
from eevee_brain.approvals import ActionError
from eevee_brain.routines import MAY, Routines, clean, grace, next_after, ordered, said
from test_brain import HELLO, Rig

EVERY = {"kind": "days", "days": [0, 1, 2, 3, 4, 5, 6], "at": "08:00"}


def at(text):
    return datetime.strptime(text, "%Y-%m-%d %H:%M").timestamp()


def made(**more):
    return {"name": "Morning", "what": "Tell me my calendar.", "when": EVERY, **more}


def test_when_it_runs_next():
    friday = {"kind": "days", "days": [4], "at": "17:00"}
    assert next_after(EVERY, at("2026-12-31 07:59")) == at("2026-12-31 08:00")
    assert next_after(EVERY, at("2026-12-31 08:00")) == at("2027-01-01 08:00")
    assert next_after(friday, at("2027-01-01 17:00")) == at("2027-01-08 17:00")
    hours = {"kind": "hours", "every": 3, "at": "09:30"}
    assert [next_after(hours, at(f"2026-12-31 {t}")) for t in ("06:00", "09:30", "21:29", "21:30")] == [at(f"2026-12-31 {t}") for t in ("09:30", "12:30", "21:30")] + [at("2027-01-01 09:30")]
    once = {"kind": "once", "date": "2027-01-02", "at": "10:00"}
    assert next_after(once, at("2027-01-02 09:59")) == at("2027-01-02 10:00") and next_after(once, at("2027-01-02 10:00")) is None
    month = {"kind": "month", "day": 31, "at": "09:00"}
    assert [next_after(month, at(f"{t} 09:00")) for t in ("2027-01-30", "2027-01-31", "2027-02-28")] == [at("2027-01-31 09:00"), at("2027-02-28 09:00"), at("2027-03-31 09:00")]
    assert grace(EVERY) == 6 * 3600 and grace(hours) == 5400


def test_how_it_is_said():
    for when, words in ((EVERY, "Every day at 8:00 AM"), ({**EVERY, "days": [0, 1, 2, 3, 4]}, "Weekdays at 8:00 AM"), ({**EVERY, "days": [0, 2, 4]}, "Mondays, Wednesdays and Fridays at 8:00 AM"),
                        ({**EVERY, "days": [6], "at": "18:05"}, "Sundays at 6:05 PM"), ({"kind": "hours", "every": 1, "at": "00:00"}, "Every hour from 12:00 AM"),
                        ({"kind": "month", "day": 22, "at": "09:00"}, "Every month on the 22nd at 9:00 AM"), ({"kind": "month", "day": 11, "at": "09:00"}, "Every month on the 11th at 9:00 AM"),
                        ({"kind": "once", "date": "2027-01-02", "at": "10:00"}, "Once, on Saturday 2 January at 10:00 AM")):
        assert said(when) == words


@pytest.mark.parametrize("wrong", [{"what": " "}, {"when": {}}, {"when": {**EVERY, "at": "25:00"}}, {"when": {**EVERY, "days": []}}, {"when": {"kind": "hours", "every": 0, "at": "08:00"}},
                                   {"when": {"kind": "once", "date": "soon", "at": "08:00"}}, {"when": {**EVERY, "days": ["0"]}}])
def test_only_whole_routines_are_kept(wrong):
    with pytest.raises(ActionError):
        clean(made(**wrong))


def test_only_an_order_makes_one():
    assert all(ordered(t) for t in ("Every morning tell me my email", "at 8 read my calendar", "do that on fridays", "8", "make a routine"))
    assert not any(ordered(t) for t in ("What does this email say?", "read it to me", "summarise the page"))


def test_it_may_never_run_commands():
    assert not MAY & {"do_on_mac", "do_on_computer", "use_app", "routine", "remember", "start_job", "close_app", "delete_events", "unsend_message"}


class Quiet:
    def __init__(self):
        self.sent = []

    async def send(self, type_, **data):
        self.sent.append((type_, data))

    async def card(self, id_, kind, **data):
        self.sent.append(("card", data))


async def test_a_sleeping_mac_catches_up_once(tmp_path):
    now, ran = [at("2026-12-31 07:00")], []
    r = Routines(Quiet(), tmp_path, None, lambda: False, lambda: now[0])

    async def do(one, asked):
        ran.append(one["name"])

    r._do = do
    await r.save(made())
    await r.save(made(name="Once", when={"kind": "once", "date": "2026-12-31", "at": "09:00"}))
    await r.look()
    assert ran == []
    now[0] = at("2026-12-31 10:30")
    await r.look()
    await asyncio.sleep(0)
    await r.look()
    await asyncio.sleep(0)
    assert sorted(ran) == ["Morning", "Once"]
    morning, once = r.shown()
    assert morning["next"] == at("2027-01-01 08:00") and not once["on"] and once["next"] is None
    now[0] = at("2027-01-03 20:00")
    await r.look()
    assert len(ran) == 2 and r.shown()[0]["runs"][0]["how"] == "missed" and r.shown()[0]["next"] == at("2027-01-04 08:00")
    again = Routines(Quiet(), tmp_path, None, lambda: False, lambda: now[0])
    assert again.shown() == r.shown() and (tmp_path / "routines.json").stat().st_mode & 0o777 == 0o600
    (tmp_path / "routines.json").write_text("[{\"id\": 1}, 5")
    assert Routines(Quiet(), tmp_path, None, lambda: False).shown() == []


async def test_a_routine_reads_and_tells_but_only_proposes(monkeypatch):
    monkeypatch.setattr(routines, "LOOKS", 0.05)
    async with Rig([HELLO], mail=("me@gmail.com", "pw")) as rig:
        async def answers():
            seen = set()
            while True:
                for e in list(rig.events):
                    if e.get("id") not in seen and e["type"] in ("calendar", "news_state"):
                        seen.add(e["id"])
                        await rig.control.send(json.dumps({"type": "answer", "id": e["id"], **({"state": "free"} if e["type"] == "news_state" else {"events": [{"title": "Tea", "start": "16:00"}]})}))
                await asyncio.sleep(0.01)

        helping = asyncio.create_task(answers())
        await rig.control.send(json.dumps({"type": "routine_save", "routine": made()}))
        listed = await rig.until(lambda e: e["type"] == "routines" and e["items"])
        await rig.control.send(json.dumps({"type": "routine_run", "id": listed["items"][0]["id"]}))
        done = await rig.until(lambda e: e["type"] == "routines" and e["items"] and e["items"][0]["runs"])
        run = done["items"][0]["runs"][0]
        assert run["how"] == "done" and run["line"] == "You have tea at four." and "4 PM" in run["body"] and not done["items"][0]["running"]
        told = await rig.until(lambda e: e["type"] == "news")
        assert told["line"] == "You have tea at four." and told["audio"]
        first, second = rig.fake.state.routine[:2]
        assert {t["name"] for t in first["tools"]} <= MAY and "see_calendar" in {t["name"] for t in first["tools"]}
        results = json.dumps(second["messages"][-1])
        assert "Tea" in results and "no such tool" in results
        assert [e["data"]["status"] for e in rig.events if e["type"] == "card" and e["kind"] == "approval"] == ["waiting"]
        await rig.control.send(json.dumps({"type": "routine_save", "routine": made(what="Speak up only if it rains.", name="Rain")}))
        await rig.until(lambda e: e["type"] == "routines" and len(e["items"]) == 2)
        await rig.kit.routines.look()
        await rig.control.send(json.dumps({"type": "routine_save", "routine": made(when={})}))
        await rig.until(lambda e: e["type"] == "routines" and e.get("problem"))
        await rig.control.send(json.dumps({"type": "routine_remove", "id": listed["items"][0]["id"]}))
        await rig.until(lambda e: e["type"] == "routines" and [r["name"] for r in e["items"]] == ["Rain"])
        helping.cancel()


async def test_a_quiet_one_and_one_that_fails(monkeypatch, tmp_path):
    monkeypatch.setattr(routines, "WAITS", (0.01,))
    async with Rig([HELLO]) as rig:
        r = rig.kit.routines
        quiet = await r.save(made(name="Rain", what="Speak up only if it rains."))
        bad = await r.save(made(name="Bad", what="broken"))
        for one in (quiet, bad):
            r._start(one)
        end = time.monotonic() + 15
        while not (quiet["runs"] and bad["runs"]):
            assert time.monotonic() < end
            await asyncio.sleep(0.02)
        assert quiet["runs"][0]["how"] == "quiet" and bad["runs"][0]["how"] == "failed"
        await rig.until(lambda e: e["type"] == "card")
        cards = [e["data"] for e in rig.events if e["type"] == "card"]
        assert [c["title"] for c in cards] == ["Bad"] and cards[0]["status"] == "failed"


async def test_it_is_made_by_asking():
    async with Rig([HELLO]) as rig:
        await rig.open_voice()
        await rig.control.send(json.dumps({"type": "text", "text": "Every morning at 8 tell me my calendar"}))
        made_ = await rig.until(lambda e: e["type"] == "routines" and e["items"])
        assert made_["items"][0]["said"] == "Every day at 8:00 AM" and made_["items"][0]["on"]


async def test_words_become_a_routine_to_check():
    async with Rig([HELLO]) as rig:
        await rig.control.send(json.dumps({"type": "routine_draft", "text": "every friday at 5 sum up my week"}))
        got = await rig.until(lambda e: e["type"] == "routine_drafted")
        assert got["routine"]["when"] == {"kind": "days", "days": [4], "at": "17:00"} and got["routine"]["name"] == "Week summary"
        assert rig.kit.routines.shown() == []
        for bad in ("unclear", " "):
            rig.events.clear()
            await rig.control.send(json.dumps({"type": "routine_draft", "text": bad}))
            assert (await rig.until(lambda e: e["type"] == "routine_drafted"))["problem"]


async def test_results_are_unread_until_seen_and_can_be_talked_about():
    async with Rig([HELLO]) as rig:
        r = rig.kit.routines
        one = await r.save(made(name="Tea", what="Say something.", aloud=False))
        r._start(one)
        end = time.monotonic() + 10
        while not one["runs"]:
            assert time.monotonic() < end
            await asyncio.sleep(0.02)
        assert not one["runs"][0]["seen"]
        await rig.control.send(json.dumps({"type": "routine_talk", "id": one["id"], "at": one["runs"][0]["at"]}))
        talk = (await rig.until(lambda e: e["type"] == "routine_talk"))["talk"]
        assert "tea at four" in rig.kit.knowledge.talk(talk)[0]["text"]
        await rig.control.send(json.dumps({"type": "routine_seen", "id": one["id"]}))
        await rig.until(lambda e: e["type"] == "routines" and e["items"] and e["items"][0]["runs"] and e["items"][0]["runs"][0]["seen"])


async def test_one_that_nobody_reads_stops_itself(monkeypatch):
    monkeypatch.setattr(routines, "UNSEEN", 3)
    async with Rig([HELLO]) as rig:
        r = rig.kit.routines
        one = await r.save(made(what="Say something.", aloud=False))
        for n in range(3):
            assert one["on"]
            await r._do(one, False)
        assert not one["on"] and one["next"] is None and "weren't read" in one["why"]
        await r.turn(one["id"], True)
        assert one["on"] and "why" not in one
