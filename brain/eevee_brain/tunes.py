import asyncio
import contextlib
import time

from . import music
from .hub import Hub, from_phone
from .spotify import ASK_AGAIN, NeedsAgain, Spotify, SpotifyError


class Asleep(music.MusicError):
    pass


class NotStarted(music.MusicError):
    pass


class Lacks(music.MusicError):
    pass


ASLEEP = "Spotify is asleep on this phone. Open it once, and songs start from here."


class Tunes:
    def __init__(self, hub: Hub, spotify: Spotify, mac: str = ""):
        self._hub, self._spotify, self._mac = hub, spotify, mac
        self._from_afar = True
        self.here: set[str] = set()
        self.away = False

    def prefers(self, phone: str, here: bool) -> None:
        (self.here.add if here else self.here.discard)(phone)

    @property
    def on_phone(self) -> bool:
        return from_phone.get() in self.here

    async def _on_the_mac(self, uri: str) -> dict | None:
        if not music.URI.fullmatch(uri):
            raise music.MusicError("That isn't something Spotify can play.")
        await self._hub.send("music_quietly")
        await music.ready()
        if self._from_afar and self._spotify.connected:
            try:
                if await self._spotify.play_on("Computer", uri, self._mac):
                    return await music.started()
            except SpotifyError:
                self._from_afar = False
        return await music.play_uri(uri)

    async def play(self, uri: str, opens: bool = False, on: str = "") -> dict | None:
        if on == "mac" or not (on == "phone" or self.on_phone):
            if self.away:
                with contextlib.suppress(SpotifyError):
                    await self._spotify.steer("pause")
            self.away = False
            return await self._on_the_mac(uri)
        if not music.URI.fullmatch(uri):
            raise music.MusicError("That isn't something Spotify can play.")
        try:
            if await self._start(uri, opens):
                self.away = True
                await asyncio.sleep(0.6)
                return await self._spotify.playing()
        except NeedsAgain:
            if opens:
                await self._open(uri)
            raise Lacks(ASK_AGAIN + (" For now the song is open in Spotify there." if opens else "")) from None
        except SpotifyError as e:
            if not opens:
                raise NotStarted(str(e)) from None
            await self._open(uri)
            raise music.MusicError(f"{e} The song is open in Spotify on the phone, so it can be started there.") from None
        if not opens:
            raise Asleep(ASLEEP)
        raise music.MusicError("Spotify on the phone didn't answer. The song is open there, so it can be started there.")

    async def _start(self, uri: str, opens: bool) -> bool:
        if await self._spotify.play_on("Smartphone", uri):
            return True
        if not opens:
            return False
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
