import asyncio
import html
import ipaddress
import re
import socket
from typing import Any
from urllib.parse import parse_qs, urljoin, urlparse

import httpx
from anthropic import AsyncAnthropic
from loguru import logger

from . import search

OPENVERSE = "https://api.openverse.org"
WIKIPEDIA = "https://en.wikipedia.org"
YOUTUBE = "https://www.youtube.com"
WHO = {"User-Agent": "Eevee (https://github.com/Maestro2903/eevee)"}
MOST_READ = 400_000
_META = re.compile(rb"<meta\b[^>]{0,2000}>", re.IGNORECASE)
_NAME = re.compile(r"""(?:property|name)\s*=\s*["']?(og:image(?::secure_url|:url)?|twitter:image(?::src)?)["'\s>]""", re.IGNORECASE)
_CONTENT = re.compile(r"""content\s*=\s*(?:"([^"]+)"|'([^']+)')""", re.IGNORECASE)
_VIDEO = re.compile(r"[\w-]{11}")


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
    if new:
        found = (await search.web_search(client, model, f"Find pages with a picture of: {what}"))["sources"]
        shown = [{"url": s["picture"], "small": "", "title": s["title"][:120], "link": s["url"], "by": "", "site": s["site"]} for s in await of_pages(found) if s.get("picture")]
        if len(shown) >= 2:
            return shown[:many]
    else:
        shown = []
    async with httpx.AsyncClient(timeout=9, headers=WHO, follow_redirects=True) as web:
        came = await asyncio.gather(_wikipedia(web, what, many), _openverse(web, what, many + 2), return_exceptions=True)
    for part in came:
        if isinstance(part, BaseException):
            logger.warning(f"a picture source didn't answer: {type(part).__name__}")
        else:
            shown += part
    return list({p["url"]: p for p in shown}.values())[:many]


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
    return {"id": id_, "title": str(about.get("title", ""))[:160], "by": str(about.get("author_name", ""))[:80], "picture": f"https://i.ytimg.com/vi/{id_}/hqdefault.jpg"}


async def videos(client: AsyncAnthropic, model: str, what: str, many: int) -> list[dict]:
    found = await search.web_search(client, model, f"Find YouTube videos: {what}. Search youtube.com and look for watch pages.", only=["youtube.com"], most=20)
    ids = list(dict.fromkeys(i for s in found["sources"] if (i := video_id(s["url"]))))[:many + 3]
    async with httpx.AsyncClient(timeout=7, headers=WHO) as web:
        about = await asyncio.gather(*(about_video(web, i) for i in ids))
    return [a for a in about if a][:many]
