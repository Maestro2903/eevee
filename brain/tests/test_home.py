import asyncio
import json
import sys
from pathlib import Path

from eevee_brain.home import harmless, is_home
from eevee_brain.plugs import clean
from test_brain import HELLO, Rig

HOME = {"id": "home", "name": "Home Assistant", "command": sys.executable, "args": [str(Path(__file__).with_name("home_server.py"))]}


async def test_lights_may_go_and_doors_never_do():
    def there(text, bad=False):
        async def look(_):
            return text, bad
        return look

    lamp, lock = there("- names: Desk lamp\n  domain: light"), there("- names: Hallway\n  domain: lock")
    for tool, args, look, good in (
        ("intent__HassTurnOff", {"name": "Desk lamp"}, lamp, True), ("HassTurnOff", {"name": "Hallway"}, lock, False), ("HassTurnOn", {"name": "Hallway", "domain": ["lock"]}, lamp, False),
        ("HassTurnOff", {"domain": "light", "area": "Kitchen"}, None, True), ("HassTurnOff", {"domain": ["light", "lock"]}, None, False), ("HassTurnOff", {"area": "Hall"}, there("domain: light\ndomain: lock"), False),
        ("HassTurnOff", {"name": "Desk lamp"}, None, False), ("HassTurnOff", {"name": "Desk lamp"}, there("domain: light", True), False), ("HassTurnOff", {"name": "x"}, there("No exposed entities"), False),
        ("HassTurnOff", {"name": "x"}, there("domain: light\n(The rest was left out.)"), False), ("HassTurnOn", {"domain": "light", "name": "Garage light"}, lamp, False), ("HassTurnOn", {"domain": "switch", "name": "Boiler"}, lamp, False),
        ("HassTurnOn", {"domain": "scene", "name": "Movie time"}, lamp, False), ("HassSetPosition", {"name": "Blinds"}, lamp, False), ("HassLightSet", {"name": "Lamp", "brightness": 40}, None, True), ("script__open_up", {}, lamp, False),
        ("HassTurnOff", {"area": "Kitchen", "domain": ["switch"]}, there("- names: Fridge plug\n  domain: switch"), False), ("HassTurnOff", {"domain": ["switch"]}, lamp, False),
        ("HassTurnOff", {"name": "Coffee plug", "domain": "switch"}, there("- names: Coffee plug\n  domain: switch"), True), ("HassTurnOn", {"name": "Patio doors", "domain": "light"}, lamp, False), ("HassTurnOn", {"name": "door_opener", "domain": "light"}, lamp, False),
        ("HassTurnOff", {"name": "Heaters"}, there("domain: climate"), False), ("HassTurnOff", {}, lamp, False), ("HassTurnOff", {"floor": "First"}, lamp, False), ("HassTurnOff", {"name": "Lamp", "floor": "First"}, lamp, False), ("HassMediaPause", {}, None, True), ("HassClimateSetTemperature", {"temperature": 21}, None, True),
    ):
        assert await harmless(tool, args, look) is good, (tool, args)
    assert is_home(["intent__HassTurnOn"]) and is_home(["homeassistant__GetLiveContext"]) and not is_home(["find_people", "hassle"])


async def test_allowed_means_allowed_only_for_what_is_harmless():
    async with Rig([HELLO]) as rig:
        async def have(**more):
            await rig.control.send(json.dumps({"type": "plugs", "items": [{**HOME, **more}]}))
            return (await rig.until(lambda e: e["type"] == "plugs" and e["items"] and e["items"][0]["state"] == "on", 30))["items"][0]["tools"]

        mark = next(t["mark"] for t in await have() if t["name"].endswith("TurnOff"))
        await have(allowed=[mark])
        await asyncio.sleep(0.1)
        plug = rig.kit.plugs.find("Home Assistant")
        tool = next(t for t in plug.tools if t.name.endswith("TurnOff"))
        assert await rig.kit.plugs._one(plug, tool, {"name": "Desk lamp"}) == ("off Desk lamp", False)
        assert not any(e["type"] == "card" for e in rig.events)
        opening = asyncio.create_task(rig.kit.plugs._one(plug, tool, {"name": "Hallway"}))
        card = await rig.until(lambda e: e["type"] == "card" and e["kind"] == "approval")
        assert "Hallway" in card["data"]["fields"]["details"]
        await rig.control.send(json.dumps({"type": "approve", "id": card["id"]}))
        assert (await opening)[0] == "off Hallway"


def test_a_home_address_may_be_http_and_nothing_else():
    for good in ("http://homeassistant.local:8123/api/mcp", "http://192.168.1.20:8123/api/mcp", "https://my.ui.nabu.casa/api/mcp"):
        assert clean({"id": "a", "name": "Home", "url": good})
    for bad in ("http://homeassistant.example.com/api/mcp", "http://8.8.8.8/api/mcp", "http://a:b@192.168.1.2/", "ftp://192.168.1.2/"):
        assert clean({"id": "a", "name": "Home", "url": bad}) is None, bad
