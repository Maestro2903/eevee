import asyncio
import base64
import contextlib
import json
import time

import pytest
from mcp.client.oauth._records import Record
from mcp.client.oauth._stores import StoreKey
from mcp.client.oauth._models import AuthContext
from mcp.client.oauth._token_state import TokenState

from eevee_brain import spotify
from eevee_brain.config import Config
from eevee_brain.knowledge import Knowledge
from eevee_brain.logins import Away, Logins, seal, tag, unseal
from eevee_brain.plugs import Secrets
from standins import *
from test_brain import HELLO
from test_link import KEY, MAC, Pocket, paired

LOCK = base64.urlsafe_b64encode(bytes(range(32))).decode().rstrip("=")
PHONES = [{"id": "0" * 16, "pass": "ab" * 32}]
PLACE = "https://mcp.example.com/mcp"


@contextlib.asynccontextmanager
async def mac(tmp_path, far=None, name="d"):
    """One Mac on a pretend relay."""
    mine = far is None
    if mine:
        far = relay(KEY, MAC)
        far.server, far.port, far.task = await serve(far)
    k, came, handed = Knowledge(tmp_path / name, tmp_path / "f", embedder=lambda *_a, **_k: None), [], []

    async def learned(*what):
        came.append(what)

    async def renew(lock):
        return lock

    async def hand(lock):
        handed.append(lock)

    one = Logins(f"http://127.0.0.1:{far.port}", MAC, LOCK, k, learned, renew, hand)
    one.k, one.came, one.handed, one.far, one.soon = k, came, handed, far, lambda *_: None
    yield one
    await one.close()
    if mine:
        far.server.should_exit = far.server.force_exit = True
        await asyncio.wait([far.task], timeout=5)


def there(one, name):
    row = one.far.state.logins[name]
    return unseal(one._lock, name, row["sealed"])[:2]


def renewed_by_phone(one, name, **kept):
    row = one.far.state.logins[name]
    spec, had, n = unseal(one._lock, name, row["sealed"])
    one.far.state.login_turn += 1
    one.far.state.logins[name] = {"sealed": seal(one._lock, name, spec, {**had, **kept}, n + 1), "turn": one.far.state.login_turn}


async def test_what_an_iphone_renewed_is_what_the_mac_uses(tmp_path):
    async with mac(tmp_path) as a:
        a.have("spotify", {"spotify": ({"client": "c"}, {"tokens": "one"})})
        a.have("plug", {"plug-n": ({"name": "Notion", "url": PLACE}, {"u/tokens/1": "x"})})
        assert not a.on and await a.get("spotify", "tokens") == "one" and not await a.sync() and not a.far.state.logins, "nothing leaves the Mac until a phone is allowed"
        a.match(PHONES)
        assert await a.sync()
        assert there(a, "spotify") == ({"client": "c"}, {"tokens": "one"}) and "Notion" not in json.dumps(a.far.state.logins)
        renewed_by_phone(a, "spotify", tokens="two")
        assert await a.get("spotify", "tokens") == "one", "asked a moment ago"
        assert not await a.swap("spotify", "tokens", "one", "mine"), "the old sign-in is never used again"
        assert await a.get("spotify", "tokens") == "two" and a.came == [("spotify", "tokens", "two")]
        assert await a.swap("spotify", "tokens", "two", "three") and there(a, "spotify")[1] == {"tokens": "three"}
        renewed_by_phone(a, "plug-n", **{"u/tokens/1": "y"})
        a.have("plug", {"plug-n": ({"name": "Notes", "url": PLACE}, {"u/tokens/1": "x"})})
        assert await a.sync() and there(a, "plug-n") == ({"name": "Notes", "url": PLACE}, {"u/tokens/1": "y"}), "a new name keeps the newest sign-in"
        a.have("plug", {})
        assert await a.sync() and list(a.far.state.logins) == ["spotify"]
        async with mac(tmp_path, a.far, "again") as b:
            b.have("spotify", {"spotify": ({"client": "c"}, {"tokens": "one"})})
            a.have("plug", {"plug-n": ({"name": "Notion", "url": PLACE}, {})})
            await a.sync()
            b.match(PHONES)
            assert await b.get("spotify", "tokens") == "three", "the Mac was off while the iPhone renewed it"
            assert await b.sync() and set(a.far.state.logins) == {"spotify", "plug-n"}, "what this start hasn't heard of yet isn't thrown away"
            b.have("spotify", {"spotify": ({"client": "c"}, {"tokens": "signed in again"})}, ("spotify", "tokens"))
            assert await b.get("spotify", "tokens") == "signed in again" and await b.sync() and there(b, "spotify")[1] == {"tokens": "signed in again"}


async def test_nothing_is_renewed_while_the_relay_is_away(tmp_path):
    async with mac(tmp_path) as a:
        a.have("spotify", {"spotify": ({"client": "c"}, {"tokens": "one"})})
        a.match(PHONES)
        a.far.state.away = True
        assert not await a.sync() and await a.get("spotify", "tokens", now=True) == "one"
        with pytest.raises(Away):
            await a.swap("spotify", "tokens", "one", "two")
        a.far.state.away = False
        assert await a.sync() and there(a, "spotify")[1] == {"tokens": "one"}


async def test_a_phone_that_loses_the_right_finds_a_new_lock(tmp_path):
    async with mac(tmp_path) as a:
        a.have("spotify", {"spotify": ({"client": "c"}, {"tokens": "one"})})
        a.match(PHONES)
        await a.sync()
        renewed_by_phone(a, "spotify", tokens="two")
        old, before = a._lock, a.far.state.logins["spotify"]["sealed"]
        a.match([])
        assert a.on, "until it's locked again"
        a.far.state.away = True
        assert not await a.sync() and a.on and a._note("logins_turning") == "1"
        a.far.state.away = False
        assert await a.sync() and a._lock != old and a.handed == [a._lock] and a.came == [("spotify", "tokens", "two")]
        assert not a.far.state.logins and not a.far.state.sharers and not a.on and await a.get("spotify", "tokens") == "two", "the Mac keeps the newest"
        assert unseal(old, "spotify", before) and not unseal(a._lock, "spotify", before) and not unseal(old, "plug-x", before)
        a.match(PHONES)
        assert await a.sync() and there(a, "spotify")[1] == {"tokens": "two"} and a.far.state.login_lock == tag(a._lock)


def state(access="old", refresh="r0", until=0.0, **more):
    return {"version": 1, "context": {"server_url": PLACE, "user_id": "local", "account": None}, "lock": None, "failure": None, "authorization_id": "a", "tokens": {
        "access_token": access, "refresh_token": refresh, "token_type": "Bearer", "issued_at": time.time() - 9, "expires_at": until, "scopes": [], "requested_scopes": [], "resource": PLACE,
        "authorization_server": {"issuer": "https://id.example.com", "token_endpoint": "https://id.example.com/token"}, "client": {"issuer": "https://id.example.com", "client_id": "c"}}, **more}


async def test_the_library_waits_for_an_iphone_that_is_renewing(tmp_path):
    class Hub:
        async def send(self, *_a, **_k):
            pass

    async with mac(tmp_path) as a:
        key = StoreKey(kind="tokens", context=AuthContext(server_url=PLACE, user_id="local"))
        a.have("plug", {"plug-n": ({"name": "Notion", "url": PLACE}, {str(key): json.dumps(state())})})
        a.match(PHONES)
        await a.sync()
        record = Record(Secrets(Hub(), "n", {}, a), key, TokenState)
        had = await record.get()
        assert had and had.needs_renewal and not had.locked
        renewed_by_phone(a, "plug-n", **{str(key): json.dumps(state(lock={"id": "ab" * 16, "expires_at": time.time() + 80}))})
        assert await record.try_lock(had, 30) is None and (now := await record.get()) and now.locked
        renewed_by_phone(a, "plug-n", **{str(key): json.dumps(state("new", "r1", time.time() + 3600, rejections=0))})
        a._rows.clear()
        now = await record.get()
        assert now.usable and not now.locked and now.tokens.refresh_token == "r1" and now.can_replace(had)
        assert await record.try_lock(now, 30) and json.loads(there(a, "plug-n")[1][str(key)])["lock"]["id"]


async def test_spotify_is_renewed_by_one_at_a_time(tmp_path):
    fake = create([])
    server, port, task = await serve(fake)
    base, saved = f"http://127.0.0.1:{port}", []

    async def on_token(t):
        saved.append(t)

    async with mac(tmp_path) as a:
        s = spotify.Spotify(Config(token="t", spotify_client_id="c", spotify_token="refresh-0", spotify_api=base, spotify_accounts=base), on_token)
        s.shared = a
        a.have("spotify", {"spotify": ({"client": "c"}, {"tokens": s.tokens})})
        a.match(PHONES)
        await a.sync()
        assert await s.search("Midnight City") and saved == ["refresh-1"]
        now = json.loads(there(a, "spotify")[1]["tokens"])
        assert now["refresh"] == "refresh-1" and now["access"] == "access" and now["until"] > time.time() + 3000 and "busy" not in now
        s._access = ""
        assert await s.search("Midnight City") and saved == ["refresh-1"], "a pass that still works is shared, not renewed"
        fake.state.refresh, s._access = "refresh-7", ""
        renewed_by_phone(a, "spotify", tokens=json.dumps({"refresh": "refresh-1", "busy": time.time() + 0.8}))
        going = asyncio.create_task(s.search("Midnight City"))
        await asyncio.sleep(0.3)
        assert not going.done()
        renewed_by_phone(a, "spotify", tokens=json.dumps({"refresh": "refresh-7"}))
        assert await going and saved[-1] == "refresh-8" and s.connected
        a.far.state.away, s._access = True, ""
        assert await s.search("Midnight City"), "a pass that still works is enough"
        s._access, a._mine["spotify"][1]["tokens"] = "", json.dumps({"refresh": "refresh-8"})
        with pytest.raises(spotify.SpotifyError):
            await s.search("Midnight City")
        assert s.connected, "still signed in"
    server.should_exit = server.force_exit = True
    await asyncio.wait([task], timeout=5)


async def test_a_phone_gets_the_lock_only_with_the_right():
    async with paired([HELLO], login_lock=LOCK, spotify_token="refresh-0") as rig:
        async with Pocket.scan(rig.code) as phone:
            await phone.until(lambda w: w.get("ready"))
            assert not any("logins" in w for w in phone.words)
            await rig.control.send(json.dumps({"type": "browses", "spot": "cloud", "key": "bb_made_up", "context": ""}))
            await rig.control.send(json.dumps({"type": "plugs", "items": [{"id": "n", "name": "Notion", "url": "https://127.0.0.1:1/mcp", "secrets": {"u/tokens/1": "t", "u/registration/1": "r"}}, {"id": "l", "name": "Local", "command": "nope", "env": {"KEY": "made-up"}}]}))
            await rig.control.send(json.dumps({"type": "phone_give", "id": phone.id, "what": "logins", "on": True}))
            assert (await phone.until(lambda w: "logins" in w))["logins"] == LOCK
            end = time.monotonic() + 5
            while len(rig.far.state.logins) < 4 and time.monotonic() < end:
                await asyncio.sleep(0.05)
            inside = {n: unseal(LOCK, n, r["sealed"])[:2] for n, r in rig.far.state.logins.items()}
            assert inside["browserbase"] == ({"key": "bb_made_up", "context": ""}, {}) and json.loads(inside["spotify"][1]["tokens"])["refresh"]
            assert inside["plug-n"] == ({"name": "Notion", "url": "https://127.0.0.1:1/mcp", "token": "", "headers": {}}, {"u/tokens/1": "t"}) and set(inside) == {"spotify", "browserbase", "plug-n", "routines"}, "what runs on the Mac stays there, with its keys"
            assert [p["id"] for p in rig.far.state.sharers] == [phone.id]


HELD = json.dumps({"refresh": "r0", "busy": 9e12})
R0, R1 = json.dumps({"refresh": "r0"}), json.dumps({"refresh": "r1"})


def song(tokens):
    return {"spotify": ({"client": "c"}, {"tokens": tokens})}


async def test_what_was_renewed_is_never_lost_to_the_used_up_one(tmp_path):
    async with mac(tmp_path) as a:
        a.have("spotify", song(R0))
        a.match(PHONES)
        await a.sync()
        assert await a.swap("spotify", "tokens", R0, HELD)
        async with mac(tmp_path, a.far) as b:
            b.have("spotify", song(R1))
            b.match(PHONES)
            assert await b.sync() and not b.came and there(b, "spotify")[1] == {"tokens": R1} and not b._ours, "it stopped between Spotify's answer and the relay"

            assert await b.swap("spotify", "tokens", R1, HELD)
            b.far.state.away = True
            assert await b.swap("spotify", "tokens", HELD, json.dumps({"refresh": "r2"})), "the answer came, but the relay is away"
            assert b.came == [("spotify", "tokens", json.dumps({"refresh": "r2"}))] and await b.get("spotify", "tokens", now=True) == json.dumps({"refresh": "r2"})
            with pytest.raises(Away):
                await b.swap("spotify", "tokens", json.dumps({"refresh": "r2"}), HELD)
            b.far.state.away = False
            assert await b.sync() and there(b, "spotify")[1] == {"tokens": json.dumps({"refresh": "r2"})} and not b._ours
            b.far.state.away = True
            b.have("spotify", song(json.dumps({"refresh": "new sign-in"})), ("spotify", "tokens"))
            assert not await b.sync()
            b.far.state.away = False
        async with mac(tmp_path, a.far) as c:
            c.have("spotify", song(json.dumps({"refresh": "new sign-in"})))
            c.match(PHONES)
            assert await c.sync() and not c.came and "new sign-in" in there(c, "spotify")[1]["tokens"], "a sign-in made offline survives a restart"


async def test_a_service_keeps_its_new_sign_in_while_the_relay_is_away(tmp_path):
    class Hub:
        sent = []

        async def send(self, _type, **k):
            self.sent.append(k)

    async with mac(tmp_path) as a:
        key = StoreKey(kind="tokens", context=AuthContext(server_url=PLACE, user_id="local"))
        a.have("plug", {"plug-n": ({"name": "Notion", "url": PLACE}, {str(key): json.dumps(state())})})
        a.match(PHONES)
        await a.sync()
        record = Record(Secrets(Hub(), "n", {}, a), key, TokenState)
        had = await record.get()
        lock = await record.try_lock(had, 30)
        a.far.state.away = True
        new = had.tokens.model_copy(update={"access_token": "new", "refresh_token": "r1"})
        await record.unlock(lock, lambda s: s.model_copy(update={"tokens": new}))
        assert "r1" in a.came[-1][2] and (await record.get()).tokens.refresh_token == "r1"
        with pytest.raises(Exception):
            async with asyncio.timeout(1):
                await record.try_lock(await record.get(), 30)
        a.far.state.away = False
        assert await a.sync() and "r1" in there(a, "plug-n")[1][str(key)]


async def test_a_new_lock_waits_for_who_is_renewing(tmp_path):
    two = [*PHONES, {"id": "1" * 16, "pass": "cd" * 32}]
    async with mac(tmp_path) as a:
        a.have("spotify", song(R0))
        a.match(two)
        await a.sync()
        renewed_by_phone(a, "spotify", tokens=json.dumps({"refresh": "r0", "busy": time.time() + 40}))
        old = a._lock
        a.match(PHONES)
        assert not await a.sync() and a._lock == old and [p["id"] for p in a.far.state.sharers] == ["0" * 16], "the one that lost the right is out at once"
        renewed_by_phone(a, "spotify", tokens=R1)
        real, tries = a._ask, []

        async def flaky(method, path, body=None, fine=()):
            if body and "was" in body and path == "/phones" and not tries:
                tries.append(1)
                raise Away("503")
            return await real(method, path, body, fine)

        a._ask = flaky
        assert not await a.sync() and a._lock == old, "the old lock still opens what is there"
        renewed_by_phone(a, "spotify", tokens=json.dumps({"refresh": "r2"}))
        assert await a.sync() and a._lock != old and a.handed == [a._lock] and there(a, "spotify")[1] == {"tokens": json.dumps({"refresh": "r2"})}


async def test_turning_it_off_at_any_moment_makes_a_new_lock(tmp_path):
    async with mac(tmp_path) as a:
        a.have("spotify", song(R0))
        a.match(PHONES)
        real, old = a._ask, a._lock

        async def off_meanwhile(method, path, *more, **k):
            out = await real(method, path, *more, **k)
            if path == "/phones" and a._phones:
                a.match([])
            return out

        a._ask = off_meanwhile
        await a.sync()
        await a.sync()
        assert a._lock != old and not a.far.state.logins and not a.on and a._note("logins_turning") == ""


async def test_a_service_turned_off_keeps_its_newest_sign_in(tmp_path):
    async with mac(tmp_path) as a:
        a.have("plug", {"plug-n": ({"name": "Notion", "url": PLACE}, {"u/tokens/1": "old"})})
        a.have("spotify", song(R0))
        a.match(PHONES)
        await a.sync()
        renewed_by_phone(a, "plug-n", **{"u/tokens/1": "newest", "planted": "x"})
        renewed_by_phone(a, "spotify", tokens=R1)
        a.have("plug", {})
        a.have("spotify", {})
        assert await a.sync() and a.came == [("plug-n", "u/tokens/1", "newest")] and not a.far.state.logins, "and Spotify isn't connected again by itself"
        a.have("plug", {"plug-n": ({"name": "Notion", "url": PLACE}, {"u/tokens/1": "old"})})
        assert await a.sync() and there(a, "plug-n")[1] == {"u/tokens/1": "newest"}


async def test_the_relay_cant_bring_back_an_old_sign_in(tmp_path):
    async with mac(tmp_path) as a:
        a.have("spotify", song(R0))
        a.match(PHONES)
        await a.sync()
        old = dict(a.far.state.logins["spotify"])
        assert await a.swap("spotify", "tokens", R0, R1)
        a.far.state.logins["spotify"] = {**old, "turn": 99}
        assert await a.get("spotify", "tokens", now=True) == R1
        async with mac(tmp_path, a.far) as b:
            b.have("spotify", song(R1))
            b.match(PHONES)
            assert await b.sync() and not b.came and there(b, "spotify")[1] == {"tokens": R1}


async def test_a_sign_in_made_while_it_is_sent_goes_next(tmp_path):
    async with mac(tmp_path) as a:
        a.have("spotify", song(R0))
        a.match(PHONES)
        real = a._put

        async def slow(*what):
            out = await real(*what)
            if a._mine["spotify"][1]["tokens"] == R0:
                a.have("spotify", song(R1), ("spotify", "tokens"))
            return out

        a._put = slow
        assert await a.sync() and await a.sync() and not a.came and there(a, "spotify")[1] == {"tokens": R1}


@contextlib.asynccontextmanager
async def music(a, token="refresh-0"):
    fake = create([])
    server, port, task = await serve(fake)
    saved = []

    async def changed(new):
        saved.append(new)
        if a and not (new and a.on and it.renewing):
            a.have("spotify", {"spotify": ({"client": "c"}, {"tokens": it.tokens})} if new else {}, ("spotify", "tokens"))

    it = spotify.Spotify(Config(token="t", spotify_client_id="c", spotify_token=token, spotify_api=f"http://127.0.0.1:{port}", spotify_accounts=f"http://127.0.0.1:{port}"), changed)
    it.shared, it.saved, it.fake = a, saved, fake
    if a:
        a.have("spotify", {"spotify": ({"client": "c"}, {"tokens": it.tokens})})
    yield it
    server.should_exit = server.force_exit = True
    await asyncio.wait([task], timeout=5)


def slowly(it):
    real = it._http.post

    async def slow(*x, **k):
        reply = await real(*x, **k)
        await asyncio.sleep(0.3)
        return reply
    it._http.post = slow


async def test_a_relay_that_hangs_is_asked_once(tmp_path, monkeypatch):
    async def hang(_r, _w):
        await asyncio.sleep(30)
    server = await asyncio.start_server(hang, "127.0.0.1", 0)
    async with mac(tmp_path) as a:
        a.have("plug", {f"plug-{n}": ({"name": n, "url": PLACE}, {"u/tokens/1": n}) for n in "abc"})
        a.match(PHONES)
        assert await a.sync()
        a._rows.clear()
        a._url = f"http://127.0.0.1:{server.sockets[0].getsockname()[1]}"
        real = asyncio.timeout
        monkeypatch.setattr("eevee_brain.logins.asyncio.timeout", lambda _s: real(0.3))
        start = time.monotonic()
        assert await asyncio.gather(*(a.get(f"plug-{n}", "u/tokens/1", now=True) for n in "abc")) == ["a", "b", "c"]
        assert time.monotonic() - start < 0.8, "one waits, the others don't"
    server.close()


async def test_a_hold_with_a_wrong_clock_ends_all_the_same(tmp_path):
    async with mac(tmp_path) as a:
        far_off = json.dumps({"tokens": {}, "lock": {"id": "x", "expires_at": time.time() + 86400}})
        a.have("spotify", {"spotify": ({}, {"tokens": "{}"})})
        a.have("plug", {"plug-n": ({"name": "n", "url": PLACE}, {"u/tokens/1": "{}"})})
        a.match(PHONES)
        assert await a.sync()
        renewed_by_phone(a, "plug-n", **{"u/tokens/1": far_off})
        old = a._lock
        a.match([])
        assert not await a.sync() and a._lock == old, "somebody may be renewing"
        assert await a.get("plug-n", "u/tokens/1", now=True) == far_off
        a._holds = {slot: (mark, since - 130) for slot, (mark, since) in a._holds.items()}
        eased = await a.get("plug-n", "u/tokens/1", now=True)
        assert json.loads(eased)["lock"]["expires_at"] == 0 and await a.swap("plug-n", "u/tokens/1", eased, "mine")
        assert await a.sync() and a._lock != old


async def test_without_phones_a_lost_relay_does_not_stop_the_mac(tmp_path):
    async with mac(tmp_path) as a, music(a) as it:
        a.match(PHONES)
        assert await a.sync()
        a.far.state.away = True
        with pytest.raises(spotify.SpotifyError):
            await it.search("x")
        a.match([])
        assert not await a.sync() and a.on
        await it.search("x")
        assert it.saved[-1] == "refresh-1" and "refresh-1" in a._mine["spotify"][1]["tokens"]


async def test_stopping_does_not_lose_a_renewal(tmp_path):
    async with mac(tmp_path) as a, music(a) as it:
        a.match(PHONES)
        assert await a.sync()
        slowly(it)
        asked = asyncio.create_task(it.search("x"))
        await asyncio.sleep(0.15)
        asked.cancel()
        with contextlib.suppress(asyncio.CancelledError):
            await asked
        for _ in range(100):
            if "refresh-1" in there(a, "spotify")[1]["tokens"]:
                break
            await asyncio.sleep(0.02)
        assert it.saved == ["refresh-1"] and "busy" not in there(a, "spotify")[1]["tokens"]


async def test_the_mac_does_not_sign_out_over_an_unfinished_renewal_of_the_phone(tmp_path):
    async with mac(tmp_path) as a, music(a) as it:
        a.match(PHONES)
        assert await a.sync()
        left = json.dumps({"refresh": "refresh-0", "busy": time.time() - 1, "by": "phone"})
        renewed_by_phone(a, "spotify", tokens=left)
        it.fake.state.refresh = "refresh-7"
        with pytest.raises(spotify.SpotifyError, match="on your iPhone"):
            await it.search("x")
        assert it.connected and "" not in it.saved and there(a, "spotify")[1]["tokens"] == left, "the iPhone can still send it"
        renewed_by_phone(a, "spotify", tokens=json.dumps({"refresh": "refresh-7"}))
        await it.search("x")
        assert it.connected


async def test_disconnecting_while_renewing_stays_disconnected(tmp_path):
    async with mac(tmp_path) as a, music(a) as it:
        a.match(PHONES)
        assert await a.sync()
        slowly(it)
        asked = asyncio.create_task(it.search("x"))
        await asyncio.sleep(0.15)
        await it.disconnect()
        with pytest.raises(spotify.SpotifyError):
            await asked
        assert it.saved == [""] and not it.connected and "spotify" not in a._mine


async def test_an_account_is_not_taken_away_while_it_is_renewed(tmp_path):
    async with mac(tmp_path) as a:
        a.have("plug", {"plug-n": ({"name": "n", "url": PLACE}, {"u/tokens/1": "old"})})
        a.match(PHONES)
        assert await a.sync()
        renewed_by_phone(a, "plug-n", **{"u/tokens/1": json.dumps({"lock": {"id": "x", "expires_at": time.time() + 60}})})
        a.have("plug", {})
        assert await a.sync() and "plug-n" in a.far.state.logins
        renewed_by_phone(a, "plug-n", **{"u/tokens/1": "new"})
        assert await a.sync() and not a.far.state.logins and a.came[-1] == ("plug-n", "u/tokens/1", "new")


async def test_odd_answers_and_removals_in_the_middle(tmp_path):
    async with mac(tmp_path) as a:
        a.have("spotify", {"spotify": ({"client": "c"}, {"tokens": "one"})})
        a.match(PHONES)
        assert await a.sync()
        real = a._ask

        async def odd(method, path, *_a, **_k):
            return 200, {"items": [{"name": "spotify"}, 5, {"turn": 1}], "sealed": 7}
        a._ask = odd
        assert await a.get("spotify", "tokens", now=True) == "one" and not await a.sync()

        async def removed(method, path, *x, **k):
            out = await real(method, path, *x, **k)
            if method == "PUT":
                a.have("spotify", {}, ("spotify", "tokens"))
            return out
        a._ask = removed
        assert not await a.swap("spotify", "tokens", "one", "two")


async def test_going_on_alone_with_a_used_up_token_does_not_sign_out(tmp_path):
    async with mac(tmp_path) as a, music(a) as it:
        a.match(PHONES)
        assert await a.sync()
        renewed_by_phone(a, "spotify", tokens=json.dumps({"refresh": "refresh-7"}))
        it.fake.state.refresh = "refresh-7"
        a.far.state.away = True
        a.match([])
        with pytest.raises(spotify.SpotifyError, match="Cloudflare"):
            await it.search("x")
        assert it.connected and it.saved == []
        a.far.state.away = False
        assert await a.sync() and "refresh-7" in a._mine["spotify"][1]["tokens"], "what the iPhone renewed is still there"


async def test_odd_text_in_a_hold_blocks_nothing(tmp_path):
    async with mac(tmp_path) as a:
        a.have("plug", {f"plug-{n}": ({"name": n, "url": PLACE}, {"u/tokens/1": "{}"}) for n in "ab"})
        a.match(PHONES)
        assert await a.sync()
        renewed_by_phone(a, "plug-a", **{"u/tokens/1": '{"busy": ' + "9" * 401 + "}"})
        renewed_by_phone(a, "plug-b", **{"u/tokens/1": "[" * 20_000})
        old = a._lock
        a.match([])
        assert await a.sync() and a._lock != old
