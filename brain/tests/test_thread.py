import asyncio
import json
import time
from datetime import datetime

import pytest
from test_brain import HELLO, Rig

from eevee_brain import thread
from eevee_brain.knowledge import Knowledge, same_fact
from eevee_brain.learning import learn
from eevee_brain.thread import Memory, deed


class Claude:
    def __init__(self, *answers):
        self.messages, self.asked, self.answers = self, [], list(answers)

    async def create(self, **given):
        self.asked.append(given)
        text, stop = self.answers.pop(0) if self.answers else ("Rules: \"never before nine\". Done: found the folder.", "end_turn")
        if isinstance(text, Exception):
            raise text
        block = type("Text", (), {"type": "text", "text": text})
        return type("Reply", (), {"content": [block], "stop_reason": stop})


@pytest.fixture
def k(tmp_path):
    return Knowledge(tmp_path / "data", tmp_path / "Eevee", embedder=lambda *_a, **_k: None)


def talk_long(memory: Memory, turns: int = 60, words: str = "about the boat and the harbour ") -> None:
    for i in range(turns):
        memory.add("User", f"Question {i} {words * 8}")
        memory.add("Eevee", f"Answer {i} {words * 8}")


def text_of(messages) -> str:
    return "\n".join(m["content"] for m in messages)


async def test_a_long_chat_becomes_notes_and_its_newest_part(k):
    memory, claude = Memory(k), Claude()
    memory.add("User", "Never call me before nine")
    talk_long(memory)
    assert memory.long
    assert await memory.tidy(claude, "m")
    record = claude.asked[0]["messages"][0]["content"]
    assert "User: Never call me before nine" in record and "Question 59" not in record
    opening = memory.opening()
    assert opening[0]["role"] == "developer" and "never before nine" in opening[0]["content"]
    assert "Question 59" in opening[-3]["content"] and opening[-3]["role"] == "user" and opening[-2]["role"] == "assistant" and opening[-1]["content"].startswith("It is ")
    assert "Question 3 " not in text_of(opening) and len(text_of(opening)) < thread.LONG
    assert not memory.long and not await memory.tidy(claude, "m") and len(claude.asked) == 1
    assert len([t for t in k.talk(memory.talk) if t["who"] == "User"]) == 60
    talk_long(memory)
    assert await memory.tidy(claude, "m")
    assert "<earlier_notes>" in claude.asked[1]["messages"][0]["content"] and "Question 3 " not in claude.asked[1]["messages"][0]["content"].split("<record>")[0]


async def test_nothing_is_lost_when_the_notes_fail(k):
    memory = Memory(k)
    memory.add("User", "Never call me before nine")
    talk_long(memory, 90)
    for bad in (Claude((RuntimeError("busy"), "")), Claude(("", "end_turn")), Claude(("Rules: half of", "max_tokens"))):
        assert not await memory.tidy(bad, "m") and len(bad.asked) == 1
        k.notes_kept(memory.talk)
    assert k.gist(memory.talk) == (0, "")
    opening = text_of(memory.opening())
    assert "Question 89" in opening and len(opening) < thread.MOST + 6_000 and "They also said" in opening


def test_what_was_sent_before_is_sent_again_word_for_word(k, monkeypatch):
    clock = [time.time()]
    monkeypatch.setattr(time, "time", lambda: clock[0])
    memory = Memory(k)
    talk_long(memory, 10)
    memory.did("open_app", {"name": "Notes"}, {"opened": "Notes"})
    first = memory.opening()
    clock[0] += 200
    memory.add("User", "And now?")
    memory.add("Eevee", "Still here.")
    clock[0] += 200
    later = memory.opening(going=["a card"])
    assert later[:len(first) - 1] == first[:-1] and "It is " not in text_of(first[:-1]) and "a card" in later[-1]["content"] and "last spoke" in later[-1]["content"]


def test_the_question_stays_the_last_thing_said(k):
    memory = Memory(k)
    talk_long(memory, 2)
    memory.add("User", "Well?")
    opening = memory.opening()
    assert opening[-1] == {"role": "user", "content": "Well?"} and opening[-2]["role"] == "developer" and "last spoke" in opening[-2]["content"]


async def test_notes_that_fail_are_tried_less_and_less(k, monkeypatch):
    clock = [datetime.now().replace(hour=5, minute=0).timestamp()]
    monkeypatch.setattr(time, "time", lambda: clock[0])
    memory, bad = Memory(k), Claude(*[("Rules: half of", "max_tokens")] * 99)
    talk_long(memory)
    for _ in range(10):
        memory.add("User", "and then?")
        assert not await memory.tidy(bad, "m")
    assert len(bad.asked) == 1
    for n in range(2, 6):
        clock[0] += thread.PATIENCE[min(n - 2, 4)] + 1
        for _ in range(3):
            assert not await Memory(k).tidy(bad, "m")
        assert len(bad.asked) == n
    clock[0] += 7 * 3600
    good = Claude()
    memory.carry_on(memory.talk)
    assert await memory.tidy(good, "m")
    talk_long(memory)
    assert await memory.tidy(good, "m"), "after it worked there's nothing to wait for"


async def test_a_huge_message_never_pushes_out_what_was_just_said(k):
    memory = Memory(k)
    memory.add("User", "Here is my text " + "word " * 20_000)
    opening = memory.opening()
    assert opening[-1]["content"].startswith("Here is my text") and "it goes on" in opening[-1]["content"] and len(opening[-1]["content"]) < 17_000


def test_the_same_chat_goes_on_all_day_and_after_a_restart(k, monkeypatch):
    noon = time.mktime((2026, 12, 30, 12, 0, 0, 0, 0, -1))
    clock = [noon]
    monkeypatch.setattr(time, "time", lambda: clock[0])
    memory = Memory(k)
    memory.begin()
    memory.add("User", "Plan the trip to Ooty")
    memory.add("Eevee", "Done.")
    first = memory.talk
    clock[0] = noon + 9 * 3600
    memory.begin()
    assert memory.talk == first and "you last spoke earlier today at 12:00 PM" in memory.opening()[-1]["content"]
    assert Memory(k).talk == first
    clock[0] = noon + 15.5 * 3600
    memory.add("User", "Still up")
    clock[0] = noon + 16.2 * 3600
    memory.begin()
    assert memory.talk is None
    memory = Memory(k)
    assert memory.talk is None
    opening = memory.opening()
    assert len(opening) == 1 and "Plan the trip to Ooty" in opening[0]["content"] and "This is a new one" in opening[0]["content"]
    memory.begin(fresh=True)
    memory.begin()
    assert "Still up" in memory.opening()[0]["content"], "a new chat still knows the one before"


def test_what_it_did_is_remembered_but_not_private_words(k):
    memory = Memory(k)
    memory.add("User", "Find my resume")
    memory.did("find_on_mac", {"query": "resume", "kind": "any"}, {"found": [{"name": "resume.md", "path": "/x/resume.md"}, {"name": "old.md", "path": "/x/old.md"}]})
    memory.add("Eevee", "Two of them are on screen.")
    memory.did("read_email", {"email_id": "m7"}, {"email": {"text": "The door code is 9911"}})
    memory.did("check_email", {}, {"emails": [{"id": "m7", "from": "Asha", "subject": "Keys", "snippet": "door code 9911"}]})
    memory.did("set_volume", {"level": 3}, {"volume": 3})
    said = text_of(memory.opening())
    assert "/x/old.md" in said and '"email_id": "m7"' in said and "Keys" in said and "9911" not in said and "set_volume" not in said
    assert said.index("Find my resume") < said.index("/x/old.md") < said.index("Two of them")
    assert memory.outside
    assert "sk-ant" not in (deed("do_on_mac", {"command": "cat x"}, {"output": "sk-ant-" + "a1" * 20}) or "")
    assert ("User", "Find my resume") == memory.recent()[0] and len(memory.recent()) == 2


def test_cards_come_back_with_their_chat(k):
    memory = Memory(k)
    memory.add("User", "Find my resume")
    k.show(memory.talk, "files", "files", {"items": [1]})
    memory.add("Eevee", "Here.")
    k.show(memory.talk, "card-9", "search", {"answer": "x"})
    k.show(memory.talk, "files", "files", {"items": [2]})
    assert [(c["id"], c["after"], c["data"]) for c in k.shown(memory.talk)] == [("files", 1, {"items": [2]}), ("card-9", 2, {"answer": "x"})]
    assert [c["id"] for c in k.shown(memory.talk, 20)] == ["card-9"]
    k.delete_talk(memory.talk)
    assert k.shown(memory.talk) == []


def test_a_pause_inside_a_sentence_keeps_the_order_of_cards(k):
    memory = Memory(k)
    memory.add("User", "Find my")
    k.show(memory.talk, "files", "files", {})
    memory.add("User", "resume")
    assert len(k.talk(memory.talk)) == 1 and k.shown(memory.talk)[0]["after"] == 1


def test_what_was_in_a_file_or_message_isnt_in_the_record():
    for name in ("read_email", "check_whatsapp", "search_my_files", "use_service", "look_at"):
        line = deed(name, {"query": "boat plan"}, {"found": [{"passage": "the hidden cove"}]})
        assert "boat plan" in line and "hidden cove" not in line


def test_an_answer_that_was_cut_off_stays_before_the_new_question(k):
    memory = Memory(k)
    memory.cut_off("Nothing yet")
    memory.add("User", "Tell me a story")
    memory.add("User", "Show me a boat")
    k.show(memory.talk, "c", "show", {})
    memory.did("find_pictures", {"what": "boat"}, {"shown": 3})
    memory._who = ""
    memory.add("User", "And the weather?")
    memory.cut_off("Once there was")
    assert [t["text"] for t in k.talk(memory.talk)] == ["Tell me a story Show me a boat", "Once there was", "And the weather?"]
    assert k.shown(memory.talk)[0]["after"] == 1 and [r["who"] for r in k.story(memory.talk)] == ["User", "Did", "Eevee", "User"]
    assert k.find_talks("lighthouse") == [] and k.find_talks("weather")


async def test_facts_are_corrected_and_not_doubled(k):
    memory = Memory(k)
    memory.add("User", "I moved from Chennai to Pune last month you know")
    old = k.remember("Lives in Chennai")
    claude = Claude((json.dumps({"add": ["Lives in Pune now", "Likes strong filter coffee in the morning"], "change": [{"id": old, "text": "Lives in Pune"}, {"id": 999, "text": "Is a king"}], "remove": [], "words": []}), "end_turn"))
    upto, said = k.unlearned(memory.talk)
    await learn(claude, "m", k, said, memory.talk)
    k.learned(memory.talk, upto)
    facts = {m["text"]: m for m in k.memories()}
    assert "Lives in Chennai" not in facts and facts["Lives in Pune"]["id"] == old and facts["Lives in Pune"]["talk"] == memory.talk and "Is a king" not in facts
    assert k.remember("Likes strong filter coffee, in the morning") is None and same_fact("Likes tea", "likes  tea!") and not same_fact("Likes tea", "Hates tea")
    assert k.unlearned(memory.talk) == (0, []) and k.not_learned() == []
    k.delete_talk(memory.talk)
    assert "talk" not in k.memories()[0]


async def test_learning_that_failed_is_tried_again(k):
    memory = Memory(k)
    memory.add("User", "My sister is called Meera and she lives in Pune")
    with pytest.raises(ValueError):
        await learn(Claude(("", "max_tokens")), "m", k, k.unlearned(memory.talk)[1], memory.talk)
    assert k.not_learned() == [memory.talk]


async def test_the_app_is_told_which_chat_goes_on():
    async with Rig([HELLO], idle=1.0) as rig:
        await rig.open_voice()
        first = await rig.until(lambda e: e["type"] == "talk_now")
        assert first["id"] is None
        await rig.control.send(json.dumps({"type": "text", "text": "Hello there"}))
        await rig.until(lambda e: e["type"] == "eevee_done")
        await rig.until(lambda e: e.get("state") == "asleep" and e["at"] > first["at"])
        await rig.open_voice()
        second = await rig.until(lambda e: e["type"] == "talk_now" and e["at"] > first["at"])
        assert second["id"] and second["same"] is True
        rig.kit.knowledge.add_turn(second["id"], "User", "Said on the phone")
        await rig.until(lambda e: e.get("state") == "asleep" and e["at"] > second["at"])
        rig.kit.knowledge.add_turn(second["id"], "User", "Said on the phone again")
        await rig.open_voice()
        third = await rig.until(lambda e: e["type"] == "talk_now" and e["at"] > second["at"])
        assert third["same"] is False
        await rig.control.send(json.dumps({"type": "talk", "id": third["id"]}))
        shown = await rig.until(lambda e: e["type"] == "talk")
        assert shown["shown"] == [] and shown["turns"][-1]["text"] == "Said on the phone again"


async def test_a_conversation_that_got_too_long_is_shortened_and_goes_on():
    async with Rig([HELLO], idle=3.0) as rig:
        await rig.open_voice()
        await rig.until(lambda e: e["type"] == "talk_now")
        session = await wait_for_session(rig)
        session.memory.add("User", "Hello")
        session.context.add_messages([{"role": "user", "content": "x" * 50_000}, {"role": "assistant", "content": "ok"}])
        assert not await session.shorten("overloaded")
        assert await session.shorten("prompt is too long: 1200000 tokens > 1000000 maximum") and not await session.shorten("prompt is too long")
        assert len(str(session.context.messages)) < 12_000
        await rig.until(lambda e: e["type"] == "eevee_done")


async def wait_for_session(rig):
    end = time.monotonic() + 5
    while time.monotonic() < end:
        if session := rig.brain.state.current["session"]:
            return session
        await asyncio.sleep(0.02)
    raise AssertionError("no session")
