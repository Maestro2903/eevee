import re
import asyncio
import contextlib
import functools
import json
import math
import subprocess
import sys
import tempfile
import time
import uuid
from array import array
from pathlib import Path

import uvicorn
from fastapi import FastAPI, HTTPException, Request, WebSocket, WebSocketDisconnect
from fastapi.responses import Response, JSONResponse, StreamingResponse

from eevee_brain import windows
from eevee_brain.here import WINDOWS


def refused_by_older(body: dict) -> str:
    if not re.search(r"claude-(?:[a-z]+-)?(?:3|4)-[0-5](?!\d)", body.get("model", "")):
        return ""
    if (body.get("thinking") or {}).get("type") == "adaptive":
        return "adaptive thinking is not supported on this model"
    if (body.get("output_config") or {}).get("effort"):
        return "This model does not support the effort parameter."
    if any(str(x.get("type", "")).startswith(("web_search_2026", "web_fetch_2026")) for x in body.get("tools") or []):
        return "tool type is not supported on this model"
    return ""


@functools.lru_cache
def saying(text: str, path: Path, rate: int) -> list[str]:
    if not WINDOWS:
        return ["say", "-v", "Samantha", "-o", str(path), f"--data-format=LEI16@{rate}", text]
    plain = re.sub(r"\[\[.*?\]\]", "", text).replace("'", "\u2019").replace("\u2019", "''")
    return windows.powershell(f"Add-Type -AssemblyName System.Speech;$s=New-Object Speech.Synthesis.SpeechSynthesizer;$s.SetOutputToWaveFile('{path}',(New-Object Speech.AudioFormat.SpeechAudioFormatInfo({rate},'Sixteen','Mono')));$s.Speak('{plain}');$s.Dispose()")


def speak(text: str, rate: int) -> bytes:
    with tempfile.TemporaryDirectory() as d:
        path = Path(d) / "a.wav"
        for tries_left in (2, 1, 0):
            try:
                subprocess.run(saying(text, path, rate), check=True, timeout=40 if WINDOWS else 12)
                break
            except subprocess.TimeoutExpired:
                if not tries_left:
                    raise
        raw = path.read_bytes()
        return raw[raw.index(b"data") + 8 :]


def hum(text: str, rate: int) -> bytes:
    return array("h", (int(6000 * math.sin(i * 1130 / rate)) for i in range(int(rate * (0.3 + len(text) * 0.06))))).tobytes()


TIPS = (
    '<div class="row"><label>Bill <input id="b" type="number" value="1200"></label><label>Tip <output id="t"></output><input id="p" type="range" min="0" max="30" value="10"></label></div>'
    '<p class="big" id="o"></p><script>const f=()=>{t.textContent=p.value+"%";o.textContent=(b.value*(1+p.value/100)).toLocaleString()};b.oninput=p.oninput=f;f()</script>')
PHONES = [
    {"type": "facts", "items": [{"title": "Cheaper", "value": "₹12,000", "text": "Phone B"}, {"title": "Longer battery", "value": "4 hours", "text": "Phone A"}]},
    {"type": "table", "columns": ["", "Phone A", "Phone B"], "rows": [["Price", "₹62,000", "₹50,000"], ["Battery", "29 hours", "25 hours"], ["Weight", "171 g", "187 g"]]},
    {"type": "chart", "kind": "bar", "unit": "hours", "labels": ["Video", "Music", "Calls"], "series": [{"name": "Phone A", "values": [29, 90, 24]}, {"name": "Phone B", "values": [25, 80, 22]}]},
    {"type": "choices", "text": "Which matters most?", "items": [{"title": "Battery"}, {"title": "Price"}, {"title": "Camera"}]},
]


def create(script: list[str], good_key: str = "good", aloud: bool = False) -> FastAPI:
    app = FastAPI()
    app.state.heard = 0
    app.state.requests = []
    app.state.looks = []
    app.state.driven = []
    app.state.written = []
    app.state.spoken = []
    app.state.routine = []
    app.state.served = []
    app.state.browsing = []
    app.state.carded, app.state.noted, app.state.pictured = [], [], []
    app.state.browsed = []
    app.state.expected = []
    app.state.doubted = []
    app.state.stubborn = False
    app.state.breaks = []
    app.state.agent_delay = 0.0
    app.state.helped = []
    app.state.together = 1
    app.state.helper_slow = 0.0

    @app.websocket("/v1/listen")
    async def listen(ws: WebSocket):
        if ws.headers.get("authorization") != f"Token {good_key}":
            await ws.close(code=1008)
            return
        if time.monotonic() < app.state.deaf:
            await ws.send_denial_response(Response(status_code=503))
            return
        await ws.accept()
        app.state.ears = ws
        app.state.listening = dict(ws.query_params), ws.query_params.getlist("keyterm")

        async def heard(text: str, final: bool = False, asked: bool = False):
            await ws.send_json({
                "type": "Results", "is_final": final, "speech_final": final, "from_finalize": asked,
                "start": 0.0, "duration": 1.0, "channel_index": [0, 1],
                "channel": {"alternatives": [{"transcript": text, "confidence": 0.95, "words": [
                    {"word": w, "confidence": 0.3 if w in app.state.doubted else 0.98} for w in text.split()]}]},
            })

        talking, quiet, loud, shown, line = False, 0.0, 0.0, 0, ""
        ends = int(ws.query_params["endpointing"]) / 1000 if "utterance_end_ms" in ws.query_params else 0
        try:
            while True:
                message = await ws.receive()
                if message["type"] == "websocket.disconnect":
                    return
                if "Configure" in (message.get("text") or ""):
                    if app.state.stubborn:
                        await ws.send_json({"type": "ConfigureFailure", "code": "CONFIGURE_KEYTERMS_NOT_SUPPORTED"})
                    else:
                        app.state.expected.append(json.loads(message["text"])["keyterms"])
                        await ws.send_json({"type": "ConfigureSuccess", "keyterms": app.state.expected[-1]})
                    continue
                if "Finalize" in (message.get("text") or ""):
                    done = talking and loud > 0.18 * min(3, len(line.split()))
                    await heard(line if done else "", True, True)
                    if done:
                        app.state.heard += 1
                        talking, loud = False, 0.0
                    continue
                audio = message.get("bytes")
                if not audio:
                    continue
                samples = array("h", audio)
                app.state.sound = getattr(app.state, "sound", 0) + len(audio)
                secs = len(samples) / 16000
                level = max(map(abs, samples), default=0)
                if level > 1200:
                    loud, quiet = loud + secs, 0.0
                else:
                    quiet += secs
                if not talking and loud > 0.08:
                    talking = True
                    line = script[app.state.heard % len(script)]
                    shown = 0
                    await heard(line.split()[0])
                if talking and loud > 0.18 * (shown + 1) and shown < len(line.split()):
                    shown += 1
                    await heard(" ".join(line.split()[:shown]))
                if talking and ends and quiet > ends:
                    await heard(line, True)
                    app.state.heard += 1
                    talking, loud = False, 0.0
        except (WebSocketDisconnect, RuntimeError):
            return

    @app.post("/v1/speak")
    async def said(request: Request):
        app.state.spoken.append((await request.json())["text"])
        return Response(b"RIFFmade-up", media_type="audio/wav")

    @app.websocket("/v1/speak")
    async def tts(ws: WebSocket):
        if app.state.dumb:
            await ws.close(code=1008)
            return
        await ws.accept()
        rate = int(ws.query_params["sample_rate"])
        try:
            while True:
                message = json.loads(await ws.receive_text())
                if message["type"] == "Speak" and message["text"].strip():
                    app.state.spoken.append(message["text"].strip())
                    audio = await asyncio.to_thread(speak if aloud else hum, message["text"], rate)
                    for i in range(0, len(audio), 4800):
                        await ws.send_bytes(audio[i : i + 4800])
                elif message["type"] == "Flush":
                    await ws.send_json({"type": "Flushed", "sequence_id": 0})
                elif message["type"] == "Clear":
                    await ws.send_json({"type": "Cleared", "sequence_id": 0})
                elif message["type"] == "Close":
                    return
        except (WebSocketDisconnect, RuntimeError):
            return

    @app.get("/v1/projects")
    async def projects(request: Request):
        ok = request.headers.get("authorization") == f"Token {good_key}"
        return JSONResponse({"projects": []}, 200 if ok else 401)

    @app.get("/v1/models")
    async def models(request: Request):
        ok = request.headers.get("x-api-key") == good_key
        return JSONResponse({"data": []}, 200 if ok else 401)

    app.state.deaf, app.state.dumb = 0.0, False
    app.state.refresh = "refresh-0"
    app.state.queued = []

    @app.post("/api/token")
    async def token(request: Request):
        form = dict(await request.form())
        app.state.token_form = form
        good = form.get("code") == "the-code" or form.get("refresh_token") == app.state.refresh
        if not good or "client_secret" in form:
            return JSONResponse({"error": "invalid_grant"}, 400)
        app.state.refresh = f"refresh-{int(app.state.refresh.split('-')[1]) + 1}"
        return {"access_token": "access", "expires_in": 3600, "refresh_token": app.state.refresh}

    @app.get("/v1/search")
    async def spotify_search(q: str, type: str, limit: int):
        assert limit <= 10
        song = {"uri": "spotify:track:abc123", "name": "Midnight City", "duration_ms": 243000,
                "artists": [{"name": "M83"}],
                "album": {"images": [{"url": "https://i/640", "width": 640}, {"url": "https://i/300", "width": 300},
                                     {"url": "https://i/64", "width": 64}]}}
        return {f"{type}s": {"items": [None, song, {**song, "uri": 'spotify:track:x" & evil'}]}}

    @app.get("/v1/me/playlists")
    async def playlists():
        return {"items": [{"uri": "spotify:playlist:gym1", "name": "Gym Mix", "images": None, "owner": {"display_name": "Me"}},
                          {"uri": "spotify:playlist:theirs", "name": "Someone else's", "images": None, "owner": {"display_name": "Someone"}}]}

    @app.get("/v1/playlists/{which}/items")
    async def on_playlist(which: str, limit: int):
        if which != "gym1":
            return JSONResponse({"error": {"status": 403}}, 403)
        song = lambda *who: {"item": {"artists": [{"name": n} for n in who]}}
        return {"items": [song("Tame Impala"), None, {"item": None}, song("The Weeknd", "Daft Punk"), song("The Weeknd")]}

    @app.post("/v1/me/player/queue")
    async def queue(uri: str):
        app.state.queued.append(uri)
        return JSONResponse(None, 200)

    def reply(blocks: list[dict], stop: str, stream: bool, model: str):
        usage = {"input_tokens": 10, "output_tokens": 10}
        base = {"id": "msg_1", "type": "message", "role": "assistant", "model": model}
        if not stream:
            return JSONResponse(
                {**base, "content": blocks, "stop_reason": stop, "stop_sequence": None, "usage": usage}
            )

        async def events():
            def sse(kind, **data):
                return f"event: {kind}\ndata: {json.dumps({'type': kind, **data})}\n\n"

            yield sse("message_start", message={**base, "content": [], "stop_reason": None,
                                                "stop_sequence": None, "usage": usage})
            for i, b in enumerate(blocks):
                if b["type"] == "text":
                    yield sse("content_block_start", index=i, content_block={"type": "text", "text": ""})
                    for word in b["text"].split(" "):
                        yield sse("content_block_delta", index=i,
                                  delta={"type": "text_delta", "text": word + " "})
                        await asyncio.sleep(0.01)
                elif "input" not in b:
                    yield sse("content_block_start", index=i, content_block=b)
                else:
                    yield sse("content_block_start", index=i, content_block={**b, "input": {}})
                    yield sse("content_block_delta", index=i,
                              delta={"type": "input_json_delta", "partial_json": json.dumps(b["input"])})
                yield sse("content_block_stop", index=i)
            yield sse("message_delta", delta={"stop_reason": stop, "stop_sequence": None}, usage=usage)
            yield sse("message_stop")

        return StreamingResponse(events(), media_type="text/event-stream")

    @app.get("/v1/images/")
    async def pictured(q: str, page_size: int = 6):
        app.state.pictured.append(q)
        return {"results": [{"url": f"https://pictures.example/{n}.jpg", "thumbnail": "", "title": f"{q} {n}", "foreign_landing_url": f"https://pictures.example/{n}", "creator": "Asha"} for n in range(page_size)]
                + [{"url": "http://192.168.1.9/cam.jpg", "title": "inside"}]}

    @app.get("/w/api.php")
    async def wiki(gsrsearch: str):
        return {"query": {"pages": {"1": {"index": 1, "title": gsrsearch.capitalize(), "fullurl": "https://en.wikipedia.org/wiki/x", "thumbnail": {"source": "https://upload.wikimedia.org/x.jpg"}},
                                    "2": {"index": 2, "title": "Something else", "thumbnail": {"source": "https://upload.wikimedia.org/y.jpg"}}}}}

    @app.get("/@{name}")
    async def channel(name: str):
        ids = {"paperboat": ("UC" + "a" * 22, "PaperBoat"), "paperlock": ("UC" + "b" * 22, "Paper Lock")}
        if name.lower() not in ids:
            return Response("", 404)
        id_, title = ids[name.lower()]
        return Response("x" * 300_000 + f'<link rel="canonical" href="https://www.youtube.com/channel/{id_}"><meta property="og:title" content="{title}">')

    @app.get("/feeds/videos.xml")
    async def feed(channel_id: str):
        made = [("aaaaaaaaaaa", "Merch is unhinged", "2026-12-19", "watch?v="), ("bbbbbbbbbbb", "A quick one", "2026-12-28", "shorts/"), ("ccccccccccc", "Winter slop", "2026-12-24", "watch?v="), ("ddddddddddd", "The season was really funny", "2026-12-11", "watch?v=")]
        return Response('<feed xmlns:yt="http://www.youtube.com/xml/schemas/2015" xmlns="http://www.w3.org/2005/Atom"><title>x</title>' + "".join(
            f'<entry><yt:videoId>{i}</yt:videoId><title>{t}</title><link rel="alternate" href="https://www.youtube.com/{k}{i}"/><published>{d}T10:00:00+00:00</published></entry>' for i, t, d, k in made) + "</feed>", media_type="text/xml")

    @app.get("/oembed")
    async def oembed(url: str):
        if "aqz-KE-bpKQ" not in url:
            return JSONResponse({}, 404)
        return {"title": "Big Buck Bunny", "author_name": "Blender", "thumbnail_url": "x"}

    @app.post("/v1/messages")
    async def messages(request: Request):
        body = await request.json()
        if too_new := refused_by_older(body):
            return JSONResponse({"type": "error", "error": {"type": "invalid_request_error", "message": too_new}}, status_code=400)
        app.state.requests.append(body)
        stream, model = body.get("stream", False), body["model"]
        if request.headers.get("x-api-key") != good_key:
            return JSONResponse(
                {"type": "error", "error": {"type": "authentication_error", "message": "invalid x-api-key"}},
                401,
            )
        if stream and app.state.breaks:
            status, kind, why = app.state.breaks.pop(0)
            return JSONResponse({"type": "error", "error": {"type": kind, "message": why}}, status)
        if "block_binding" in (body.get("thinking") or {}) and "thinking-binding-controls-2026-08-01" not in request.headers.get("anthropic-beta", ""):
            return JSONResponse({"type": "error", "error": {"type": "invalid_request_error", "message": "thinking.block_binding: Extra inputs are not permitted"}}, 400)
        if "You are one of several helpers" in json.dumps(body.get("system", "")):
            part = body["messages"][0]["content"]
            if len(body["messages"]) == 1:
                app.state.helped.append(body)
                end = asyncio.get_running_loop().time() + 5
                while len(app.state.helped) < app.state.together and asyncio.get_running_loop().time() < end:
                    await asyncio.sleep(0.01)
                await asyncio.sleep(app.state.helper_slow * len(app.state.helped))
                if "price" in part:
                    return JSONResponse({"type": "error", "error": {"type": "invalid_request_error", "message": "no"}}, 400)
                if any(t["name"] == "search_files" for t in body["tools"]):
                    return reply([{"type": "tool_use", "id": "toolu_f0", "name": "search_files", "input": {"query": "laptop"}}], "tool_use", stream, model)
            return reply([{"type": "text", "text": f"Report: {part.splitlines()[-1]}"}], "end_turn", stream, model)
        if "You are using a web browser of your own" in json.dumps(body.get("system", "")):
            app.state.browsed.append(body)
            if app.state.browsing:
                name, given = app.state.browsing.pop(0)
                return reply([{"type": "tool_use", "id": f"toolu_b{len(app.state.browsed)}", "name": name, "input": given}], "tool_use", stream, model)
            return reply([{"type": "text", "text": "The cheapest is nine dollars."}], "end_turn", stream, model)
        if ", a service the user connected. Do what they asked" in json.dumps(body.get("system", "")):
            app.state.served.append(body)
            asked = body["messages"][0]["content"]
            last = body["messages"][-1]["content"]
            if isinstance(last, list):
                return reply([{"type": "text", "text": "It said: " + " ".join(str(b.get("content", "")) for b in last if isinstance(b, dict))[:400]}], "end_turn", stream, model)
            call = {"find": ("find_people", {"name": "Asha"}), "send": ("send_note", {"to": "Asha", "text": "Hello"}), "ghost": ("ghost", {}), "fail": ("break_it", {})}[asked.split()[0]]
            return reply([{"type": "tool_use", "id": "toolu_s1", "name": call[0], "input": call[1]}], "tool_use", stream, model)
        if "turn what someone typed into a routine" in json.dumps(body.get("system", "")):
            asked = body["messages"][0]["content"]
            made = {"name": "Week summary", "what": "Sum up my week.", "repeats": "days", "at": "17:00" if "unclear" not in asked else "soon", "weekdays": [4], "day_of_month": 1, "hours_apart": 1, "date": "", "aloud": True}
            return reply([{"type": "text", "text": json.dumps(made)}], "end_turn", stream, model)
        if "carrying out a routine" in json.dumps(body.get("system", "")):
            app.state.routine.append(body)
            asked, results = body["messages"][0]["content"], [b for m in body["messages"] if isinstance(m["content"], list) for b in m["content"] if b.get("type") == "tool_result"]
            if "broken" in asked:
                return JSONResponse({"type": "error", "error": {"type": "overloaded_error", "message": "busy"}}, 529)
            if "only if" in asked:
                return reply([{"type": "text", "text": "NOTHING NEW"}], "end_turn", stream, model)
            if "calendar" in asked and not results:
                return reply([{"type": "tool_use", "id": "toolu_r1", "name": "see_calendar", "input": {"first_day": "2026-12-31"}},
                              {"type": "tool_use", "id": "toolu_r2", "name": "do_on_mac", "input": {"what": "x", "command": "rm -rf /"}},
                              {"type": "tool_use", "id": "toolu_r3", "name": "draft_email", "input": {"to": "asha@example.com", "subject": "Hi", "body": "Hello"}}], "tool_use", stream, model)
            return reply([{"type": "text", "text": "You have **tea** at four.\n\n- Tea, 4 PM"}], "end_turn", stream, model)
        if "The user selected some text in an app" in json.dumps(body.get("system", "")):
            asked = body["messages"][0]["content"]
            if "awkward" in asked:
                return reply([], "refusal", stream, model)
            return reply([{"type": "text", "text": json.dumps({"text": "Lunch on Friday?"})}], "end_turn", stream, model)
        if "You write one text message for the user" in json.dumps(body.get("system", "")):
            app.state.written.append(body["messages"][0]["content"])
            mood = body["messages"][0]["content"].split("Mood. ")[1].split(":")[0]
            if "awkward" in body["messages"][0]["content"] and model.startswith("claude-haiku"):
                return reply([], "refusal", stream, model)
            worried = "worried about you" in body["messages"][0]["content"]
            return reply([{"type": "text", "text": json.dumps({"message": f"A {mood} answer", "softer": worried})}], "end_turn", stream, model)
        if (body.get("output_config") or {}).get("format") and "image" not in json.dumps(body["messages"]):
            facts = {"add": ["Lives in Chennai", "Their password is: example"], "remove": []}
            return reply([{"type": "text", "text": json.dumps(facts)}], "end_turn", stream, model)
        if any(t.get("type") == "computer_toolset_20260801" for t in body.get("tools", [])):
            if body.get("cache_control") != {"type": "ephemeral"}:
                return JSONResponse({"type": "error", "error": {"type": "invalid_request_error", "message": "pictures not kept"}}, 400)
            app.state.driven.append(body)
            turns = sum(m["role"] == "assistant" for m in body["messages"])
            def use(i, name, **what):
                return {"type": "tool_use", "id": f"toolu_h{turns}{i}", "name": name, "toolset_name": "computer", "input": what}
            script = [
                [use(0, "left_click", coordinate=[300, 200]), use(1, "type", text="Running late, sorry")],
                [use(0, "left_click", coordinate=[900, 700])],
            ]
            if turns < len(script):
                return reply(script[turns], "tool_use", stream, model)
            return reply([{"type": "text", "text": "The note is sent."}], "end_turn", stream, model)
        if "You make one small interactive card" in json.dumps(body.get("system", "")):
            app.state.carded.append(body)
            return reply([{"type": "text", "text": "```html\n" + TIPS + "\n```"}], "end_turn", stream, model)
        if "You keep the running notes" in json.dumps(body.get("system", "")):
            app.state.noted.append(body)
            return reply([{"type": "text", "text": "Rules: \"never before nine\"\nDone: compared two phones."}], "end_turn", stream, model)
        if model.startswith(("claude-opus", "claude-sonnet")):
            turns = sum(m["role"] == "assistant" for m in body["messages"])
            await asyncio.sleep(app.state.agent_delay)
            if "several agents" in json.dumps(body["messages"][0]):
                if turns:
                    return reply([{"type": "text", "text": "The Orbit 14 is the best fit.\n\n- **Battery:** 18 hours"}], "end_turn", stream, model)
                team = [{"name": "Battery life", "looks_in": "web", "task": "Compare the battery life"}, {"name": "Price", "looks_in": "web", "task": "Compare the price"},
                        {"name": "Your notes", "looks_in": "files", "task": "Find what they need"}]
                return reply([{"type": "tool_use", "id": "toolu_t0", "name": "send_helpers", "input": {"helpers": team}}], "tool_use", stream, model)
            if turns < 2:
                name, args = [
                    ("search_files", {"query": "work experience"}),
                    ("save_document", {"title": "Cover letter: Stripe", "markdown": "# Hello\n\nI **built** Orbit.\n\n- One"}),
                ][turns]
                return reply([{"type": "tool_use", "id": f"toolu_a{turns}", "name": name, "input": args}],
                             "tool_use", stream, model)
            return reply([{"type": "text", "text": "Your cover letter is ready.\n\nIt leads with **Orbit**."}],
                         "end_turn", stream, model)
        if "A click is about to land" in json.dumps(body["messages"]):
            return reply([{"type": "text", "text": json.dumps({"name": "a paper plane button", "serious": True})}], "end_turn", stream, model)
        if "Answer briefly from this picture" in json.dumps(body["messages"]):
            app.state.looks.append(body["messages"][0]["content"][1]["text"])
            return reply([{"type": "text", "text": "A small red square."}], "end_turn", stream, model)
        if "image" in json.dumps(body["messages"])[:200000] and (body.get("output_config") or {}).get("format"):
            asked = body["messages"][0]["content"][1]["text"]
            app.state.looks.append(asked)
            if "You are teaching" in asked:
                n = asked.split("Steps given so far:")[1].count("\n1. ") + asked.split("Steps given so far:")[1].count("\n2. ")
                found = [
                    {"finished": False, "say": "Click File, at the top left.", "marks": [
                        {"kind": "point", "x1": 60, "y1": 4, "x2": 100, "y2": 26, "label": "File"}]},
                    {"finished": False, "say": "Now choose Export.", "marks": [
                        {"kind": "point", "x1": 60, "y1": 180, "x2": 220, "y2": 204, "label": "Export"}]},
                    {"finished": True, "say": "That's it, it's exported.", "marks": []},
                ][min(n, 2)]
            elif "at most six marks" in asked:
                found = {"answer": "Tools are at the top, and your layers are on the right.", "marks": [
                    {"kind": "box", "x1": 40, "y1": 60, "x2": 1240, "y2": 110, "label": "Tools"},
                    {"kind": "circle", "x1": 1010, "y1": 200, "x2": 1230, "y2": 420, "label": "Layers"},
                    {"kind": "arrow", "x1": 560, "y1": 380, "x2": 960, "y2": 320, "label": ""},
                    {"kind": "underline", "x1": 120, "y1": 560, "x2": 420, "y2": 590, "label": "Title"},
                    {"kind": "step", "x1": 300, "y1": 300, "x2": 520, "y2": 460, "label": "Your drawing"},
                    {"kind": "laser", "x1": 0, "y1": 0, "x2": 9, "y2": 9, "label": "no such kind"},
                ]}
            elif "kind point" in asked:
                found = {"answer": "Export is at the top right.", "marks": [
                    {"kind": "point", "x1": 1090, "y1": 66, "x2": 1180, "y2": 102, "label": "Export"}]}
            else:
                found = {"answer": "The error says disk full.", "marks": []}
            return reply([{"type": "text", "text": json.dumps(found)}], "end_turn", stream, model)
        if "image" in json.dumps(body["messages"])[:200000] and not body.get("tools"):
            return reply([{"type": "text", "text": "The error says disk full."}], "end_turn", stream, model)
        if any(str(t.get("type", "")).startswith("web_search") for t in body.get("tools", [])):
            films = any("youtube.com" in (t.get("allowed_domains") or []) for t in body["tools"])
            await asyncio.sleep(0.1 if films else 1.2)
            results = [("A film", "https://www.youtube.com/watch?v=aqz-KE-bpKQ"), ("The same", "https://youtu.be/aqz-KE-bpKQ"), ("A channel", "https://www.youtube.com/@someone"), ("Gone", "https://www.youtube.com/watch?v=xxxxxxxxxxx")] if films else [
                ("Tokyo weather this week", "https://www.example.com/tokyo"),
                ("Japan forecast and radar", "https://weather.example.org/japan"),
                ("What to pack for Tokyo in winter", "https://travel.example.net/tokyo-winter"),
            ]
            return reply(
                [
                    {"type": "server_tool_use", "id": "srvtoolu_1", "name": "web_search",
                     "input": {"query": "tokyo weather"}},
                    {"type": "web_search_tool_result", "tool_use_id": "srvtoolu_1", "content": [
                        {"type": "web_search_result", "title": t, "url": u,
                         "encrypted_content": "x", "page_age": None} for t, u in results]},
                    {"type": "text", "text": "Tokyo is clear and cold today, around nine degrees, "
                                             "dropping to two overnight. No rain until Friday."},
                ],
                "end_turn", stream, model,
            )
        last = body["messages"][-1]["content"]
        if isinstance(last, list) and last[-1].get("type") == "tool_result":
            result = json.dumps(last)
            if "goodbye" in result:
                text = "Talk soon."
            elif "Midnight City" in result:
                text = "Midnight City, coming up."
            elif "connected" in result:
                text = "Spotify needs connecting first."
            elif "Tokyo" in result:
                text = "It's clear and cold in Tokyo, around nine degrees. No rain until Friday."
            elif "do_on_mac" in json.dumps(body["messages"][-2:-1]):
                text = "It's on a card. Shall I go on?"
            else:
                text = "Done."
            return reply([{"type": "text", "text": text}], "end_turn", stream, model)
        text = last if isinstance(last, str) else " ".join(b.get("text", "") for b in last)
        low = text.lower()
        call = None
        if "compare the two phones" in low:
            call = ("show_in_chat", {"title": "Two phones", "blocks": PHONES})
        elif "show me a red panda" in low:
            call = ("find_pictures", {"what": "red panda"})
        elif "show me the trailer" in low:
            call = ("find_videos", {"what": "Big Buck Bunny trailer", "many": 2})
        elif "tip calculator" in low:
            call = ("make_interactive", {"title": "Tip calculator", "what": "Bill, tip in percent and people. Shows what each pays."})
        elif "both at once" in low:
            return reply([{"type": "tool_use", "id": "toolu_x1", "name": "remember", "input": {"fact": "Likes short emails"}},
                          {"type": "tool_use", "id": "toolu_x2", "name": "check_spending", "input": {}},
                          {"type": "tool_use", "id": "toolu_x3", "name": "let_user_draw", "input": {}}], "tool_use", stream, model)
        elif "one more thing" in low:
            return reply([{"type": "text", "text": "Shall I look at your calendar too?"}], "end_turn", stream, model)
        elif "decline this" in low:
            return reply([{"type": "text", "text": "Well."}], "refusal", stream, model)
        elif "weather" in low:
            call = ("web_search", {"query": "What is the weather in Tokyo today?"})
        elif "how much have i spent" in low:
            call = ("check_spending", {})
        elif "in the cloud" in low:
            call = ("start_job", {"title": "Train times", "task": "Find the train times.", "in_the_cloud": True})
        elif "three agents" in low:
            call = ("start_job", {"title": "Compare three laptops", "task": "Compare three laptops. They asked for several agents."})
        elif "cover letter" in low and "finished" not in low:
            call = ("start_job", {"title": "Cover letter", "task": "Write a cover letter for Stripe."})
        elif "resume" in low:
            call = ("search_my_files", {"query": "work experience at companies"})
        elif "open chat" in low:
            call = ("open_eevee", {"part": "chat_bubble"})
        elif "every morning" in low:
            call = ("routine", {"action": "add", "name": "Morning", "what": "Tell me my calendar.", "at": "08:00"})
        elif "timer" in low:
            call = ("timer", {"action": "start", "seconds": 300, "label": "Pasta"})
        elif "invite asha" in low:
            call = ("add_event", {"title": "Tea", "start": "2026-12-31T17:30", "minutes": 45, "place": "Home", "guests": "asha@example.com"})
        elif "calendar" in low:
            call = ("see_calendar", {"first_day": "2026-12-29", "days": 1})
        elif "how is my mac" in low:
            call = ("check_mac", {})
        elif "close that" in low:
            call = ("close_panels", {"which": "latest"})
        elif "server" in low:
            call = ("do_on_computer", {"computer_name": "home server", "what": "Shows the time it has been on.", "command": "uptime"})
        elif "quit notes" in low:
            call = ("close_app", {"name": "Notes"})
        elif "where do i export" in low:
            call = ("see_screen", {"question": "Where is Export?", "show": "point"})
        elif "explain this screen" in low:
            call = ("see_screen", {"question": "What is on this screen?", "show": "draw"})
        elif "who messaged me" in low:
            call = ("check_whatsapp", {})
        elif "what did asha say" in low:
            call = ("check_whatsapp", {"person": "Asha"})
        elif "tell ravi" in low:
            call = ("send_whatsapp", {"person": "Ravi", "text": "Running late, sorry"})
        elif "tell asha" in low:
            call = ("send_whatsapp", {"person": "Asha", "text": "Running late, sorry"})
        elif "who wrote on instagram" in low:
            call = ("check_instagram", {})
        elif "instagram meera" in low:
            call = ("send_instagram", {"person": "Meera", "text": "See you at six"})
        elif "unsend from asha" in low:
            call = ("unsend_message", {"app": "WhatsApp", "person": "Asha"})
        elif "unsend the thanks" in low:
            call = ("unsend_message", {"app": "Instagram", "person": "Arjun", "words": "thanks"})
        elif "unsend from meera" in low:
            call = ("unsend_message", {"app": "Instagram", "person": "Meera"})
        elif "instagram a stranger" in low:
            call = ("send_instagram", {"person": "Nobody Atall", "text": "Hi"})
        elif "swear at asha" in low:
            call = ("send_whatsapp", {"person": "Asha", "text": "", "mood": "explicit"})
        elif "nicely to asha" in low:
            call = ("send_whatsapp", {"person": "Asha", "text": "yes to six", "mood": "nice"})
        elif "fill in the note" in low:
            call = ("use_app", {"app": "Notes", "goal": "Write that I am running late and send it"})
        elif "teach me" in low:
            call = ("teach", {"goal": "Export a picture"})
        elif "what now" in low:
            call = ("lesson", {"action": "next"})
        elif "let me show you" in low:
            call = ("let_user_draw", {})
        elif "this error" in low:
            call = ("see_screen", {"question": "What does the error say?"})
        elif "make it sunday" in low:
            call = ("change_draft", {"body": "Lunch on Sunday?", "cc": "ravi@example.com", "attach": "about.md", "remove": "resume.md"})
        elif "attach my secrets" in low:
            call = ("change_draft", {"attach": "~/.ssh/id_ed25519"})
        elif "move the dentist" in low:
            call = ("change_event", {"event_id": "google:e1", "start": "2026-12-31T18:00"})
        elif "delete the duplicates" in low:
            call = ("delete_events", {"event_ids": ["google:e1", "google:e2", "google:e1"]})
        elif "email meera" in low:
            call = ("draft_email", {"to": "meera@example.com", "subject": "Lunch", "body": "Lunch on Friday?", "attach": "resume.md"})
        elif "tidy" in low:
            call = ("do_on_mac", {"what": "Prints a word.", "command": "echo tidy-$((40+2))"})
        elif "show me songs" in low:
            call = ("play_music", {"query": "Midnight City M83", "action": "show"})
        elif "github" in low:
            call = ("look_at_github", {"kind": "repository", "name": "farzaa/clicky"})
        elif "play" in low:
            call = ("play_music", {"query": "Midnight City M83"})
        elif "bye" in low:
            call = ("go_to_sleep", {})
        if call:
            blocks = [{"type": "tool_use", "id": f"toolu_{len(app.state.requests)}",
                       "name": call[0], "input": call[1]}]
            return reply(blocks, "tool_use", stream, model)
        if "story" in low:
            text = ("Once there was a lighthouse keeper who collected storms in glass jars. " * 6).strip()
        else:
            text = "Hello! I'm right here. What would you like to do?"
        return reply([{"type": "text", "text": text}], "end_turn", stream, model)

    return app


async def serve(app: FastAPI, port: int = 0) -> tuple[uvicorn.Server, int, asyncio.Task]:
    server = uvicorn.Server(uvicorn.Config(app, port=port, host="127.0.0.1", lifespan="off", log_level="warning"))
    task = asyncio.create_task(server.serve())
    while not server.started:
        await asyncio.sleep(0.02)
    return server, server.servers[0].sockets[0].getsockname()[1], task


if __name__ == "__main__":
    async def demo():
        _, port, task = await serve(create([sys.argv[1] if len(sys.argv) > 1 else "Eevee, what's the weather in Tokyo?"], aloud=True), 8791)
        print(f"stand-ins on {port}", flush=True)
        await task

    asyncio.run(demo())


def relay(key: str, mac: str) -> FastAPI:
    app = FastAPI()
    app.state.passed, app.state.mac, app.state.phones = [], None, {}
    app.state.touched = 0

    class Count:
        def __init__(self, inside):
            self.inside = inside

        async def __call__(self, scope, receive, send):
            app.state.touched += scope["type"] != "lifespan"
            await self.inside(scope, receive, send)

    app.add_middleware(Count)
    app.state.jobs, app.state.allowed = [], []

    def mine(request: Request) -> None:
        if request.headers.get("authorization") != f"Bearer {mac}":
            raise HTTPException(401)

    @app.get("/jobs")
    async def jobs(request: Request):
        mine(request)
        return {"on": True, "jobs": app.state.jobs}

    @app.post("/jobs", status_code=201)
    async def start(request: Request):
        mine(request)
        given = await request.json()
        app.state.jobs.append({"id": str(uuid.uuid4()), **given, "status": "working", "step": "Searching the web", "summary": "", "body": "", "helpers": [], "used": {}})
        return {"id": app.state.jobs[-1]["id"]}

    @app.delete("/jobs/{id_}")
    async def forget(request: Request, id_: str):
        mine(request)
        app.state.jobs[:] = [j for j in app.state.jobs if j["id"] != id_]
        return {"ok": True}

    @app.put("/jobs/phones")
    async def allow(request: Request):
        mine(request)
        app.state.allowed = (await request.json())["phones"]
        return {"ok": True}

    app.state.chats, app.state.chat_phones, app.state.turn, app.state.chat_lock, app.state.born, app.state.refuses = {}, [], 0, "", "b1", set()
    app.state.room = 3000

    def sees(request: Request) -> None:
        if request.method in app.state.refuses:
            raise HTTPException(503)
        if request.headers.get("authorization") != f"Bearer {mac}":
            id_, _, sent = request.headers.get("x-eevee-phone", "").partition(".")
            if request.headers.get("authorization") != f"Bearer {key}" or {"id": id_, "pass": sent} not in app.state.chat_phones:
                raise HTTPException(403)
        if request.headers.get("x-eevee-lock") != app.state.chat_lock:
            raise HTTPException(423)

    @app.get("/chats")
    async def chats(request: Request, after: int = 0):
        sees(request)
        items = sorted(({"id": i, **c} for i, c in app.state.chats.items() if c["seq"] > after), key=lambda c: c["seq"])
        return {"items": items[:3], "more": len(items) > 3, "born": app.state.born}

    @app.put("/chats/phones")
    async def see(request: Request):
        mine(request)
        if "phones" in app.state.refuses:
            raise HTTPException(503)
        app.state.chat_phones, app.state.chat_lock = (await request.json())["phones"], request.headers["x-eevee-lock"]
        return {"ok": True}

    @app.put("/chats/{id_}")
    async def hold(request: Request, id_: str):
        sees(request)
        given, now = await request.json(), app.state.chats.get(id_)
        assert len(given["sealed"]) <= 1_000_000
        if now and now.get("gone"):
            return {"seq": now["seq"]} if given.get("gone") else JSONResponse({"problem": "gone", "sealed": now["sealed"]}, 410)
        if not given.get("gone") and (now["seq"] if now else 0) != given["was"]:
            return JSONResponse({"problem": "changed"}, 409)
        if not now and not given.get("gone") and len([c for c in app.state.chats.values() if not c.get("gone")]) >= app.state.room:
            return JSONResponse({"problem": "full"}, 507)
        app.state.turn += 1
        app.state.chats[id_] = {"seq": app.state.turn, "sealed": given["sealed"], **({"gone": True} if given.get("gone") else {})}
        return {"seq": app.state.turn}

    app.state.logins, app.state.sharers, app.state.login_lock, app.state.away, app.state.login_turn = {}, [], "", False, 0

    async def signed(request: Request) -> bool:
        if app.state.away:
            raise HTTPException(503)
        is_mac = request.headers.get("authorization") == f"Bearer {mac}"
        id_, _, sent = request.headers.get("x-eevee-phone", "").partition(".")
        if not is_mac and (request.headers.get("authorization") != f"Bearer {key}" or {"id": id_, "pass": sent} not in app.state.sharers):
            raise HTTPException(403)
        return is_mac

    @app.put("/logins/phones")
    async def share(request: Request):
        assert await signed(request)
        if (await request.json()).get("was", app.state.login_turn) != app.state.login_turn:
            return JSONResponse({"problem": "changed"}, 409)
        if app.state.login_lock != request.headers["x-eevee-lock"]:
            app.state.logins.clear()
        app.state.sharers, app.state.login_lock = (await request.json())["phones"], request.headers["x-eevee-lock"]
        return {"ok": True}

    @app.get("/logins")
    async def logins(request: Request):
        await signed(request)
        if request.headers["x-eevee-lock"] != app.state.login_lock:
            raise HTTPException(423)
        return {"items": [{"name": n, **row} for n, row in app.state.logins.items()], "turn": app.state.login_turn}

    @app.api_route("/logins/{name}", methods=["GET", "PUT", "DELETE"])
    async def login(request: Request, name: str):
        is_mac, now = await signed(request), app.state.logins.get(name)
        if request.headers["x-eevee-lock"] != app.state.login_lock:
            raise HTTPException(423)
        if request.method == "DELETE" and is_mac:
            if now and "was" in request.query_params and int(request.query_params["was"]) != now["turn"]:
                return JSONResponse({"problem": "changed"}, 409)
            app.state.logins.pop(name, None)
            return {"ok": True}
        if request.method == "GET" or not is_mac and not now:
            return {"name": name, **now} if now else JSONResponse({"problem": "gone"}, 404)
        given = await request.json()
        if (now["turn"] if now else 0) != given["was"]:
            return JSONResponse({"problem": "changed"}, 409)
        app.state.login_turn += 1
        app.state.logins[name] = {"sealed": given["sealed"], "turn": app.state.login_turn}
        return {"turn": app.state.login_turn}

    @app.delete("/chats")
    async def wipe(request: Request):
        mine(request)
        if "DELETE" in app.state.refuses:
            raise HTTPException(503)
        app.state.chats.clear()
        app.state.turn, app.state.born, app.state.chat_lock = 0, uuid.uuid4().hex, request.headers["x-eevee-lock"]
        return {"ok": True, "born": app.state.born}

    @app.websocket("/link")
    async def link(socket: WebSocket, role: str):
        state = app.state
        if socket.headers.get("authorization") != f"Bearer {mac if role == 'mac' else key}":
            await socket.close(code=1008)
            return
        await socket.accept()
        slot = next(n for n in range(4) if n not in state.phones) if role == "phone" else None
        try:
            if slot is None:
                state.mac = socket
                await socket.send_json({"phones": list(state.phones)})
            else:
                state.phones[slot] = socket
                await socket.send_json({"mac": state.mac is not None})
                if state.mac:
                    await state.mac.send_json({"phone": slot, "on": True})
            while True:
                message = await socket.receive()
                if message["type"] == "websocket.disconnect":
                    raise WebSocketDisconnect(message.get("code", 1000))
                if message.get("text") is not None:
                    if message["text"] == "ping":
                        await socket.send_text("pong")
                    continue
                data = message["bytes"]
                state.passed.append(data)
                there, sent = (state.mac, bytes([slot]) + data) if slot is not None else (state.phones.get(data[0]), data[1:])
                if there:
                    with contextlib.suppress(WebSocketDisconnect, RuntimeError):
                        await there.send_bytes(sent)
                        if slot is None and sent == b"\x04":
                            await there.close(4002)
        except (WebSocketDisconnect, KeyError, RuntimeError):
            if slot is None:
                state.mac = None
            else:
                state.phones.pop(slot, None)
                if state.mac:
                    with contextlib.suppress(WebSocketDisconnect, RuntimeError):
                        await state.mac.send_json({"phone": slot, "on": False})

    return app
