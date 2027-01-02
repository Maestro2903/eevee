import asyncio
import json
import time
from pathlib import Path

from anthropic import AsyncAnthropic
from standins import relay, serve
from test_again import write
from test_brain import HELLO, SLOWER, Rig
from test_link import KEY, MAC, Pocket, paired, ready
from test_minds import LOOK, thinking
from test_thread import k  # noqa: F401
from test_written import told

from eevee_brain import cloud, store
from eevee_brain.config import Relay
from eevee_brain.hub import Place, within
from eevee_brain.knowledge import MOST_LISTED, Knowledge


async def true(check, secs=15):
    end = time.monotonic() + secs * SLOWER
    while not check():
        assert time.monotonic() < end, "it never happened"
        await asyncio.sleep(0.02)


def texts(k, talk):  # noqa: F811
    return [t["text"] for t in k.talk(talk)]


async def test_a_jobs_result_goes_to_the_chat_that_asked():
    async with Rig([HELLO], idle=8) as rig:
        k = rig.kit.knowledge  # noqa: F811
        rig.fake.state.agent_delay = 1.0
        other = k.new_talk("Trains")
        k.add_turn(other, "User", "Trains")
        await rig.open_voice(**{"x-eevee-mode": "written"})
        await write(rig, "write a cover letter for Stripe")
        await rig.until(lambda e: e["type"] == "card" and e["kind"] == "task")
        asked = k.newest_talk()[0]
        await rig.until(lambda e: e["type"] == "eevee_done" and e["text"])
        await rig.control.send(json.dumps({"type": "new_talk"}))
        await rig.until(lambda _: rig.brain.state.current["session"] is None)
        await rig.open_voice(**{"x-eevee-mode": "written", "x-eevee-talk": str(other)})
        await write(rig, "Are you there?")
        assert (await rig.until(lambda e: e["type"] == "job_done", 20))["talk"] == asked
        assert texts(k, asked)[-1].startswith("(finished the job") and [c["data"]["status"] for c in k.shown(asked)] == ["done"]
        assert not k.shown(other) and "finished the job" not in str(texts(k, other)) and len(k.talks()) == 2
        await asyncio.sleep(0.3)
        assert "just finished" not in json.dumps(rig.fake.state.requests[-1]), "nothing is said about it in another chat"


async def test_a_job_finds_its_chat_after_a_restart(k):  # noqa: F811
    from eevee_brain.agent import Agent
    asked, done, kept = k.new_talk("Research"), [], []

    class Hub:
        async def card(self, *_a, **data):
            kept.append(data)

    async with Rig([HELLO]) as rig:
        from eevee_brain.hub import its_talk

        async def on_done(*_):
            done.append(its_talk())

        def new():
            return Agent(AsyncAnthropic(api_key="good", base_url=rig.config.anthropic_url), "claude-sonnet-5-6", "claude-opus-5-6", k, Hub(), on_done)
        rig.fake.state.agent_delay = 0.5
        one = new()
        with within(Place(asked)):
            await one.start("Letter", "Write a letter")
        await true(lambda: kept)
        await one.close()
        assert next(iter(json.loads((k.data / "jobs.json").read_text()).values()))["talk"] == asked
        rig.fake.state.agent_delay = 0.0
        two = new()
        await two.resume()
        await true(lambda: done)
        assert done == [asked]
        await true(lambda: not two._jobs)
        await two.start("Letter", "Write a letter")
        await true(lambda: len(done) == 2)
        assert done[1] is None, "what was asked nowhere falls back"
        await two.close()


async def test_a_cloud_job_finds_its_chat_after_a_restart(k, monkeypatch):  # noqa: F811
    from types import SimpleNamespace as NS

    from eevee_brain.hub import its_talk
    far, seen = relay(KEY, MAC), []
    server, port, task = await serve(far)

    class Hub:
        async def card(self, *_a, **_data):
            seen.append(("card", its_talk()))

        async def send(self, *_a, **_data): ...

    async def done(*_):
        seen.append(("done", its_talk()))

    def new():
        one = cloud.Cloud(f"http://127.0.0.1:{port}", MAC, True, Hub(), k, NS(tokens=lambda *_: 0, searched=lambda *_: 0), done)
        monkeypatch.setattr(one, "begin", lambda: None)
        return one
    one, asked = new(), k.new_talk("Trains")
    with within(Place(asked)):
        await one.start("Trains", "Find the trains")
    await one._collect()
    await one.close()
    far.state.jobs[0].update(status="done", summary="At six.", body="x")
    far.state.jobs.append({**far.state.jobs[0], "id": "11111111-0000-0000-0000-000000000000"})
    two = new()
    seen.clear()
    await two._collect()
    assert seen == [("card", asked), ("done", asked), ("card", None), ("done", None)]
    assert json.loads((k.data / "cloud-jobs.json").read_text()) == {}
    await two.close()
    server.should_exit = server.force_exit = True
    await asyncio.wait([task], timeout=5)


async def test_an_approval_is_noted_in_the_chat_it_came_from():
    async with Rig([HELLO]) as rig:
        k = rig.kit.knowledge  # noqa: F811
        await rig.open_voice(**{"x-eevee-mode": "written"})
        await write(rig, "Are you there?")
        await rig.until(lambda e: e["type"] == "eevee_done" and e["text"])
        asked, ran = k.newest_talk()[0], []

        async def act(_):
            ran.append(1)
            return "Moved."
        with within(Place(asked)):
            id_ = await rig.kit.approvals.propose("run", {"what": "Move it", "command": "mv a b"}, act)
        await rig.control.send(json.dumps({"type": "new_talk"}))
        await rig.until(lambda _: rig.brain.state.current["session"] is None)
        await rig.control.send(json.dumps({"type": "approve", "id": id_}))
        await rig.until(lambda e: e["type"] == "card" and e["data"].get("status") == "done")
        await true(lambda: any("approved by the user" in r["text"] for r in k.story(asked)))
        assert ran == [1] and len(k.talks()) == 1


async def test_what_was_deleted_is_in_no_index_and_no_copy(tmp_path):
    def new():
        return Knowledge(tmp_path / "d", tmp_path / "f", embedder=lambda *_a, **_k: None)

    def there(word):
        return [p.name for p in (tmp_path / "d").rglob("*") if p.is_file() and word in p.read_bytes()]
    k = new()  # noqa: F811
    for n in range(40):
        k.add_turn(k.new_talk(f"Chat {n}"), "User", f"Ordinary words number {n} " + "and more of them " * 20)
    gone = k.new_talk("Gone")
    k.add_turn(gone, "User", "my zebraquark is private")
    k.keep_copy()
    k.delete_talk(gone)
    k.keep_copy()
    assert there(b"zebraquark"), "as it was until now"
    assert k.clean_words()
    k._db.close()
    k, steps = new(), 0
    while k.clean_words():
        steps += 1
        assert steps < 200
    assert not there(b"zebraquark") and not k.clean_words() and store.copy_of(tmp_path / "d" / "eevee.db").exists()
    assert len(k.find_talks("ordinary")) == 8 and k.find_talks("number 7")
    later = k.new_talk("Later")
    k.add_turn(later, "User", "my yellowquark is private too")
    k.keep_copy()
    k.delete_talk(later)
    k.keep_copy()
    assert not there(b"yellowquark")
    k._db.execute("INSERT INTO said(said) VALUES ('integrity-check')")


def test_old_chats_are_found_and_listed(k):  # noqa: F811
    first = k.new_talk("Plan the lighthouse trip")
    k.add_turn(first, "User", "Plan the lighthouse trip to Kodiak")
    for n in range(MOST_LISTED + 50):
        k.add_turn(k.new_talk(f"Chat {n}"), "User", f"Number {n}")
    k.pin_talk(first + 1, True)
    found = k.find_talks("lighthouse Kodiak")
    assert [(f["id"], f["title"], f["text"]) for f in found] == [(first, "Plan the lighthouse trip", "Plan the lighthouse trip to Kodiak")]
    page, more = k.talks_page()
    rest, over = k.talks_page(before=page[-1]["id"])
    assert len(page) == MOST_LISTED and more and not over and page[0]["pinned"]
    assert len({t["id"] for t in [*page, *rest]}) == MOST_LISTED + 51 and rest[-1]["id"] == first
    assert k.talks_page(before=99_999) == ([], False)


async def test_a_phone_can_ask_for_older_chats():
    async with paired([HELLO]) as rig, Pocket.scan(rig.code) as phone:
        await phone.until(ready)
        k = rig.kit.knowledge  # noqa: F811
        for n in range(MOST_LISTED + 3):
            k.add_turn(k.new_talk(f"Chat {n}"), "User", f"Number {n}")
        last = k.talks()[-1]["id"]
        await phone.say(ask={"type": "talks_more", "before": last})
        older = await phone.until(lambda e: e.get("type") == "talks_older")
        assert older["before"] == last and older["more"] is False and [t["title"] for t in older["items"]] == ["Chat 2", "Chat 1", "Chat 0"]


async def test_a_call_from_an_answer_that_was_cut_isnt_made(tmp_path):
    for mind in ("openrouter", "openai"):
        folder = tmp_path / mind
        folder.mkdir()
        async with thinking(mind, folder, calls=[("Well", [("call_1", "look", ""), ("call_2", "look", '{"at": "the wi')])], cut=True) as (claude, config, fake, _):
            reply = await claude.messages.create(model=config.model, max_tokens=100, tools=[LOOK, {"type": "web_search_20260318", "name": "web_search"}], messages=[{"role": "user", "content": "Look"}])
            assert reply.stop_reason == "max_tokens" and [b.type for b in reply.content] == ["text", "tool_use", "tool_use"]


async def test_a_brain_that_is_away_shows_and_changes_nothing(tmp_path):
    far = relay(KEY, MAC)
    server, port, task = await serve(far)
    plan = {"id": "a" * 12, "name": "News", "what": "Tell me", "when": {"kind": "days", "days": list(range(7)), "at": "08:00"}, "on": True, "aloud": False, "changed": 5.0, "next": time.time() - 60, "zone": "", "runs": []}
    rig = Rig([HELLO], key="", relay=Relay(f"http://127.0.0.1:{port}", KEY, MAC, True), away=True, chat_lock="A" * 43, login_lock="A" * 43, vault_key="A" * 43, google_key="A" * 43,
              phones=json.dumps([{"id": "b" * 16, "name": "iPhone", "key": "A" * 43, "logins": True, "chats": True, "keys": True, "google": True}]))
    enter = Path.mkdir

    def planted(self, *a, **more):
        enter(self, *a, **more)
        if self.name == "data":
            (self / "routines.json").write_text(json.dumps([plan]))
            (self / "passes.json").write_text(json.dumps({"keys": {"c" * 16: "Old phone"}}))
    Path.mkdir = planted
    try:
        await rig.__aenter__()
    finally:
        Path.mkdir = enter
    try:
        k, data = rig.kit.knowledge, Path(rig.config.data_dir)  # noqa: F811
        before = (data / "routines.json").read_text()
        k.add_turn(k.new_talk("Old chat"), "User", "Old chat")
        await rig.control.send(json.dumps({"type": "new_talk"}))
        await rig.control.send(json.dumps({"type": "talk", "id": 1}))
        assert (await rig.until(lambda e: e["type"] == "talk"))["turns"][0]["text"] == "Old chat"
        await rig.control.send(json.dumps({"type": "rename_talk", "id": 1, "title": "Renamed"}))
        await rig.until(lambda e: e["type"] == "talks" and e["items"] and e["items"][0]["title"] == "Renamed")
        await rig.control.send(json.dumps({"type": "files_changed"}))
        assert (await rig.until(lambda e: e["type"] == "files" and e["items"]))["items"][0]["name"] == "resume.md"
        await rig.control.send(json.dumps({"type": "find", "query": "a-name-nothing-has-zqx"}))
        await rig.until(lambda e: e["type"] == "found")
        await rig.control.send(json.dumps({"type": "phone_remove", "id": "b" * 16}))
        await rig.until(lambda e: e["type"] == "phones" and "saved" in e)
        for _ in range(3):
            await rig.control.send(json.dumps({"type": "mac_wakes"}))
        await asyncio.sleep(0.5)
        assert far.state.touched == 0 and told(rig, "phones")[-1]["leaving"] == []
        assert (data / "routines.json").read_text() == before and json.loads((data / "passes.json").read_text()) == {"keys": {"c" * 16: "Old phone"}}
        assert not [v for n, v in k._db.execute("SELECT name, value FROM carried") if n.startswith("logins") or n in ("turning", "phones")]
    finally:
        await rig.__aexit__()
        server.should_exit = server.force_exit = True
        await asyncio.wait([task], timeout=5)
