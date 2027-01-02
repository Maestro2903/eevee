import math
import re
from pathlib import Path
from typing import Any, Literal, TypedDict

from .here import is_path

KINDS = ("text", "pictures", "video", "chart", "table", "facts", "steps", "places", "choices", "code", "links")
PICTURES = {".jpg", ".jpeg", ".png", ".gif", ".heic", ".webp", ".tiff", ".bmp"}
VIDEOS = {".mp4", ".mov", ".m4v"}
MOST_KEPT = 400


class Series(TypedDict):
    name: str
    values: list[float]


class Item(TypedDict, total=False):
    title: str
    text: str
    value: str
    use: str


class Block(TypedDict, total=False):
    type: Literal["text", "pictures", "video", "chart", "table", "facts", "steps", "places", "choices", "code", "links"]
    text: str
    kind: Literal["line", "bar", "area", "pie"]
    unit: str
    labels: list[str]
    series: list[Series]
    columns: list[str]
    rows: list[list[str]]
    items: list[Item]


class Wrong(ValueError):
    pass


class Found:
    def __init__(self):
        self._things: dict[str, dict] = {}
        self._links: dict[str, str] = {}
        self._count = 0

    def keep(self, kind: str, things: list[dict]) -> list[dict]:
        out = []
        for thing in things:
            self._count += 1
            ref = f"{kind[0]}{self._count}"
            self._things[ref] = {**thing, "kind": kind}
            out.append({**thing, "ref": ref})
        while len(self._things) > MOST_KEPT:
            self._things.pop(next(iter(self._things)))
        return out

    def get(self, kind: str, ref: str) -> dict | None:
        thing = self._things.get(ref.strip())
        return {k: v for k, v in thing.items() if k != "kind"} if thing and thing["kind"] == kind else None

    def met(self, links: list[tuple[str, str]]) -> None:
        for url, title in links:
            if url.startswith(("https://", "http://")):
                self._links[url] = title
        while len(self._links) > MOST_KEPT:
            self._links.pop(next(iter(self._links)))

    def link(self, url: str) -> str | None:
        return self._links.get(url.strip())

    def links(self) -> str:
        return " ".join(self._links)

    def knows(self, url: str) -> bool:
        return url.strip() in self._links


def _text(value: Any, most: int) -> str:
    text = "" if value is None else str(value)
    return text.strip()[:most]


_ADDRESS = re.compile(r"(?<![a-z0-9+.-])[a-z][a-z0-9+.-]*://([^\s/<>()\[\]\"'`]*)[^\s<>()\[\]\"'`]*", re.IGNORECASE)
_CODE = re.compile(r"(?m)^[ \t]*```.*$")


def written(text: str, found: Found) -> str:
    fences = [m.start() for m in _CODE.finditer(text)]
    out, at = [], 0
    for start, end in zip(fences[::2], fences[1::2]):
        out += [_written(text[at:start], found), text[start:end]]
        at = end
    return "".join([*out, _written(text[at:], found)])


def _written(text: str, found: Found) -> str:
    links, text = text[:text.rfind(")") + 1], text[text.rfind(")") + 1:]
    return _rest(_links(links, found) + text, found)


def _links(text: str, found: Found) -> str:
    text = re.sub(r"!\[([^\[\]]*+)\]\([^)]*+\)", r"\1", text)
    return re.sub(r"\[([^\[\]]*+)\]\(\s*+<?+([^)\s>]++)>?+[^)]*+\)", lambda m: m[0] if found.knows(m[2]) else m[1], text)


def _rest(text: str, found: Found) -> str:
    text = re.sub(r"(?m)^[ \t]*+\[[^\[\]]++\]:\s*+\S.*$", "", text)
    text = re.sub(r"<(https?://[^<>\s]++)>", lambda m: m[0] if found.knows(m[1]) else m[1].split("/")[2], text)
    return _ADDRESS.sub(lambda m: m[0] if found.knows(m[0]) or found.knows(m[0].rstrip(".,;:!?*_")) else m[1], text)


def _number(value: Any) -> float | None:
    if value is None or isinstance(value, bool):
        return None
    try:
        number = float(str(value).replace(",", "").strip().rstrip("%"))
    except ValueError:
        return None
    return number if math.isfinite(number) else None


def _chart(block: dict) -> dict:
    kind = block.get("kind") or "bar"
    if kind not in ("line", "bar", "area", "pie"):
        raise Wrong("kind has to be line, bar, area or pie")
    labels = [_text(x, 40) for x in block.get("labels") or []]
    series = []
    for s in (block.get("series") or [])[:5]:
        values = [_number(v) for v in s.get("values") or []]
        if len(values) != len(labels):
            raise Wrong(f"“{s.get('name', '')}” has {len(values)} values for {len(labels)} labels, and they have to match")
        if any(v is not None for v in values):
            series.append({"name": _text(s.get("name"), 40), "values": values})
    if not series or len(labels) < (1 if kind == "bar" else 2):
        raise Wrong("a chart needs labels, and series with a value for each label")
    if len(labels) > (6 if kind == "pie" else 400 if kind in ("line", "area") else 40):
        raise Wrong("that's too many labels for this kind of chart; group them, or use a line")
    if kind == "pie" and (len(series) > 1 or any(v is None or v < 0 for v in series[0]["values"]) or not sum(series[0]["values"])):
        raise Wrong("a pie takes one series with no negative values")
    if kind == "area" and any((v or 0) < 0 for s in series for v in s["values"]):
        kind = "line"
    return {"type": "chart", "kind": kind, "unit": _text(block.get("unit"), 12), "labels": labels, "series": series}


def _table(block: dict, found: Found) -> dict:
    columns = [_text(c, 60) for c in (block.get("columns") or [])[:8]]
    rows = [[written(_text(c, 400), found) for c in (list(row) + [""] * len(columns))[:len(columns)]] for row in (block.get("rows") or [])[:100] if isinstance(row, list)]
    if len(columns) < 2 or not rows:
        raise Wrong("a table needs at least two columns and one row")
    return {"type": "table", "columns": columns, "rows": rows}


def _media(kind: str, item: dict, found: Found, locate) -> dict:
    use = _text(item.get("use"), 1000)
    if thing := found.get(kind, use):
        return {**thing, **({"title": t} if (t := _text(item.get("title"), 160)) else {})}
    if is_path(use):
        path: Path = locate(use)
        if path.suffix.lower() not in (PICTURES if kind == "picture" else VIDEOS):
            raise Wrong(f"{path.name} isn't a {kind} Eevee can show")
        return {"path": str(path), "title": _text(item.get("title"), 160) or path.name}
    tool = "find_pictures" if kind == "picture" else "find_videos"
    raise Wrong(f"“{use[:60]}” isn't a {kind} that was found. Use a ref from {tool}, or the full path of a file on this Mac")


def _block(block: dict, found: Found, locate) -> dict:
    kind, items = block.get("type"), [i for i in block.get("items") or [] if isinstance(i, dict)]
    match kind:
        case "text":
            if not (text := written(_text(block.get("text"), 8000), found)):
                raise Wrong("text is empty")
            return {"type": kind, "text": text}
        case "code":
            if not (text := str(block.get("text") or "").strip("\n")[:12_000]):
                raise Wrong("code is empty")
            return {"type": kind, "text": text, "language": _text(block.get("unit"), 20)}
        case "chart":
            return _chart(block)
        case "table":
            return _table(block, found)
        case "pictures":
            out = [_media("picture", i, found, locate) for i in items[:12]]
        case "video":
            out = [_media("video", i, found, locate) for i in items[:6]]
        case "facts":
            out = [{"name": _text(i.get("title"), 60), "value": _text(i.get("value"), 40), "note": _text(i.get("text"), 80)} for i in items[:12] if _text(i.get("value"), 40)]
        case "steps":
            out = [{"title": written(_text(i.get("title"), 160), found), "text": written(_text(i.get("text"), 1200), found)} for i in items[:30] if _text(i.get("title") or i.get("text"), 9)]
        case "places":
            out = [{"title": _text(i.get("title"), 100), "address": _text(i.get("text"), 200)} for i in items[:20] if _text(i.get("title"), 9)]
        case "choices":
            out = [{"title": _text(i.get("title"), 90)} for i in items[:8] if _text(i.get("title"), 9)]
        case "links":
            out = [{"title": _text(i.get("title"), 160) or found.link(i["use"]) or i["use"], "url": i["use"].strip()} for i in items[:12] if found.knows(_text(i.get("use"), 2000))]
            if not out:
                raise Wrong("links have to be ones a search found, exactly as it gave them")
        case _:
            raise Wrong(f"type has to be one of {', '.join(KINDS)}")
    if not out:
        raise Wrong(f"{kind} needs items")
    return {"type": kind, "items": out, **({"text": t} if kind == "choices" and (t := _text(block.get("text"), 200)) else {})}


PLAIN = {"text", "chart", "table", "facts", "steps", "places", "choices", "code"}


def from_phone(data: Any) -> dict | None:
    if not isinstance(data, dict) or len(repr(data)) > 60_000:
        return None
    asked = []
    for block in data.get("blocks") if isinstance(data.get("blocks"), list) else []:
        if not isinstance(block, dict) or block.get("type") not in PLAIN:
            continue
        items = [i for i in block.get("items") or [] if isinstance(i, dict)]
        match block["type"]:
            case "facts":
                block = {**block, "items": [{"title": i.get("name"), "value": i.get("value"), "text": i.get("note")} for i in items]}
            case "places":
                block = {**block, "items": [{"title": i.get("title"), "text": i.get("address")} for i in items]}
            case "code":
                block = {**block, "unit": block.get("language")}
        asked.append(block)
    good, _ = blocks(asked, Found(), lambda _: Path("/"))
    return {"title": _text(data.get("title"), 80), "blocks": good} if good else None


def blocks(given: Any, found: Found, locate) -> tuple[list[dict], list[str]]:
    good, wrong = [], []
    for n, block in enumerate((given if isinstance(given, list) else [])[:14], 1):
        try:
            if not isinstance(block, dict):
                raise Wrong("it isn't an object")
            good.append(_block(block, found, locate))
        except Wrong as e:
            wrong.append(f"Block {n} was left out: {e}.")
        except (TypeError, AttributeError, KeyError):
            wrong.append(f"Block {n} was left out: its fields don't have the right form.")
    return good, wrong
