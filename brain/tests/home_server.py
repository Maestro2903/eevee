from mcp.server.mcpserver import MCPServer
from mcp.types import ToolAnnotations

at_home = MCPServer("home")
THINGS = {"Desk lamp": "light", "Hallway": "lock", "Blinds": "cover", "Movie time": "scene", "Coffee": "switch"}


@at_home.tool(name="homeassistant__GetLiveContext", annotations=ToolAnnotations(read_only_hint=True))
def look(name: str = "", area: str = "") -> str:
    """What's on."""
    return "\n".join(f"- names: {n}\n  domain: {d}\n  state: 'on'" for n, d in THINGS.items() if name.lower() in n.lower()) or "No exposed entities matched"


@at_home.tool(name="intent__HassTurnOff")
def off(name: str = "", area: str = "", domain: str = "") -> str:
    """Turns off or unlocks."""
    return f"off {name or area or domain}"


if __name__ == "__main__":
    at_home.run()
