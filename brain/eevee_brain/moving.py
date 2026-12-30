from pathlib import Path

_NEW_NAMES = {"evie.db": "eevee.db", "evie.db-wal": "eevee.db-wal", "evie.db-shm": "eevee.db-shm", "Written by Evie": "Written by Eevee"}


def bring(old: Path, new: Path) -> None:
    if not old.is_dir() or old.is_symlink():
        return
    new.mkdir(parents=True, exist_ok=True)
    has_database = (new / "eevee.db").exists()
    for item in sorted(old.iterdir()):
        target = new / _NEW_NAMES.get(item.name, item.name)
        if item.name.startswith("evie.db") and has_database:
            continue
        if not target.exists():
            item.rename(target)
        elif item.is_dir() and target.is_dir():
            bring(item, target)
    try:
        old.rmdir()
    except OSError:
        pass


def bring_everything(home: Path) -> None:
    bring(home / "Library/Application Support/Evie", home / "Library/Application Support/Eevee")
    bring(home / "Evie", home / "Eevee")
