import asyncio
import contextlib
import time

from . import music
from .hub import Hub, from_phone
from .spotify import ASK_AGAIN, NeedsAgain, Spotify, SpotifyError


class Tunes:
    def __init__(self, hub: Hub, spotify: Spotify):
        self._hub, self._spotify = hub, spotify
        self.here: set[str] = set()
        self.away = False

    def prefers(self, phone: str, here: bool) -> None:
        (self.here.add if here else self.here.discard)(phone)

    @property
    def on_phone(self) -> bool:
        return from_phone.get() in self.here

    async def play(self, uri: str) -> dict | None:
        if not self.on_phone:
            if self.away:
                with contextlib.suppress(SpotifyError):
                    await self._spotify.steer("pause")
            self.away = False
            return await music.play_uri(uri)
        if not music.URI.fullmatch(uri):
            raise music.MusicError("That isn't something Spotify can play.")
        try:
            if await self._start(uri):
                self.away = True
                await asyncio.sleep(0.6)
                return await self._spotify.playing()
        except NeedsAgain:
            await self._open(uri)
            raise music.MusicError(ASK_AGAIN) from None
        except SpotifyError as e:
            await self._open(uri)
            raise music.MusicError(f"{e} The song is open in Spotify on the iPhone, so it can be started there.") from None
        raise music.MusicError("Spotify on the iPhone didn't answer. The song is open there, so it can be started there.")

    async def _start(self, uri: str) -> bool:
        if await self._spotify.play_on("Smartphone", uri):
            return True
        await self._open(uri)
        end = time.monotonic() + 9
        while time.monotonic() < end:
            await asyncio.sleep(1)
            if await self._spotify.play_on("Smartphone", uri):
                return True
        return False

    async def _open(self, uri: str) -> None:
        if phone := from_phone.get():
            await self._hub.ask_phone(phone, "use_phone", 6, action="music", what=uri)

    async def now(self) -> dict | None:
        if self.away or self.on_phone:
            with contextlib.suppress(SpotifyError):
                track = await self._spotify.playing()
                self.away = bool(track and track["where"])
                if self.away:
                    return track
        return await music.now_playing()

    async def control(self, action: str) -> dict | None:
        return await self._steer(action) if await self._is_away() else await music.control(action)

    async def adjust(self, what: str, value: float) -> dict | None:
        return await self._steer(what, value) if await self._is_away() else await music.adjust(what, value)

    async def _is_away(self) -> bool:
        if not (self.away or self.on_phone) or not self._spotify.connected:
            return False
        with contextlib.suppress(SpotifyError):
            track = await self._spotify.playing()
            self.away = bool(track and track["where"])
        return self.away

    async def _steer(self, action: str, value: float = 0) -> dict | None:
        try:
            await self._spotify.steer(action, value)
            await asyncio.sleep(0.4)
            return await self._spotify.playing()
        except SpotifyError as e:
            raise music.MusicError(str(e)) from None
