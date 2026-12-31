import asyncio
import json
import time
from types import SimpleNamespace

from eevee_brain import older
from eevee_brain.shown import Found
from eevee_brain.shown import written as plain_links
from eevee_brain.voice import Pen, explain_error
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


OLD = {"mind_talk": "claude-haiku-4-5-20251001"}


async def test_an_older_model_answers_out_loud_and_in_writing():
    async with Rig([HELLO], **OLD) as rig:
        await rig.open_voice()
        await rig.say(HELLO)
        await rig.until(lambda _: told(rig, "eevee_done"), 20)
        assert len(rig.audio) > 4000 and not told(rig, "error")
        sent = rig.fake.state.requests[-1]
        assert sent["model"] == OLD["mind_talk"] and "thinking" not in sent and "output_config" not in sent


def test_only_what_an_older_model_refuses_is_left_out():
    whole = {"model": "claude-haiku-5-5", "thinking": {"type": "adaptive"}, "output_config": {"effort": "low", "format": {"type": "json_schema"}}, "fallbacks": "default",
             "tools": [{"type": "web_search_20260318", "name": "web_search", "max_uses": 3, "allowed_callers": ["direct"]}, {"name": "mine", "input_schema": {}}]}
    for new in ("claude-haiku-5-5", "claude-sonnet-5", "claude-opus-4-8", "claude-sonnet-4-6", "claude-fable-5-2", "someone-else"):
        assert older.fitted({**whole, "model": new}) == {**whole, "model": new}, new
    for old in ("claude-haiku-4-5-20251001", "claude-haiku-4-5", "claude-opus-4-20250514", "claude-3-5-haiku-20241022", "claude-sonnet-4-5"):
        assert older.fitted({**whole, "model": old}) == {
            "model": old, "output_config": {"format": {"type": "json_schema"}},
            "tools": [{"type": "web_search_20250305", "name": "web_search", "max_uses": 3}, {"name": "mine", "input_schema": {}}]}, old
    assert whole["tools"][0]["type"] == "web_search_20260318", "the asker's own request isn't changed"


async def test_a_spoken_question_that_fails_is_answered_out_loud(monkeypatch):
    import standins
    monkeypatch.setattr(standins, "refused_by_older", lambda body: "OpenRouter: Rate limit exceeded: free-models-per-day. Add 10 credits")
    async with Rig([HELLO]) as rig:
        await rig.open_voice()
        await rig.say(HELLO)
        problem = (await rig.until(lambda e: e["type"] == "error", 20))["message"]
        assert "used up" in problem and "another model" in problem
        end = time.monotonic() + 10
        while "used up" not in " ".join(rig.fake.state.spoken) and time.monotonic() < end:
            await asyncio.sleep(0.05)
        assert "used up" in " ".join(rig.fake.state.spoken) and len(rig.audio) > 4000


def test_a_problem_says_what_it_is():
    real = "Unknown error occurred: Error code: 400 - {'type': 'error', 'error': {'type': 'invalid_request_error', 'message': 'adaptive thinking is not supported on this model'}, 'request_id': 'req_1'}"
    assert explain_error(real) == "Claude couldn't answer: adaptive thinking is not supported on this model. Try another model."
    assert "a minute" in explain_error("429 free-models-per-min", "OpenRouter") and "busy" in explain_error("Error code: 429 - rate_limit_error")
    key = "sk-" + "ant-api03-" + "a1B2" * 12
    assert key not in explain_error("Error code: 400 - {'error': {'message': 'bad thing " + key + "'}}")


async def test_a_device_talks_in_the_chat_it_shows():
    async with Rig([HELLO]) as rig:
        chats = lambda: rig.kit.knowledge.talks()

        async def write(where, text):
            if session := rig.brain.state.current["session"]:
                await session.stop()
                await rig.until(lambda _: rig.brain.state.current["session"] is None, 10)
            await rig.open_voice(**{"x-eevee-mode": "written", **({"x-eevee-talk": where} if where else {})})
            await ask(rig, text)
            return rig.kit.knowledge.newest_talk()[0]

        first = await write("new", "Remember the lighthouse")
        second = await write("new", "Tell me about boats")
        sent = rig.fake.state.requests[-1]
        assert second != first and "last_conversation" in json.dumps(sent, default=str), "a new chat, which still knows the one before"
        assert await write(str(first), "What did I say?") == first and "lighthouse" in json.dumps(rig.fake.state.requests[-1], default=str)
        assert await write("", "And now?") == first, "a device that says nothing goes on where it was"
        rig.kit.knowledge.delete_talk(second)
        assert await write(str(second), "Hello again") not in (first, second), "a chat that is gone doesn't come back"
        assert len(chats()) == 2


async def test_a_model_picked_on_an_empty_page_is_for_the_new_chat():
    async with Rig([HELLO]) as rig:
        await rig.open_voice(**{"x-eevee-mode": "written"})
        await ask(rig, "Remember the lighthouse")
        first = rig.kit.knowledge.newest_talk()[0]
        await rig.brain.state.current["session"].stop()
        await rig.until(lambda _: rig.brain.state.current["session"] is None, 10)
        await tell(rig, type="choose_model", service="claude", model="claude-opus-5-6", fresh=True)
        await rig.until(lambda e: e["type"] == "model_now" and e["model"] == "claude-opus-5-6" and e["talk"] is None, 5)
        await rig.open_voice(**{"x-eevee-mode": "written", "x-eevee-talk": "new"})
        await ask(rig, "Tell me about boats")
        assert rig.fake.state.requests[-1]["model"] == "claude-opus-5-6"
        assert not rig.kit.knowledge.mind_of(first) and rig.kit.knowledge.mind_of(rig.kit.knowledge.newest_talk()[0]).endswith("claude-opus-5-6")


def test_excel_and_powerpoint_are_read(tmp_path):
    import zipfile

    from eevee_brain.knowledge import read_text
    book, slides, bomb = tmp_path / "a.xlsx", tmp_path / "b.pptx", tmp_path / "c.pptx"
    x, a = 'xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"', 'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"'
    with zipfile.ZipFile(book, "w") as z:
        z.writestr("xl/workbook.xml", f'<workbook {x}><sheets><sheet name="Rent"/></sheets></workbook>')
        z.writestr("xl/sharedStrings.xml", f"<sst {x}><si><t>Asha</t></si></sst>")
        z.writestr("xl/worksheets/sheet1.xml", f'<worksheet {x}><sheetData><row><c t="s"><v>0</v></c><c><v>4200</v></c></row></sheetData></worksheet>')
    with zipfile.ZipFile(slides, "w") as z:
        for n in (10, 2):
            z.writestr(f"ppt/slides/slide{n}.xml", f"<p:sld xmlns:p='p' {a}><a:p><a:r><a:t>Page </a:t></a:r><a:r><a:t>{n}</a:t></a:r></a:p></p:sld>")
    with zipfile.ZipFile(bomb, "w") as z:
        z.writestr("ppt/slides/slide1.xml", '<!DOCTYPE x [<!ENTITY a "aaaa">]><x><p><t>&a;</t></p></x>')
    assert read_text(book) == "Sheet Rent\nAsha | 4200"
    assert read_text(slides) == "Slide 1\nPage 2\n\nSlide 2\nPage 10"
    assert read_text(bomb) == ""


async def test_effort_is_for_typed_answers_and_models_that_take_it():
    async with Rig([HELLO]) as rig:
        await rig.open_voice(**{"x-eevee-mode": "written"})
        await ask(rig, "One")
        assert rig.fake.state.requests[-1]["output_config"]["effort"] == "low"
        await tell(rig, type="choose_effort", effort="wild")
        await tell(rig, type="choose_effort", effort="high")
        await rig.until(lambda e: e["type"] == "model_now" and e["effort"] == "high", 5)
        await ask(rig, "Two")
        assert rig.fake.state.requests[-1]["output_config"]["effort"] == "high", "in the chat that's open too"
        await rig.open_voice()
        await rig.until(lambda _: rig.brain.state.current["session"] and not rig.brain.state.current["session"].written, 10)
        await rig.say(HELLO)
        await rig.until(lambda _: any(not e.get("written") for e in told(rig, "eevee_done")), 20)
        assert rig.fake.state.requests[-1]["output_config"]["effort"] == "low", "talking stays quick"
    for yes in ("claude-opus-5-6", "anthropic/claude-sonnet-5.6", "gpt-5.2", "gpt-6.2-sol", "o4-mini", "openai/gpt-oss-120b", "gemini-3-flash", "gemini-2.5-pro"):
        assert older.takes_effort(yes), yes
    for no in ("claude-haiku-4-5", "gpt-4.1", "llama-3.3-70b", "gemini-2.0-flash", "turbo3-mini"):
        assert not older.takes_effort(no), no


async def test_it_knows_which_browser_it_has():
    async with Rig([HELLO]) as rig:
        await tell(rig, type="browses", spot="cloud")
        await rig.open_voice(**{"x-eevee-mode": "written"})
        await ask(rig, "Can you use Browserbase?")
        assert "Browserbase is connected" in json.dumps(rig.fake.state.requests[-1]["system"])
