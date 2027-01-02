import asyncio
import contextlib
import os
from datetime import UTC, datetime, timedelta
from pathlib import Path

from . import windows


async def _sessions() -> list:
    from winrt.windows.media.control import GlobalSystemMediaTransportControlsSessionManager as Manager

    return list((await Manager.request_async()).get_sessions())


async def _spotify():
    with contextlib.suppress(OSError):
        for one in await _sessions():
            if "spotify" in one.source_app_user_model_id.lower():
                return one
    return None


def _running() -> bool:
    return bool(windows.processes("spotify.exe"))


def _volume(level: float | None = None) -> float:
    import comtypes
    from pycaw.pycaw import AudioUtilities

    comtypes.CoInitialize()
    try:
        found = 1.0
        for one in AudioUtilities.GetAllSessions():
            if one.Process and one.Process.name().lower() == "spotify.exe":
                if level is not None:
                    one.SimpleAudioVolume.SetMasterVolume(level, None)
                found = one.SimpleAudioVolume.GetMasterVolume()
        return found
    finally:
        comtypes.CoUninitialize()


def where(position: timedelta, updated: datetime, playing: bool, end: timedelta, now: datetime | None = None) -> float:
    at = position.total_seconds()
    if playing and updated.year > 2000:
        at += max(0.0, ((now or datetime.now(UTC)) - updated).total_seconds())
    return round(min(at, end.total_seconds() or at), 1)


async def now_playing() -> dict | None:
    if not (one := await _spotify()):
        return None
    try:
        about = await one.try_get_media_properties_async()
        info, line = one.get_playback_info(), one.get_timeline_properties()
    except OSError:
        return None
    if not about or not about.title:
        return None
    playing = int(info.playback_status) == 4
    with contextlib.suppress(Exception):
        loud = await asyncio.to_thread(_volume)
        return _said(about, info, line, playing, loud)
    return _said(about, info, line, playing, 1.0)


def _said(about, info, line, playing: bool, loud: float) -> dict:
    return {
        "playing": playing, "title": about.title, "artist": about.artist or about.album_artist, "album": about.album_title, "artwork": None,
        "position": where(line.position, line.last_updated_time, playing, line.end_time), "duration": line.end_time.total_seconds(),
        "volume": round(loud * 100), "shuffling": bool(info.is_shuffle_active), "repeating": int(info.auto_repeat_mode or 0) != 0,
    }


def _program() -> Path | None:
    mine = Path(os.environ.get("APPDATA", "")) / "Spotify" / "Spotify.exe"
    return mine if mine.is_file() else None


async def ready() -> bool:
    if await asyncio.to_thread(_running):
        return True
    if program := _program():
        await asyncio.create_subprocess_exec(str(program), "--minimized")
    elif not await asyncio.to_thread(windows.knows, "spotify"):
        return False
    else:
        await asyncio.to_thread(windows.open_address, "spotify:")
    for _ in range(40):
        await asyncio.sleep(0.5)
        if await asyncio.to_thread(_running):
            await asyncio.sleep(2)
            await asyncio.to_thread(windows.tuck, "spotify.exe")
            return True
    return False


async def play(uri: str) -> None:
    before = await asyncio.to_thread(windows.seen, "spotify.exe")
    await asyncio.to_thread(windows.open_address, uri)
    for _ in range(12):
        await asyncio.sleep(0.4)
        if not before:
            await asyncio.to_thread(windows.tuck, "spotify.exe")
        now = await now_playing()
        if now and now["playing"] and now["position"] < 6:
            return
    if one := await _spotify():
        await one.try_play_async()


async def act(action: str) -> bool:
    if not (one := await _spotify()):
        return False
    info = one.get_playback_info()
    match action:
        case "play": done = one.try_play_async()
        case "pause": done = one.try_pause_async()
        case "toggle": done = one.try_toggle_play_pause_async()
        case "next": done = one.try_skip_next_async()
        case "previous": done = one.try_skip_previous_async()
        case "shuffle": done = one.try_change_shuffle_active_async(not info.is_shuffle_active)
        case _:
            from winrt.windows.media import MediaPlaybackAutoRepeatMode as Repeat

            done = one.try_change_auto_repeat_mode_async(Repeat.NONE if int(info.auto_repeat_mode or 0) else Repeat.LIST)
    return bool(await done)


async def seek(secs: float) -> bool:
    one = await _spotify()
    return bool(one and await one.try_change_playback_position_async(int(max(0, secs) * 10_000_000)))


async def volume(level: float) -> bool:
    if not await asyncio.to_thread(_running):
        return False
    await asyncio.to_thread(_volume, min(100, max(0, level)) / 100)
    return True
