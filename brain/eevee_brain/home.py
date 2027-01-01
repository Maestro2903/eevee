import re
from collections.abc import Awaitable, Callable
from typing import Any

SAFE = {"light", "fan", "media_player", "humidifier", "vacuum"}
HARMLESS = SAFE | {"climate", "switch"}
_TOOLS = re.compile(r"Hass(LightSet|Media\w+|SetVolume\w*|FanSetSpeed|ClimateSetTemperature|Humidifier\w+|Vacuum\w+|ListAddItem|ListCompleteItem|ShoppingList\w+|\w*Timer\w*)")
_SWITCHES = re.compile(r"Hass(TurnOn|TurnOff)")
_GRAVE = re.compile(r"door|gate|garage|lock|alarm|siren|security|boiler|heater|heating|furnace|oven|stove|cooker|\bhobs?\b|pump|valve|\bgas\b|water|sauna|medical|server|router|fridge|freezer", re.IGNORECASE)
_DOMAIN = re.compile(r"""domain["']?:\s*["']?(\w+)""")
CUT = "(The rest was left out.)"


def plain(name: str) -> str:
    return name.rsplit("__", 1)[-1]


def is_home(names: list[str]) -> bool:
    return any(plain(n).startswith("Hass") or n.startswith("homeassistant__") for n in names)


def looks(names: list[str]) -> str:
    return next((n for n in names if plain(n) == "GetLiveContext"), "")


async def harmless(tool: str, args: dict, look: Callable[[dict], Awaitable[tuple[str, bool]]] | None) -> bool:
    if _GRAVE.search(" ".join(str(args.get(k) or "") for k in ("name", "area", "floor", "device_class"))):
        return False
    if _TOOLS.fullmatch(plain(tool)):
        return True
    if not _SWITCHES.fullmatch(plain(tool)):
        return False
    given = args.get("domain")
    domains = {str(d).lower() for d in (given if isinstance(given, list) else [given]) if d}
    if domains:
        if not domains <= HARMLESS:
            return False
        if domains <= SAFE:
            return True
    where: dict[str, Any] = {k: args[k] for k in ("name", "area") if isinstance(args.get(k), str) and args[k].strip()}
    if not where or args.get("floor") or not look:
        return False
    text, bad = await look(where)
    found = {d.lower() for d in _DOMAIN.findall(text)}
    return not bad and CUT not in text and bool(found) and found <= HARMLESS and not _GRAVE.search(text)
