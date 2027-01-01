import asyncio
import base64
import json
from array import array

from fastapi import FastAPI, Request, WebSocket, WebSocketDisconnect
from fastapi.responses import JSONResponse, StreamingResponse
from standins import hum

SIGNED = {"google": {"thought_signature": "made-up-signature"}}
THOUGHT = [{"type": "reasoning.text", "text": "Hm", "signature": "made-up"}]


def companies(script: list[str] | None = None, key: str = "good") -> FastAPI:
    app = FastAPI()
    s = app.state
    s.asked, s.searched, s.heard, s.names, s.voices, s.schemas, s.answer, s.calls = [], [], 0, [], [], True, "I'm right here.", []
    s.cut = False
    s.breaks = []
    script = script or ["Are you there?"]

    def lines(events: list[dict]):
        async def out():
            for e in events:
                yield f"data: {json.dumps(e)}\n\n"
            yield "data: [DONE]\n\n"

        return StreamingResponse(out(), media_type="text/event-stream")

    def turn(body: dict, talk: list) -> tuple[str, list[tuple[str, str, str]]]:
        if s.calls:
            return s.calls.pop(0)
        if body.get("response_format") or (body.get("text") or {}).get("format") or "only JSON" in json.dumps(talk) + str(body.get("instructions")):
            return '```json\n{"add": ["Lives in Chennai"], "remove": [], "words": []}\n```' if not s.schemas else '{"add": ["Lives in Chennai"], "remove": [], "words": []}', []
        return s.answer, []

    @app.post("/chat/completions")
    async def chat(request: Request):
        body = await request.json()
        if request.headers.get("authorization") != f"Bearer {key}":
            return JSONResponse({"error": {"message": f"No good: {request.headers.get('authorization')}", "code": 401}}, 401)
        if any(t.get("type") in ("openrouter:web_search", "browser_search") for t in body.get("tools") or []):
            s.searched.append(body)
            return {"choices": [{"message": {"role": "assistant", "content": "It opened in 1889. See https://example.org/history.", "annotations": [
                {"type": "url_citation", "url_citation": {"url": "https://example.com/tower", "title": "The tower"}}]}}], "usage": {"prompt_tokens": 50, "completion_tokens": 9, "cost": 0.004}}
        s.asked.append(body)
        if s.breaks:
            return JSONResponse(*s.breaks.pop(0))
        if body.get("response_format") and not s.schemas:
            return JSONResponse({"error": {"message": "response_format isn't supported", "code": 400}}, 400)
        text, calls = turn(body, body["messages"])
        events = [{"choices": [{"index": 0, "delta": {"role": "assistant", "content": w + " "}}]} for w in text.split(" ") if text]
        if calls:
            events.append({"choices": [{"index": 0, "delta": {"reasoning_details": THOUGHT}}]})
        for i, (id_, name, given) in enumerate(calls):
            events.append({"choices": [{"index": 0, "delta": {"tool_calls": [{"index": i, "id": id_, "type": "function", "function": {"name": name, "arguments": ""},
                                                                              **({"extra_content": SIGNED} if i == 0 else {})}]}}]})
            events += [{"choices": [{"index": 0, "delta": {"tool_calls": [{"index": i, "function": {"arguments": given[j:j + 7]}}]}}]} for j in range(0, len(given), 7)]
        events.append({"choices": [{"index": 0, "delta": {}, "finish_reason": "length" if s.cut else "tool_calls" if calls else "stop"}]})
        events.append({"choices": [], "usage": {"prompt_tokens": 100, "completion_tokens": 10, "cost": 0.0025, "prompt_tokens_details": {"cached_tokens": 60}}})
        return lines(events)

    @app.post("/responses")
    async def responses(request: Request):
        body = await request.json()
        if request.headers.get("authorization") != f"Bearer {key}":
            return JSONResponse({"error": {"message": "Incorrect API key provided", "code": "invalid_api_key"}}, 401)
        if body.get("store") is not False or body.get("stream") is not True:
            return JSONResponse({"error": {"message": "store must be false and stream true"}}, 400)
        done = {"type": "response.completed", "response": {"usage": {"input_tokens": 80, "output_tokens": 12, "input_tokens_details": {"cached_tokens": 30}}}}
        if any(t.get("type") == "web_search" for t in body.get("tools") or []):
            s.searched.append(body)
            part = {"type": "output_text", "text": "It opened in 1889.", "annotations": [{"type": "url_citation", "url": "https://example.com/tower", "title": "The tower"}]}
            return lines([{"type": "response.output_item.done", "item": {"type": "message", "content": [part]}}, done])
        s.asked.append(body)
        if s.cut:
            done = {"type": "response.incomplete", "response": {**done["response"], "incomplete_details": {"reason": "max_output_tokens"}}}
        text, calls = turn(body, body["input"])
        events = [{"type": "response.output_text.delta", "delta": w + " "} for w in text.split(" ") if text]
        if calls:
            events.append({"type": "response.output_item.done", "item": {"type": "reasoning", "summary": [], "encrypted_content": "made-up"}})
        events += [{"type": "response.output_item.done", "item": {"type": "function_call", "call_id": i, "name": n, "arguments": g}} for i, n, g in calls]
        return lines([*events, done])

    @app.post("/interactions")
    async def interactions(request: Request):
        if request.headers.get("x-goog-api-key") != key:
            return JSONResponse({"error": {"message": "API key not valid"}}, 400)
        s.searched.append(await request.json())
        return {"steps": [{"type": "google_search_call"}, {"type": "model_output", "content": [{"type": "text", "text": "It opened in 1889.", "annotations": [
            {"type": "url_citation", "url": "https://example.com/tower", "title": "The tower"}]}]}], "usage": {"total_input_tokens": 20, "total_output_tokens": 5}}

    @app.get("/models")
    @app.get("/key")
    @app.get("/v1/models")
    async def known(request: Request):
        good = request.headers.get("authorization") == f"Bearer {key}" or request.headers.get("xi-api-key") == key
        return JSONResponse({"data": []}, 200 if good else 401)

    @app.websocket("/v1/speech-to-text/realtime")
    async def hearing(ws: WebSocket):
        if ws.headers.get("xi-api-key") != key:
            await ws.close(code=1008)
            return
        await ws.accept()
        s.names.append(ws.query_params.getlist("keyterms"))
        await ws.send_json({"message_type": "session_started"})
        loud, shown = 0.0, 0
        try:
            while True:
                said = json.loads(await ws.receive_text())
                if said["message_type"] == "update_keyterms":
                    s.names.append(said["keyterms"])
                    await ws.send_json({"message_type": "keyterms_updated"})
                    continue
                samples = array("h", base64.b64decode(said["audio_base_64"]))
                line = script[s.heard % len(script)]
                if max(map(abs, samples), default=0) > 1200:
                    loud += len(samples) / 16000
                if loud > 0.2 * (shown + 1) and shown < len(line.split()):
                    shown += 1
                    await ws.send_json({"message_type": "partial_transcript", "text": " ".join(line.split()[:shown])})
                if said.get("commit"):
                    done = loud > 0.18 * min(3, len(line.split()))
                    await ws.send_json({"message_type": "committed_transcript", "text": line if done else ""})
                    if done:
                        s.heard, loud, shown = s.heard + 1, 0.0, 0
        except (WebSocketDisconnect, RuntimeError):
            return

    @app.websocket("/v1/text-to-speech/{voice}/multi-stream-input")
    async def speaking(ws: WebSocket, voice: str):
        if ws.headers.get("xi-api-key") != key:
            await ws.close(code=1008)
            return
        await ws.accept()
        s.voices.append(voice)
        rate = int(ws.query_params["output_format"].split("_")[1])
        try:
            while True:
                said = json.loads(await ws.receive_text())
                if said.get("close_socket"):
                    return
                if text := (said.get("text") or "").strip():
                    sound = await asyncio.to_thread(hum, text, rate)
                    letters = list(text + " ")
                    each = len(sound) / 2 / rate * 1000 / len(letters)
                    await ws.send_json({"audio": base64.b64encode(sound).decode(), "contextId": said.get("context_id"), "alignment": {
                        "chars": letters, "charStartTimesMs": [int(i * each) for i in range(len(letters))], "charDurationsMs": [int(each)] * len(letters)}})
                if said.get("flush") or said.get("close_context"):
                    await ws.send_json({"isFinal": True, "contextId": said.get("context_id")})
        except (WebSocketDisconnect, RuntimeError):
            return

    return app
