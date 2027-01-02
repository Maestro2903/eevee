import json
import re
import shutil
import tempfile
from contextlib import suppress
from pathlib import Path
from urllib.parse import urlparse

import httpx

from . import store, windows
from .approvals import ActionError
from .here import WINDOWS

MOST = 60
LONGEST = 40_000
BIGGEST = 5_000_000
_HEAD = re.compile(r"\A\s*---[ \t]*\n(.*?)\n---[ \t]*(?:\n|\Z)", re.DOTALL)
_TAUGHT = re.compile(r"\b(skills?|learn|teach|taught|remember|from now on|always|whenever|when(?:ever)? i (?:say|ask)|every time|save (?:it|this|that)|yes|yeah|do it|go ahead)\b", re.IGNORECASE)


def plainly(words: str) -> bool:
    return bool(re.search(r"\b(?:skills?|learn|teach|taught|from now on|whenever|remember how|every time)\b", words, re.IGNORECASE))


def taught(words: str) -> bool:
    return bool(_TAUGHT.search(words))


def _field(head: str, name: str) -> str:
    found = re.search(rf"^{name}:[ \t]*(.*(?:\n[ \t]+.*)*)", head, re.MULTILINE)
    text = " ".join(found[1].split()) if found else ""
    text = re.sub(r"\A[>|][-+]?\s*", "", text)
    if text.startswith('"') and text.endswith('"') and len(text) > 1:
        with suppress(ValueError):
            return str(json.loads(text))
    return text[1:-1] if len(text) > 1 and text[0] == text[-1] and text[0] in "\"'" else text


def parse(text: str) -> tuple[str, str, str]:
    head = _HEAD.match(text)
    if not head:
        return "", "", text.strip()
    return _field(head[1], "name")[:60], _field(head[1], "description")[:500], text[head.end():].strip()


def written(name: str, about: str, how: str) -> str:
    return f"---\nname: {json.dumps(name, ensure_ascii=False)}\ndescription: {json.dumps(about, ensure_ascii=False)}\n---\n\n{how.strip()}\n"


def _slug(name: str) -> str:
    return re.sub(r"[^\w]+", "-", name.lower()).strip("-_")[:50] or "skill"


class Skills:
    def __init__(self, folder: Path, data: Path):
        self.folder, self._off = folder / "Skills", data / "skills-off.json"

    def _hidden(self) -> set[str]:
        with suppress(OSError, ValueError, TypeError):
            return set(json.loads(self._off.read_text()))
        return set()

    def all(self) -> list[dict]:
        off, found = self._hidden(), []
        with suppress(OSError):
            for one in sorted(self.folder.iterdir()):
                file = one / "SKILL.md"
                if one.name.startswith(".") or one.is_symlink() or not file.is_file() or file.is_symlink() or file.stat().st_size > LONGEST * 4:
                    continue
                name, about, how = parse(file.read_text("utf-8", "replace"))
                found.append({"id": one.name, "name": name or one.name, "about": about, "how": how[:LONGEST], "on": one.name not in off})
        return found[:MOST]

    def ready(self) -> list[tuple[str, str]]:
        return [(s["name"], s["about"]) for s in self.all() if s["on"]]

    def read(self, name: str) -> dict:
        wanted = name.strip().lower()
        usable = [s for s in self.all() if s["on"]]
        one = next((s for s in usable if wanted in (s["name"].lower(), s["id"].lower())), None) or next((s for s in usable if wanted and wanted in s["name"].lower()), None)
        if not one:
            raise ActionError("There's no skill with that name.")
        more = [str(p) for p in sorted((self.folder / one["id"]).rglob("*")) if p.is_file() and p.name != "SKILL.md" and not any(x.startswith(".") for x in p.relative_to(self.folder).parts)][:30]
        return {"skill": one["name"], "how": one["how"], **({"its_files": more} if more else {})}

    def save(self, name: str, about: str, how: str, id_: str = "", replace: bool = False) -> dict:
        name, about, how = " ".join(name.split())[:60], " ".join(about.split())[:500], how.strip()
        if not name or not how:
            raise ActionError("A skill needs a name and what to do.")
        if len(how) > LONGEST:
            raise ActionError("That's too long for one skill.")
        there = {s["id"]: s for s in self.all()}
        if id_ and id_ not in there:
            raise ActionError("That skill isn't there any more.")
        if not id_:
            if len(there) >= MOST:
                raise ActionError(f"There can be {MOST} skills at most.")
            id_ = next((s["id"] for s in there.values() if s["name"].lower() == name.lower()), "")
            if id_ and not replace:
                raise ActionError(f"There's already a skill called {name}. Change that one, or choose another name.")
            if id_:
                self._to_trash(id_, copy=True)
        if not id_:
            id_ = base = _slug(name)
            n = 2
            while (self.folder / id_).exists():
                id_, n = f"{base}-{n}", n + 1
        (self.folder / id_).mkdir(parents=True, exist_ok=True)
        (self.folder / id_ / "SKILL.md").write_text(written(name, about or name, how), "utf-8")
        return {"id": id_, "name": name}

    def turn(self, id_: str, on: bool) -> None:
        off = self._hidden()
        off = off - {id_} if on else off | {id_}
        store.write(self._off, json.dumps(sorted(off)))

    def remove(self, id_: str) -> None:
        if id_ not in {s["id"] for s in self.all()}:
            raise ActionError("That skill isn't there any more.")
        self._to_trash(id_)

    def named(self, name: str) -> dict | None:
        return next((s for s in self.all() if s["name"].lower() == " ".join(name.split())[:60].lower()), None)

    def _to_trash(self, id_: str, copy: bool = False) -> None:
        if WINDOWS:
            return self._to_bin(id_, copy)
        trash, n = Path.home() / ".Trash", 1
        to = trash / id_
        while to.exists():
            n += 1
            to = trash / f"{id_} {n}"
        try:
            (shutil.copytree if copy else shutil.move)(str(self.folder / id_), str(to))
        except (OSError, shutil.Error) as e:
            raise ActionError("It couldn't be moved to the Trash.") from e

    def _to_bin(self, id_: str, copy: bool) -> None:
        try:
            with tempfile.TemporaryDirectory(dir=self.folder.parent, prefix=".") as aside:
                if copy:
                    shutil.copytree(self.folder / id_, Path(aside) / id_)
                windows.recycle(Path(aside) / id_ if copy else self.folder / id_)
        except (OSError, shutil.Error) as e:
            raise ActionError("It couldn't be moved to the Recycle Bin.") from e

    def bring(self, path: Path) -> dict:
        source = path if path.is_dir() else path.parent if path.name == "SKILL.md" else None
        if source is None and path.suffix.lower() in (".md", ".txt") and path.stat().st_size <= LONGEST * 4:
            name, about, how = parse(path.read_text("utf-8", "replace"))
            return self.save(name or path.stem, about, how)
        if source is None or not (source / "SKILL.md").is_file():
            raise ActionError("Choose a folder with a SKILL.md in it, or a Markdown file.")
        files = [p for p in source.rglob("*") if p.is_file() or p.is_symlink()]
        if any(p.is_symlink() for p in files) or len(files) > 300 or sum(p.stat().st_size for p in files) > BIGGEST:
            raise ActionError("That folder is too big for a skill, or links to files elsewhere.")
        name, about, how = parse((source / "SKILL.md").read_text("utf-8", "replace"))
        made = self.save(name or source.name, about, how)
        for p in files:
            to = self.folder / made["id"] / p.relative_to(source)
            if p.name != "SKILL.md" or p.parent != source:
                to.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(p, to)
        return made


def raw(address: str) -> str:
    at = urlparse(address.strip())
    if at.scheme != "https" or at.hostname not in ("github.com", "www.github.com", "raw.githubusercontent.com"):
        raise ActionError("Paste a link to a skill on GitHub.")
    parts = [p for p in at.path.split("/") if p]
    if at.hostname != "raw.githubusercontent.com":
        if len(parts) < 2:
            raise ActionError("Paste a link to a skill on GitHub.")
        rest = parts[3:] if len(parts) > 3 and parts[2] in ("tree", "blob") else ["HEAD"]
        parts = [*parts[:2], *rest]
    if not parts[-1].lower().endswith(".md"):
        parts.append("SKILL.md")
    return "https://raw.githubusercontent.com/" + "/".join(parts)


async def fetch(address: str, http: httpx.AsyncClient | None = None) -> dict:
    url = raw(address)
    async with http or httpx.AsyncClient(timeout=15) as client:
        try:
            got = await client.get(url)
        except httpx.HTTPError as e:
            raise ActionError("GitHub couldn't be reached.") from e
    if got.status_code != 200 or len(got.content) > LONGEST * 4:
        raise ActionError("There's no SKILL.md at that link.")
    name, about, how = parse(got.text)
    return {"name": name or url.split("/")[-2], "about": about, "how": how}
