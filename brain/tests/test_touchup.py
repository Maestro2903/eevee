import json

import pytest

from eevee_brain.server import FROM_PHONE
from test_brain import HELLO, Rig

KEY = "sk-ant-" + "api03-" + "aB3dE5gH7jK9mN1pQ3sT5vX7zA9cD1fG3hJ5kL7nP9rS1uW3yB5dF7gH9"


def ask(id_, text, way="", words=""):
    return json.dumps({"type": "touch_up", "id": id_, "text": text, "way": way, "ask": words})


async def test_selected_text_is_changed_as_asked():
    async with Rig([HELLO]) as rig:
        async def answer(id_, *given):
            await rig.control.send(ask(id_, *given))
            return await rig.until(lambda e: e["type"] == "touched_up" and e["id"] == id_)

        assert (await answer("1", "  Would you perhaps like to have lunch on Friday?\n", "shorter"))["text"] == "  Lunch on Friday?\n"
        assert (await answer("2", "Lunch?", "explain"))["text"] == "Lunch on Friday?"
        assert (await answer("3", "Lunch?", "", "make it a haiku"))["text"] == "Lunch on Friday?"
        sent = [r for r in rig.fake.state.requests if "The user selected some text" in json.dumps(r.get("system", ""))]
        assert len(sent) == 3 and "make it a haiku" in json.dumps(sent[2]["messages"]) and "clearly shorter" in json.dumps(sent[0]["messages"])
        assert not any(r.get("tools") for r in sent)
        for id_, given in (("4", ("", "shorter")), ("5", ("Lunch?",)), ("6", ("x" * 20_001, "fix")), ("7", (f"my key is {KEY}", "fix")), ("8", ("awkward", "fix"))):
            assert (await answer(id_, *given))["problem"]
        after = [r for r in rig.fake.state.requests if "The user selected some text" in json.dumps(r.get("system", ""))]
        assert len(after) == 4 and KEY not in json.dumps(after)


def test_a_phone_may_not_ask_for_it():
    assert "touch_up" not in FROM_PHONE
