import asyncio
import os
import re
import sqlite3
import threading
import time
from pathlib import Path

import numpy as np
from loguru import logger

from . import words
from .redact import redact

MODEL = "BAAI/bge-small-en-v1.5"
READABLE = {".pdf", ".docx", ".md", ".txt", ".rtf", ".csv"}
MAX_BYTES = 25_000_000
CHUNK, OVERLAP = 900, 150
MAX_MEMORIES = 300
STYLE_FILE = "How I write.md"
TEXT_FILE = "How I text.md"
ABOUT_FILE = "About me.md"

_SECRET = re.compile(
    r"\bsk-[\w-]{8,}|\b(?=\w*\d)(?=\w*[a-z])[a-z0-9]{28,}\b|\b(?:\d[ -]?){13,19}\b"
    r"|\b(?:password|passcode|api key|secret key|cvv|otp|pin)\b\s*(?:is|:|=|-)",
    re.IGNORECASE,
)


def is_secret(text: str) -> bool:
    return bool(_SECRET.search(text))


class Embedder:

    def __init__(self, cache: Path):
        self._cache, self._model, self._lock = cache, None, threading.Lock()
        self._retry_at = 0.0

    def __call__(self, texts: list[str], query: bool = False) -> np.ndarray | None:
        with self._lock:
            if self._model is None:
                if time.monotonic() < self._retry_at:
                    return None
                try:
                    os.environ.setdefault("HF_HUB_DISABLE_TELEMETRY", "1")
                    from fastembed import TextEmbedding

                    self._model = TextEmbedding(MODEL, cache_dir=str(self._cache))
                except Exception as e:
                    logger.warning(f"search model unavailable, using word search: {e}")
                    self._retry_at = time.monotonic() + 300
                    return None
            run = self._model.query_embed if query else self._model.embed
            return np.array(list(run(texts)), dtype=np.float32)


def read_text(path: Path) -> str:
    match path.suffix.lower():
        case ".pdf":
            from pypdf import PdfReader

            return "\n\n".join(page.extract_text() or "" for page in PdfReader(path).pages)
        case ".docx":
            from docx import Document

            doc = Document(str(path))
            rows = [" | ".join(c.text for c in r.cells) for t in doc.tables for r in t.rows]
            return "\n".join([p.text for p in doc.paragraphs] + rows)
        case ".rtf":
            import subprocess

            return subprocess.run(
                ["/usr/bin/textutil", "-convert", "txt", "-stdout", str(path)],
                capture_output=True, timeout=30, check=True,
            ).stdout.decode(errors="replace")
        case _:
            return path.read_text(errors="replace")


def split(text: str) -> list[str]:
    text = re.sub(r"\n{3,}", "\n\n", re.sub(r"[ \t]+", " ", text)).strip()
    out, start = [], 0
    while start < len(text):
        end = min(len(text), start + CHUNK)
        if end < len(text):
            for mark in ("\n\n", "\n", ". ", " "):
                cut = text.rfind(mark, start + CHUNK // 2, end)
                if cut > 0:
                    end = cut + len(mark)
                    break
        out.append(text[start:end].strip())
        if end >= len(text):
            break
        start = max(start + 1, end - OVERLAP)
    return [c for c in out if c]


def _title(words: str) -> str:
    called = r"(?:hey |hi )?(?:eevee|evie|ev)\b\W*"
    filler = r"(?:yeah|yes|okay|ok|um|uh|hmm|you|a ?v)(?:[.,!?…]+\s*|\s*$)"
    title = re.sub(rf"^\W*(?:{called}|{filler})+", "", words, flags=re.I).strip()
    title = title[:1].upper() + title[1:]
    return title if len(title) <= 60 else title[:57].rsplit(" ", 1)[0] + "…"


class Knowledge:
    def __init__(self, data: Path, folder: Path, embedder=None):
        self.data, self.folder = data, folder
        self.files, self.work = folder / "Files", folder / "Written by Eevee"
        data.mkdir(parents=True, exist_ok=True, mode=0o700)
        self.files.mkdir(parents=True, exist_ok=True)
        self.embed = embedder or Embedder(data / "models")
        path = data / "eevee.db"
        path.touch(mode=0o600)
        self._db = sqlite3.connect(path, check_same_thread=False)
        self._lock = threading.RLock()
        with self._lock, self._db:
            self._db.executescript("""
                PRAGMA journal_mode = WAL;
                PRAGMA foreign_keys = ON;
                PRAGMA secure_delete = ON;
                CREATE TABLE IF NOT EXISTS memories(
                    id INTEGER PRIMARY KEY AUTOINCREMENT, text TEXT NOT NULL, created REAL NOT NULL);
                CREATE TABLE IF NOT EXISTS docs(
                    id INTEGER PRIMARY KEY, path TEXT UNIQUE, stamp TEXT, problem TEXT);
                CREATE TABLE IF NOT EXISTS chunks(
                    id INTEGER PRIMARY KEY, doc INTEGER REFERENCES docs(id) ON DELETE CASCADE,
                    text TEXT, vec BLOB);
                CREATE INDEX IF NOT EXISTS chunk_doc ON chunks(doc);
                CREATE TABLE IF NOT EXISTS talks(
                    id INTEGER PRIMARY KEY AUTOINCREMENT, title TEXT NOT NULL, started REAL NOT NULL);
                CREATE TABLE IF NOT EXISTS vocabulary(
                    id INTEGER PRIMARY KEY AUTOINCREMENT, heard TEXT NOT NULL, meant TEXT NOT NULL);
                CREATE TABLE IF NOT EXISTS turns(
                    id INTEGER PRIMARY KEY, talk INTEGER REFERENCES talks(id) ON DELETE CASCADE,
                    who TEXT, text TEXT, at REAL);
                CREATE INDEX IF NOT EXISTS turn_talk ON turns(talk);
                CREATE VIRTUAL TABLE IF NOT EXISTS said USING fts5(
                    text, content='turns', content_rowid='id', tokenize='porter unicode61');
                CREATE TRIGGER IF NOT EXISTS turn_added AFTER INSERT ON turns BEGIN
                    INSERT INTO said(rowid, text) VALUES (new.id, new.text); END;
                CREATE TRIGGER IF NOT EXISTS turn_gone AFTER DELETE ON turns BEGIN
                    INSERT INTO said(said, rowid, text) VALUES ('delete', old.id, old.text); END;
                CREATE VIRTUAL TABLE IF NOT EXISTS words USING fts5(
                    text, content='chunks', content_rowid='id', tokenize='porter unicode61');
                CREATE TRIGGER IF NOT EXISTS chunk_added AFTER INSERT ON chunks BEGIN
                    INSERT INTO words(rowid, text) VALUES (new.id, new.text); END;
                CREATE TRIGGER IF NOT EXISTS chunk_gone AFTER DELETE ON chunks BEGIN
                    INSERT INTO words(words, rowid, text) VALUES ('delete', old.id, old.text); END;
            """)
            columns = {row[1] for row in self._db.execute("PRAGMA table_info(talks)")}
            if "touched" not in columns:
                self._db.execute("ALTER TABLE talks ADD COLUMN pinned INTEGER NOT NULL DEFAULT 0")
                self._db.execute("ALTER TABLE talks ADD COLUMN touched REAL NOT NULL DEFAULT 0")
                self._db.execute("UPDATE talks SET touched = started")
            self._db.execute("UPDATE turns SET who = 'Eevee' WHERE who = 'Evie'")

    def memories(self) -> list[dict]:
        with self._lock:
            rows = self._db.execute("SELECT id, text FROM memories ORDER BY id").fetchall()
        return [{"id": i, "text": t} for i, t in rows]

    def remember(self, text: str) -> int | None:
        text = " ".join(text.split())[:400]
        if not text or is_secret(text):
            return None
        with self._lock, self._db:
            known = self._db.execute(
                "SELECT 1 FROM memories WHERE lower(text) = lower(?)", (text,)
            ).fetchone()
            if known:
                return None
            new = self._db.execute(
                "INSERT INTO memories(text, created) VALUES (?, ?)", (text, time.time())
            ).lastrowid
            self._db.execute(
                "DELETE FROM memories WHERE id NOT IN (SELECT id FROM memories ORDER BY id DESC LIMIT ?)",
                (MAX_MEMORIES,),
            )
            return new

    def forget(self, id_: int) -> bool:
        with self._lock, self._db:
            return self._db.execute("DELETE FROM memories WHERE id = ?", (id_,)).rowcount > 0

    def forget_everything(self) -> None:
        with self._lock, self._db:
            self._db.execute("DELETE FROM memories")

    def style(self) -> str:
        notes = []
        for name in (STYLE_FILE, ABOUT_FILE):
            try:
                notes.append((self.files / name).read_text(errors="replace")[:9000].strip())
            except OSError:
                pass
        return "\n\n".join(notes)

    def texting(self) -> str:
        try:
            return (self.files / TEXT_FILE).read_text(errors="replace")[:6000].strip()
        except OSError:
            return ""

    def file_named(self, name: str) -> Path | None:
        found = self._present().get(name)
        return found[0] if found else None

    def new_talk(self, first_words: str) -> int:
        title = _title(first_words)
        with self._lock, self._db:
            return self._db.execute(
                "INSERT INTO talks(title, started, touched) VALUES (?, ?, ?)", (title, time.time(), time.time())
            ).lastrowid

    def add_turn(self, talk: int, who: str, text: str, join: bool = False) -> None:
        with self._lock, self._db:
            if row := self._db.execute("SELECT title FROM talks WHERE id = ?", (talk,)).fetchone():
                last = self._db.execute("SELECT id, who, text FROM turns WHERE talk = ? ORDER BY id DESC LIMIT 1", (talk,)).fetchone() if join else None
                if last and last[1] == who:
                    text = f"{last[2]} {text}"
                    self._db.execute("DELETE FROM turns WHERE id = ?", (last[0],))
                    if row[0] == _title(last[2]):
                        self._db.execute("UPDATE talks SET title = ? WHERE id = ?", (_title(text), talk))
                self._db.execute(
                    "INSERT INTO turns(talk, who, text, at) VALUES (?, ?, ?, ?)", (talk, who, text, time.time())
                )
                self._db.execute("UPDATE talks SET touched = ? WHERE id = ?", (time.time(), talk))

    def talks(self, limit: int = 200) -> list[dict]:
        with self._lock:
            rows = self._db.execute(
                "SELECT id, title, touched, pinned, (SELECT text FROM turns WHERE talk = talks.id AND who = 'Eevee' ORDER BY id DESC LIMIT 1) "
                "FROM talks ORDER BY pinned DESC, touched DESC, id DESC LIMIT ?", (limit,)
            ).fetchall()
            named = []
            for id_, title, touched, pinned, last in rows:
                if not _title(title):
                    said = self._db.execute("SELECT text FROM turns WHERE talk = ? AND who != 'Eevee' ORDER BY id", (id_,))
                    title = next((t for (text,) in said if (t := _title(text))), "")
                if title:
                    named.append({"id": id_, "title": title, "started": touched, "pinned": bool(pinned), "last": (last or "")[:160]})
        return named

    def has_talk(self, id_: int) -> bool:
        with self._lock:
            return self._db.execute("SELECT 1 FROM talks WHERE id = ?", (id_,)).fetchone() is not None

    def talk(self, id_: int) -> list[dict]:
        with self._lock:
            rows = self._db.execute("SELECT who, text FROM turns WHERE talk = ? ORDER BY id", (id_,)).fetchall()
        return [{"who": w, "text": t} for w, t in rows]

    def rename_talk(self, id_: int, title: str) -> None:
        if title := " ".join(title.split())[:80]:
            with self._lock, self._db:
                self._db.execute("UPDATE talks SET title = ? WHERE id = ?", (title, id_))

    def pin_talk(self, id_: int, on: bool) -> None:
        with self._lock, self._db:
            self._db.execute("UPDATE talks SET pinned = ? WHERE id = ?", (int(on), id_))

    def find_talks(self, query: str, limit: int = 8) -> list[dict]:
        terms = re.findall(r"\w+", query.lower())
        if not terms:
            return []
        with self._lock:
            hits = self._db.execute(
                "SELECT turns.talk, snippet(said, 0, '', '', '…', 12) FROM said JOIN turns ON turns.id = said.rowid "
                "WHERE said MATCH ? ORDER BY rank LIMIT 60", (" ".join(f'"{t}"*' for t in terms),),
            ).fetchall()
        titles, found = {t["id"]: t["title"] for t in self.talks()}, {}
        for talk, text in hits:
            if talk in titles:
                found.setdefault(talk, {"id": talk, "title": titles[talk], "text": " ".join(text.split())})
        return list(found.values())[:limit]

    def vocabulary(self) -> list[dict]:
        with self._lock:
            rows = self._db.execute("SELECT id, heard, meant FROM vocabulary ORDER BY id").fetchall()
        return [{"id": i, "heard": h, "meant": m} for i, h, m in rows]

    def add_word(self, meant: str, heard: str = "") -> bool:
        meant, heard = " ".join(meant.split()), " ".join(heard.split()).strip(".,!?")
        if not words.may_learn(meant, heard):
            return False
        with self._lock, self._db:
            self._db.execute("DELETE FROM vocabulary WHERE lower(heard) = lower(?) AND (heard != '' OR lower(meant) = lower(?))", (heard, meant))
            self._db.execute("INSERT INTO vocabulary(heard, meant) VALUES (?, ?)", (heard, meant))
            self._db.execute("DELETE FROM vocabulary WHERE id NOT IN (SELECT id FROM vocabulary ORDER BY id DESC LIMIT ?)", (words.LIMIT,))
        return True

    def forget_word(self, id_: int) -> None:
        with self._lock, self._db:
            self._db.execute("DELETE FROM vocabulary WHERE id = ?", (id_,))

    def delete_talk(self, id_: int) -> None:
        with self._lock, self._db:
            self._db.execute("DELETE FROM talks WHERE id = ?", (id_,))

    def delete_talks(self) -> None:
        with self._lock, self._db:
            self._db.execute("DELETE FROM talks")

    def search_talks(self, query: str, limit: int = 8) -> list[dict]:
        terms = [w for w in re.findall(r"\w+", query.lower()) if len(w) > 2]
        if not terms:
            return []
        match = " OR ".join(f'"{t}"' for t in terms)
        out, seen = [], set()
        with self._lock:
            hits = self._db.execute(
                "SELECT turns.id, turns.talk, talks.started FROM said JOIN turns ON turns.id = said.rowid "
                "JOIN talks ON talks.id = turns.talk WHERE said MATCH ? ORDER BY rank LIMIT ?", (match, limit * 3),
            ).fetchall()
            for turn, talk, started in hits:
                if turn in seen or len(out) >= limit:
                    continue
                rows = self._db.execute(
                    "SELECT id, who, text FROM turns WHERE talk = ? AND id BETWEEN ? AND ? ORDER BY id",
                    (talk, turn - 1, turn + 2),
                ).fetchall()
                seen.update(r[0] for r in rows)
                out.append({
                    "when": time.strftime("%A %-d %B %Y, %-I:%M %p", time.localtime(started)),
                    "said": [f"{w}: {t[:500]}" for _, w, t in rows],
                })
        return out

    def _present(self) -> dict[str, tuple[Path, str]]:
        root, found = self.files.resolve(), {}
        for path in sorted(root.rglob("*")):
            relative = path.relative_to(root)
            if any(p.startswith(".") for p in relative.parts) or path.suffix.lower() not in READABLE:
                continue
            if path.is_symlink() or not path.is_file() or not path.resolve().is_relative_to(root):
                continue
            stat = path.stat()
            if stat.st_size <= MAX_BYTES:
                found[str(relative)] = (path, f"{stat.st_mtime_ns}-{stat.st_size}")
        return found

    def sync(self) -> None:
        present = self._present()
        with self._lock:
            known = dict(self._db.execute("SELECT path, stamp FROM docs").fetchall())
        for name in known.keys() - present.keys():
            with self._lock, self._db:
                self._db.execute("DELETE FROM docs WHERE path = ?", (name,))
        for name, (path, stamp) in present.items():
            if known.get(name) == stamp:
                continue
            problem, pieces = None, []
            try:
                pieces = split(read_text(path))
                if not pieces:
                    problem = "No readable text. It may be a scan."
            except Exception as e:
                logger.warning(f"couldn't read a file: {type(e).__name__}")
                problem = "Eevee couldn't read this file."
            titled = [f"{Path(name).stem}\n{p}" for p in pieces]
            vectors = self.embed(titled) if titled else None
            with self._lock, self._db:
                self._db.execute("DELETE FROM docs WHERE path = ?", (name,))
                doc = self._db.execute(
                    "INSERT INTO docs(path, stamp, problem) VALUES (?, ?, ?)",
                    (name, stamp if vectors is not None or problem else "", problem),
                ).lastrowid
                self._db.executemany(
                    "INSERT INTO chunks(doc, text, vec) VALUES (?, ?, ?)",
                    [(doc, t, None if vectors is None else vectors[i].tobytes())
                     for i, t in enumerate(titled)],
                )

    def list_files(self) -> list[dict]:
        with self._lock:
            rows = self._db.execute("SELECT path, problem FROM docs ORDER BY path").fetchall()
        return [{"name": p, "problem": problem} for p, problem in rows]

    def search(self, query: str, k: int = 5) -> list[dict]:
        self.sync()
        ranks: dict[int, float] = {}
        with self._lock:
            rows = self._db.execute("SELECT id, vec FROM chunks WHERE vec IS NOT NULL").fetchall()
        vector = self.embed([query], query=True) if rows else None
        if vector is not None:
            scores = np.frombuffer(b"".join(v for _, v in rows), np.float32).reshape(len(rows), -1) @ vector[0]
            for rank, i in enumerate(np.argsort(-scores)[:20]):
                if scores[i] > 0.5:
                    ranks[rows[i][0]] = 1 / (60 + rank)
        terms = [w for w in re.findall(r"\w+", query.lower()) if len(w) > 2]
        if terms:
            match = " OR ".join(f'"{t}"' for t in terms)
            with self._lock:
                hits = self._db.execute(
                    "SELECT rowid FROM words WHERE words MATCH ? ORDER BY rank LIMIT 20", (match,)
                ).fetchall()
            for rank, (i,) in enumerate(hits):
                ranks[i] = ranks.get(i, 0) + 1 / (60 + rank)
        best = sorted(ranks, key=ranks.get, reverse=True)[:k]
        out = []
        with self._lock:
            for i in best:
                row = self._db.execute(
                    "SELECT docs.path, chunks.text FROM chunks JOIN docs ON docs.id = chunks.doc "
                    "WHERE chunks.id = ?", (i,),
                ).fetchone()
                if row:
                    out.append({"name": row[0], "text": redact(row[1].split("\n", 1)[-1])})
        return out

    def read_file(self, name: str) -> str | None:
        found = self._present().get(name)
        return redact(read_text(found[0]))[:200_000] if found else None

    def save_document(self, title: str, text: str, kind: str = "docx") -> Path:
        stem = re.sub(r"[^\w\- ]+", "", title).strip()[:80] or "Untitled"
        self.work.mkdir(parents=True, exist_ok=True)
        n = 1
        while (path := self.work / f"{stem}{f' {n}' if n > 1 else ''}.{kind}").exists():
            n += 1
        if kind == "md":
            path.write_text(text)
        else:
            _write_docx(path, text)
        return path

    async def run(self, method, *args):
        return await asyncio.to_thread(method, *args)


def _write_docx(path: Path, text: str) -> None:
    from docx import Document

    doc = Document()

    def add(content: str, style: str | None = None):
        p = doc.add_paragraph(style=style)
        for i, part in enumerate(re.split(r"\*\*(.+?)\*\*", content)):
            if part:
                p.add_run(part).bold = i % 2 == 1

    for line in text.splitlines():
        line = line.rstrip()
        if m := re.match(r"(#{1,4}) +(.*)", line):
            doc.add_heading(m[2], len(m[1]))
        elif m := re.match(r"\s*[-*] +(.*)", line):
            add(m[1], "List Bullet")
        elif m := re.match(r"\s*\d+[.)] +(.*)", line):
            add(m[1], "List Number")
        elif line:
            add(line)
    doc.save(str(path))
