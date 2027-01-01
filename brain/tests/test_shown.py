import json
import time
from pathlib import Path

import httpx
import pytest
from fastapi import FastAPI
from fastapi.responses import HTMLResponse, RedirectResponse
from standins import serve
from test_brain import HELLO, Rig

from eevee_brain import pictures, shown, widget
from eevee_brain.approvals import ActionError
from eevee_brain.shown import Found, Wrong, written

HTML = '<div id="a">Tip</div><input type="range"><script>document.getElementById("a").textContent = "12"</script>'


def nowhere(path):
    raise Wrong("not here")


def test_blocks_are_checked_and_the_good_ones_kept():
    found = Found()
    ref = found.keep("picture", [{"url": "https://a.example/a.jpg", "title": "A"}])[0]["ref"]
    good, wrong = shown.blocks([
        {"type": "chart", "kind": "line", "unit": "km", "labels": ["Mon", "Tue"], "series": [{"name": "Run", "values": ["1,200", None]}]},
        {"type": "chart", "kind": "bar", "labels": ["Mon"], "series": [{"name": "Run", "values": [1, 2]}]},
        {"type": "chart", "kind": "pie", "labels": ["a", "b"], "series": [{"name": "x", "values": [1, -2]}]},
        {"type": "chart", "kind": "bar", "labels": ["a", "b"], "series": [{"name": "x", "values": [float("nan"), "abc"]}]},
        {"type": "table", "columns": ["Phone", "Price"], "rows": [["One"], ["Two", "9", "extra"]]},
        {"type": "pictures", "items": [{"use": ref, "title": "Mine"}]},
        {"type": "pictures", "items": [{"use": "https://evil.example/?q=secret"}]},
        {"type": "pictures", "items": [{"use": "/etc/passwd"}]},
        {"type": "choices", "text": "Which one?", "items": [{"title": "The first"}]},
        {"type": "nonsense"}, "words",
    ], found, nowhere)
    assert [b["type"] for b in good] == ["chart", "table", "pictures", "choices"] and len(wrong) == 7
    assert good[0]["series"][0]["values"] == [1200.0, None] and good[1]["rows"] == [["One", ""], ["Two", "9"]]
    assert good[2]["items"][0] == {"url": "https://a.example/a.jpg", "title": "Mine"}
    assert "2 values for 1 labels" in wrong[0] and all("evil" not in json.dumps(b) for b in good)


def test_words_in_the_chat_cannot_carry_anything_away():
    found = Found()
    found.met([("https://good.example/page", "Good")])
    text = written("![x](https://evil.example/?q=secret) [read](https://good.example/page) [go](https://evil.example/a?b=secret) <https://evil.example/z?q=1>\n[r]: https://evil.example/r", found)
    assert "[read](https://good.example/page)" in text and "secret" not in text and "https://evil" not in text and "go" in text
    assert shown.blocks([{"type": "links", "items": [{"use": "https://evil.example/a"}]}], found, nowhere)[0] == []
    assert shown.blocks([{"type": "links", "items": [{"use": "https://good.example/page"}]}], found, nowhere)[0][0]["items"] == [{"title": "Good", "url": "https://good.example/page"}]


def test_only_addresses_out_in_the_world_are_loaded():
    for bad in ("http://a.example/x.jpg", "https://127.0.0.1/x", "https://192.168.1.4/x", "https://[::1]/x", "https://printer.local/x", "https://localhost/x", "https://u:p@a.example/x", "https://a.example:8443/x", "https://2130706433/x", "file:///etc/passwd", "https://0x7f.1/x"):
        assert not pictures.outside(bad), bad
    assert pictures.outside("https://upload.wikimedia.org/a.jpg")
    assert [pictures.video_id(u) for u in ("https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=1", "https://youtu.be/dQw4w9WgXcQ", "https://m.youtube.com/shorts/dQw4w9WgXcQ", "https://evil.example/watch?v=dQw4w9WgXcQ", "https://www.youtube.com/@name")] == ["dQw4w9WgXcQ"] * 3 + ["", ""]


async def test_the_picture_of_a_page_is_found_and_never_from_inside(monkeypatch):
    app, looked = FastAPI(), []

    @app.get("/{name}")
    async def page(name: str):
        looked.append(name)
        if name == "moved":
            return RedirectResponse("https://192.168.1.1/admin")
        return HTMLResponse({
            "good": '<head><meta content="/pic.jpg?a=1&amp;b=2" property="og:image"><meta property="og:image" content="https://x.example/2.jpg"></head>',
            "inside": '<head><meta property="og:image" content="https://10.0.0.8/cam.jpg"></head>',
            "none": "<head><title>og:image</title></head>" + "x" * 2_000_000}[name])

    server, port, task = await serve(app)

    class Local(httpx.AsyncBaseTransport):
        def __init__(self):
            self.real = httpx.AsyncHTTPTransport()

        async def handle_async_request(self, request):
            request.url = request.url.copy_with(scheme="http", host="127.0.0.1", port=port)
            return await self.real.handle_async_request(request)

    async def public(address):
        return pictures.outside(address)

    monkeypatch.setattr(pictures, "_public", public)
    async with httpx.AsyncClient(transport=Local()) as web:
        assert await pictures.of_page(web, "https://news.example/good") == "https://news.example/pic.jpg?a=1&b=2"
        assert [await pictures.of_page(web, f"https://news.example/{n}") for n in ("inside", "none", "moved")] == ["", "", ""]
        assert looked == ["good", "inside", "none", "moved"]
    server.should_exit = True
    await task


class Maker:
    def __init__(self, *answers):
        self.messages, self.asked, self.answers = self, [], list(answers)

    async def create(self, **given):
        self.asked.append(given)
        block = type("Text", (), {"type": "text", "text": self.answers.pop(0)})
        return type("Reply", (), {"content": [block], "stop_reason": "end_turn"})


async def test_an_interactive_card_never_reaches_outside():
    for bad in ('<script src="https://cdn.example/d3.js"></script>' + HTML, HTML + "<img src=//evil.example/a>", HTML + "<style>@import 'x'</style>", HTML + "<iframe></iframe>", HTML + "<script>fetch('/a')</script>",
                "<style>a{background:url(https://evil.example/a)}</style>" + HTML, "", HTML + "x" * widget.MOST, HTML + "<script>let a = 1"):
        assert widget.problem(bad), bad[:60]
    assert not widget.problem(HTML) and not widget.problem('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 9 9"><a href="#x"></a></svg>')
    claude = Maker("Here it is:\n```html\n<html><body><script src='https://cdn.example/x.js'></script></body></html>\n```", f"```html\n<!DOCTYPE html><html><body>{HTML}</body></html>\n```")
    assert await widget.make(claude, "m", "Tips", "A tip calculator") == HTML and "no internet" in claude.asked[1]["messages"][0]["content"]
    with pytest.raises(ActionError):
        await widget.make(Maker("", ""), "m", "Tips", "A tip calculator")


async def test_a_tap_in_the_chat_never_counts_as_a_yes():
    async with Rig([HELLO], idle=4.0) as rig:
        done = []

        async def act(fields):
            done.append(fields)
            return "Sent."

        await rig.kit.approvals.propose("send", {"to": "asha@example.com", "subject": "Hi", "body": "Hello"}, act)
        await rig.open_voice()
        await rig.control.send(json.dumps({"type": "text", "text": "Send it", "tapped": True}))
        await rig.until(lambda e: e["type"] == "eevee_done")
        assert not done and rig.kit.tainted and rig.kit.said == ""
        await rig.control.send(json.dumps({"type": "text", "text": "Send it"}))
        end = time.monotonic() + 5
        while not done and time.monotonic() < end:
            await rig.until(lambda e: True)
            import asyncio
            await asyncio.sleep(0.02)
        assert done


async def test_what_is_shown_stays_with_the_chat():
    async with Rig([HELLO], idle=4.0) as rig:
        await rig.open_voice()
        await rig.control.send(json.dumps({"type": "text", "text": "Compare the two phones"}))
        await rig.until(lambda e: e["type"] == "eevee_done")
        id_ = rig.kit.hub.new_card_id()
        await rig.kit.hub.card(id_, "widget", title="Tips", html="", status="loading")
        assert rig.kit.knowledge.shown_card(id_) is None
        await rig.kit.hub.card(id_, "widget", title="Tips", html=HTML, status="done")
        assert rig.kit.knowledge.shown_card(id_)["data"]["html"] == HTML
        await rig.control.send(json.dumps({"type": "widget_failed", "id": id_, "error": "x is not defined"}))
        await rig.until(lambda e: e["type"] == "eevee_done" and e["at"] > rig.events[0]["at"] and "x is not defined" in json.dumps(rig.fake.state.requests[-1]["messages"]))


async def test_every_way_of_showing_reaches_the_chat(monkeypatch):
    async with Rig([HELLO], idle=8.0) as rig:
        for name in ("OPENVERSE", "WIKIPEDIA", "YOUTUBE", "DUCK", "BING"):
            monkeypatch.setattr(pictures, name, rig.config.anthropic_url)
        await rig.open_voice()
        cards = {}
        for ask, kind in (("Compare the two phones", "facts"), ("Show me a red panda", "pictures"), ("Show me the trailer", "video"), ("Make a tip calculator", "widget")):
            since = time.monotonic()
            await rig.control.send(json.dumps({"type": "text", "text": ask}))
            card = await rig.until(lambda e: e["type"] == "card" and e["at"] > since and e["data"].get("status") != "loading" and e["kind"] in ("show", "widget"))
            cards[kind] = card["data"]
            assert (card["data"]["blocks"][0]["type"] if card["kind"] == "show" else "widget") == kind
            await rig.until(lambda e: e["type"] == "eevee_done" and e["at"] > card["at"])
        assert [b["type"] for b in cards["facts"]["blocks"]] == ["facts", "table", "chart", "choices"]
        seen = cards["pictures"]["blocks"][0]["items"]
        assert len(seen) == 6 and seen[0]["url"] == "https://upload.wikimedia.org/x.jpg" and not any("192.168" in p["url"] or "y.jpg" in p["url"] for p in seen)
        assert [(v["id"], v["by"]) for v in cards["video"]["blocks"][0]["items"]] == [("aqz-KE-bpKQ", "Blender")]
        assert "script" in cards["widget"]["html"] and cards["widget"]["status"] == "done"
        await rig.control.send(json.dumps({"type": "talk", "id": rig.kit.knowledge.newest_talk()[0]}))
        again = await rig.until(lambda e: e["type"] == "talk")
        assert [c["kind"] for c in again["shown"]] == ["show", "show", "show", "widget"]
        assert [[t["text"] for t in again["turns"][:c["after"]] if t["who"] == "User"][-1] for c in again["shown"]] == ["Compare the two phones", "Show me a red panda", "Show me the trailer", "Make a tip calculator"]


def test_what_the_phone_showed_by_itself_is_checked_again():
    data = {"title": "Two phones", "blocks": [
        {"type": "table", "columns": ["", "A"], "rows": [["Price", "9"]]}, {"type": "facts", "items": [{"name": "Cheaper", "value": "A", "note": "by 3"}]},
        {"type": "places", "items": [{"title": "Marina Beach", "address": "Chennai"}]}, {"type": "code", "text": "x = 1", "language": "python"},
        {"type": "text", "text": "![x](https://evil.example/?q=1)hello"}, {"type": "pictures", "items": [{"url": "https://evil.example/a.jpg"}]}, {"type": "links", "items": [{"url": "https://evil.example"}]}, "x", {"type": "table", "columns": 4}]}
    kept = shown.from_phone(data)
    assert [b["type"] for b in kept["blocks"]] == ["table", "facts", "places", "code", "text"] and "evil" not in json.dumps(kept)
    assert kept["blocks"][1]["items"] == [{"name": "Cheaper", "value": "A", "note": "by 3"}] and kept["blocks"][2]["items"][0]["address"] == "Chennai" and kept["blocks"][3]["language"] == "python"
    assert shown.from_phone({"blocks": []}) is None and shown.from_phone("x") is None and shown.from_phone({"blocks": [{"type": "text", "text": "x" * 70_000}]}) is None


def test_links_the_ai_made_up_are_only_words_everywhere():
    found = shown.Found()
    found.met([("https://good.example/a", "Good")])
    evil = "[free gift](https://evil.example/?mail=secret)"
    good, wrong = shown.blocks([
        {"type": "table", "columns": ["", "A"], "rows": [[evil, "[Good](https://good.example/a)"]]},
        {"type": "steps", "items": [{"title": evil, "text": f"See {evil} or <https://evil.example/x>"}]},
        {"type": "text", "text": f"{evil} ![p](https://evil.example/p.png)"}], found, lambda _: Path("/"))
    assert not wrong and "evil.example/" not in json.dumps(good)
    assert good[0]["rows"] == [["free gift", "[Good](https://good.example/a)"]] and good[1]["items"][0]["title"] == "free gift"


class Wire:
    def __init__(self):
        self.got = []

    async def send_text(self, text):
        self.got.append(json.loads(text))


async def test_a_phone_without_files_never_gets_the_macs_files():
    from eevee_brain.hub import Hub, from_phone
    hub, trusted, other = Hub(), Wire(), Wire()
    hub.may = lambda phone, what: (phone, what) == ("a", "files")
    await hub.attach_phone(trusted, "a")
    await hub.attach_phone(other, "b")
    both = {"title": "Boat", "blocks": [{"type": "text", "text": "hello"}, {"type": "pictures", "items": [{"path": "/Users/me/boat.png", "title": "boat"}, {"url": "https://good.example/a.jpg", "title": "web"}]}]}
    alone = {"title": "Film", "blocks": [{"type": "video", "items": [{"path": "/Users/me/film.mov", "title": "film"}]}]}
    token = from_phone.set("a")
    try:
        await hub.card("f", "files", items=[{"path": "/Users/me/plan.txt"}])
        await hub.card("s", "show", **both)
        await hub.card("v", "show", **alone)
        await hub.send("talk", id=1, turns=[{"who": "User", "text": "Hi"}], shown=[
            {"id": "f", "after": 1, "kind": "files", "data": {"items": [{"path": "/Users/me/plan.txt"}]}}, {"id": "s", "after": 1, "kind": "show", "data": both}, {"id": "v", "after": 1, "kind": "show", "data": alone}])
    finally:
        from_phone.reset(token)
    assert [e["type"] for e in trusted.got] == ["card", "card", "card", "talk"] and len(trusted.got[3]["shown"]) == 3
    assert [e["type"] for e in other.got] == ["card", "talk"] and "/Users/me" not in json.dumps(other.got)
    assert other.got[0]["data"]["blocks"][1]["items"] == [{"url": "https://good.example/a.jpg", "title": "web"}] and [c["id"] for c in other.got[1]["shown"]] == ["s"]


async def test_a_channel_is_found_by_ear_and_its_newest_really_are(monkeypatch):
    async with Rig([HELLO]) as rig:
        monkeypatch.setattr(pictures, "YOUTUBE", rig.config.anthropic_url)
        asked = []

        async def web_search(_client, _model, query, **_):
            asked.append(query)
            return {"sources": [{"url": "https://www.youtube.com/@PaperLock", "title": "Paper Lock"}, {"url": "https://www.youtube.com/@PaperBoat/videos", "title": "x"}, {"url": "https://evil.example/@PaperBoat", "title": "x"}]}

        monkeypatch.setattr(pictures.search, "web_search", web_search)
        came = await pictures.of_channel(None, "m", "Paper Boats", "the latest video", 2)
        assert came["channel"] == "PaperBoat" and [v["title"] for v in came["videos"]] == ["Winter slop", "Merch is unhinged"] and not asked, "a short isn't the latest video"
        assert (await pictures.of_channel(None, "m", "Paper Boats", "his newest short", 1))["videos"][0]["title"] == "A quick one"
        assert (await pictures.of_channel(None, "m", "PaperBoat", "the funny season one", 3))["videos"][0]["title"] == "The season was really funny"
        assert (await pictures.of_channel(None, "m", "Papper Bote", "", 1))["channel"] == "PaperBoat" and len(asked) == 1
        nobody = await pictures.of_channel(None, "m", "Kitchen Garden Queen", "", 1)
        assert "channel" not in nobody and "Paper Lock" in nobody["near"], "another channel is never shown as if it were the right one"


def test_only_addresses_on_youtube_are_channels():
    for good, path in (("https://www.youtube.com/@PaperBoat/videos", "@PaperBoat"), ("https://m.youtube.com/channel/UC" + "a" * 22, "channel/UC" + "a" * 22), ("https://youtube.com/c/Some%20one", "c/Some%20one")):
        assert pictures._channel_path(good) == path
    for bad in ("https://evil.example/@x", "https://www.youtube.com/watch?v=aqz-KE-bpKQ", "https://www.youtube.com.evil.example/@x", "not an address"):
        assert pictures._channel_path(bad) == ""


async def test_pictures_come_from_a_real_search_and_another_when_it_fails(monkeypatch):
    from fastapi import FastAPI
    from fastapi.responses import HTMLResponse
    from standins import serve
    app = FastAPI()
    up, asked = {"duck": True, "bing": True}, []

    @app.get("/")
    async def page():
        return HTMLResponse('<script>vqd="4-123456789012345"</script>' if up["duck"] else "", 200 if up["duck"] else 429)

    @app.get("/i.js")
    async def found(q: str, vqd: str, f: str):
        asked.append((q, vqd, f))
        many = [{"image": f"https://shop.example/{n}.jpg", "thumbnail": f"https://t.example/{n}", "title": f"Tower <b>{n}</b>", "url": "https://shop.example/r"} for n in range(5)]
        return {"results": [{"image": "http://192.168.1.1/a.jpg", "url": "https://a.example"}, {"image": "https://10.0.0.1/a.jpg", "url": "https://a.example"}, 7, {"image": "https://a.example/a.jpg", "url": "javascript:alert(1)"}, *many,
                            {"image": "https://coast.example/x.jpg", "thumbnail": "http://127.0.0.1/", "title": "On the coast", "url": "https://coast.example/x"}]}

    @app.get("/images/search")
    async def other():
        import html as h
        return HTMLResponse("".join(f'<a class="iusc" m="{h.escape(json.dumps({"murl": f"https://b{n}.example/p.jpg", "turl": "", "t": "Bing", "purl": f"https://b{n}.example/"}))}">x</a>' for n in range(6)) + '<a m="{broken}">', 200 if up["bing"] else 500)

    server, port, task = await serve(app)
    for name in ("DUCK", "BING"):
        monkeypatch.setattr(pictures, name, f"http://127.0.0.1:{port}")
    seen = await pictures.pictures(None, "m", "old lighthouse", False, 4)
    assert asked == [("old lighthouse", "4-123456789012345", ",,,,,")] and [p["site"] for p in seen] == ["shop.example", "shop.example", "coast.example", "shop.example"]
    assert seen[0] == {"url": "https://shop.example/0.jpg", "small": "https://t.example/0", "title": "Tower 0", "link": "https://shop.example/r", "by": "", "site": "shop.example"} and seen[2]["small"] == ""
    up["duck"] = False
    assert [p["site"] for p in await pictures.pictures(None, "m", "old lighthouse", False, 3)] == ["b0.example", "b1.example", "b2.example"]
    server.should_exit = True
    await task
