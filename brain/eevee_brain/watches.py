import asyncio
import hashlib
import ipaddress
import json
import re
import socket
import time
import uuid
from collections.abc import Awaitable, Callable
from pathlib import Path
from typing import Any
from urllib.parse import urljoin, urlsplit

import httpx
from loguru import logger

from . import store
from .approvals import ActionError
from .hub import Hub
from .mail import without_markup
from .news import New, called, speakable

KINDS = ("email", "message", "page", "event")
TICK = 15.0
EVERY = {"email": 180.0, "page": 1800.0, "event": 300.0}
MOST = 20
HITS = 10
AN_HOUR = 6
WITHIN = 6 * 3600
LOOKS = 20.0
WHOLE = 30.0
LONG = 3 * 86400
BIGGEST = 2_000_000
LINES = 4000
HOPS = 5
FAILS = 12
_WORD = re.compile(r"[\w@.+'-]+")


def folded(text: str) -> str:
    return " ".join(_WORD.findall(text.casefold()))


def matches(want: str, *given: str, whole: bool = False) -> bool:
    there = f" {folded(' '.join(given))} "
    return all(f" {w}{' ' if whole else ''}" in there for w in folded(want).split())


def clean(given: dict) -> dict:
    def text(name: str, most: int) -> str:
        return " ".join(str(given.get(name) or "").split())[:most]

    kind, who, words, url = given.get("kind"), text("who", 120), text("words", 200), text("url", 2000)
    if kind not in KINDS:
        raise ActionError("Say what to watch: email, messages, a web page or the calendar.")
    if kind in ("email", "message") and not folded(who + words):
        raise ActionError("Say who it should be from, or which words it should have.")
    if kind == "page":
        url = url if "://" in url else f"https://{url}"
        at = urlsplit(url)
        if at.scheme not in ("http", "https") or not at.hostname or at.username or at.password:
            raise ActionError("That page needs a web address.")
    before = given.get("before")
    before = min(max(before, 0), 1440) if isinstance(before, int) and not isinstance(before, bool) else 20
    return {"kind": kind, "who": who, "words": words, "url": url if kind == "page" else "", "gone": kind == "page" and given.get("gone") is True and bool(words),
            "before": before if kind == "event" else 0, "again": given.get("again") is True or kind == "event"}


def said(w: dict) -> str:
    about = f" about “{w['words']}”" if w["words"] else ""
    if w["kind"] == "page":
        place = (urlsplit(w["url"]).hostname or "").removeprefix("www.")
        return f"When {place} {'no longer says' if w['gone'] else 'says'} “{w['words']}”" if w["words"] else f"When {place} changes"
    if w["kind"] == "event":
        which = f"“{w['words']}”" if w["words"] else "an event"
        return f"{w['before']} minutes before {which}" if w["before"] else f"When {which} starts"
    return f"When {w['who'] or 'someone'} {'emails' if w['kind'] == 'email' else 'writes to you'}{about}"


def lines(markup: str) -> dict[str, str]:
    out: dict[str, str] = {}
    for line in re.split(r"[\n\r]+", without_markup(markup)):
        line = " ".join(line.split())
        letters = re.sub(r"[\W\d_]+", "", line)
        if len(letters) > 2 and len(out) < LINES:
            out.setdefault(hashlib.sha256(re.sub(r"\d+", "0", line).encode()).hexdigest()[:16], line[:300])
    return out


async def _public(host: str) -> str:
    try:
        found = [a[4][0].split("%")[0] for a in await asyncio.get_running_loop().getaddrinfo(host, None, type=socket.SOCK_STREAM)]
        return found[0] if found and all(ipaddress.ip_address(a).is_global for a in found) else ""
    except ValueError:
        return ""


class Pinned(httpx.AsyncBaseTransport):
    def __init__(self, public: Callable[[str], Awaitable[str]], inner: httpx.AsyncBaseTransport):
        self._public, self._inner = public, inner

    async def handle_async_request(self, request: httpx.Request) -> httpx.Response:
        if not (place := await self._public(request.url.host)):
            raise ActionError("That page isn't on the public web.")
        name = request.url.raw_host.decode()
        return await self._inner.handle_async_request(httpx.Request(request.method, request.url.copy_with(host=place), headers=request.headers, extensions={**request.extensions, "sni_hostname": name}))

    async def aclose(self) -> None:
        await self._inner.aclose()


async def page(url: str, public: Callable[[str], Awaitable[str]] = _public, via: httpx.AsyncBaseTransport | None = None) -> str:
    try:
        async with asyncio.timeout(WHOLE):
            return await _page(url, Pinned(public, via or httpx.AsyncHTTPTransport()))
    except TimeoutError as e:
        raise httpx.ReadTimeout("The page took too long.") from e
    except (ValueError, LookupError, httpx.InvalidURL) as e:
        raise ActionError("The page couldn't be read.") from e


async def _page(url: str, via: httpx.AsyncBaseTransport) -> str:
    async with httpx.AsyncClient(timeout=20, transport=via, headers={"User-Agent": "Mozilla/5.0 (Macintosh) Eevee", "Accept": "text/html,text/plain"}) as http:
        for _ in range(HOPS):
            at = urlsplit(url)
            if at.scheme not in ("http", "https") or not at.hostname or at.port not in (None, 80, 443):
                raise ActionError("That page isn't on the public web.")
            async with http.stream("GET", url) as got:
                if got.is_redirect and (to := got.headers.get("location")):
                    url = urljoin(url, to)
                    continue
                if got.status_code != 200:
                    raise ActionError(f"The page answered {got.status_code}.")
                raw = bytearray()
                async for piece in got.aiter_bytes():
                    raw += piece
                    if len(raw) > BIGGEST:
                        break
                return bytes(raw[:BIGGEST]).decode(got.encoding or "utf-8", "replace")
    raise ActionError("The page sends people around in circles.")


class Watches:
    def __init__(self, hub: Hub, folder: Path, voiced: Callable[[str], Awaitable[str | None]], talking: Callable[[], bool], mail: Callable[[], Any], clock: Callable[[], float] = time.time,
                 read: Callable[[str], Awaitable[str]] = page):
        self._hub, self._file, self._voiced, self._talking, self._mail, self._now, self._page = hub, folder / "watches.json", voiced, talking, mail, clock, read
        self._all = self._read()
        self._loop: asyncio.Task | None = None
        self._tells: set[asyncio.Task] = set()
        self._coming: list[dict] = []
        self.changed: Callable[[], None] = lambda: None

    def _read(self) -> list[dict]:
        try:
            there = json.loads(self._file.read_text())
            found = [w for w in there if isinstance(w, dict)]
        except FileNotFoundError:
            return []
        except (ValueError, TypeError):
            store.set_aside(self._file)
            return []
        good = []
        for w in found:
            try:
                good.append({**clean(w), "id": str(w["id"])[:40], "on": w.get("on") is True, "made": float(w.get("made", 0)), "next": 0.0 if w.get("kind") == "event" else float(w.get("next", 0)), "state": w.get("state"),
                             "fails": int(w.get("fails", 0)), "why": str(w.get("why", ""))[:200], "since": float(w.get("since", 0)), "hits": [h for h in w.get("hits", []) if isinstance(h, dict) and isinstance(h.get("line"), str) and isinstance(h.get("at"), (int, float))][:HITS]})
            except (ActionError, KeyError, TypeError, ValueError):
                logger.warning("something Eevee watches couldn't be read, so it was left out")
        return good

    def _write(self) -> None:
        store.write(self._file, json.dumps(self._all, ensure_ascii=False))

    def shown(self) -> list[dict]:
        return [{"id": w["id"], "said": said(w), "on": w["on"], "why": w["why"], "again": w["again"], "last": w["hits"][0] if w["hits"] else None} for w in self._all]

    async def tell(self) -> None:
        self.changed()
        await self._hub.send("watches", items=self.shown())

    @property
    def messages(self) -> bool:
        return any(w["on"] and w["kind"] == "message" for w in self._all)

    def begin(self) -> None:
        if not self._loop or self._loop.done():
            self._loop = asyncio.create_task(self._watch())

    async def close(self) -> None:
        tasks = [t for t in (self._loop, *self._tells) if t]
        for t in tasks:
            t.cancel()
        await asyncio.gather(*tasks, return_exceptions=True)

    def find(self, which: str) -> dict:
        found = [w for w in self._all if w["id"] == which] or [w for w in self._all if which.strip() and matches(which, said(w), w["who"], w["words"], w["url"])]
        if len(found) != 1:
            raise ActionError("There's nothing like that being watched." if not found else "That could be more than one. Say which: " + "; ".join(said(w) for w in found[:5]))
        return found[0]

    async def add(self, given: dict, instead: dict | None = None) -> dict:
        new = clean(given)
        same = self._same(new)
        if not same and sum(w["on"] for w in self._all) >= MOST:
            raise ActionError(f"{MOST} things are being watched already. Stop one first.")
        w = {"id": uuid.uuid4().hex[:12], **new, "on": True, "made": self._now(), "next": 0 if new["kind"] == "event" else self._now() + EVERY.get(new["kind"], 0), "state": None, "fails": 0, "since": 0.0, "why": "", "hits": []}
        if new["kind"] in ("email", "page"):
            await self._first(w)
        if instead and not any(x is instead for x in self._all):
            return instead
        if same := self._same(new):
            self._all.remove(same)
        self._all = [*[x for x in self._all if x["on"]], *[x for x in self._all if not x["on"]][-MOST:], w]
        self._write()
        await self.tell()
        return w

    def _same(self, new: dict) -> dict | None:
        return next((w for w in self._all if all(w[n] == new[n] for n in new)), None)

    async def _first(self, w: dict) -> None:
        if w["kind"] == "email":
            w["state"] = [m["id"] for m in await self._emails(w)]
            return
        text = await self._page(w["url"])
        now = lines(text)
        if w["words"] and matches(w["words"], without_markup(text)) != w["gone"]:
            raise ActionError(f"The page {'doesn’t say' if w['gone'] else 'already says'} “{w['words']}” now.")
        w["state"] = list(now)

    async def turn(self, id_: str, on: bool) -> None:
        w = self.find(id_)
        if on and not w["on"]:
            await self.add(w, w)
            return
        w.update(on=False, why="")
        self._write()
        await self.tell()

    async def remove(self, which: str) -> str:
        w = self.find(which)
        self._all.remove(w)
        self._write()
        await self.tell()
        return said(w)

    async def _emails(self, w: dict) -> list[dict]:
        mail = self._mail()
        if not mail or not mail.address:
            raise ActionError("Connect Gmail or Google in Settings first.")
        safe = lambda text: " ".join(_WORD.findall(text))
        who = " ".join(f"from:{part}" for part in safe(w["who"]).split())
        words = " ".join(f'"{part}"' for part in safe(w["words"]).split())
        return await mail.find(" ".join(filter(None, [who, words, "newer_than:3d", "-in:sent", "-in:spam"])), 15)

    def heard(self, new: New) -> None:
        for w in [w for w in self._all if w["on"] and w["kind"] == "message" and matches(w["who"], new.who, "" if new.group else new.name, whole=True) and matches(w["words"], new.text)]:
            self._hit(w, f"{called(new.who or new.name)} on {new.app}{f' in {called(new.name)}' if new.group else ''}", new.text)

    def _hit(self, w: dict, line: str, words: str = "") -> None:
        now = self._now()
        if sum(now - h["at"] < 3600 for h in w["hits"]) >= AN_HOUR:
            return
        spoken = f"{line}: {speakable(words)}" if words else line
        hit = {"at": now, "line": spoken[:400]}
        w["hits"] = [hit, *w["hits"]][:HITS]
        if not w["again"]:
            w["on"] = False
        self._write()
        task = asyncio.create_task(self._say(w, hit))
        self._tells.add(task)
        task.add_done_callback(self._tells.discard)

    async def _say(self, w: dict, hit: dict) -> None:
        try:
            await self.tell()
            await self._hub.card(f"watch-{w['id']}-{int(hit['at'])}", "task", title=said(w), status="done", summary=hit["line"], body="", helpers=[], documents=[])
            end = self._now() + (600 if w["kind"] == "event" else WITHIN)
            while self._now() < end:
                state = "busy" if self._talking() else (await self._hub.ask("news_state", 5) or {}).get("state", "locked")
                if state == "free":
                    await self._hub.send("news", line=hit["line"], audio=await self._voiced(hit["line"]), listen=False)
                    return
                await asyncio.sleep(LOOKS)
        except Exception:
            logger.exception("telling about something watched failed")

    async def _watch(self) -> None:
        while True:
            try:
                await self.look()
            except Exception:
                logger.exception("looking at what's watched failed")
            await asyncio.sleep(TICK)

    async def look(self) -> None:
        now = self._now()
        for w in list(self._all):
            if not w["on"] or w["kind"] == "message":
                continue
            due = w["next"] <= now
            try:
                if w["kind"] == "event":
                    await self._look_ahead(w, now)
                elif due:
                    await (self._look_in_mail(w) if w["kind"] == "email" else self._look_at_page(w))
                if due and w["fails"]:
                    w.update(fails=0, since=0.0, why="")
                    self._write()
            except Exception as e:
                if not isinstance(e, (ActionError, httpx.HTTPError, OSError)):
                    logger.exception("looking at one thing failed")
                if due:
                    await self._failed(w, str(e) if isinstance(e, ActionError) else "The page couldn't be reached.", w["kind"] == "page" and isinstance(e, ActionError))
            if due:
                w["next"] = now + EVERY[w["kind"]] * (1 + min(w["fails"], 4))

    async def _failed(self, w: dict, why: str, final: bool) -> None:
        w["fails"] += 1
        w["since"] = w["since"] or self._now()
        over = final and w["fails"] >= FAILS and self._now() - w["since"] >= LONG
        w["why"] = f"Stopped, because it hasn't worked for three days. {why}" if over else why if w["fails"] >= 3 else w["why"]
        if over:
            self._hit(w, f"Eevee stopped watching {called((urlsplit(w['url']).hostname or '').removeprefix('www.'))}, because the page hasn't worked for three days.")
            w["on"] = False
        self._write()
        await self.tell()

    async def _look_in_mail(self, w: dict) -> None:
        found, known = await self._emails(w), w["state"] if isinstance(w["state"], list) else []
        new = [m for m in found if m["id"] not in known]
        if not new:
            return
        w["state"] = [*(m["id"] for m in new), *known][:200]
        self._write()
        for m in reversed(new[:3] if w["again"] else new[-1:]):
            self._hit(w, f"Email from {called(str(m.get('from') or ''))}", str(m.get("subject") or ""))

    async def _look_at_page(self, w: dict) -> None:
        text = await self._page(w["url"])
        place = (urlsplit(w["url"]).hostname or "").removeprefix("www.")
        now, before = lines(text), set(w["state"] if isinstance(w["state"], list) else [])
        if not now:
            raise ActionError("The page had no text.")
        if w["words"]:
            met = matches(w["words"], without_markup(text)) != w["gone"]
            if met and w["state"] != "told":
                w["state"] = "told"
                self._hit(w, f"{place} {'no longer says' if w['gone'] else 'now says'} {w['words']}")
            elif not met and w["state"] == "told":
                w["state"] = "waits"
                self._write()
            return
        new = [line for key, line in now.items() if key not in before]
        if set(now) == before:
            return
        w["state"] = list(now)
        self._write()
        if new and before:
            self._hit(w, f"{place} changed", new[0])

    async def _look_ahead(self, w: dict, now: float) -> None:
        if w["next"] <= now:
            answer = await self._hub.ask("coming", 20, hours=26) or {}
            if answer.get("error"):
                raise ActionError(str(answer["error"])[:200])
            self._coming = [e for e in answer.get("events") or [] if isinstance(e, dict) and isinstance(e.get("at"), (int, float)) and isinstance(e.get("title"), str)]
            w["next"] = now + EVERY["event"]
        told = w["state"] if isinstance(w["state"], list) else []
        for e in self._coming:
            mark = f"{e['title']}|{int(e['at'])}"
            if mark in told or not e["at"] - w["before"] * 60 <= now < e["at"] + 60 or e["at"] < w["made"] or not matches(w["words"], e["title"]):
                continue
            w["state"] = told = [mark, *told][:50]
            left = max(0, round((e["at"] - now) / 60))
            self._hit(w, f"{speakable(e['title'])} starts {'now' if not left else f'in {left} minute' + ('s' if left != 1 else '')}")
