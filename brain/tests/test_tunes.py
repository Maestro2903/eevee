import pytest
from fastapi import FastAPI, Request
from fastapi.responses import JSONResponse, Response

from eevee_brain import music, tunes
from eevee_brain.config import Config
from eevee_brain.hub import from_phone
from eevee_brain.spotify import Spotify
from standins import serve

SONG = "spotify:track:abc123"


def spotify() -> FastAPI:
    app = FastAPI()
    s = app.state
    s.did, s.awake, s.scope, s.playing, s.mac, s.premium, s.faults, s.gone, s.passes = [], True, True, True, False, True, 0, False, 0

    @app.post("/api/token")
    async def token():
        s.passes += 1
        return {"access_token": "at", "expires_in": 3600}

    @app.get("/v1/me/player/devices")
    async def devices():
        if not s.scope:
            return JSONResponse({"error": {"status": 401, "message": "Permissions missing"}} if s.scope is None else {"error": {"status": 403, "message": "Insufficient client scope"}}, 401 if s.scope is None else 403)
        return {"devices": [*([{"id": "mac", "type": "Computer", "name": "My Mac"}, {"id": "other", "type": "Computer", "name": "Office"}] if s.mac else []), *([{"id": "ph", "type": "Smartphone"}] if s.awake else [])]}

    @app.put("/v1/me/player/play")
    async def play(request: Request, device_id: str = ""):
        if not s.premium:
            return JSONResponse({"error": {"status": 403, "message": "Premium required"}}, 403)
        if s.faults:
            s.faults -= 1
            return JSONResponse({"error": {"status": 502, "message": "Bad gateway."}}, 502)
        if s.gone:
            return JSONResponse({"error": {"status": 404, "message": "Device not found", "reason": "NO_ACTIVE_DEVICE"}}, 404)
        s.did.append(("play", device_id, await request.json() if await request.body() else None))
        s.playing = True
        return Response(status_code=204)

    @app.get("/v1/me/player")
    async def now():
        return {"is_playing": s.playing, "progress_ms": 4000, "shuffle_state": False, "repeat_state": "off", "device": {"type": "Smartphone", "volume_percent": 40},
                "item": {"name": "Midnight City", "duration_ms": 243000, "artists": [{"name": "M83"}], "album": {"name": "Hurry Up", "images": [{"url": "https://i.example/a.jpg"}]}}}

    @app.api_route("/v1/me/player/{what}", methods=["PUT", "POST"])
    async def steer(what: str, request: Request):
        s.did.append((what, dict(request.query_params)))
        s.playing = what != "pause"
        return Response(status_code=204)

    return app


class Phone:
    def __init__(self, app):
        self.app, self.opened, self.sent = app, [], []

    async def send(self, type_, **_):
        self.sent.append(type_)

    async def ask_phone(self, phone, type_, timeout, **what):
        self.opened.append((phone, what["what"]))
        self.app.state.awake = True
        return {}


async def test_a_song_asked_for_on_the_phone_plays_there(monkeypatch):
    app = spotify()
    server, port, task = await serve(app)
    base = f"http://127.0.0.1:{port}"
    mac = []

    async def on_mac(what, *_):
        mac.append(what)
        return {"title": "On the Mac"}

    async def is_ready():
        ...

    async def started():
        return {"title": "Started from afar"}

    for name in ("play_uri", "control"):
        monkeypatch.setattr(music, name, on_mac)
    monkeypatch.setattr(music, "ready", is_ready)
    monkeypatch.setattr(music, "started", started)

    async def saved(_):
        ...

    hub = Phone(app)
    t = tunes.Tunes(hub, Spotify(Config(token="t", spotify_client_id="x", spotify_token="r", spotify_api=base, spotify_accounts=base), saved), "My Mac")
    assert (await t.play(SONG))["title"] == "On the Mac" and mac == [SONG] and app.state.did == []
    here = from_phone.set("p1")
    try:
        await t.play(SONG)
        assert mac == [SONG, SONG] and app.state.did == []
        t.prefers("p1", True)
        track = await t.play(SONG)
        assert app.state.did == [("play", "ph", {"uris": [SONG]})] and track["where"] == "iPhone" and track["title"] == "Midnight City" and hub.opened == []
        await t.control("toggle")
        await t.control("previous")
        await t.adjust("seek", 12)
        assert app.state.did[1:] == [("pause", {}), ("previous", {}), ("seek", {"position_ms": "12000"})] and len(mac) == 2
        app.state.faults, before = 2, len(app.state.did)
        await t.play(SONG)
        assert app.state.did[before:] == [("play", "ph", {"uris": [SONG]})] and not app.state.faults, "a fault of Spotify's own is tried again"
        app.state.faults = 9
        with pytest.raises(tunes.NotStarted, match="having trouble"):
            await t.play(SONG)
        assert len(mac) == 2
        await t.play(SONG, on="mac")
        assert mac == [SONG] * 3, "on my Mac means the Mac, whatever the phone chose"
        app.state.faults, app.state.gone = 0, True
        with pytest.raises(tunes.Asleep):
            await t.play(SONG)
        app.state.gone = False
        await t.play(SONG)
        app.state.awake = False
        with pytest.raises(tunes.Asleep):
            await t.play("spotify:playlist:gym1")
        assert hub.opened == [], "Spotify is never opened unless they ask"
        await t.play("spotify:playlist:gym1", opens=True)
        assert hub.opened == [("p1", "spotify:playlist:gym1")] and app.state.did[-1] == ("play", "ph", {"context_uri": "spotify:playlist:gym1"})
        app.state.scope = False
        with pytest.raises(music.MusicError, match="Connect Spotify again"):
            await t.play(SONG)
        assert len(hub.opened) == 1
        with pytest.raises(music.MusicError):
            await t.play(SONG, opens=True)
        assert hub.opened[-1] == ("p1", SONG)
        app.state.scope, passes = None, app.state.passes
        with pytest.raises(tunes.Lacks, match="Connect Spotify again"):
            await t.play(SONG)
        assert app.state.passes == passes, "a missing permission isn't a used-up sign-in"
        app.state.scope = True
        with pytest.raises(music.MusicError):
            await t.play("https://example.com")
    finally:
        from_phone.reset(here)
    await t.play(SONG)
    assert app.state.did[-1][0] == "pause" and mac[-1] == SONG and not t.away
    app.state.mac, mac[:] = True, []
    assert (await t.play(SONG))["title"] == "Started from afar" and app.state.did[-1] == ("play", "mac", {"uris": [SONG]}) and not mac and hub.sent[-1] == "music_quietly"
    app.state.premium = False
    assert (await t.play(SONG))["title"] == "On the Mac" and mac == [SONG], "without Premium the Mac's own way is used"
    server.should_exit = True
    await task
