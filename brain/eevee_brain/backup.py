import hashlib
import json
import os
import secrets
import time
import zlib
from collections.abc import Callable
from contextlib import suppress
from pathlib import Path
from typing import Any

from cryptography.exceptions import InvalidTag
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from cryptography.hazmat.primitives.kdf.scrypt import Scrypt

from .approvals import ActionError
from .carried import CARDS, TALK, read
from .hub import without_files
from .knowledge import ABOUT_FILE, STYLE_FILE, TEXT_FILE, Knowledge
from .routines import Routines
from .skills import Skills

MARK = b"EEVEE BACKUP 1\n"
SHORTEST = 8
MOST_BYTES = 600_000_000
MOST_OPEN = 1_500_000_000
MOST_TALKS = 50_000
NOTES = (STYLE_FILE, ABOUT_FILE, TEXT_FILE)


def _key(words: str, salt: bytes) -> bytes:
    return Scrypt(salt=salt, length=32, n=2**17, r=8, p=1).derive(words.encode())


def seal(doc: dict, words: str) -> bytes:
    if len(words) < SHORTEST:
        raise ActionError(f"The password needs at least {SHORTEST} characters.")
    salt, nonce = secrets.token_bytes(16), secrets.token_bytes(12)
    packed = zlib.compress(json.dumps(doc, ensure_ascii=False).encode("utf-8", "replace"), 6)
    return MARK + salt + nonce + AESGCM(_key(words, salt)).encrypt(nonce, packed, MARK)


def unseal(raw: bytes, words: str) -> dict:
    if not raw.startswith(MARK):
        newer = raw.startswith(MARK[:13])
        raise ActionError("This backup is from a newer Eevee. Update Eevee first." if newer else "This isn't a backup from Eevee.")
    body = raw[len(MARK):]
    try:
        packed = AESGCM(_key(words, body[:16])).decrypt(body[16:28], body[28:], MARK)
    except (InvalidTag, ValueError) as e:
        raise ActionError("That password doesn't open it, or the file is damaged.") from e
    try:
        pull = zlib.decompressobj()
        plain = pull.decompress(packed, MOST_OPEN)
        if pull.unconsumed_tail:
            raise ActionError("That backup is too big to open.")
        doc = json.loads(plain)
    except (zlib.error, ValueError, RecursionError) as e:
        raise ActionError("That backup is damaged.") from e
    if not isinstance(doc, dict):
        raise ActionError("That backup is damaged.")
    return doc


def _talks(k: Knowledge) -> list[dict]:
    with k._lock:
        heads = k._db.execute("SELECT id, uid, title, started, touched, pinned FROM talks ORDER BY id").fetchall()
    made = []
    for id_, uid, title, started, touched, pinned in heads:
        with k._lock:
            turns = k._db.execute("SELECT id, uid, who, text, at FROM turns WHERE talk = ? ORDER BY id", (id_,)).fetchall()
            cards = k._db.execute("SELECT card, after, kind, data FROM shown WHERE talk = ? ORDER BY id", (id_,)).fetchall()
            gist = k._db.execute("SELECT upto, text, at FROM gists WHERE talk = ?", (id_,)).fetchone()
        if not turns:
            continue
        named = {i: u for i, u, *_ in turns}
        kept = []
        for card, after, kind, data in cards:
            with suppress(ValueError):
                if kind in CARDS and after in named and (safe := without_files({"type": "card", "kind": kind, "data": json.loads(data)})):
                    kept.append({"id": card, "after": named[after], "kind": kind, "data": safe["data"]})
        made.append({
            "id": uid, "title": title, "started": started, "touched": touched, "pinned": bool(pinned),
            "turns": [{"u": u, "who": who, "text": text, "at": at} for _, u, who, text, at in turns], "cards": kept,
            **({"gist": {"upto": named[max(before)], "text": gist[1]}} if gist and (before := [i for i in named if i <= gist[0]]) else {}),
        })
    return made


def gather(k: Knowledge, routines: Routines, skills: Skills, settings: dict) -> dict:
    notes = {}
    for name in NOTES:
        with suppress(OSError):
            notes[name] = (k.files / name).read_text("utf-8", "replace")[:200_000]
    return {
        "v": 1, "made": time.time(), "talks": _talks(k),
        "memories": [{"text": m["text"], "at": m["at"], "asked": m.get("asked", False)} for m in k.memories()],
        "words": [{"heard": w["heard"], "meant": w["meant"]} for w in k.vocabulary()],
        "routines": [{"name": r["name"], "what": r["what"], "when": r["when"], "aloud": r.get("aloud", True)} for r in list(routines._all)],
        "skills": [{"name": s["name"], "about": s["about"], "how": s["how"]} for s in skills.all()],
        "notes": notes, "settings": settings,
    }


async def make(path: str, words: str, k: Knowledge, routines: Routines, skills: Skills, settings: dict) -> int:
    place = Path(path)
    if not place.is_absolute() or not place.parent.is_dir():
        raise ActionError("Choose a folder that's there.")

    def write() -> int:
        sealed = seal(gather(k, routines, skills, settings), words)
        new = place.with_name(f".{place.name}.{secrets.token_hex(4)}")
        try:
            with os.fdopen(os.open(new, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "wb") as out:
                out.write(sealed)
                out.flush()
                os.fsync(out.fileno())
            new.replace(place)
        except OSError as e:
            raise ActionError("The backup couldn't be written there. Is there enough room?") from e
        finally:
            new.unlink(missing_ok=True)
        unseal(place.read_bytes(), words)
        return len(sealed)

    return await k.run(write)


def _items(doc: dict, name: str, most: int) -> list[dict]:
    given = doc.get(name)
    return [x for x in given[:most] if isinstance(x, dict)] if isinstance(given, list) else []


def _put_talk(k: Knowledge, given: dict, card: Callable[[Any], dict | None]) -> bool:
    uid, doc = given.get("id"), read(given, card)
    if doc is None or not isinstance(uid, str) or not TALK.fullmatch(uid):
        return False
    with k._lock, k._db as db:
        row = db.execute("SELECT id FROM talks WHERE uid = ?", (uid,)).fetchone()
        if row is None:
            while db.execute("SELECT 1 FROM gone WHERE uid = ?", (uid,)).fetchone():
                uid = hashlib.sha256(f"again {uid}".encode()).hexdigest()[:32]
            if db.execute("SELECT 1 FROM talks WHERE uid = ?", (uid,)).fetchone():
                return False
            talk = db.execute("INSERT INTO talks(title, started, touched, pinned, uid) VALUES (?, ?, ?, ?, ?)", (doc["title"], doc["started"], doc["touched"], int(doc["pinned"]), uid)).lastrowid
        else:
            talk = row[0]
            if db.execute("SELECT 1 FROM turns WHERE talk = ? LIMIT 1", (talk,)).fetchone():
                return False
        ids = {}
        for t in doc["turns"]:
            ids[t["u"]] = db.execute("INSERT INTO turns(talk, who, text, at, uid) VALUES (?, ?, ?, ?, ?)", (talk, t["who"], t["text"], t["at"], t["u"])).lastrowid
        for c in doc["cards"]:
            if c["after"] in ids:
                db.execute("INSERT OR IGNORE INTO shown(talk, card, after, kind, data) VALUES (?, ?, ?, 'show', ?)", (talk, c["id"], ids[c["after"]], c["data"]))
        gist = given.get("gist")
        if isinstance(gist, dict) and isinstance(gist.get("upto"), str) and gist["upto"] in ids and isinstance(gist.get("text"), str) and gist["text"].strip():
            db.execute("INSERT OR IGNORE INTO gists(talk, upto, text, at) VALUES (?, ?, ?, ?)", (talk, ids[gist["upto"]], gist["text"][:60_000], doc["touched"]))
        db.execute("UPDATE talks SET learned = ? WHERE id = ?", (max(ids.values()), talk))
        return True


def _put_memories(k: Knowledge, given: list[dict]) -> int:
    new = 0
    for m in given:
        with suppress(Exception):
            if isinstance(m.get("text"), str) and (id_ := k.remember(m["text"], asked=m.get("asked") is True)) is not None:
                at, new = m.get("at"), new + 1
                if isinstance(at, (int, float)) and not isinstance(at, bool) and 0 < at < time.time():
                    with k._lock, k._db as db:
                        db.execute("UPDATE memories SET created = ?, changed = ? WHERE id = ?", (at, at, id_))
    return new


async def restore(path: str, words: str, k: Knowledge, routines: Routines, skills: Skills, card: Callable[[Any], dict | None]) -> dict:
    def load() -> dict:
        place = Path(path)
        try:
            if place.stat().st_size > MOST_BYTES:
                raise ActionError("That file is too big to be a backup.")
            return unseal(place.read_bytes(), words)
        except OSError as e:
            raise ActionError("That file couldn't be read.") from e

    doc, added = await k.run(load), {"chats": 0, "facts": 0, "words": 0, "routines": 0, "skills": 0}

    def put() -> None:
        for given in _items(doc, "talks", MOST_TALKS):
            with suppress(Exception):
                added["chats"] += _put_talk(k, given, card)
        added["facts"] = _put_memories(k, _items(doc, "memories", 5000))
        known = {w["heard"].lower() or w["meant"].lower() for w in k.vocabulary()}
        for w in _items(doc, "words", 2000):
            heard, meant = str(w.get("heard") or ""), str(w.get("meant") or "")
            with suppress(Exception):
                if (heard.lower() or meant.lower()) not in known and k.add_word(meant, heard):
                    added["words"] += 1
        have = {s["name"].lower() for s in skills.all()}
        for s in _items(doc, "skills", 200):
            with suppress(Exception):
                if str(s.get("name") or "").strip().lower() not in have:
                    skills.save(str(s.get("name") or ""), str(s.get("about") or ""), str(s.get("how") or ""))
                    added["skills"] += 1
        notes = doc.get("notes") if isinstance(doc.get("notes"), dict) else {}
        for name in NOTES:
            if isinstance(notes.get(name), str) and not (k.files / name).exists():
                with suppress(Exception):
                    k.files.mkdir(parents=True, exist_ok=True)
                    (k.files / name).write_text(notes[name][:200_000])

    await k.run(put)
    have = {(r["name"], r["what"]) for r in routines._all}
    for r in _items(doc, "routines", 200):
        with suppress(Exception):
            if (r.get("name"), r.get("what")) not in have:
                await routines.save({**{n: r.get(n) for n in ("name", "what", "when", "aloud")}, "on": False}, by="")
                added["routines"] += 1
    settings = doc.get("settings")
    return {**added, "settings": {str(n)[:60]: v for n, v in list(settings.items())[:100] if isinstance(v, (bool, int, float, str))} if isinstance(settings, dict) else {}}
