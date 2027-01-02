import os
import re
import sys
from datetime import datetime
from pathlib import Path

WINDOWS = sys.platform == "win32"
DEVICE = "PC" if WINDOWS else "Mac"
SYSTEM = "Windows" if WINDOWS else "macOS"

_WORDS = (
    (r"\bMacBook\b", "laptop"), (r"\bMacs\b", "PCs"), (r"\bMac\b", "PC"), (r"\bmacOS\b", "Windows"), (r"\bFinder\b", "File Explorer"), (r"\bTouch ID\b", "Windows Hello"),
    (r"\bSystem Settings\b", "Windows Settings"), (r"\bSpotlight\b", "Windows Search"), (r"\bthe Applications folder\b", "the Start menu"), (r"\bzsh\b", "PowerShell"), (r"\bshell command\b", "PowerShell command"),
    (r"\bTerminal\b(?! of)", "PowerShell"), (r"\bkeychain\b", "locked storage"),
)


def words(text: str, windows: bool = WINDOWS) -> str:
    for mac, pc in _WORDS if windows else ():
        text = re.sub(mac, pc, text)
    return text


def when(how: str, at: datetime | float | None = None) -> str:
    moment = datetime.now() if at is None else at if isinstance(at, datetime) else datetime.fromtimestamp(at)
    return moment.strftime(how.replace("%-", "%#") if WINDOWS else how)


def data_dir() -> Path:
    if WINDOWS:
        return Path(os.environ.get("LOCALAPPDATA") or Path.home() / "AppData/Local") / "Eevee"
    return Path.home() / "Library/Application Support/Eevee"
