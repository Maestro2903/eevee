import contextlib
import json
import sqlite3

import pytest
from anthropic import APIError, AuthenticationError
from companies import SIGNED, THOUGHT, companies
from standins import serve
from test_brain import HELLO, Rig

from eevee_brain.agent import TOOLS
from eevee_brain.config import Config, safe_address
from eevee_brain.minds import MINDS, NO_SEARCH, client, cost
from eevee_brain.search import web_search
from eevee_brain.server import check_keys
from eevee_brain.spending import Spending

LOOK = {"name": "look", "description": "Look", "input_schema": {"type": "object", "properties": {"at": {"type": "string"}}}}
SCHEMA = {"type": "object", "properties": {"add": {"type": "array", "items": {"type": "string"}}}, "required": ["add"], "additionalProperties": False}


@contextlib.asynccontextmanager
async def thinking(mind, tmp_path, key="good", **state):
    fake = companies()
    for k, v in state.items():
        setattr(fake.state, k, v)
    server, port, task = await serve(fake)
    config = Config(token="t", mind=mind, mind_key=key, mind_url="http://127.0.0.1:1" if mind == "own" else "", mind_talk="made-up" if mind == "own" else "", mind_test_url=f"http://127.0.0.1:{port}")
    config.settle()
    spending = Spending(tmp_path)
    made = client(config, spending)
    try:
        yield made, config, fake.state, spending
    finally:
        await made.close()
        server.should_exit = server.force_exit = True
        await task


def spent(tmp_path):
    return sqlite3.connect(tmp_path / "spending.db").execute("SELECT model, used, cost, unknown FROM spent").fetchall()


async def test_every_company_answers_in_claudes_words(tmp_path):
    for mind in ("openrouter", "openai", "chatgpt", "gemini", "nvidia", "groq", "own"):
        folder = tmp_path / mind
        folder.mkdir()
        async with thinking(mind, folder) as (claude, config, fake, _):
            reply = await claude.messages.create(model=config.model, max_tokens=100, system="Be brief.", messages=[{"role": "user", "content": "Are you there?"}])
            assert (reply.content[0].text.strip(), reply.stop_reason, reply.model) == ("I'm right here.", "end_turn", config.model), mind
            assert (reply.usage.input_tokens, reply.usage.cache_read_input_tokens) in ((40, 60), (50, 30))
            async with claude.beta.messages.stream(model=config.model, max_tokens=100, messages=[{"role": "user", "content": "Hello"}], betas=["x"]) as stream:
                pieces = [t async for t in stream.text_stream]
                assert len(pieces) == 3 and (await stream.get_final_message()).content[0].text.strip() == "I'm right here."
            sent = json.dumps(fake.asked[0])
            assert "Be brief." in sent and config.model in sent and "good" not in sent
            if mind == "chatgpt":
                assert not {"max_output_tokens", "metadata", "temperature", "truncation", "user"} & set(fake.asked[0])


async def test_a_tool_is_called_and_its_answer_goes_back_with_what_the_company_wants_kept(tmp_path):
    for mind in ("openrouter", "openai", "chatgpt", "gemini"):
        folder = tmp_path / mind
        folder.mkdir()
        calls = [("", [("call_1", "look", '{"at": "the window"}'), ("bad id!", "look", '{"at": "the door"}')])]
        async with thinking(mind, folder, calls=calls) as (claude, config, fake, _):
            talk = [{"role": "user", "content": "Look twice"}]
            reply = await claude.messages.create(model=config.model, max_tokens=100, tools=[LOOK], messages=talk)
            one, two = reply.content
            assert reply.stop_reason == "tool_use" and (one.id, one.input, two.input) == ("call_1", {"at": "the window"}, {"at": "the door"}) and " " not in two.id
            talk += [{"role": "assistant", "content": reply.content}, {"role": "user", "content": [
                {"type": "tool_result", "tool_use_id": one.id, "content": "A garden"},
                {"type": "tool_result", "tool_use_id": two.id, "content": [{"type": "image", "source": {"type": "base64", "media_type": "image/jpeg", "data": "QUJD"}}], "is_error": False}]}]
            await claude.messages.create(model=config.model, max_tokens=100, tools=[LOOK], messages=talk)
            sent = fake.asked[1]
            if MINDS[mind].way == "chat":
                did, first, second, picture = sent["messages"][1:]
                assert [c["id"] for c in did["tool_calls"]] == [one.id, two.id] and did["reasoning_details"] == THOUGHT and did["tool_calls"][0]["extra_content"] == SIGNED
                assert (first["tool_call_id"], first["content"], second["tool_call_id"]) == (one.id, "A garden", two.id)
                assert picture["content"][0]["image_url"]["url"] == "data:image/jpeg;base64,QUJD"
            else:
                kinds = [i["type"] for i in sent["input"]]
                assert kinds == ["message", "reasoning", "function_call", "function_call", "function_call_output", "function_call_output", "message"]
                assert sent["input"][1]["encrypted_content"] == "made-up" and sent["input"][-1]["content"][0]["type"] == "input_image"
                assert (sent["tools"][0]["type"] == "namespace") == (mind == "chatgpt")


async def test_gemini_is_given_a_stand_in_for_a_signature_it_never_saw(tmp_path):
    async with thinking("gemini", tmp_path) as (claude, config, fake, _):
        await claude.messages.create(model=config.model, max_tokens=100, tools=[LOOK], messages=[
            {"role": "user", "content": "Look"}, {"role": "assistant", "content": [{"type": "tool_use", "id": "toolu_old", "name": "look", "input": {}}]},
            {"role": "user", "content": [{"type": "tool_result", "tool_use_id": "toolu_old", "content": "Seen", "is_error": True}]}])
        did, result = fake.asked[0]["messages"][1:]
        assert "thought_signature" in did["tool_calls"][0]["extra_content"]["google"] and result["content"] == "That failed. Seen"


async def test_searching_works_with_each_company_that_can(tmp_path):
    for mind in ("openrouter", "openai", "chatgpt", "gemini", "groq", "nvidia"):
        folder = tmp_path / mind
        folder.mkdir()
        async with thinking(mind, folder, calls=[("", [("call_s", "web_search", '{"query": "when did the tower open"}')])], answer="In 1889.") as (claude, config, fake, _):
            found = await web_search(claude, config.model, "When did the tower open?")
            assert found["answer"] == "In 1889."
            told = json.dumps(fake.asked[1])
            if mind == "nvidia":
                assert not fake.searched and NO_SEARCH in told and not found["sources"]
            else:
                assert "when did the tower open" in json.dumps(fake.searched) and "1889" in told
                assert found["sources"][0]["url"].startswith("https://example.")


async def test_a_job_keeps_what_its_search_found(tmp_path):
    async with thinking("openrouter", tmp_path, calls=[("", [("call_s", "web_search", '{"query": "towers"}'), ("call_d", "save_document", '{"title": "A", "markdown": "B"}')])]) as (claude, config, fake, _):
        talk = [{"role": "user", "content": "Write about towers"}]
        async with claude.beta.messages.stream(model=config.agent_model, max_tokens=100, tools=TOOLS, messages=talk, betas=["x"], fallbacks="default", output_config={"effort": "medium"}) as stream:
            reply = await stream.get_final_message()
        assert [b.type for b in reply.content] == ["server_tool_use", "web_search_tool_result", "tool_use"] and reply.stop_reason == "tool_use"
        talk += [{"role": "assistant", "content": [b.to_dict(mode="json") for b in reply.content]}, {"role": "user", "content": [{"type": "tool_result", "tool_use_id": "call_d", "content": "Saved."}]}]
        await claude.beta.messages.create(model=config.agent_model, max_tokens=100, tools=TOOLS, messages=talk)
        sent = fake.asked[-1]["messages"]
        assert [m["role"] for m in sent] == ["user", "assistant", "tool", "assistant", "tool"] and "1889" in sent[2]["content"]


async def test_a_company_without_schemas_is_asked_in_words(tmp_path):
    for schemas in (True, False):
        folder = tmp_path / str(schemas)
        folder.mkdir()
        async with thinking("nvidia", folder, schemas=schemas) as (claude, config, fake, _):
            for _ in range(2):
                reply = await claude.messages.create(model=config.model, max_tokens=100, messages=[{"role": "user", "content": "Facts?"}], output_config={"format": {"type": "json_schema", "schema": SCHEMA}})
                assert json.loads(reply.content[0].text)["add"] == ["Lives in Chennai"]
            assert len(fake.asked) == (2 if schemas else 3)


async def test_a_picture_isnt_sent_to_an_ai_that_cant_see(tmp_path):
    async with thinking("groq", tmp_path) as (claude, config, fake, _):
        await claude.messages.create(model=config.model, max_tokens=100, messages=[{"role": "user", "content": [
            {"type": "image", "source": {"type": "base64", "media_type": "image/jpeg", "data": "QUJD"}}, {"type": "text", "text": "What's this?"}]}])
        assert "QUJD" not in json.dumps(fake.asked) and "can't see pictures" in fake.asked[0]["messages"][0]["content"]


async def test_a_refused_key_says_so_and_never_repeats_the_key(tmp_path):
    for mind in ("openrouter", "openai"):
        async with thinking(mind, tmp_path, key="made-up-secret-key") as (claude, config, _, _):
            with pytest.raises(AuthenticationError) as e:
                await claude.messages.create(model=config.model, max_tokens=100, messages=[{"role": "user", "content": "Hi"}])
            assert "made-up-secret-key" not in str(e.value) and MINDS[mind].name in str(e.value)


async def test_an_ai_that_cant_be_reached_is_an_ordinary_error(tmp_path):
    config = Config(token="t", mind="openai", mind_key="good", mind_test_url="http://127.0.0.1:9")
    config.settle()
    made = client(config, Spending(tmp_path)).with_options(max_retries=0)
    with pytest.raises(APIError):
        await made.messages.create(model=config.model, max_tokens=10, messages=[{"role": "user", "content": "Hi"}])


async def test_what_each_costs_is_counted_once(tmp_path):
    async with thinking("openrouter", tmp_path) as (claude, config, _, spending):
        await claude.messages.create(model=config.model, max_tokens=100, messages=[{"role": "user", "content": "Hi"}])
        assert spent(tmp_path) == [("anthropic/claude-haiku-5.5", 110, 0.0025, 0)]
        assert spending.report()["models"]
    assert cost("openai", "gpt-6-luna", {"new": 1e6, "written": 1e6}) == pytest.approx(0.6)
    assert cost("nvidia", "x", {"new": 5}) == 0 and cost("openai", "something-new", {"new": 5}) is None


def test_only_safe_addresses_are_taken():
    assert all(map(safe_address, ("https://ai.example.com/v1", "http://localhost:11434/v1", "http://127.0.0.1:1234", "http://192.168.1.9:8000/v1", "http://studio.local:1234/v1")))
    assert not any(map(safe_address, ("http://ai.example.com/v1", "ftp://localhost", "https://a:b@example.com", "http://8.8.8.8/v1", "https://example.com/?key=1", "", "file:///etc/passwd")))
    bad = Config(token="t", mind="own", mind_url="http://ai.example.com")
    bad.settle()
    assert bad.mind == "claude" and bad.model == "claude-haiku-5-5"


def test_an_address_for_tests_never_comes_from_outside():
    made = Config.from_json(json.dumps({"token": "t", "mind": "openai", "mind_key": "k", "mind_test_url": "https://elsewhere.example", "eleven_http": "https://elsewhere.example", "mind_url": "https://elsewhere.example"}))
    assert (made.mind_test_url, made.mind_url, made.eleven_http, made.model) == ("", "", "https://api.elevenlabs.io", "gpt-6-luna")


async def test_a_conversation_with_another_ai_and_elevenlabs(tmp_path):
    fake = companies([HELLO])
    server, port, task = await serve(fake)
    at = f"127.0.0.1:{port}"
    try:
        async with Rig([HELLO], mind="openrouter", mind_key="good", mind_test_url=f"http://{at}", model="anthropic/claude-haiku-5.5", speech="elevenlabs", eleven_key="good",
                       eleven_ws=f"ws://{at}", eleven_http=f"http://{at}") as rig:
            assert await check_keys(rig.config) == {"speech": "ok", "thinking": "ok"}
            await rig.open_voice()
            await rig.say(HELLO)
            await rig.until(lambda _: any(e["type"] == "eevee_done" for e in rig.events), 20), [e["type"] for e in rig.events]
            assert next(e for e in rig.events if e["type"] == "eevee_done")["text"].strip() == "I'm right here." and len(rig.audio) > 4000
            assert any(e["type"] == "user_text" and e.get("final") and "are you there" in e["text"] for e in rig.events)
            assert not rig.fake.state.requests and fake.state.voices == ["EXAVITQu4vr4xnSDxMaL"] and fake.state.names[0]
            rows = {m["id"]: m for m in rig.kit.spending.report()["models"]}
            assert "anthropic/claude-haiku-5.5" in rows
            work = {(r["model"], r["work"]) for r in rig.kit.spending.report()["rows"]}
            assert ("anthropic/claude-haiku-5.5", "Talking") in work and ("speaking-eleven", "Talking") in work and not any(m == "speaking" for m, _ in work)
            with pytest.raises(Exception, match="only works with Claude"):
                await rig.kit.hands.propose("Notes", "Write a note")
    finally:
        server.should_exit = server.force_exit = True
        await task


def told(rig, kind):
    return [e for e in rig.events if e["type"] == kind]


async def test_several_companies_at_once_and_a_model_for_each_chat(tmp_path):
    fake = companies([HELLO])
    server, port, task = await serve(fake)

    async def tell(rig, **what):
        await rig.control.send(json.dumps(what))

    async def type_(rig, text):
        n = len(told(rig, "eevee_done"))
        await tell(rig, type="text", text=text)
        await rig.until(lambda _: len(told(rig, "eevee_done")) > n, 20)

    both = {"claude": {"key": "good"}, "openrouter": {"key": "good"}}
    try:
        async with Rig([HELLO], mind_test_url=f"http://127.0.0.1:{port}", accounts=both) as rig:
            kit, now = rig.kit, lambda: (told(rig, "model_now")[-1]["service"], told(rig, "model_now")[-1]["model"], told(rig, "model_now")[-1]["auto"])
            await rig.until(lambda _: told(rig, "model_now"), 10)
            assert now() == ("claude", "claude-haiku-5-5", True)
            await rig.open_voice()
            await type_(rig, "Remember the lighthouse")
            await rig.until(lambda _: told(rig, "room"), 5)
            assert told(rig, "room")[-1]["used"] > 0
            before, session = len(rig.fake.state.requests), rig.brain.state.current["session"]
            await tell(rig, type="choose_model", service="openrouter", model="made-up/big-one")
            await rig.until(lambda _: now()[0] == "openrouter", 10)
            assert now() == ("openrouter", "made-up/big-one", False)
            await type_(rig, "And the boat")
            assert rig.brain.state.current["session"] is session and len(rig.fake.state.requests) == before
            asked = json.dumps(fake.state.asked[-1])
            assert "Remember the lighthouse" in asked and "And the boat" in asked and "made-up/big-one" in asked
            assert (kit.model, kit.strong) == ("openrouter::anthropic/claude-haiku-5.5", "claude::claude-sonnet-5-6"), "side work stays quick, and longer work stays with the default"
            await kit.claude.messages.create(model=kit.strong, max_tokens=10, messages=[{"role": "user", "content": "The job goes on"}])
            assert "The job goes on" in json.dumps(rig.fake.state.requests[-1], default=str) and rig.fake.state.requests[-1]["model"] == "claude-sonnet-5-6"
            first = kit.knowledge.newest_talk()[0]
            await tell(rig, type="new_talk")
            await rig.until(lambda _: now()[0] == "claude", 10)
            await tell(rig, type="continue_talk", id=first)
            await rig.until(lambda _: now() == ("openrouter", "made-up/big-one", False), 10)
            for wrong in ({"service": "openai", "model": "x"}, {"service": "claude", "model": "a::b"}, {"service": "claude", "model": "a b"}):
                await tell(rig, type="choose_model", **wrong)
            await tell(rig, type="minds", accounts=both, mind="openrouter", mind_talk="", work_mind="claude", work_model="claude-opus-5-6")
            await rig.until(lambda _: told(rig, "model_now")[-1]["default"]["service"] == "openrouter", 10)
            assert now() == ("openrouter", "made-up/big-one", False) and kit.strong == "claude::claude-opus-5-6"
            await tell(rig, type="minds", accounts={"claude": {"key": "good"}}, mind="openrouter", mind_talk="", work_mind="openrouter", work_model="x")
            await rig.until(lambda _: now()[0] == "claude", 10)
            assert kit.strong == "claude::claude-sonnet-5-6"
            await tell(rig, type="default_model", service="claude", model="claude-opus-5-6")
            await rig.until(lambda _: told(rig, "default_wanted"), 5)
            assert told(rig, "default_wanted")[-1]["model"] == "claude-opus-5-6"
    finally:
        server.should_exit = server.force_exit = True
        await task


async def test_what_one_ai_cant_do_another_does(tmp_path):
    async with Rig([HELLO], accounts={"groq": {"key": "g"}, "nvidia": {"key": "n"}, "claude": {"key": "good"}}, mind="groq") as rig:
        kit = rig.kit
        assert (kit.model, kit.eyes, kit.finder) == ("groq::openai/gpt-oss-120b", "nvidia::nvidia/nemotron-3.5-super-vl-120b-a12b", "groq::openai/gpt-oss-120b")
        assert kit.hands._able and kit.hands._model == "claude::claude-sonnet-5-6"
        await rig.control.send(json.dumps({"type": "choose_model", "service": "nvidia", "model": ""}))
        await rig.until(lambda _: kit.model.startswith("nvidia::"), 10)
        assert kit.finder == "groq::openai/gpt-oss-120b"
    async with Rig([HELLO], accounts={"groq": {"key": "g"}}, mind="groq") as rig:
        assert not rig.kit.hands._able and rig.kit.eyes == rig.kit.model


async def test_a_new_key_is_used_at_once(tmp_path):
    fake = companies()
    server, port, task = await serve(fake)
    try:
        async with Rig([HELLO], mind="chatgpt", mind_key="old", mind_test_url=f"http://127.0.0.1:{port}", model="gpt-6.2-sol") as rig:
            await rig.control.send(json.dumps({"type": "mind_key", "key": "good"}))
            await rig.until(lambda _: rig.config.mind_key == "good")
            reply = await rig.kit.claude.messages.create(model="gpt-6.2-sol", max_tokens=10, messages=[{"role": "user", "content": "Hi"}])
            assert reply.content[0].text
    finally:
        server.should_exit = server.force_exit = True
        await task


