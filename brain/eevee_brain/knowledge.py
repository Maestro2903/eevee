import asyncio
import contextlib
import gc
import hashlib
import json
import os
import re
import sqlite3
import threading
import time
import zipfile
from contextlib import suppress
from pathlib import Path
from xml.etree import ElementTree

import numpy as np
from loguru import logger

from . import store, windows, words
from .here import WINDOWS, when
from .redact import redact

MODEL = "BAAI/bge-small-en-v1.5"
READABLE = {".pdf", ".docx", ".xlsx", ".pptx", ".md", ".txt", ".rtf", ".csv"}
MOST_PART, MOST_PARTS = 20_000_000, 200
MAX_BYTES = 25_000_000
CHUNK, OVERLAP = 900, 150
MAX_MEMORIES = 300
MERGED = 200
MOST_LISTED = 200
SCHEMA = 2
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
    rests_after = 300.0

    def __init__(self, cache: Path):
        self._cache, self._model, self._lock = cache, None, threading.Lock()
        self._retry_at = self._used = 0.0

    def _rest(self) -> None:
        with self._lock:
            left = self._used + self.rests_after - time.monotonic()
            if left > 0:
                return self._later(left)
            gone, self._model = self._model, None
        del gone
        gc.collect()

    def _later(self, secs: float) -> None:
        timer = threading.Timer(secs, self._rest)
        timer.daemon = True
        timer.start()

    def __call__(self, texts: list[str], query: bool = False) -> np.ndarray | None:
        with self._lock:
            if self._model is None:
                if time.monotonic() < self._retry_at:
                    return None
                try:
                    os.environ.setdefault("HF_HUB_DISABLE_TELEMETRY", "1")
                    from fastembed import TextEmbedding

                    self._model = TextEmbedding(MODEL, cache_dir=str(self._cache), threads=2, enable_cpu_mem_arena=False)
                    self._later(self.rests_after)
                except Exception as e:
                    logger.warning(f"search model unavailable, using word search: {e}")
                    self._retry_at = time.monotonic() + 300
                    return None
            run = self._model.query_embed if query else self._model.embed
            try:
                return np.array(list(run(texts)), dtype=np.float32)
            finally:
                self._used = time.monotonic()


def _office(path: Path) -> str:
    with zipfile.ZipFile(path) as z:
        sizes, left = {i.filename: i.file_size for i in z.infolist()}, 3 * MOST_PART

        def part(name: str) -> ElementTree.Element | None:
            nonlocal left
            if not 0 < sizes.get(name, 0) <= min(MOST_PART, left):
                return None
            left -= sizes[name]
            raw = z.read(name)
            if b"<!DOCTYPE" in raw or b"<!ENTITY" in raw:
                return None
            root = ElementTree.fromstring(raw)
            for one in root.iter():
                one.tag = one.tag.rpartition("}")[2]
            return root

        def numbered(start: str) -> list[str]:
            found = [(int(m[1]), n) for n in sizes if (m := re.fullmatch(re.escape(start) + r"(\d{1,4})\.xml", n))]
            return [n for _, n in sorted(found)][:MOST_PARTS]

        out: list[str] = []
        if path.suffix.lower() == ".pptx":
            for n, name in enumerate(numbered("ppt/slides/slide"), 1):
                if (slide := part(name)) is not None:
                    lines = ["".join(t.text or "" for t in p.iter("t")) for p in slide.iter("p")]
                    out.append(f"Slide {n}\n" + "\n".join(line for line in lines if line.strip()))
            return "\n\n".join(out)
        shared = part("xl/sharedStrings.xml")
        words = ["".join(t.text or "" for t in one.iter("t")) for one in shared.iter("si")] if shared is not None else []
        book = part("xl/workbook.xml")
        names = [one.get("name", "") for one in book.iter("sheet")] if book is not None else []
        for n, name in enumerate(numbered("xl/worksheets/sheet")):
            if (sheet := part(name)) is None:
                continue
            rows = []
            for row in sheet.iter("row"):
                cells = []
                for c in row.iter("c"):
                    value = c.findtext("v") or "".join(t.text or "" for t in c.iter("t"))
                    if c.get("t") == "s" and value.isdecimal() and int(value) < len(words):
                        value = words[int(value)]
                    cells.append(value)
                if any(cells):
                    rows.append(" | ".join(cells))
            out.append(f"Sheet {names[n] if n < len(names) else n + 1}\n" + "\n".join(rows))
        return "\n\n".join(out)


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
        case ".xlsx" | ".pptx":
            return _office(path)
        case ".rtf":
            if WINDOWS:
                return windows.rtf(path)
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


def newest_facts(memories: list[dict], most: int = 9000, count: int = 10_000) -> list[dict]:
    kept = set()
    for m in [*(m for m in reversed(memories) if m.get("asked")), *(m for m in reversed(memories) if not m.get("asked"))][:count]:
        if (most := most - len(m["text"]) - 8) < 0:
            break
        kept.add(id(m))
    return [m for m in memories if id(m) in kept]


def same_fact(one: str, other: str) -> bool:
    a, b = (set(re.findall(r"\w+", t.lower())) - {"the", "a", "an", "is", "are", "to", "of", "and", "their", "they"} for t in (one, other))
    return a == b or len(a) > 3 and len(b) > 3 and len(a & b) / len(a | b) >= 0.85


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
        self._path = data / "eevee.db"
        self._lock = threading.RLock()
        _, self.repaired = store.opened(self._path, self._begin)

    def _begin(self) -> None:
        self._path.touch(mode=0o600)
        self._db = sqlite3.connect(self._path, check_same_thread=False)
        try:
            self._prepare()
        except BaseException:
            self._db.close()
            raise

    def keep_copy(self) -> None:
        if store.due(self._path):
            store.copy(self._path)

    @contextlib.contextmanager
    def _deleting(self, by_user: bool = True):
        with self._lock, self._db:
            yield
        self._left(by_user)

    def _emptied(self) -> None:
        with self._lock, suppress(sqlite3.Error):
            self._db.execute("PRAGMA wal_checkpoint(TRUNCATE)")

    def _noted(self, name: str) -> str:
        row = self._db.execute("SELECT value FROM carried WHERE name = ?", (name,)).fetchone()
        return row[0] if row else ""

    def clean_words(self) -> bool:
        with self._lock:
            with self._db:
                for index in ("said", "words"):
                    now = self._noted(f"clean {index}")
                    if now == "done":
                        continue
                    if not now:
                        self._db.execute(f"INSERT INTO {index}({index}, rank) VALUES ('secure-delete', 1)")
                    before = self._db.total_changes
                    self._db.execute(f"INSERT INTO {index}({index}, rank) VALUES ('merge', ?)", (MERGED if now else -MERGED,))
                    over = now and self._db.total_changes - before < 2
                    self._db.execute("INSERT OR REPLACE INTO carried VALUES (?, ?)", (f"clean {index}", "done" if over else "begun"))
                    return True
                if self._noted("clean copy"):
                    return False
            self._emptied()
            store.copy(self._path)
            with self._db:
                self._db.execute("INSERT OR REPLACE INTO carried VALUES ('clean copy', 'done')")
        return False

    def _left(self, by_user: bool = True) -> None:
        self._emptied()
        store.drop_copy(self._path)
        if by_user:
            store.drop_damaged(self._path)

    def _prepare(self) -> None:
        with self._lock:
            known = self._db.execute("PRAGMA user_version").fetchone()[0]
            if known < SCHEMA and self._db.execute("SELECT 1 FROM sqlite_master WHERE name = 'talks'").fetchone():
                with suppress(sqlite3.Error, OSError):
                    store.copy(self._path)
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
                CREATE TABLE IF NOT EXISTS gists(
                    talk INTEGER PRIMARY KEY REFERENCES talks(id) ON DELETE CASCADE,
                    upto INTEGER NOT NULL, text TEXT NOT NULL, at REAL NOT NULL);
                CREATE TABLE IF NOT EXISTS deeds(
                    id INTEGER PRIMARY KEY, talk INTEGER REFERENCES talks(id) ON DELETE CASCADE,
                    after INTEGER NOT NULL, text TEXT NOT NULL, at REAL NOT NULL);
                CREATE INDEX IF NOT EXISTS deed_talk ON deeds(talk);
                CREATE TABLE IF NOT EXISTS shown(
                    id INTEGER PRIMARY KEY, talk INTEGER REFERENCES talks(id) ON DELETE CASCADE,
                    card TEXT NOT NULL, after INTEGER NOT NULL, kind TEXT NOT NULL, data TEXT NOT NULL,
                    UNIQUE(talk, card));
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
            self._db.execute("BEGIN IMMEDIATE")
            columns = {row[1] for row in self._db.execute("PRAGMA table_info(talks)")}

            def add(table: str, column: str, what: str, then: str = "") -> None:
                if column not in {row[1] for row in self._db.execute(f"PRAGMA table_info({table})")}:
                    self._db.execute(f"ALTER TABLE {table} ADD COLUMN {column} {what}")
                    if then:
                        self._db.execute(then)

            add("talks", "pinned", "INTEGER NOT NULL DEFAULT 0")
            add("talks", "touched", "REAL NOT NULL DEFAULT 0", "UPDATE talks SET touched = started")
            add("talks", "learned", "INTEGER NOT NULL DEFAULT 0", "UPDATE talks SET learned = COALESCE((SELECT MAX(id) FROM turns WHERE talk = talks.id), 0)")
            add("talks", "tries", "INTEGER NOT NULL DEFAULT 0")
            add("talks", "mind", "TEXT NOT NULL DEFAULT ''")
            add("talks", "notes_tries", "INTEGER NOT NULL DEFAULT 0")
            add("talks", "notes_next", "REAL NOT NULL DEFAULT 0")
            add("memories", "talk", "INTEGER")
            add("memories", "changed", "REAL", "UPDATE memories SET changed = created")
            add("turns", "given", "INTEGER NOT NULL DEFAULT 0")
            add("memories", "asked", "INTEGER NOT NULL DEFAULT 0")
            self._db.execute("UPDATE turns SET who = 'Eevee' WHERE who = 'Evie'")
            if "uid" not in columns:
                self._db.commit()
                self._db.create_function("named", -1, lambda most, *of: hashlib.sha256(json.dumps(of).encode()).hexdigest()[:most], deterministic=True)
                try:
                    self._db.executescript("""
                    BEGIN IMMEDIATE;
                    ALTER TABLE talks ADD COLUMN uid TEXT;
                    ALTER TABLE talks ADD COLUMN seq INTEGER NOT NULL DEFAULT 0;
                    ALTER TABLE talks ADD COLUMN turned INTEGER NOT NULL DEFAULT 0;
                    ALTER TABLE talks ADD COLUMN sent TEXT NOT NULL DEFAULT '';
                    ALTER TABLE turns ADD COLUMN uid TEXT;
                    UPDATE talks SET uid = named(32, id, started, (SELECT text || at FROM turns WHERE talk = talks.id ORDER BY id LIMIT 1));
                    UPDATE turns SET uid = named(16, id, at, text, (SELECT uid FROM talks WHERE id = turns.talk));
                    CREATE UNIQUE INDEX talk_uid ON talks(uid);
                    CREATE TABLE gone(uid TEXT PRIMARY KEY, sent INTEGER NOT NULL DEFAULT 0);
                    CREATE TABLE carried(name TEXT PRIMARY KEY, value TEXT);
                    CREATE TRIGGER talk_named AFTER INSERT ON talks WHEN new.uid IS NULL BEGIN
                        UPDATE talks SET uid = lower(hex(randomblob(16))) WHERE id = new.id; END;
                    CREATE TRIGGER turn_named AFTER INSERT ON turns WHEN new.uid IS NULL BEGIN
                        UPDATE turns SET uid = lower(hex(randomblob(8))) WHERE id = new.id; END;
                    CREATE TRIGGER talk_gone AFTER DELETE ON talks BEGIN
                        INSERT OR IGNORE INTO gone(uid) VALUES (old.uid); END;
                    COMMIT;
                    """)
                except sqlite3.Error:
                    self._db.rollback()
                    raise
            self._db.execute(f"PRAGMA user_version = {SCHEMA}")

    def memories(self) -> list[dict]:
        with self._lock:
            rows = self._db.execute(
                "SELECT memories.id, text, changed, talks.id, asked FROM memories LEFT JOIN talks ON talks.id = memories.talk ORDER BY changed, memories.id"
            ).fetchall()
        return [{"id": i, "text": t, "at": at, **({"talk": talk} if talk else {}), **({"asked": True} if asked else {})} for i, t, at, talk, asked in rows]

    def correct(self, id_: int, text: str, talk: int | None = None) -> bool:
        text = " ".join(text.split())[:400]
        if not text or is_secret(text):
            return False
        with self._deleting(False):
            if self._db.execute("SELECT 1 FROM memories WHERE id != ? AND lower(text) = lower(?)", (id_, text)).fetchone():
                return self._db.execute("DELETE FROM memories WHERE id = ?", (id_,)).rowcount > 0
            return self._db.execute("UPDATE memories SET text = ?, changed = ?, talk = ? WHERE id = ? AND text != ?", (text, time.time(), talk, id_, text)).rowcount > 0

    def remember(self, text: str, talk: int | None = None, asked: bool = False) -> int | None:
        text = " ".join(text.split())[:400]
        if not text or is_secret(text):
            return None
        with self._lock, self._db:
            if same := next((id_ for id_, known in self._db.execute("SELECT id, text FROM memories") if same_fact(text, known)), None):
                if asked:
                    self._db.execute("UPDATE memories SET asked = 1 WHERE id = ?", (same,))
                return None
            new = self._db.execute(
                "INSERT INTO memories(text, created, changed, talk, asked) VALUES (?, ?, ?, ?, ?)", (text, time.time(), time.time(), talk, int(asked))
            ).lastrowid
            self._db.execute(
                "DELETE FROM memories WHERE NOT asked AND id NOT IN (SELECT id FROM memories WHERE NOT asked ORDER BY changed DESC, id DESC LIMIT ?)",
                (MAX_MEMORIES,),
            )
            return new

    def find_memories(self, query: str, limit: int = 8) -> list[dict]:
        terms = {w for w in re.findall(r"\w+", query.lower()) if len(w) > 2}
        scored = [(sum(any(w.startswith(t) or len(w) > 3 and t.startswith(w) for w in re.findall(r"\w+", m["text"].lower())) for t in terms), m) for m in self.memories()]
        return [{"fact": m["text"], "id": m["id"]} for n, m in sorted((s for s in scored if s[0]), key=lambda s: -s[0])[:limit]]

    def forget(self, id_: int, by_user: bool = True) -> bool:
        with self._deleting(by_user):
            return self._db.execute("DELETE FROM memories WHERE id = ?", (id_,)).rowcount > 0

    def forget_everything(self) -> None:
        with self._deleting():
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

    def new_talk(self, first_words: str, uid: str | None = None) -> int:
        title = _title(first_words)
        with self._lock, self._db:
            if uid and self._db.execute("SELECT 1 FROM gone WHERE uid = ?", (uid,)).fetchone():
                uid = None
            return self._db.execute(
                "INSERT INTO talks(title, started, touched, uid) VALUES (?, ?, ?, ?)", (title, time.time(), time.time(), uid)
            ).lastrowid

    def talk_named(self, uid: str) -> int | None:
        with self._lock:
            found = self._db.execute("SELECT id FROM talks WHERE uid = ?", (uid,)).fetchone()
        return found[0] if found else None

    def turns_named(self, talk: int) -> set[str]:
        with self._lock:
            return {u for (u,) in self._db.execute("SELECT uid FROM turns WHERE talk = ?", (talk,))}

    def last_shown(self, talk: int) -> dict | None:
        with self._lock:
            row = self._db.execute("SELECT card, kind, data FROM shown WHERE talk = ? ORDER BY after DESC, id DESC LIMIT 1", (talk,)).fetchone()
        return {"id": row[0], "kind": row[1], "data": json.loads(row[2])} if row else None

    def lately(self, since: float, most: int = 6) -> list[tuple[int, str, float]]:
        with self._lock:
            return self._db.execute("SELECT id, title, touched FROM talks WHERE touched >= ? AND title != '' ORDER BY touched DESC, id DESC LIMIT ?", (since, most)).fetchall()

    def add_turn(self, talk: int, who: str, text: str, join: bool = False, uid: str | None = None, given: bool = False) -> None:
        with self._lock, self._db:
            if uid and self._db.execute("SELECT 1 FROM turns WHERE talk = ? AND uid = ?", (talk, uid)).fetchone():
                return
            if row := self._db.execute("SELECT title FROM talks WHERE id = ?", (talk,)).fetchone():
                last = self._db.execute("SELECT id, who, text, uid FROM turns WHERE talk = ? AND given = ? ORDER BY id DESC LIMIT 1", (talk, int(given))).fetchone() if join else None
                if last and last[0] != self.newest_turn(talk):
                    last = None
                kept = uid
                if last and last[1] == who:
                    text, kept = f"{last[2]} {text}", last[3]
                    self._db.execute("DELETE FROM turns WHERE id = ?", (last[0],))
                    if row[0] == _title(last[2]):
                        self._db.execute("UPDATE talks SET title = ? WHERE id = ?", (_title(text), talk))
                new = self._db.execute(
                    "INSERT INTO turns(talk, who, text, at, uid, given) VALUES (?, ?, ?, ?, ?, ?)", (talk, who, text, time.time(), kept, int(given))
                ).lastrowid
                if last and last[1] == who:
                    for table in ("deeds", "shown"):
                        self._db.execute(f"UPDATE {table} SET after = ? WHERE talk = ? AND after = ?", (new, talk, last[0]))
                self._db.execute("UPDATE talks SET touched = ? WHERE id = ?", (time.time(), talk))

    def mind_of(self, talk: int) -> str:
        with self._lock:
            row = self._db.execute("SELECT mind FROM talks WHERE id = ?", (talk,)).fetchone()
        return row[0] if row else ""

    def set_mind(self, talk: int, mind: str) -> None:
        with self._lock, self._db:
            self._db.execute("UPDATE talks SET mind = ? WHERE id = ?", (mind, talk))

    def slip_in(self, talk: int, who: str, text: str) -> None:
        with self._lock, self._db:
            last = self._db.execute("SELECT id, who, text, at, uid, given FROM turns WHERE talk = ? ORDER BY id DESC LIMIT 1", (talk,)).fetchone()
            if not last or last[1] != "User":
                last = None
            if last:
                self._db.execute("DELETE FROM turns WHERE id = ?", (last[0],))
            self._db.execute("INSERT INTO turns(talk, who, text, at) VALUES (?, ?, ?, ?)", (talk, who, text, last[3] if last else time.time()))
            if last:
                new = self._db.execute("INSERT INTO turns(talk, who, text, at, uid, given) VALUES (?, ?, ?, ?, ?, ?)", (talk, *last[1:])).lastrowid
                for table in ("deeds", "shown"):
                    self._db.execute(f"UPDATE {table} SET after = ? WHERE talk = ? AND after = ?", (new, talk, last[0]))

    def _listed(self, which: str, given: tuple) -> list[dict]:
        rows = self._db.execute(
            "SELECT id, title, touched, pinned, (SELECT text FROM turns WHERE talk = talks.id AND who = 'Eevee' ORDER BY id DESC LIMIT 1), uid "
            f"FROM talks {which}", given
        ).fetchall()
        named = []
        for id_, title, touched, pinned, last, uid in rows:
            if not _title(title):
                said = self._db.execute("SELECT text FROM turns WHERE talk = ? AND who != 'Eevee' ORDER BY id", (id_,))
                title = next((t for (text,) in said if (t := _title(text))), "")
            named.append({"id": id_, "title": title, "started": touched, "pinned": bool(pinned), "last": (last or "")[:160], "uid": uid})
        return named

    def talks_page(self, limit: int = MOST_LISTED, before: int = 0) -> tuple[list[dict], bool]:
        with self._lock:
            at = self._db.execute("SELECT pinned, touched, id FROM talks WHERE id = ?", (before,)).fetchone() if before else None
            if before and not at:
                return [], False
            found = self._listed(f"{'WHERE (pinned, touched, id) < (?, ?, ?)' if at else ''} ORDER BY pinned DESC, touched DESC, id DESC LIMIT ?", (*(at or ()), limit + 1))
        return [t for t in found[:limit] if t["title"]], len(found) > limit

    def talks(self, limit: int = MOST_LISTED) -> list[dict]:
        return self.talks_page(limit)[0]

    def has_talk(self, id_: int) -> bool:
        with self._lock:
            return self._db.execute("SELECT 1 FROM talks WHERE id = ?", (id_,)).fetchone() is not None

    def talk(self, id_: int) -> list[dict]:
        with self._lock:
            rows = self._db.execute("SELECT who, text FROM turns WHERE talk = ? ORDER BY id", (id_,)).fetchall()
        return [{"who": w, "text": t} for w, t in rows]

    def touched(self, talk: int) -> float:
        with self._lock:
            found = self._db.execute("SELECT touched FROM talks WHERE id = ?", (talk,)).fetchone()
        return found[0] if found else 0.0

    def newest_turn(self, talk: int) -> int:
        return self._db.execute("SELECT COALESCE(MAX(id), 0) FROM turns WHERE talk = ?", (talk,)).fetchone()[0]

    def newest_talk(self, since: float = 0) -> tuple[int, float] | None:
        with self._lock:
            return self._db.execute("SELECT id, touched FROM talks WHERE touched >= ? ORDER BY touched DESC, id DESC LIMIT 1", (since,)).fetchone()

    def story(self, id_: int, after: int = 0) -> list[dict]:
        with self._lock:
            turns = self._db.execute("SELECT id, who, text, at FROM turns WHERE talk = ? AND id > ? ORDER BY id", (id_, after)).fetchall()
            deeds = self._db.execute("SELECT after, text, at FROM deeds WHERE talk = ? AND after > ? ORDER BY id", (id_, after)).fetchall()
        lines = [(i, 0, {"id": i, "who": w, "text": t, "at": at}) for i, w, t, at in turns] + [(i, 1, {"id": i, "who": "Did", "text": t, "at": at}) for i, t, at in deeds]
        return [line for _, _, line in sorted(lines, key=lambda x: x[:2])]

    def was_given(self, turn: int) -> bool:
        with self._lock:
            return bool((self._db.execute("SELECT given FROM turns WHERE id = ?", (turn,)).fetchone() or (0,))[0])

    def given(self, talk: int) -> str:
        with self._lock:
            return "\n".join(t for (t,) in self._db.execute("SELECT text FROM turns WHERE talk = ? AND given ORDER BY id", (talk,)))

    def did(self, talk: int, text: str) -> None:
        with self._lock, self._db:
            if self._db.execute("SELECT 1 FROM talks WHERE id = ?", (talk,)).fetchone():
                self._db.execute("INSERT INTO deeds(talk, after, text, at) VALUES (?, ?, ?, ?)", (talk, self.newest_turn(talk), text, time.time()))

    def gist(self, talk: int) -> tuple[int, str]:
        with self._lock:
            return self._db.execute("SELECT upto, text FROM gists WHERE talk = ?", (talk,)).fetchone() or (0, "")

    def keep_gist(self, talk: int, upto: int, text: str) -> None:
        with self._lock, self._db:
            if self._db.execute("SELECT 1 FROM talks WHERE id = ?", (talk,)).fetchone():
                self._db.execute("INSERT OR REPLACE INTO gists(talk, upto, text, at) VALUES (?, ?, ?, ?)", (talk, upto, text, time.time()))

    def notes_wait(self, talk: int) -> tuple[int, float]:
        with self._lock:
            return self._db.execute("SELECT notes_tries, notes_next FROM talks WHERE id = ?", (talk,)).fetchone() or (0, 0.0)

    def notes_failed(self, talk: int, tries: int, until: float) -> None:
        with self._lock, self._db:
            self._db.execute("UPDATE talks SET notes_tries = ?, notes_next = ? WHERE id = ?", (tries, until, talk))

    def notes_kept(self, talk: int) -> None:
        self.notes_failed(talk, 0, 0.0)

    def show(self, talk: int, card: str, kind: str, data: dict) -> None:
        with self._lock, self._db:
            if self._db.execute("SELECT 1 FROM talks WHERE id = ?", (talk,)).fetchone():
                self._db.execute(
                    "INSERT INTO shown(talk, card, after, kind, data) VALUES (?, ?, ?, ?, ?) ON CONFLICT(talk, card) DO UPDATE SET kind = excluded.kind, data = excluded.data",
                    (talk, card, self.newest_turn(talk), kind, json.dumps(data, ensure_ascii=False)))

    def shown_card(self, card: str) -> dict | None:
        with self._lock:
            row = self._db.execute("SELECT kind, data FROM shown WHERE card = ? ORDER BY id DESC LIMIT 1", (card,)).fetchone()
        return {"kind": row[0], "data": json.loads(row[1])} if row else None

    def unshow(self, card: str) -> None:
        with self._lock, self._db:
            self._db.execute("DELETE FROM shown WHERE card = ?", (card,))

    def shown(self, talk: int, most: int = 700_000) -> list[dict]:
        with self._lock:
            order = {i: n for n, (i,) in enumerate(self._db.execute("SELECT id FROM turns WHERE talk = ? ORDER BY id", (talk,)), 1)}
            rows = self._db.execute("SELECT card, after, kind, data FROM shown WHERE talk = ? ORDER BY id DESC", (talk,)).fetchall()
        kept = []
        for card, after, kind, data in rows:
            if (most := most - len(data)) < 0:
                break
            kept.append({"id": card, "after": order.get(after, 0), "kind": kind, "data": json.loads(data)})
        return kept[::-1]

    def unlearned(self, talk: int) -> tuple[int, list[str]]:
        with self._lock:
            row = self._db.execute("SELECT learned FROM talks WHERE id = ?", (talk,)).fetchone()
            rows = self._db.execute("SELECT id, text FROM turns WHERE talk = ? AND who = 'User' AND id > ? ORDER BY id", (talk, row[0])).fetchall() if row else []
        return (rows[-1][0] if rows else 0), [t for _, t in rows]

    def learned(self, talk: int, upto: int) -> None:
        with self._lock, self._db:
            self._db.execute("UPDATE talks SET learned = MAX(learned, ?), tries = 0 WHERE id = ?", (upto, talk))

    def not_learnt(self, talk: int, upto: int, never: bool = False) -> None:
        with self._lock, self._db:
            self._db.execute("UPDATE talks SET tries = tries + 1 WHERE id = ?", (talk,))
            if never or (self._db.execute("SELECT tries FROM talks WHERE id = ?", (talk,)).fetchone() or (0,))[0] >= 3:
                self._db.execute("UPDATE talks SET learned = MAX(learned, ?), tries = 0 WHERE id = ?", (upto, talk))

    def not_learned(self, limit: int = 3) -> list[int]:
        with self._lock:
            return [i for (i,) in self._db.execute(
                "SELECT id FROM talks WHERE EXISTS (SELECT 1 FROM turns WHERE talk = talks.id AND who = 'User' AND id > talks.learned) ORDER BY touched DESC LIMIT ?", (limit,))]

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
            first: dict[int, str] = {}
            for talk, text in hits:
                first.setdefault(talk, text)
            some = list(first)[:limit]
            there = {t["id"]: t for t in self._listed(f"WHERE id IN ({', '.join('?' * len(some))})", tuple(some))}
        return [{**there[talk], "text": " ".join(first[talk].split())} for talk in some if talk in there and there[talk]["title"]]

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
        with self._deleting():
            self._db.execute("DELETE FROM vocabulary WHERE id = ?", (id_,))

    def delete_talk(self, id_: int) -> None:
        with self._deleting():
            self._db.execute("DELETE FROM talks WHERE id = ?", (id_,))

    def delete_talks(self) -> None:
        with self._deleting():
            self._db.execute("DELETE FROM talks")

    def search_talks(self, query: str, limit: int = 8) -> list[dict]:
        terms = [w for w in re.findall(r"\w+", query.lower()) if len(w) > 2]
        if not terms:
            return []
        match = " OR ".join(f'"{t}"' for t in terms)
        out, seen = [], set()
        with self._lock:
            hits = self._db.execute(
                "SELECT turns.id, turns.talk, turns.at FROM said JOIN turns ON turns.id = said.rowid "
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
                    "when": when("%A %-d %B %Y, %-I:%M %p", started),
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
        if known.keys() - present.keys():
            self._left(self.files.is_dir())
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
