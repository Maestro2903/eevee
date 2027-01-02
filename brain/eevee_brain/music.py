import asyncio

from . import winmusic
from .here import WINDOWS
from .spotify import URI

_SEP = "\x1f"

_NOW_PLAYING = f"""
if application "Spotify" is not running then return "off"
tell application "Spotify"
  if player state is stopped then return "stopped"
  set t to current track
  set sep to "{_SEP}"
  return (player state as text) & sep & (name of t) & sep & (artist of t) & sep & (album of t) & sep & (artwork url of t) & sep & (player position as text) & sep & ((duration of t) as text) & sep & (sound volume as text) & sep & (shuffling as text) & sep & (repeating as text)
end tell
"""

_READY = """
if application "Spotify" is not running then return "off"
repeat 25 times
  try
    tell application "Spotify" to get player state
    exit repeat
  on error number n
    if n is -1743 then error number n
    delay 0.4
  end try
end repeat
return "on"
"""

_PLAY = 'tell application "Spotify" to play track "%s"'

_ACTIONS = {
    "play": "play",
    "pause": "pause",
    "toggle": "playpause",
    "next": "next track",
    "previous": "previous track",
    "shuffle": "set shuffling to not shuffling",
    "repeat": "set repeating to not repeating",
}


class MusicError(Exception):
    pass


async def _osascript(script: str, timeout: float = 10) -> str:
    proc = await asyncio.create_subprocess_exec(
        "/usr/bin/osascript", "-e", script,
        stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.PIPE,
    )
    try:
        out, err = await asyncio.wait_for(proc.communicate(), timeout)
    except TimeoutError:
        proc.kill()
        raise MusicError("Spotify didn't respond.") from None
    if proc.returncode:
        text = err.decode()
        if "-1743" in text:
            raise MusicError(
                "Eevee isn't allowed to control Spotify yet. Turn it on in System Settings, "
                "Privacy & Security, Automation."
            )
        if "-1728" in text or "-10814" in text:
            raise MusicError("Spotify has nothing to play right now, or isn't installed.")
        raise MusicError("Spotify couldn't do that.")
    return out.decode().rstrip("\n")


def _number(text: str) -> float:
    return float(text.replace(",", "."))


def parse_now_playing(text: str) -> dict | None:
    parts = text.split(_SEP)
    if len(parts) != 10:
        return None
    state, title, artist, album, artwork, position, duration, volume, shuffling, repeating = parts
    return {
        "playing": state == "playing",
        "title": title,
        "artist": artist,
        "album": album,
        "artwork": artwork if artwork.startswith("https://") else None,
        "position": _number(position),
        "duration": _number(duration) / 1000,
        "volume": _number(volume),
        "shuffling": shuffling == "true",
        "repeating": repeating == "true",
    }


async def now_playing() -> dict | None:
    return await winmusic.now_playing() if WINDOWS else parse_now_playing(await _osascript(_NOW_PLAYING))


async def ready() -> None:
    if WINDOWS:
        if not await winmusic.ready():
            raise MusicError("Spotify isn't installed on this PC, or didn't start.")
        return
    for _ in range(20):
        if await _osascript(_READY, timeout=30) == "on":
            return
        proc = await asyncio.create_subprocess_exec("/usr/bin/open", "-g", "-j", "-a", "Spotify", stdout=asyncio.subprocess.DEVNULL, stderr=asyncio.subprocess.DEVNULL)
        if await proc.wait():
            raise MusicError("Spotify isn't installed on this Mac.")
        await asyncio.sleep(0.5)
    raise MusicError("Spotify didn't start.")


async def play_uri(uri: str) -> dict | None:
    if not URI.fullmatch(uri):
        raise MusicError("That isn't something Spotify can play.")
    await (winmusic.play(uri) if WINDOWS else _osascript(_PLAY % uri, timeout=60))
    return await started()


async def started() -> dict | None:
    track = None
    for _ in range(8):
        await asyncio.sleep(0.25)
        track = await now_playing()
        if track and track["playing"] and track["position"] < 3:
            break
    return track


async def adjust(what: str, value: float) -> dict | None:
    if WINDOWS:
        if not await (winmusic.seek(value) if what == "seek" else winmusic.volume(value)):
            raise MusicError("Spotify isn't open, or plays nothing.")
        return await now_playing()
    if await _osascript(_NOW_PLAYING) == "off":
        raise MusicError("Spotify isn't open.")
    if what == "seek":
        await _osascript(f'tell application "Spotify" to set player position to {max(0, int(value))}')
    else:
        await _osascript(f'tell application "Spotify" to set sound volume to {min(100, max(0, int(value)))}')
    return await now_playing()


async def control(action: str) -> dict | None:
    if action not in _ACTIONS:
        raise MusicError(f"Unknown action: {action}")
    if WINDOWS:
        if action == "play":
            await ready()
        if not await winmusic.act(action):
            raise MusicError("Spotify has nothing to play right now.")
        await asyncio.sleep(0.35)
        return await now_playing()
    if action != "play" and await _osascript(_NOW_PLAYING) == "off":
        raise MusicError("Spotify isn't open.")
    if action == "play":
        await ready()
    await _osascript(f'tell application "Spotify" to {_ACTIONS[action]}')
    await asyncio.sleep(0.35)
    return await now_playing()
