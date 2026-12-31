import asyncio
import difflib
import html
import ipaddress
import json
import re
import socket
from typing import Any
from urllib.parse import parse_qs, quote, unquote, urljoin, urlparse
from xml.etree import ElementTree

import httpx
from anthropic import AsyncAnthropic
from loguru import logger

from . import search

OPENVERSE = "https://api.openverse.org"
WIKIPEDIA = "https://en.wikipedia.org"
DUCK = "https://duckduckgo.com"
BING = "https://www.bing.com"
YOUTUBE = "https://www.youtube.com"
WHO = {"User-Agent": "Eevee (https://github.com/Maestro2903/eevee)"}
MOST_READ = 400_000
_META = re.compile(rb"<meta\b[^>]{0,2000}>", re.IGNORECASE)
_NAME = re.compile(r"""(?:property|name)\s*=\s*["']?(og:image(?::secure_url|:url)?|twitter:image(?::src)?)["'\s>]""", re.IGNORECASE)
_CONTENT = re.compile(r"""content\s*=\s*(?:"([^"]+)"|'([^']+)')""", re.IGNORECASE)
_VIDEO = re.compile(r"[\w-]{11}")
_PASS = re.compile(r"""vqd=["']?([\d-]{10,120})""")
_FOUND = re.compile(r'\sm="(\{[^"]{20,4000}\})"')


def outside(address: str) -> bool:
    at = urlparse(address)
    name = (at.hostname or "").rstrip(".").lower()
    if at.scheme != "https" or at.username or at.password or at.port not in (None, 443) or "." not in name or name.endswith((".local", ".internal", ".lan", ".home", ".localhost")):
        return False
    try:
        ipaddress.ip_address(name)
    except ValueError:
        return bool(re.search(r"\.[a-z][a-z0-9-]+$", name))
    return False


async def _public(address: str) -> bool:
    if not outside(address):
        return False
    try:
        found = await asyncio.get_running_loop().getaddrinfo(urlparse(address).hostname, 443, type=socket.SOCK_STREAM)
    except OSError:
        return False
    return bool(found) and all(ipaddress.ip_address(f[4][0].split("%")[0]).is_global for f in found)


def _site(address: str) -> str:
    return (urlparse(address).hostname or "").removeprefix("www.")


def _one(url: Any, small: Any, title: Any, link: Any) -> dict | None:
    url, small, link = str(url or ""), str(small or ""), str(link or "")
    if not outside(url) or not outside(link) or max(len(url), len(small), len(link)) > 1500:
        return None
    return {"url": url, "small": small if outside(small) else "", "title": html.unescape(re.sub(r"<[^>]{0,200}>|[\ue000\ue001]", "", str(title or "")))[:120], "link": link, "by": "", "site": _site(link)}


async def _duck(web: httpx.AsyncClient, what: str, new: bool) -> list[dict]:
    page = await web.get(f"{DUCK}/", params={"q": what, "iax": "images", "ia": "images"})
    page.raise_for_status()
    if not (m := _PASS.search(page.text)):
        return []
    reply = await web.get(f"{DUCK}/i.js", params={"l": "wt-wt", "o": "json", "q": what, "vqd": m[1], "f": "time:Month,,,,," if new else ",,,,,", "p": "1"}, headers={"Referer": f"{DUCK}/"})
    reply.raise_for_status()
    return [p for r in reply.json().get("results") or [] if isinstance(r, dict) and (p := _one(r.get("image"), r.get("thumbnail"), r.get("title"), r.get("url")))]


async def _bing(web: httpx.AsyncClient, what: str, new: bool) -> list[dict]:
    reply = await web.get(f"{BING}/images/search", params={"q": what, "form": "HDRSC2", "adlt": "strict", **({"qft": "+filterui:age-lt43200"} if new else {})})
    reply.raise_for_status()
    out = []
    for m in _FOUND.finditer(reply.text[:3_000_000]):
        try:
            r = json.loads(html.unescape(m[1]))
        except ValueError:
            continue
        if isinstance(r, dict) and (p := _one(r.get("murl"), r.get("turl"), r.get("t"), r.get("purl"))):
            out.append(p)
    return out


def _mixed(found: list[dict], many: int) -> list[dict]:
    first, rest, of = [], [], {}
    for p in {p["url"]: p for p in found}.values():
        of[p["site"]] = of.get(p["site"], 0) + 1
        (first if of[p["site"]] <= 2 else rest).append(p)
    return [*first, *rest][:many]


async def _openverse(web: httpx.AsyncClient, what: str, many: int) -> list[dict]:
    reply = await web.get(f"{OPENVERSE}/v1/images/", params={"q": what, "page_size": many, "mature": "false"})
    reply.raise_for_status()
    return [{"url": r["url"], "small": r.get("thumbnail") or "", "title": str(r.get("title") or what)[:120], "link": r.get("foreign_landing_url") or r["url"],
             "by": str(r.get("creator") or "")[:80], "site": _site(r.get("foreign_landing_url") or r["url"])}
            for r in reply.json().get("results", []) if outside(str(r.get("url", "")))]


async def _wikipedia(web: httpx.AsyncClient, what: str, many: int) -> list[dict]:
    reply = await web.get(f"{WIKIPEDIA}/w/api.php", params={
        "action": "query", "format": "json", "generator": "search", "gsrlimit": 2, "gsrsearch": what, "prop": "pageimages|info", "piprop": "thumbnail", "pithumbsize": 1000, "inprop": "url"})
    reply.raise_for_status()
    pages = sorted((reply.json().get("query") or {}).get("pages", {}).values(), key=lambda p: p.get("index", 9))
    words = set(re.findall(r"\w+", what.lower()))
    return [{"url": p["thumbnail"]["source"], "small": "", "title": p["title"][:120], "link": p.get("fullurl", ""), "by": "", "site": "wikipedia.org"}
            for p in pages if outside((p.get("thumbnail") or {}).get("source", "")) and words & set(re.findall(r"\w+", p["title"].lower()))][:1]


async def of_page(web: httpx.AsyncClient, address: str) -> str:
    for _ in range(4):
        if not await _public(address):
            return ""
        async with web.stream("GET", address, headers={"Accept": "text/html"}) as reply:
            if reply.is_redirect:
                address = urljoin(address, reply.headers.get("location", ""))
                continue
            if reply.status_code != 200 or "html" not in reply.headers.get("content-type", ""):
                return ""
            read = b""
            async for piece in reply.aiter_bytes():
                read += piece
                if b"</head>" in read or len(read) > MOST_READ:
                    break
        for tag in _META.findall(read[:MOST_READ]):
            text = tag.decode("utf-8", "replace")
            if _NAME.search(text) and (m := _CONTENT.search(text)):
                found = urljoin(address, html.unescape(m[1] or m[2]).strip())
                return found if outside(found) and len(found) < 1500 else ""
        return ""
    return ""


async def of_pages(sources: list[dict], secs: float = 5) -> list[dict]:
    async with httpx.AsyncClient(timeout=secs, headers=WHO, follow_redirects=False) as web:

        async def one(source: dict) -> dict:
            try:
                async with asyncio.timeout(secs):
                    picture = await of_page(web, source["url"])
            except (httpx.HTTPError, TimeoutError, ValueError):
                picture = ""
            return {**source, "picture": picture} if picture else source

        return list(await asyncio.gather(*(one(s) for s in sources)))


async def pictures(client: AsyncAnthropic, model: str, what: str, new: bool, many: int) -> list[dict]:
    shown: list[dict] = []
    async with httpx.AsyncClient(timeout=9, headers=WHO, follow_redirects=True) as web:
        for look, recent in ((_duck, new), (_bing, new), *(((_duck, False),) if new else ())):
            try:
                shown += await look(web, what, recent)
            except (httpx.HTTPError, ValueError) as e:
                logger.warning(f"a picture search didn't answer: {look.__name__} {type(e).__name__}")
            if len(shown) >= min(many, 4):
                return _mixed(shown, many)
        came = await asyncio.gather(_wikipedia(web, what, many), _openverse(web, what, many + 2), return_exceptions=True)
    for part in came:
        if isinstance(part, BaseException):
            logger.warning(f"a picture source didn't answer: {type(part).__name__}")
        else:
            shown += part
    if len(shown) < 2:
        found = (await search.web_search(client, model, f"Find pages with a picture of: {what}"))["sources"]
        shown += [{"url": s["picture"], "small": "", "title": s["title"][:120], "link": s["url"], "by": "", "site": s["site"]} for s in await of_pages(found) if s.get("picture")]
    return _mixed(shown, many)


def video_id(address: str) -> str:
    at = urlparse(address)
    name = (at.hostname or "").removeprefix("www.").removeprefix("m.")
    if name == "youtu.be":
        found = at.path.strip("/").split("/")[0]
    elif name in ("youtube.com", "youtube-nocookie.com"):
        found = (parse_qs(at.query).get("v") or [""])[0] or (at.path.split("/")[2] if re.match(r"/(shorts|embed|live)/", at.path) else "")
    else:
        return ""
    return found if _VIDEO.fullmatch(found) else ""


async def about_video(web: httpx.AsyncClient, id_: str) -> dict | None:
    try:
        reply = await web.get(f"{YOUTUBE}/oembed", params={"format": "json", "url": f"https://www.youtube.com/watch?v={id_}"})
        reply.raise_for_status()
        about: dict[str, Any] = reply.json()
    except (httpx.HTTPError, ValueError):
        return None
    return {"id": id_, "title": str(about.get("title", ""))[:160], "by": str(about.get("author_name", ""))[:80], "channel": str(about.get("author_url", ""))[:300], "picture": f"https://i.ytimg.com/vi/{id_}/hqdefault.jpg"}


_CHANNEL = re.compile(rb'<link rel="canonical" href="https://www\.youtube\.com/channel/(UC[\w-]{22})"')
_CALLED = re.compile(rb'<meta property="og:title" content="([^"]{1,200})"')
MOST_CHANNEL = 4_000_000
CLOSE = 0.8
_ANY = set("a an and any about can do does have he her his i is it its like that they this want what which you your by channel clip clips for from get give in last latest me most new newest of on one play please put recent recently s show some the their to upload uploaded uploads us video videos vlog watch with youtube".split())


def _tight(name: str) -> str:
    return "".join(c for c in name.casefold() if c.isalnum())


def alike(a: str, b: str) -> float:
    a, b = _tight(a), _tight(b)
    if not a or not b:
        return 0.0
    if a == b or a.rstrip("s") == b.rstrip("s"):
        return 1.0
    return difflib.SequenceMatcher(None, a, b, autojunk=False).ratio()


async def _channel_page(web: httpx.AsyncClient, path: str) -> dict | None:
    read = b""
    try:
        async with web.stream("GET", f"{YOUTUBE}/{path}") as reply:
            if reply.status_code != 200:
                return None
            async for piece in reply.aiter_bytes():
                read += piece
                if len(read) > MOST_CHANNEL or _CHANNEL.search(read) and _CALLED.search(read):
                    break
    except httpx.HTTPError:
        return None
    id_, name = _CHANNEL.search(read), _CALLED.search(read)
    return {"id": id_[1].decode(), "name": html.unescape(name[1].decode("utf-8", "replace"))[:80]} if id_ and name else None


def _channel_path(address: str) -> str:
    at = urlparse(address)
    if (at.hostname or "").removeprefix("www.").removeprefix("m.") != "youtube.com":
        return ""
    m = re.match(r"/(@[^/?#]{1,100}|channel/UC[\w-]{22}|c/[^/?#]{1,100}|user/[^/?#]{1,100})", unquote(at.path))
    return quote(m[1], safe="/@") if m else ""


async def find_channel(client: AsyncAnthropic, model: str, name: str) -> tuple[dict | None, list[str]]:
    async with httpx.AsyncClient(timeout=9, headers=WHO, follow_redirects=True) as web:
        bare = _tight(name)
        guesses = [g for g in dict.fromkeys((bare, bare.removesuffix("s"), bare + "s")) if g]
        met = [c for c in await asyncio.gather(*(_channel_page(web, "@" + quote(g)) for g in guesses)) if c]
        if best := next((c for c in met if alike(c["name"], name) >= CLOSE), None):
            return best, []
        found = (await search.web_search(client, model, f"Find the YouTube channel called “{name}”. The name was heard by ear, so it may be written as one word or spelled a little differently. "
                                         "Search youtube.com and look for the channel's own page.", only=["youtube.com"], most=20))["sources"]
        paths = [p for f in found if (p := _channel_path(f["url"]))]
        ids = list(dict.fromkeys(i for f in found if (i := video_id(f["url"]))))[:8]
        paths += [p for about in await asyncio.gather(*(about_video(web, i) for i in ids)) if about and (p := _channel_path(about["channel"]))]
        met += [c for c in await asyncio.gather(*(_channel_page(web, p) for p in list(dict.fromkeys(paths))[:6])) if c]
    ranked = sorted({c["id"]: c for c in met}.values(), key=lambda c: -alike(c["name"], name))
    if ranked and alike(ranked[0]["name"], name) >= CLOSE:
        return ranked[0], []
    return None, [c["name"] for c in ranked[:3]]


async def newest_of(channel: dict) -> list[dict]:
    async with httpx.AsyncClient(timeout=9, headers=WHO, follow_redirects=True) as web:
        reply = await web.get(f"{YOUTUBE}/feeds/videos.xml", params={"channel_id": channel["id"]})
        reply.raise_for_status()
    if b"<!DOCTYPE" in reply.content or b"<!ENTITY" in reply.content:
        return []
    out = []
    for entry in ElementTree.fromstring(reply.content).iter("{http://www.w3.org/2005/Atom}entry"):
        id_ = entry.findtext("{http://www.youtube.com/xml/schemas/2015}videoId") or ""
        link = entry.find("{http://www.w3.org/2005/Atom}link")
        if _VIDEO.fullmatch(id_):
            out.append({"id": id_, "title": (entry.findtext("{http://www.w3.org/2005/Atom}title") or "")[:160], "by": channel["name"], "picture": f"https://i.ytimg.com/vi/{id_}/hqdefault.jpg",
                        "published": (entry.findtext("{http://www.w3.org/2005/Atom}published") or "")[:10], "short": "/shorts/" in (link.get("href", "") if link is not None else "")})
    return sorted(out, key=lambda v: v["published"], reverse=True)


async def of_channel(client: AsyncAnthropic, model: str, name: str, what: str, many: int) -> dict:
    channel, near = await find_channel(client, model, name)
    if not channel:
        return {"near": near}
    try:
        new = await newest_of(channel)
    except (httpx.HTTPError, ElementTree.ParseError):
        new = []
    wanted = set(re.findall(r"\w+", what.casefold()))
    shorts = bool(wanted & {"short", "shorts"})
    about = wanted - _ANY - {"short", "shorts"} - set(re.findall(r"\w+", f"{name} {channel['name']}".casefold()))
    fit = [v for v in new if v["short"] == shorts] or new
    if about:
        scored = [(len(about & set(re.findall(r"\w+", v["title"].casefold()))), v) for v in new]
        fit = [v for n, v in sorted(scored, key=lambda x: -x[0]) if n]
        if not fit:
            fit = [v for v in await videos(client, model, f"{what} from the channel {channel['name']}", 6) if alike(v["by"], channel["name"]) == 1.0]
        if not fit:
            return {"channel": channel["name"], "videos": [v for v in new if not v["short"]][:many], "about": False, "missed": True}
    return {"channel": channel["name"], "videos": fit[:many], "about": bool(about)}


async def videos(client: AsyncAnthropic, model: str, what: str, many: int) -> list[dict]:
    found = await search.web_search(client, model, f"Find YouTube videos: {what}. Search youtube.com and look for watch pages.", only=["youtube.com"], most=20)
    ids = list(dict.fromkeys(i for s in found["sources"] if (i := video_id(s["url"]))))[:many + 3]
    async with httpx.AsyncClient(timeout=7, headers=WHO) as web:
        about = await asyncio.gather(*(about_video(web, i) for i in ids))
    return [{k: v for k, v in a.items() if k != "channel"} for a in about if a][:many]
