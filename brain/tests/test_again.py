import asyncio
import json
import time

import pytest
from anthropic import APIStatusError
from test_brain import HELLO, Rig
from test_link import Pocket, paired, ready
from test_minds import thinking
from test_thread import k  # noqa: F401
from test_written import told

from eevee_brain import server
from eevee_brain.thread import Memory
from eevee_brain.voice import explain_error, out_of_credit

POOR = (400, "invalid_request_error", "Your credit balance is too low to access the Anthropic API.")


async def write(rig, text, **more):
    await rig.control.send(json.dumps({"type": "text", "text": text, **more}))


async def ended(rig, n=1):
    await rig.until(lambda _: len([e for e in told(rig, "eevee_done") if e["text"]]) >= n, 20)


def asked_of(rig):
    return [r for r in rig.fake.state.requests if r.get("stream")]


async def test_a_failed_answer_says_so_and_can_be_asked_again():
    async with Rig([HELLO]) as rig:
        rig.fake.state.breaks.append(POOR)
        await rig.open_voice(**{"x-eevee-mode": "written"})
        await write(rig, "Are you there?")
        problem = await rig.until(lambda e: e["type"] == "error")
        assert problem["failed"] is True and problem["credit"] == "claude" and "Claude" in problem["message"] and "Deepgram" not in problem["message"]
        talk = rig.kit.knowledge.newest_talk()[0]
        assert [t["text"] for t in rig.kit.knowledge.talk(talk)] == ["Are you there?"]
        await rig.until(lambda _: rig.events[-1]["type"] and rig.kit.hub.state == "asleep", 5)
        await write(rig, "Are you there?", again=True)
        await ended(rig)
        assert [t["who"] for t in rig.kit.knowledge.talk(talk)] == ["User", "Eevee"] and len(told(rig, "user_text")) == 1
        assert json.dumps(asked_of(rig)[-1]["messages"]).count("Are you there?") == 1


async def test_asking_again_after_the_conversation_went_to_sleep():
    async with Rig([HELLO]) as rig:
        rig.fake.state.breaks.append((529, "overloaded_error", "busy"))
        rig.fake.state.breaks.append((529, "overloaded_error", "busy"))
        rig.fake.state.breaks.append((529, "overloaded_error", "busy"))
        await rig.open_voice(**{"x-eevee-mode": "written"})
        await write(rig, "Are you there?")
        problem = await rig.until(lambda e: e["type"] == "error", 20)
        assert problem["failed"] is True and "credit" not in problem
        rig.fake.state.breaks.clear()
        await rig.brain.state.current["session"].stop()
        await rig.until(lambda _: rig.brain.state.current["session"] is None, 10)
        talk = rig.kit.knowledge.newest_talk()[0]
        await write(rig, "Are you there?", again=True)
        await rig.open_voice(**{"x-eevee-mode": "written", "x-eevee-talk": str(talk)})
        await ended(rig)
        assert [t["who"] for t in rig.kit.knowledge.talk(talk)] == ["User", "Eevee"] and len(told(rig, "user_text")) == 1
        assert json.dumps(asked_of(rig)[-1]["messages"]).count("Are you there?") == 1 and rig.kit.said == "Are you there?"
        await write(rig, "Something else", again=True)
        await ended(rig, 2)
        assert [t["text"] for t in rig.kit.knowledge.talk(talk)][2] == "Something else", "what isn't there yet is asked as usual"


async def test_a_failure_by_voice_isnt_a_failed_written_answer():
    async with Rig([HELLO]) as rig:
        rig.fake.state.breaks.append(POOR)
        await rig.open_voice()
        await rig.say(HELLO)
        problem = await rig.until(lambda e: e["type"] == "error", 20)
        assert "failed" not in problem and problem["credit"] == "claude"


def test_which_company_is_out_of_credit_is_said():
    poor = "Error code: 402 - {'type': 'error', 'error': {'message': 'OpenRouter: This request requires more credits'}}"
    assert explain_error(poor, "OpenRouter", "Deepgram", "OpenRouter") == "Your OpenRouter account is out of credit. Add some there, or pick another AI."
    assert explain_error("server rejected WebSocket connection: HTTP 402", "Claude", "ElevenLabs", "ElevenLabs") == "Your ElevenLabs account is out of credit. Add some there."
    assert explain_error("HTTP 401", "Claude", "Deepgram", "Claude").startswith("Claude didn't accept") and explain_error("HTTP 401", "Claude", "Deepgram").startswith("Deepgram didn't")
    free = "Error code: 429 - Gemini: You exceeded your current quota, please check your plan and billing details. Quota exceeded for metric: generate_content_free_tier_requests, limit: 20"
    assert not out_of_credit(free) and "free requests on Gemini" in explain_error(free, "Gemini") and out_of_credit(free.replace("free_tier", "paid"))
    assert not out_of_credit("Error code: 500 - request_id: req_0114021")


def test_a_plan_thats_too_small_is_said_with_its_number():
    for error in ("Error code: 413 - Groq: Request too large for model `x` in organization `o` service tier `on_demand` on tokens per minute (TPM): Limit 8000, Requested 18612, please reduce",
                  "Error code: 413 - Groq: Request too large for x on tokens per min (TPM): Limit 8,000, Requested 42,000."):
        assert explain_error(error, "Groq") == "This Groq plan allows 8,000 tokens a minute, and Eevee needs more than that for one answer. Choose a bigger plan at Groq, or another AI."
    assert "busy" in explain_error("Error code: 429 - Rate limit reached for x on tokens per min (TPM): Limit 30000, Used 28000, Requested 9000.", "OpenAI")


def test_half_an_answer_is_begun_again(k):  # noqa: F811
    memory = Memory(k)
    memory.add("User", "Tell me all of it")
    assert memory.unanswered("Tell me all of it") == "wholly" and memory.unanswered("Tell me") == "" and not memory.did_since
    memory.did("open_app", {"name": "Notes"}, {"opened": "Notes"})
    assert memory.did_since
    memory.add("Eevee", "First")
    assert memory.unanswered("Tell me all of it") == "partly"


async def test_a_plan_thats_too_small_isnt_asked_again_and_again(tmp_path):
    why = {"error": {"message": "Request too large for x on tokens per min (TPM): Limit 30000, Requested 42000.", "code": "rate_limit_exceeded"}}
    async with thinking("groq", tmp_path, breaks=[(why, 429)] * 9) as (claude, config, fake, _):
        with pytest.raises(APIStatusError) as e:
            await claude.messages.create(model=config.model, max_tokens=100, messages=[{"role": "user", "content": "Hi"}])
        assert e.value.status_code == 413 and len(fake.asked) == 1 and "30,000 tokens a minute" in explain_error(str(e.value), "Groq")


async def test_a_message_sent_twice_is_asked_once():
    async with Rig([HELLO]) as rig:
        await write(rig, "Are you there?", n="one")
        await write(rig, "Are you there?", n="one")
        await rig.open_voice(**{"x-eevee-mode": "written"})
        await ended(rig)
        talk = rig.kit.knowledge.newest_talk()[0]
        assert [e.get("n") for e in told(rig, "user_text")] == ["one"]
        await write(rig, "Are you there?", n="one")
        await rig.until(lambda _: len(told(rig, "user_text")) == 2)
        await write(rig, "Are you there?", n="x" * 41)
        await ended(rig, 2)
        assert [e.get("n") for e in told(rig, "user_text")] == ["one", "one", None]
        assert [t["who"] for t in rig.kit.knowledge.talk(talk)] == ["User", "Eevee", "User", "Eevee"]


async def test_what_was_taken_back_or_is_old_is_never_asked(monkeypatch):
    async with Rig([HELLO]) as rig:
        await write(rig, "Send it", n="one")
        await write(rig, "Something else", n="two")
        await rig.control.send(json.dumps({"type": "unsend", "n": "one"}))
        await rig.open_voice(**{"x-eevee-mode": "written"})
        await ended(rig)
        assert [e["text"] for e in told(rig, "user_text")] == ["Something else"]
        await rig.voice.close()
        await rig.until(lambda _: rig.brain.state.current["session"] is None, 10)
        await write(rig, "An hour ago", n="three")
        await asyncio.sleep(0.2)
        class Later:
            def __getattr__(self, name):
                return (lambda: time.monotonic() + 3600) if name == "monotonic" else getattr(time, name)

        monkeypatch.setattr(server, "time", Later())
        await rig.open_voice(**{"x-eevee-mode": "written"})
        await asyncio.sleep(1)
        assert "An hour ago" not in [e["text"] for e in told(rig, "user_text")]


async def test_a_phone_that_lost_its_line_sends_again_and_is_asked_once():
    async with paired([HELLO]) as rig:
        async with Pocket.scan(rig.code) as phone:
            await phone.until(ready)
            await phone.say(ask={"type": "text", "text": "Are you there?", "n": "same"})
            await phone.say(voice="open", called="written")
            assert (await phone.until(lambda e: e.get("type") == "user_text"))["n"] == "same"
            await phone.until(lambda e: e.get("type") == "eevee_done" and e["text"])
            key = phone.key
        await rig.until(lambda _: rig.brain.state.current["session"] is None, 10)
        talk, before = rig.kit.knowledge.newest_talk()[0], len(asked_of(rig))
        again = Pocket(phone.url, phone.access, phone.id, key)
        async with again as phone:
            await phone.until(ready)
            await phone.say(ask={"type": "text", "text": "Are you there?", "n": "same"})
            assert (await phone.until(lambda e: e.get("type") == "user_text"))["n"] == "same"
            await asyncio.sleep(0.3)
            assert len(asked_of(rig)) == before and len(rig.kit.knowledge.talk(talk)) == 2
        await write(rig, "Are you there?", n="same")
        await rig.open_voice(**{"x-eevee-mode": "written"})
        await ended(rig)
        assert len(asked_of(rig)) == before + 1, "another device with the same number is someone else"
