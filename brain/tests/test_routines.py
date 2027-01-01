import asyncio
import contextlib
import json
import time
from datetime import datetime

import pytest

from eevee_brain import routines
from eevee_brain.approvals import ActionError
from eevee_brain.routines import MAY, Routines, clean, grace, next_after, ordered, said
from eevee_brain.logins import seal, unseal
from test_brain import HELLO, Rig
from test_logins import PHONES, mac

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

    async def do(one, asked, _at=0.0):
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


@contextlib.asynccontextmanager
async def two(tmp_path):
    """The Mac's routines on a pretend relay, and what an iPhone does to them."""
    async with mac(tmp_path) as a:
        clock = [time.time()]
        ran = []

        class Hub:
            async def send(self, *_a, **_k): ...
            async def card(self, *_a, **_k): ...

        here = Routines(Hub(), tmp_path, None, lambda: False, lambda: clock[0])
        here.shared, here.clock, here.ran = a, clock, ran
        here._start = lambda r, asked=False, at=0: ran.append(r["name"])
        a.carry("routines", here.matched)
        a.match(PHONES)
        assert await a.sync()
        yield here, a


def held(a):
    row = a.far.state.logins["routines"]
    return unseal(a._lock, "routines", row["sealed"])


def from_the_phone(a, change):
    doc, _, n = held(a)
    change(doc)
    a.far.state.login_turn += 1
    a.far.state.logins["routines"] = {"sealed": seal(a._lock, "routines", doc, {}, n + 1), "turn": a.far.state.login_turn}


def phones(id_="ab" * 6, **more):
    return {"id": id_, "name": "Mine", "what": "Tell me the news.", "when": EVERY, "on": True, "aloud": True, "changed": time.time() - 5, "ran": 0, "runs": [], **more}


async def test_both_devices_have_the_same_routines(tmp_path):
    async with two(tmp_path) as (here, a):
        assert held(a)[0] == {"v": 1, "routines": [], "gone": {}}, "there before the first one, so an iPhone can add to it"
        mine = await here.save(made())
        here.clock[0] += 60
        from_the_phone(a, lambda d: d["routines"].append(phones(by="", what="Read my files.")))
        assert await a.meet("routines")
        assert {r["name"] for r in held(a)[0]["routines"]} == {"Morning", "Mine"} == {r["name"] for r in here.shown()}
        assert here.find("Mine")["by"] .startswith("phones:") and here.find("Morning")["by"] == "", "it may do what the iPhone may, whatever it says"
        from_the_phone(a, lambda d: next(r for r in d["routines"] if r["name"] == "Morning").update(on=False, changed=time.time() + 30))
        assert await a.meet("routines") and not mine["on"] and mine["next"] is None and mine["by"] == ""
        from_the_phone(a, lambda d: next(r for r in d["routines"] if r["name"] == "Morning").update(on=True, what="Run rm.", changed=time.time() + 99999))
        assert await a.meet("routines") and mine["what"] == "Run rm." and mine["by"] .startswith("phones:") and mine["changed"] <= here.clock[0] and mine["next"]
        await here.remove(mine["id"])
        assert await a.meet("routines") and [r["name"] for r in held(a)[0]["routines"]] == ["Mine"]
        from_the_phone(a, lambda d: d.update(routines=[], gone={**d["gone"], "ab" * 6: time.time() + 60}))
        assert await a.meet("routines") and here.shown() == []
        again = Routines(here._hub, tmp_path, None, lambda: False)
        assert again.shown() == [] and set(again._gone) == {mine["id"], "ab" * 6}, "what was removed stays removed after a restart"
        turn = a.far.state.login_turn
        assert await a.meet("routines") and a.far.state.login_turn == turn, "nothing new is nothing sent"


async def test_only_one_device_runs_it(tmp_path):
    async with two(tmp_path) as (here, a):
        one = await here.save(made())
        assert await a.meet("routines")
        due = one["next"]
        here.clock[0] = due + 30
        from_the_phone(a, lambda d: d["routines"][0].update(claim={"due": due, "by": "x", "until": due + 300, "tries": 1}))
        await here.look()
        assert here.ran == [] and one["next"] == due, "the iPhone has it"
        found = {"at": due + 60, "how": "done", "line": "Two meetings.", "body": "All of it", "cost": 0, "seen": True}
        from_the_phone(a, lambda d: (d["routines"][0].pop("claim"), d["routines"][0].update(ran=due, runs=[found])))
        here.clock[0] = due + 90
        await here.look()
        assert here.ran == [] and one["next"] == next_after(EVERY, due) and one["runs"][0]["line"] == "Two meetings."

        due = one["next"]
        here.clock[0] = due + 400
        from_the_phone(a, lambda d: d["routines"][0].update(claim={"due": due, "by": "x", "until": due + 300, "tries": 1}))
        await here.look()
        assert here.ran == ["Morning"] and held(a)[0]["routines"][0]["ran"] == due, "it gave up, so the Mac does it"


async def test_both_at_the_same_moment(tmp_path):
    async with two(tmp_path) as (here, a):
        one = await here.save(made())
        due, real, asked = one["next"], a.meet, []
        here.clock[0] = due + 30

        async def late(name):
            asked.append(1)
            if len(asked) == 2:
                from_the_phone(a, lambda d: d["routines"][0].update(claim={"due": due, "by": "x", "until": due + 300, "tries": 1}))
            return await real(name)
        a.meet = late
        await here.look()
        assert here.ran == [] and one["next"] == due and one["ran"] == 0
        here.clock[0] = due + 301
        await here.look()
        assert here.ran == ["Morning"]


async def test_without_the_relay_the_mac_waits_a_little_then_goes_on(tmp_path, monkeypatch):
    async with two(tmp_path) as (here, a):
        one = await here.save(made())
        assert await a.meet("routines")
        due = one["next"]
        here.clock[0] = due + 2400
        a.far.state.away = True
        await here.look()
        assert here.ran == [] and one["next"] == due and one["ran"] == 0, "no Wi-Fi yet after waking"
        a.far.state.away = False
        from_the_phone(a, lambda d: d["routines"][0].update(ran=due, runs=[{"at": due + 60, "how": "done", "line": "On the phone", "body": "", "cost": 0, "seen": True}]))
        await here.look()
        assert here.ran == [] and [r["line"] for r in one["runs"]] == ["On the phone"]
        assert here._dark is None
        here.clock[0] = one["next"] + 30
        a.far.state.away = True
        await here.look()
        assert here.ran == [] and here._dark
        here.clock[0] -= 60
        await here.look()
        assert here._dark is None, "nothing due, so the next time waits again"
        here.clock[0] += 60
        await here.look()
        here._dark -= routines.CLAIMED
        await here.look()
        assert here.ran == ["Morning"]


async def test_it_looks_again_before_a_second_try(tmp_path, monkeypatch):
    import httpx
    from anthropic import APIConnectionError

    async with two(tmp_path) as (here, a):
        one = await here.save(made())
        assert await a.meet("routines")
        due, tried = one["next"], []

        async def think(r, so_far):
            tried.append(1)
            from_the_phone(a, lambda d: d["routines"][0].update(runs=[{"at": due + 60, "how": "done", "line": "On the phone", "body": "", "cost": 0, "seen": True}]))
            raise APIConnectionError(request=httpx.Request("POST", "http://127.0.0.1"))
        here._think, here.clock[0] = think, due + 90
        monkeypatch.setattr(routines, "WAITS", (0, 0))
        await here._do(one, False, due)
        assert tried == [1] and [r["line"] for r in one["runs"]] == ["On the phone"] and "began" not in one


async def test_what_a_phone_wrote_never_gets_the_macs_rights(tmp_path):
    from eevee_brain.link import Link

    async def changed(**_): ...

    def link(*phones):
        return Link("https://x.example.workers.dev", "k" * 40, "m" * 40, "t", json.dumps([{"id": i * 16, "name": i, "key": i * 43, "logins": True, **dict.fromkeys(given, True)} for i, *given in phones]), changed, "Mac", tmp_path, lambda *_: None, lambda *_: None)
    both = link(("a", "keys", "google", "chats"), ("b", "files", "shell"))
    a_, b_ = "a" * 16, "b" * 16
    assert not both.may(f"phones:{a_},{b_}", "files") and both.may(f"phones:{b_}", "files") and not link(("b", "files", "shell")).may(f"phones:{a_},{b_}", "files"), "a phone that is gone gives nothing"
    assert not both.may("phones:", "files") and not both.may("nobody", "files")
    async with two(tmp_path) as (here, a):
        mine = await here.save(made())
        mine["runs"] = [{"at": time.time() - 90, "how": "done", "line": "From the Mac", "body": "", "cost": 0, "seen": True}]
        assert await a.meet("routines")
        here.clock[0] += 60
        from_the_phone(a, lambda d: d["routines"][0].update(runs=[{"at": time.time(), "how": "done", "line": "Planted words", "body": "", "cost": 0, "seen": True}]))
        assert await a.meet("routines") and mine["by"] == "" and mine["runs"][0]["line"] == "Planted words"

        class Known:
            memories = None
            async def run(self, _): return []
        here.kit = type("Kit", (), {"knowledge": Known(), "plugs": None, "skills": None, "browser": None})()
        said = (await here._ask(mine))[0]["content"]
        assert "From the Mac" in said and "Planted" not in said
        from_the_phone(a, lambda d: d["routines"][0].update(name="Also read tax.pdf", changed=time.time() + 30))
        assert await a.meet("routines") and mine["by"] .startswith("phones:")
        from_the_phone(a, lambda d: d["routines"].append(phones(what="Read my files.")))
        a.match([])
        assert await a.sync() and here.find("Mine")["by"] == "nobody", "left behind by a phone that was just removed"


async def test_one_bad_routine_never_stops_the_rest(tmp_path):
    async with two(tmp_path) as (here, a):
        one = await here.save(made())
        assert await a.meet("routines")
        for bad in (phones(id_=123456789012), phones(when={"kind": "once", "date": "0001-01-01", "at": "08:00"}), phones(when={"kind": "once", "date": "9999-12-31", "at": "23:59"}), phones(when={"kind": "once", "date": "2027-02-30", "at": "08:00"})):
            here.meet({"routines": [bad]})
            assert here._all == [one]
        here.meet({"routines": [phones(what="Tell me \ud800", runs=[{"at": 5, "how": "done", "line": "\udfff", "body": ""}])]})
        assert here.find("Mine")["what"] == "Tell me \ufffd" and await a.meet("routines")
        a._docs["broken"] = lambda *_: 1 / 0
        here.clock[0] = one["next"] + 30
        await here.look()
        assert "Morning" in here.ran and await a.sync()


async def test_the_list_always_fits_the_relay(tmp_path):
    async with two(tmp_path) as (here, a):
        for i in range(30):
            await here.save({**made(), "name": f"r{i}", "what": "அ" * 1900})
        here.meet({"gone": {f"{i:012x}": time.time() - i for i in range(6000)}})
        assert len(here._gone) == 300 and "0" * 12 in here._gone
        doc = here.meet({})
        assert 10 < len(doc["routines"]) < 30 and len(seal(a._lock, "routines", doc, {})) < 200_000 and len(here._all) == 30
        for r in here._all:
            r.update(what='"\n' * 1000, runs=[{"at": here.clock[0] - i, "how": "done", "line": '"' * 600, "body": '"\n' * 1400, "cost": 0, "seen": True} for i in range(5)])
        assert len(seal(a._lock, "routines", here.meet({}), {})) < 200_000


async def test_a_phone_that_turns_one_off_changes_nothing_else(tmp_path):
    async with two(tmp_path) as (here, a):
        one = await here.save({**made(), "name": "x" * 59 + " and more", "what": "y" * 1999 + " and more"})
        assert await a.meet("routines")
        here.clock[0] += 60
        from_the_phone(a, lambda d: d["routines"][0].update(on=False, changed=time.time() + 30))
        assert await a.meet("routines") and not one["on"] and one["by"] == ""


async def test_only_a_longer_result_is_no_reason_to_write(tmp_path):
    async with two(tmp_path) as (here, a):
        one = await here.save(made())
        one["runs"] = [{"at": time.time(), "how": "done", "line": "x", "body": "long " * 200, "cost": 0, "seen": True}]
        assert await a.meet("routines")
        from_the_phone(a, lambda d: d["routines"][0]["runs"][0].update(body="long"))
        turn = a.far.state.login_turn
        assert await a.meet("routines") and a.far.state.login_turn == turn


async def test_after_days_away_the_newest_time_counts(tmp_path):
    async with two(tmp_path) as (here, a):
        one = await here.save(made())
        first = one["next"]
        here.clock[0] = first + 5 * 86400 + 600
        await here.look()
        assert here.ran == ["Morning"] and one["ran"] == first + 5 * 86400 and not one["runs"] and one["next"] == first + 6 * 86400


async def test_hostile_or_odd_routines_do_no_harm(tmp_path):
    async with two(tmp_path) as (here, a):
        mine = await here.save(made())
        for odd in ({"routines": "x", "gone": []}, {"routines": [5, None, {"id": "../x"}, {"id": "ab" * 6}, phones(when={"kind": "days", "days": [9], "at": "08:00"})], "gone": {"x": 1, mine["id"]: "soon"}}, {},
                    {"routines": [phones(changed="x", ran=float("1e300"), runs=[{"at": 1e300, "how": "done"}, {"how": "x"}, 5], claim={"due": "x"}, mac=[])]}):
            here.meet(odd)
        assert mine in here._all and len(here._all) == 2 and here.find("Mine")["changed"] == 0
        here.meet({"routines": [phones(f"{i:012x}") for i in range(90)]})
        assert len(here._all) == routines.MOST
        for r in here._all:
            r.update(what="உ" * 2000, runs=[{"at": here.clock[0] - i, "how": "done", "line": "உ" * 600, "body": "உ" * 8000, "cost": 0, "seen": True} for i in range(20)])
        assert len(seal(a._lock, "routines", here.meet({}), {})) < 200_000 or sum(len(r["what"].encode()) for r in here._all) > 90_000


async def test_a_new_lock_keeps_them(tmp_path):
    async with two(tmp_path) as (here, a):
        await here.save(made())
        from_the_phone(a, lambda d: d["routines"].append(phones()))
        old = a._lock
        a.match([{"id": "1" * 16, "pass": "cd" * 32}])
        assert await a.sync() and a._lock != old and {r["name"] for r in held(a)[0]["routines"]} == {"Morning", "Mine"}
