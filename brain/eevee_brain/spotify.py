import asyncio
import base64
import contextlib
import hashlib
import hmac
import json
import re
import secrets
import time
from collections.abc import Awaitable, Callable
from urllib.parse import parse_qs, urlencode, urlsplit

import httpx
from loguru import logger

from .config import Config
from .logins import Away, Logins

PORT = 8765
REDIRECT = f"http://127.0.0.1:{PORT}/callback"
SCOPES = "playlist-read-private user-read-playback-state user-modify-playback-state"
KINDS = ("track", "album", "artist", "playlist")
URI = re.compile(r"spotify:(track|album|artist|playlist):[A-Za-z0-9]{1,64}")

_PAGE = """<!doctype html><meta charset=utf-8><title>Eevee</title>
<style>:root{{color-scheme:light dark}}body{{font:20px system-ui;display:grid;place-items:center;height:90vh}}</style>
<p>{}</p>"""


class SpotifyError(Exception):
    ...


ASK_AGAIN = "Connect Spotify again in Eevee's Settings on your Mac, under Accounts. It then may start songs on your phone."
_WAITS = (0.3, 0.9)


class NeedsAgain(SpotifyError):
    ...


class NobodyThere(SpotifyError):
    ...


class NotConnected(SpotifyError):
    def __init__(self):
        super().__init__("Spotify isn't connected yet.")


class Spotify:
    def __init__(self, config: Config, on_token: Callable[[str], Awaitable[None]]):
        self._config = config
        self._on_token = on_token
        self._refresh = config.spotify_token
        self.shared: Logins | None = None
        self._refused = ""
        self.renewing = False
        self._access = ""
        self._expires = 0.0
        self._lock = asyncio.Lock()
        self._at_work: set[asyncio.Task[str]] = set()
        self._sign_in: asyncio.Task | None = None
        self._http = httpx.AsyncClient(timeout=10)

    @property
    def connected(self) -> bool:
        return bool(self._refresh)

    def took(self, tokens: str) -> str:
        there = _read(tokens)
        if there.get("refresh") and there["refresh"] != self._refresh:
            self._refresh, self._access = there["refresh"], ""
            return self._refresh
        return ""

    async def _pass(self) -> str:
        async with self._lock:
            if not self._refresh:
                raise NotConnected
            if not self._access or time.monotonic() > self._expires:
                await self._renew()
            return self._access

    def _done(self, task: asyncio.Task[str]) -> None:
        self._at_work.discard(task)
        if not task.cancelled():
            task.exception()

    async def _renew(self) -> None:
        if not (self.shared and self.shared.on):
            try:
                await self._token(grant_type="refresh_token", refresh_token=self._refresh)
            except NotConnected:
                await self.disconnect()
                raise
            return
        try:
            for _ in range(60):
                had = await self.shared.get("spotify", "tokens", now=True)
                there = _read(had)
                self._refresh = there.get("refresh") or self._refresh
                if there.get("access") and there["access"] != self._refused and there.get("until", 0) > time.time() + 60:
                    self._access, self._expires = there["access"], time.monotonic() + min(there["until"] - time.time(), 3600) - 60
                    return
                if not self.shared.held("spotify", "tokens", had):
                    mark = secrets.token_hex(8)
                    held = json.dumps({"refresh": self._refresh, "busy": time.time() + 40, "by": mark})
                    if await self.shared.swap("spotify", "tokens", had, held):
                        break
                await asyncio.sleep(0.6)
            else:
                raise SpotifyError("Spotify's sign-in is being renewed on your phone. Try again in a moment.")
        except Away:
            raise SpotifyError("Your Cloudflare couldn't be reached for Spotify's sign-in. Try again in a moment.") from None
        lone, self.renewing = self.shared.lone, True
        try:
            used = self._refresh
            await self._token(grant_type="refresh_token", refresh_token=used)
        except NotConnected:
            newest = _read(await self.shared.get("spotify", "tokens", now=True))
            if not self._refresh:
                raise
            if newest.get("refresh") not in (None, used):
                self._refresh, self._access = newest["refresh"], ""
                raise SpotifyError("Spotify's sign-in was just renewed on your phone. Try again.") from None
            if lone:
                self.shared.undo("spotify", "tokens", had)
                raise SpotifyError("Spotify's newest sign-in may be on your Cloudflare, which couldn't be reached. Try again later, or connect Spotify again in Settings.") from None
            if "busy" in there:
                with contextlib.suppress(Away):
                    await self.shared.swap("spotify", "tokens", held, had)
                raise SpotifyError("Spotify's newest sign-in is on your phone. Open Eevee there once, or connect Spotify again in Settings.") from None
            await self.disconnect()
            raise
        except SpotifyError:
            with contextlib.suppress(Away):
                await self.shared.swap("spotify", "tokens", held, had if "busy" in there else json.dumps({"refresh": self._refresh}))
            raise
        finally:
            self.renewing = False
        with contextlib.suppress(Away):
            if await self.shared.swap("spotify", "tokens", held, self.tokens):
                return
        if not self._refresh:
            raise NotConnected
        self.shared.have("spotify", {"spotify": ({"client": self._config.spotify_client_id}, {"tokens": self.tokens})}, ("spotify", "tokens"))

    @property
    def tokens(self) -> str:
        return json.dumps({"refresh": self._refresh, **({"access": self._access, "until": time.time() + self._expires - time.monotonic() + 60} if self._access else {})})

    async def connect(self, open_url: Callable[[str], Awaitable[None]]) -> None:
        if self._sign_in:
            self._sign_in.cancel()
            await asyncio.gather(self._sign_in, return_exceptions=True)
        self._sign_in = asyncio.create_task(self._do_sign_in(open_url))
        await self._sign_in

    async def _do_sign_in(self, open_url) -> None:
        if not self._config.spotify_client_id:
            raise SpotifyError("Spotify needs a client ID first. docs/getting-started.md shows how to add one.")
        verifier, state = secrets.token_urlsafe(64), secrets.token_urlsafe(24)
        answer: asyncio.Future[str] = asyncio.get_running_loop().create_future()

        async def serve(reader: asyncio.StreamReader, writer: asyncio.StreamWriter):
            status, text = "404 Not Found", "Nothing here."
            try:
                line = (await asyncio.wait_for(reader.readline(), 5)).decode("latin-1").split(" ")
                url = urlsplit(line[1]) if len(line) > 1 else urlsplit("")
                query = {k: v[0] for k, v in parse_qs(url.query).items()}
                if url.path == "/callback" and hmac.compare_digest(
                    query.get("state", "").encode(), state.encode()
                ):
                    status = "200 OK"
                    if "code" in query:
                        text = "Spotify is connected. You can close this page."
                        if not answer.done():
                            answer.set_result(query["code"])
                    else:
                        text = "Spotify wasn't connected. You can close this page."
                        if not answer.done():
                            answer.set_exception(SpotifyError("Spotify sign-in was cancelled."))
                body = _PAGE.format(text).encode()
                writer.write(
                    f"HTTP/1.1 {status}\r\nContent-Type: text/html; charset=utf-8\r\n"
                    f"Content-Length: {len(body)}\r\nCache-Control: no-store\r\n"
                    "Referrer-Policy: no-referrer\r\nConnection: close\r\n\r\n".encode() + body
                )
                await writer.drain()
            except (TimeoutError, ConnectionError, ValueError):
                pass
            finally:
                writer.close()

        try:
            server = await asyncio.start_server(serve, "127.0.0.1", PORT)
        except OSError:
            raise SpotifyError(f"Another app is using port {PORT}, which Spotify sign-in needs.") from None
        async with server:
            challenge = base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest())
            await open_url(
                f"{self._config.spotify_accounts}/authorize?"
                + urlencode(
                    {
                        "client_id": self._config.spotify_client_id,
                        "response_type": "code",
                        "redirect_uri": REDIRECT,
                        "scope": SCOPES,
                        "state": state,
                        "code_challenge_method": "S256",
                        "code_challenge": challenge.rstrip(b"=").decode(),
                    }
                )
            )
            try:
                code = await asyncio.wait_for(answer, 300)
            except TimeoutError:
                raise SpotifyError("Spotify sign-in timed out. Try connecting again.") from None
        async with self._lock:
            await self._token(
                grant_type="authorization_code",
                code=code,
                redirect_uri=REDIRECT,
                code_verifier=verifier,
            )

    async def disconnect(self) -> None:
        self._refresh = self._access = ""
        await self._on_token("")

    async def _token(self, **form: str) -> None:
        try:
            r = await self._http.post(
                f"{self._config.spotify_accounts}/api/token",
                data={"client_id": self._config.spotify_client_id, **form},
            )
        except httpx.HTTPError:
            raise SpotifyError("Eevee can't reach Spotify right now.") from None
        if r.status_code >= 500 or r.status_code == 429:
            raise SpotifyError("Spotify is having trouble. Try again in a moment.")
        if r.status_code != 200:
            if form["grant_type"] == "refresh_token":
                raise NotConnected
            raise SpotifyError("Spotify didn't accept the sign-in. Try connecting again.")
        if form["grant_type"] == "refresh_token" and not self._refresh:
            raise NotConnected
        data = r.json()
        self._access = data["access_token"]
        self._expires = time.monotonic() + data.get("expires_in", 3600) - 60
        if new := data.get("refresh_token"):
            if new != self._refresh:
                self._refresh = new
                await self._on_token(new)

    async def _call(self, method: str, path: str, body: dict | None = None, **params) -> dict:
        refused, waits = False, list(_WAITS) if method != "POST" else []
        while True:
            task = asyncio.create_task(self._pass())
            self._at_work.add(task)
            task.add_done_callback(self._done)
            access = await asyncio.shield(task)
            try:
                r = await self._http.request(
                    method, f"{self._config.spotify_api}{path}", params=params, json=body,
                    headers={"Authorization": f"Bearer {access}"},
                )
            except httpx.HTTPError:
                raise SpotifyError("Eevee can't reach Spotify right now.") from None
            lacks = r.status_code in (401, 403) and any(word in r.text.lower() for word in ("scope", "permissions missing"))
            if r.status_code == 401 and not refused and not lacks:
                refused, self._refused, self._access = True, access, ""
                continue
            if r.status_code >= 500 and waits:
                await asyncio.sleep(waits.pop(0))
                continue
            break
        if r.status_code >= 400:
            logger.warning(f"Spotify answered {r.status_code} to {method} {re.sub(r'/[A-Za-z0-9]{15,}', '/…', path)}: {_why(r)}")
        if r.status_code == 404 and "/player" in path:
            raise NobodyThere("Nothing is playing in Spotify yet, so there's no queue to add to." if path.endswith("/queue") else "Nothing is playing in Spotify.")
        if lacks:
            raise NeedsAgain(ASK_AGAIN)
        if r.status_code == 403 and "volume" in r.text.lower():
            raise SpotifyError("That device doesn't let Spotify change its volume. Use its own buttons.")
        if r.status_code == 403:
            raise SpotifyError("Spotify refused. This needs Spotify Premium." if "premium" in r.text.lower() else "Spotify refused that.")
        if r.status_code == 429:
            raise SpotifyError("Spotify is asking Eevee to slow down. Try again in a minute.")
        if r.status_code >= 500:
            raise SpotifyError("Spotify's own service is having trouble.")
        if r.status_code >= 400:
            raise SpotifyError("Spotify couldn't do that.")
        return r.json() if r.content and "json" in r.headers.get("content-type", "") else {}

    async def search(self, query: str, kind: str = "track", limit: int = 5) -> list[dict]:
        if kind not in KINDS:
            raise SpotifyError(f"Eevee can't search for {kind}.")
        if kind == "playlist":
            mine = await self._my_playlists(query)
            if mine:
                return mine
        data = await self._call("GET", "/v1/search", q=query, type=kind, limit=limit)
        return tidy((data.get(f"{kind}s") or {}).get("items"))

    async def playlists(self) -> list[dict]:
        return tidy((await self._call("GET", "/v1/me/playlists", limit=50)).get("items"))

    async def artists(self) -> list[str]:
        names: list[str] = []
        for playlist in (await self.playlists())[:6]:
            try:
                data = await self._call("GET", f"/v1/playlists/{playlist['uri'].split(':')[-1]}/items", limit=50)
            except SpotifyError:
                continue
            for item in data.get("items") or []:
                song = (item or {}).get("item") or (item or {}).get("track") or {}
                names += [a["name"] for a in song.get("artists") or [] if a.get("name")]
        return names

    async def _my_playlists(self, name: str) -> list[dict]:
        data = await self._call("GET", "/v1/me/playlists", limit=50)
        want = _plain(name)
        found = [p for p in tidy(data.get("items")) if want and want in _plain(p["title"])]
        return sorted(found, key=lambda p: len(p["title"]))[:5]

    async def play_on(self, kind: str, uri: str, named: str = "") -> bool:
        there = (await self._call("GET", "/v1/me/player/devices")).get("devices") or []
        fit = [d for d in there if d.get("type") == kind and d.get("id") and not d.get("is_restricted")]
        if kind == "Computer":
            fit = [d for d in fit if _plain(str(d.get("name", ""))) == _plain(named)] or (fit if len(fit) == 1 else [])
        device = fit[0]["id"] if fit else None
        if not device:
            return False
        try:
            await self._call("PUT", "/v1/me/player/play", {"uris": [uri]} if uri.startswith("spotify:track:") else {"context_uri": uri}, device_id=device)
        except NobodyThere:
            return False
        return True

    async def playing(self) -> dict | None:
        now = await self._call("GET", "/v1/me/player")
        song = now.get("item")
        if not song or not song.get("name"):
            return None
        device, album = now.get("device") or {}, song.get("album") or {}
        art = next((i["url"] for i in album.get("images") or [] if str(i.get("url", "")).startswith("https://")), None)
        return {
            "playing": bool(now.get("is_playing")), "title": song["name"], "artist": ", ".join(a["name"] for a in song.get("artists") or [] if a.get("name")),
            "album": album.get("name", ""), "artwork": art, "position": (now.get("progress_ms") or 0) / 1000, "duration": (song.get("duration_ms") or 0) / 1000,
            "volume": device.get("volume_percent") if device.get("volume_percent") is not None else 50, "shuffling": bool(now.get("shuffle_state")),
            "repeating": now.get("repeat_state", "off") != "off", "where": "iPhone" if device.get("type") == "Smartphone" else "",
        }

    async def steer(self, action: str, value: float = 0) -> None:
        if action in ("toggle", "shuffle", "repeat"):
            now = await self.playing() or {}
            if action == "toggle":
                action = "pause" if now.get("playing") else "play"
            else:
                on = not now.get("shuffling" if action == "shuffle" else "repeating")
                await self._call("PUT", f"/v1/me/player/{action}", state=("true" if on else "false") if action == "shuffle" else ("context" if on else "off"))
                return
        match action:
            case "play" | "pause":
                await self._call("PUT", f"/v1/me/player/{action}")
            case "next" | "previous":
                await self._call("POST", f"/v1/me/player/{action}")
            case "seek":
                await self._call("PUT", "/v1/me/player/seek", position_ms=max(0, int(value * 1000)))
            case "volume":
                await self._call("PUT", "/v1/me/player/volume", volume_percent=min(100, max(0, int(value))))

    async def queue(self, uri: str) -> None:
        await self._call("POST", "/v1/me/player/queue", uri=uri)


def _why(r: httpx.Response) -> str:
    try:
        said = r.json()["error"]
        return str(said.get("reason") or said.get("message") or "")[:120] if isinstance(said, dict) else str(said)[:120]
    except (ValueError, KeyError, TypeError):
        return ""


def _read(tokens: str | None) -> dict:
    try:
        there = json.loads(tokens or "{}")
    except ValueError:
        return {}
    good = isinstance(there, dict)
    return {**{k: there[k] for k in ("refresh", "access") if isinstance(there.get(k), str)}, **{k: there[k] for k in ("until", "busy") if isinstance(there.get(k), (int, float))}} if good else {}


def _plain(text: str) -> str:
    words = re.findall(r"\w+", text.lower())
    return " ".join(w for w in words if w not in ("my", "the", "playlist"))


def tidy(items: list | None) -> list[dict]:
    out = []
    for item in items or []:
        if not item or not URI.fullmatch(item.get("uri") or ""):
            continue
        album = item.get("album") or {}
        images = item.get("images") or album.get("images") or []
        by = ", ".join(a["name"] for a in item.get("artists") or [])
        by = by or (item.get("owner") or {}).get("display_name") or ""
        fit = [i for i in images if (i.get("width") or 300) >= 128]
        art = (fit or images or [{}])[-1].get("url") or ""
        out.append(
            {
                "uri": item["uri"],
                "title": item.get("name") or "",
                "by": by,
                "artwork": art if art.startswith("https://") else None,
                "duration": (item.get("duration_ms") or 0) / 1000,
            }
        )
    return out
