import shutil
import sqlite3
import time
from collections.abc import Callable
from contextlib import closing, suppress
from pathlib import Path

from loguru import logger

DAY = 86400


def _with(path: Path) -> list[Path]:
    return [path, path.with_name(path.name + "-wal"), path.with_name(path.name + "-shm")]


def set_aside(path: Path) -> Path:
    place = path.parent / "damaged"
    place.mkdir(mode=0o700, exist_ok=True)
    when, n = time.strftime("%Y-%m-%d %H.%M.%S"), 1
    while (kept := place / f"{when}-{n} {path.name}").exists():
        n += 1
    for one in _with(path):
        with suppress(FileNotFoundError):
            one.replace(kept.with_name(kept.name + one.name[len(path.name):]))
    for old in sorted(p for p in place.glob(f"* {path.name}"))[:-3]:
        for one in _with(old):
            one.unlink(missing_ok=True)
    logger.warning(f"{path.name} was damaged, so it was put aside")
    return kept


def copy_of(path: Path) -> Path:
    return path.parent / "copies" / path.name


def copy(path: Path) -> None:
    there = copy_of(path)
    there.parent.mkdir(mode=0o700, exist_ok=True)
    new = there.with_suffix(".new")
    new.unlink(missing_ok=True)
    with closing(sqlite3.connect(path, timeout=10)) as db:
        db.execute("VACUUM INTO ?", (str(new),))
    new.chmod(0o600)
    new.replace(there)


def due(path: Path) -> bool:
    try:
        return time.time() - copy_of(path).stat().st_mtime > DAY
    except OSError:
        return True


def drop_copy(path: Path) -> None:
    copy_of(path).unlink(missing_ok=True)
    copy_of(path).with_suffix(".new").unlink(missing_ok=True)


def drop_damaged(path: Path) -> None:
    for old in (path.parent / "damaged").glob(f"* {path.name}*"):
        old.unlink(missing_ok=True)


def write(path: Path, text: str) -> None:
    new = path.with_name(path.name + ".new")
    new.touch(mode=0o600)
    new.write_text(text)
    new.replace(path)


def _whole(path: Path) -> bool:
    try:
        with closing(sqlite3.connect(path)) as db:
            return db.execute("PRAGMA quick_check(1)").fetchone()[0] == "ok"
    except sqlite3.Error as e:
        return not broken(e)


def broken(e: Exception) -> bool:
    return isinstance(e, sqlite3.DatabaseError) and any(w in str(e) for w in ("malformed", "not a database", "corrupt", "disk image"))


def opened[T](path: Path, begin: Callable[[], T]) -> tuple[T, str]:
    if not path.exists() or _whole(path):
        try:
            return begin(), ""
        except sqlite3.DatabaseError as e:
            if not broken(e):
                raise
    set_aside(path)
    there = copy_of(path)
    if there.exists() and _whole(there):
        at = time.strftime("%-d %B", time.localtime(there.stat().st_mtime))
        shutil.copyfile(there, path)
        path.chmod(0o600)
        with suppress(sqlite3.DatabaseError):
            return begin(), at
        set_aside(path)
    return begin(), "nothing"
