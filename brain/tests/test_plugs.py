import asyncio
import json
import sys
from pathlib import Path

import pytest

from eevee_brain.here import DEVICE
from eevee_brain import plugs
from eevee_brain.approvals import ActionError
from eevee_brain.plugs import Secrets, clean
from eevee_brain.server import FROM_PHONE
from test_brain import HELLO, Rig

LITTLE = {"id": "little", "name": "Little", "command": sys.executable, "args": [str(Path(__file__).with_name("little_server.py"))], "env": {"LITTLE": "from-env"}}


def test_only_safe_places_are_connected():
    assert clean({"id": "a", "name": "X", "url": "https://mcp.example.com/mcp"})["url"]
    assert clean({"id": "a", "name": "X", "url": "http://127.0.0.1:9/mcp"})
    for bad in ({"url": "http://mcp.example.com"}, {"url": "file:///etc/passwd"}, {"url": "https://"}, {}, {"command": "x", "id": "../a"}, {"command": "x", "name": " "}):
        assert clean({"id": "a", "name": "X", **bad}) is None


def test_a_phone_may_not_change_tools_or_skills():
    assert not {t for t in FROM_PHONE if t.startswith(("plug", "skill"))}


async def ready(rig):
    return await rig.until(lambda e: e["type"] == "plugs" and e["items"] and e["items"][0]["state"] == "on", 30)


async def test_a_service_reads_freely_and_asks_before_it_changes(monkeypatch):
    async with Rig([HELLO]) as rig:
        await rig.control.send(json.dumps({"type": "plugs", "items": [LITTLE]}))
        tools = {t["name"]: t for t in (await ready(rig))["items"][0]["tools"]}
        assert tools["find_people"]["reads"] and tools["find_people"]["title"] == "Find people" and not tools["send_note"]["reads"]
        p = rig.kit.plugs
        assert "Little (find people" in p.ready()[0]
        found = await p.use("little", "find Asha")
        assert "Asha Menon" in found["answer"] and "from-env" in found["answer"] and "sk-ant-api03" not in json.dumps(rig.fake.state.served)
        assert not any(e["type"] == "card" for e in rig.events)

        sending = asyncio.create_task(p.use("Little", "send Asha hello"))
        card = await rig.until(lambda e: e["type"] == "card" and e["kind"] == "approval")
        assert card["data"]["verb"] == "tool" and card["data"]["fields"] == {"app": "Little", "action": "send note", "details": "to: Asha\ntext: Hello"}
        await rig.control.send(json.dumps({"type": "reject", "id": card["id"]}))
        assert "said no" in (await sending)["answer"]

        rig.events.clear()
        sending = asyncio.create_task(p.use("Little", "send Asha hello"))
        card = await rig.until(lambda e: e["type"] == "card" and e["kind"] == "approval")
        await rig.control.send(json.dumps({"type": "approve", "id": card["id"]}))
        assert "Sent “Hello” to Asha" in (await sending)["answer"]

        rig.events.clear()
        token = plugs.unattended.set(True)
        assert "nobody is there" in (await p.use("Little", "send Asha hello"))["answer"]
        plugs.unattended.reset(token)
        monkeypatch.setattr(plugs, "ANSWERING", 0.05)
        assert "didn't answer" in (await p.use("Little", "send Asha hello"))["answer"]
        await rig.control.send(json.dumps({"type": "plugs", "items": [{**LITTLE, "allowed": [tools["send_note"]["mark"]]}]}))
        await rig.until(lambda e: e["type"] == "plugs")
        rig.events.clear()
        assert "Sent" in (await p.use("Little", "send Asha hello"))["answer"] and not any(e["type"] == "card" for e in rig.events)
        assert "no such tool" in (await p.use("Little", "ghost"))["answer"].lower()
        assert (await p.use("Little", "fail"))["answer"]
        with pytest.raises(ActionError):
            await p.use("Notion", "find x")
        await rig.control.send(json.dumps({"type": "plugs", "items": []}))
        await rig.until(lambda e: e["type"] == "plugs" and e["items"] == [])
        assert p.ready() == []


async def test_what_is_missing_is_said():
    async with Rig([HELLO]) as rig:
        await rig.control.send(json.dumps({"type": "plugs", "items": [{**LITTLE, "command": "no-such-command"}, {"id": "b", "name": "Shut", "url": "http://127.0.0.1:1/mcp"}]}))
        got = await rig.until(lambda e: e["type"] == "plugs" and len(e["items"]) == 2 and all(i["state"] == "failed" for i in e["items"]), 25)
        assert f"isn’t on this {DEVICE}" in got["items"][0]["problem"] and got["items"][1]["problem"]
        with pytest.raises(ActionError):
            await rig.kit.plugs.use("Shut", "find x")


async def test_sign_ins_go_to_the_keychain():
    class Hub:
        sent = []

        async def send(self, type_, **data):
            self.sent.append((type_, data))

    s = Secrets(Hub(), "a", {})
    assert await s.compare_and_set("tokens/1", None, "one", None) and await s.get("tokens/1") == "one"
    assert not await s.compare_and_set("tokens/1", None, "two", None)
    assert await s.compare_and_set("pending", None, "x", 60) and await s.compare_and_set("tokens/1", "one", None, None)
    assert Hub.sent == [("plug_secret", {"id": "a", "key": "tokens/1", "value": "one"}), ("plug_secret", {"id": "a", "key": "tokens/1", "value": ""})]
