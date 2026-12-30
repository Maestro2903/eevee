import asyncio
import json

import pytest
from fastapi import FastAPI, Request
from fastapi.responses import JSONResponse

from eevee_brain.google import GoogleMail
from eevee_brain.link import GIVEN
from eevee_brain.mail import MailError
from standins import serve
from test_brain import HELLO, Rig
from test_link import Pocket, paired, ready

LOCK = "L" * 43


def google() -> FastAPI:
    app = FastAPI()
    app.state.asked, app.state.phones, app.state.problem = [], None, None

    @app.put("/google/phones")
    async def phones(request: Request):
        app.state.phones = (await request.json())["phones"]
        return {"ok": True}

    @app.post("/google")
    async def act(request: Request):
        if request.headers["authorization"] != "Bearer mac" or request.headers["x-eevee-key"] != LOCK:
            return JSONResponse({"problem": "This key doesn't open it."}, 403)
        asked = await request.json()
        app.state.asked.append(asked)
        if app.state.problem:
            return JSONResponse({"problem": app.state.problem}, 409)
        if asked["do"] == "mail_find":
            return {"items": [{"id": "m1", "from": "Asha", "address": "asha@example.com", "subject": "Hi", "date": "", "unread": True, "text": ""}]}
        if asked["do"] == "mail_read":
            return {"letter": {"id": asked["id"], "text": "Dinner?", "reply_to": "asha@example.com"}}
        return {"sent": [asked["to"]]}

    return app


async def test_mail_goes_through_the_relay(tmp_path):
    app = google()
    server, port, task = await serve(app)
    mail = GoogleMail(f"http://127.0.0.1:{port}", "mac", LOCK, "me@example.com")
    assert mail.connected and (await mail.find("asha"))[0]["id"] == "m1"
    letter = await mail.read("m1")
    file = tmp_path / "plan.txt"
    file.write_text("hello")
    assert await mail.send("asha@example.com", "Re: Hi", "Yes", letter, [file]) == "Sent to asha@example.com."
    sent = app.state.asked[-1]
    assert sent["reply_to"] == "m1" and sent["files"] == [{"name": "plan.txt", "type": "text/plain", "data": "aGVsbG8="}] and len(sent["once"]) == 36
    await mail.send("asha@example.com", "Hi", "Again")
    assert app.state.asked[-1]["once"] != sent["once"] and app.state.asked[-1]["reply_to"] is None
    assert "Sent to" in await mail.send("asha@example.com", "Hi", "All", cc="ravi@example.com")
    assert app.state.asked[-1]["do"] == "mail_send_more" and app.state.asked[-1]["cc"] == "ravi@example.com"
    app.state.problem = "Google has ended the sign-in."
    with pytest.raises(MailError, match="ended the sign-in"):
        await mail.find()
    wrong = GoogleMail(f"http://127.0.0.1:{port}", "mac", "W" * 43)
    with pytest.raises(MailError, match="doesn't open"):
        await wrong.find()
    mail.disconnect()
    assert not mail.connected
    server.should_exit = True
    await task
    with pytest.raises(MailError):
        await wrong.find()


async def test_only_an_allowed_phone_gets_the_key_to_google():
    assert "google" in GIVEN
    async with paired([], google_key=LOCK, google_address="me@example.com") as rig:
        async with Pocket.scan(rig.code) as phone:
            await phone.until(ready)
            assert not any("google" in w for w in phone.words)
            await phone.say(ask={"type": "phone_give", "what": "google", "id": phone.id, "on": True})
            await rig.control.send(json.dumps({"type": "phone_give", "what": "google", "id": phone.id, "on": True}))
            assert (await phone.until(lambda w: "google" in w and isinstance(w["google"], dict)))["google"] == {"key": LOCK, "address": "me@example.com"}
            await rig.control.send(json.dumps({"type": "phone_give", "what": "google", "id": phone.id, "on": False}))
            await phone.until(lambda w: w.get("given") == [] and "ready" not in w)
            assert sum(isinstance(w.get("google"), dict) for w in phone.words) == 1


async def test_an_invitation_goes_only_after_a_yes():
    async with Rig([HELLO], idle=60) as rig:
        await rig.open_voice()
        for answer in ("send the invite", "cancel", "button"):
            seen = len(rig.events)
            await rig.control.send(json.dumps({"type": "text", "text": "invite asha to tea"}))
            card = await rig.until(lambda e: e["type"] == "card" and e.get("kind") == "approval" and e["data"]["status"] == "waiting" and e not in rig.events[:seen])
            assert card["data"]["verb"] == "event" and card["data"]["fields"]["guests"] == "asha@example.com"
            await rig.quiet()
            assert not any(e["type"] == "add_event" for e in rig.events[seen:])
            if answer == "button":
                await rig.control.send(json.dumps({"type": "approve", "id": card["id"], "fields": {"guests": "asha@example.com, ravi@example.com"}}))
            else:
                await asyncio.sleep(1.6)
                await rig.control.send(json.dumps({"type": "text", "text": answer}))
            if answer == "cancel":
                await rig.until(lambda e, card=card: e["type"] == "card_removed" and e["id"] == card["id"])
                assert not any(e["type"] == "add_event" for e in rig.events[seen:])
                continue
            ask = await rig.until(lambda e, seen=seen: e["type"] == "add_event" and e not in rig.events[:seen])
            assert ask["start"] == "2026-12-31T17:30" and ask["guests"] == (["asha@example.com", "ravi@example.com"] if answer == "button" else ["asha@example.com"])
            await rig.control.send(json.dumps({"type": "answer", "id": ask["id"], "added": {"title": "Tea"}}))
            await rig.until(lambda e, card=card: e["type"] == "card" and e["id"] == card["id"] and e["data"]["status"] == "done")
            await rig.quiet()
