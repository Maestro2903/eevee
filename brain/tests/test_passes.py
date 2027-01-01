import asyncio
import base64
import contextlib
import json
import time

from fastapi import FastAPI, Request
from fastapi.responses import JSONResponse
from standins import serve
from test_brain import HELLO, Rig

from eevee_brain import passes
from eevee_brain.config import Relay
from eevee_brain.passes import Passes

ID = "a" * 16
RIGHTS = {"jobs", "google", "keys"}


@contextlib.asynccontextmanager
async def far():
    app, way = FastAPI(), {"says": 200, "waits": 0.0, "told": {}, "asked": []}

    @app.api_route("/{path:path}", methods=["GET", "PUT", "POST", "DELETE"])
    async def any_(path: str, request: Request):
        way["asked"].append(path)
        if request.method != "PUT" or not path.endswith("/phones"):
            return JSONResponse({"problem": "no"}, 404)
        what, phones = path.split("/")[0], [p["id"] for p in (await request.json())["phones"]]
        await asyncio.sleep(way["waits"])
        if way["says"] == 200:
            way["told"][what] = phones
        return JSONResponse({}, way["says"])

    server, port, task = await serve(app)
    try:
        yield f"http://127.0.0.1:{port}", way
    finally:
        server.should_exit = server.force_exit = True
        await asyncio.wait([task], timeout=5)


def lent(url):
    return {"relay": Relay(url, "k" * 40, "m" * 40, True), "google_key": "x" * 43, "vault_key": "v" * 43,
            "phones": json.dumps([{"id": ID, "name": "Old phone", "key": base64.urlsafe_b64encode(b"k" * 32).decode().rstrip("="), "keys": True, "google": True}])}


async def true(check, secs=10):
    end = time.monotonic() + secs
    while not check():
        assert time.monotonic() < end, "it never happened"
        await asyncio.sleep(0.02)


def leaving(rig):
    return [e["leaving"] for e in rig.events if e["type"] == "phones"][-1]


async def test_a_removed_phone_is_taken_away_once_the_relay_answers(monkeypatch):
    monkeypatch.setattr(passes, "FIRST", 0.2)
    async with far() as (url, way), Rig([HELLO], **lent(url)) as rig:
        await true(lambda: way["told"] == {w: [ID] for w in RIGHTS})
        way["says"] = 503
        await rig.control.send(json.dumps({"type": "phone_remove", "id": ID}))
        await true(lambda: {w for one in leaving(rig) for w in one["what"]} == RIGHTS)
        assert [(one["id"], one["name"]) for one in leaving(rig)] == [(ID, "Old phone")]
        way["says"] = 200
        await true(lambda: way["told"] == {w: [] for w in RIGHTS} and leaving(rig) == [])


async def test_a_slow_relay_holds_up_nothing_else():
    async with far() as (url, way), Rig([HELLO], **lent(url)) as rig:
        await true(lambda: len(way["told"]) == 3)
        way["waits"] = 6.0
        began = time.monotonic()
        await rig.control.send(json.dumps({"type": "phone_give", "id": ID, "what": "files", "on": True}))
        await rig.control.send(json.dumps({"type": "spending"}))
        await rig.until(lambda e: e["type"] == "spending")
        assert time.monotonic() - began < 2


async def test_what_is_still_to_be_taken_away_is_known_after_a_restart(tmp_path, monkeypatch):
    monkeypatch.setattr(passes, "FIRST", 0.05)
    good, told, said = [True], [], []

    async def tell(phones):
        told.append([p["id"] for p in phones])
        return good[0]

    def new():
        async def changed():
            said.append(one.leaving)
        one = Passes(tmp_path, changed)
        one.through("google", tell)
        return one

    one = new()
    one.match({"google": [{"id": ID, "pass": "p"}], "keys": []}, {ID: "Old phone"})
    await true(lambda: told == [[ID]] and not one._due)
    good[0] = False
    one.match({"google": [], "keys": []}, {})
    await true(lambda: said and said[-1] == [{"id": ID, "name": "Old phone", "what": ["google"]}])
    await one.close()
    two = new()
    two.match({"google": [], "keys": []}, {})
    await true(lambda: two.leaving == [{"id": ID, "name": "Old phone", "what": ["google"]}])
    good[0] = True
    await true(lambda: two.leaving == [] and told[-1] == [] and not two._due)
    await two.close()
    assert json.loads((tmp_path / "passes.json").read_text()) == {"google": {}}


async def test_a_change_during_the_asking_is_told_too(tmp_path):
    told, go = [], asyncio.Event()

    async def tell(phones):
        told.append([p["id"] for p in phones])
        await go.wait()
        return True

    async def changed(): ...

    one = Passes(tmp_path, changed)
    one.through("keys", tell)
    one.match({"keys": [{"id": ID, "pass": "p"}]}, {ID: "Old phone"})
    await true(lambda: told)
    one.match({"keys": []}, {})
    go.set()
    await true(lambda: told == [[ID], []] and not one._due and one._held == {"keys": {}})
    await one.close()
