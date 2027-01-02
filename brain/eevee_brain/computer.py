import asyncio
import base64
import difflib
import json
import os
import re
import signal
import subprocess
import tempfile
import time
import zipfile
from pathlib import Path
from xml.etree import ElementTree

from . import windows
from .approvals import ActionError
from .here import DEVICE, WINDOWS
from .knowledge import READABLE, read_text
from .redact import redact

if not WINDOWS:
    import fcntl

HOME = Path.home()
MAX_READ = 60_000
MAX_FILE = 30_000_000

_PRIVATE_DIRS = {
    ".ssh", ".gnupg", ".aws", ".azure", ".kube", ".docker", ".password-store", "gcloud", "gh",
    "Keychains", "Cookies", "AppData", "$Recycle.Bin", "System Volume Information", "1Password", "Bitwarden", "com.apple.TCC", "Messages",
}
_PRIVATE_LOW = {d.lower() for d in _PRIVATE_DIRS}
_PRIVATE_NAMES = re.compile(
    r"\.env(\..*)?|.*\.env|\.envrc|\.netrc|\.npmrc|\.yarnrc(\.yml)?|\.pypirc|\.git-credentials|\.pgpass|\.my\.cnf|\.s3cfg|\.boto|\.htpasswd|\.vault-token|\.terraformrc|"
    r"\.(zshrc|zshenv|zprofile|zlogin|bashrc|bash_profile|bash_login|profile)(\..*)?|\..*_history|kubeconfig|.*\.(tfstate|tfvars)(\..*)?|"
    r"id_(rsa|dsa|ecdsa|ed25519)(\..*)?|credentials(\..*)?|secrets?(\..*)?|login data|cookies|ntuser\.(dat|ini).*|"
    r".*\.(pem|key|p8|p12|pfx|ppk|jks|keystore|kdbx?|gpg|asc|ovpn|mobileprovision|keychain(-db)?|agilekeychain|1pux)|"
    r"client[-_ ]?secret.*\.json|.*adminsdk.*\.json|"
    r"(.*[-_. ])?(o?auth|credentials?|creds|secrets?|token|(access|refresh|auth|api|bearer)[-_ ]?tokens?|passwords?|passwd|api[-_ ]?keys?|private[-_ ]?keys?|"
    r"service[-_ ]?accounts?)([-_. ]?(keys?|prod|production|dev|staging|test|local|backup|old|copy|\d+))*(\.(json5?|ya?ml|toml|ini|cfg|conf|config|properties|plist|xml|bak|db|sqlite3?))?|"
    r"(.*[-_. ])?(passwords?|passwd|credentials|logins|api[-_ ]?keys?|private[-_ ]?keys?|(recovery|backup)[-_ ]?(codes?|keys?)|seed[-_ ]?phrases?)([-_. ]?(backup|old|copy|\d+))*"
    r"\.(txt|md|csv|tsv|rtf|docx?|xlsx?|numbers|pages|pdf)",
    re.IGNORECASE,
)
_LIBRARY = {"Mobile Documents", "CloudStorage", "Fonts", "Logs", "Developer"}


def _as_named(path: Path) -> Path:
    if WINDOWS:
        return path
    try:
        handle = os.open(path, os.O_EVTONLY)
    except OSError:
        return path
    try:
        return Path(os.fsdecode(fcntl.fcntl(handle, fcntl.F_GETPATH, bytes(1024)).rstrip(b"\0")))
    finally:
        os.close(handle)


def locate(path: str) -> Path:
    if WINDOWS and windows.strange(path.strip()):
        raise ActionError("Eevee only opens files and folders on this PC.")
    full = Path(os.path.expanduser(path.strip()))
    if not full.is_absolute():
        full = HOME / full
    full = _as_named(full.resolve())
    if WINDOWS and windows.strange(str(full)):
        raise ActionError("Eevee only opens files and folders on this PC.")
    if is_private(full):
        raise ActionError("Eevee doesn't read places that hold passwords or keys.")
    if not full.exists():
        raise ActionError("There's nothing at that location.")
    return full


def is_private(path: Path) -> bool:
    if any(part in _PRIVATE_DIRS or WINDOWS and part.lower() in _PRIVATE_LOW for part in path.parts) or _PRIVATE_NAMES.fullmatch(path.name):
        return True
    if path.is_relative_to(HOME):
        inside = path.relative_to(HOME).parts
        if inside and inside[0].startswith(".") and inside[0] != ".Trash" or len(inside) > 1 and inside[0] == "Library" and inside[1] not in _LIBRARY:
            return True
    return any(f"Application Support/{name}" in str(path) for name in ("Eevee", "Evie")) or WINDOWS and path.is_relative_to(windows.ROOT / "System32/config")


def look(path: Path) -> dict:
    try:
        if path.is_dir():
            items = [p for p in path.iterdir() if not p.name.startswith(".")]
            items.sort(key=lambda p: p.stat(follow_symlinks=False).st_mtime, reverse=True)
            return {
                "folder": str(path), "count": len(items),
                "newest_first": [p.name + ("/" if p.is_dir() else "") for p in items[:100]],
            }
        if not path.is_file():
            raise ActionError("That isn't a file or a folder.")
        if path.stat().st_size > MAX_FILE:
            raise ActionError("That file is too big to read.")
        if path.suffix.lower() in READABLE:
            text = read_text(path)
        else:
            raw = path.read_bytes()
            if b"\0" in raw[:4096]:
                raise ActionError("That isn't a text file, so Eevee can only open it.")
            text = raw.decode("utf-8", "replace")
    except (zipfile.BadZipFile, ElementTree.ParseError):
        raise ActionError("Eevee couldn't read that file. It may be damaged or locked with a password.") from None
    except PermissionError:
        raise ActionError("Windows is keeping Eevee out of there." if WINDOWS else
            "macOS is keeping Eevee out of there. Turn Eevee on in System Settings, Privacy & Security, "
            "Full Disk Access."
        ) from None
    return {"file": str(path), "text": redact(text)[:MAX_READ], "cut_short": len(text) > MAX_READ}


PICTURES = {".png", ".jpg", ".jpeg", ".heic", ".webp", ".gif", ".tiff", ".tif", ".bmp"}


def picture(path: Path) -> str:
    if path.stat().st_size > MAX_FILE:
        raise ActionError("That picture is too big to look at.")
    if WINDOWS:
        try:
            return base64.b64encode(windows.picture(path)).decode()
        except Exception:
            raise ActionError("Eevee couldn't open that picture.") from None
    with tempfile.TemporaryDirectory() as folder:
        out = Path(folder) / "picture.jpg"
        done = subprocess.run(
            ["/usr/bin/sips", "-s", "format", "jpeg", "-Z", "1568", str(path), "--out", str(out)],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=30,
        )
        if done.returncode or not out.exists():
            raise ActionError("Eevee couldn't open that picture.")
        return base64.b64encode(out.read_bytes()).decode()


_FILLER = set(
    "a an the my our this that in on of for from to at is are was where what which please find open show search "
    "look locate get me folder folders directory directories file files named called mac macbook computer laptop "
    "project projects unlock launch access bring pull up get go into inside check".split()
)
_DESKS = ("", "Desktop", "Documents", "Downloads", "Developer", "Projects", "Work")


def _places() -> list[Path]:
    found, level = {}, [HOME / d for d in _DESKS]
    for _ in range(2):
        inside = []
        for folder in level:
            try:
                inside += [p for p in folder.iterdir() if p.is_dir() and _visible(p)]
            except OSError:
                continue
        found.update(dict.fromkeys(inside))
        level = [p for p in inside if p not in {HOME / d for d in _DESKS}][:400]
    return list(found)


def names(limit: int = 60) -> list[str]:
    found: dict[str, float] = {}
    for p in _places():
        if p.parent not in {HOME / d for d in _DESKS}:
            continue
        words = re.sub(r"[_\-.]+", " ", p.name).split()
        name = " ".join([w for w in words if w.lower() not in _FILLER] or words)
        if 3 < len(name) <= 40 and len(name.split()) <= 4 and not re.fullmatch(r"[\d ]+", name):
            found[name] = max(found.get(name, 0), p.stat().st_mtime)
    return sorted(found, key=found.get, reverse=True)[:limit]


def _core(name: str) -> str:
    words = re.findall(r"[a-z0-9]+", name.lower())
    return "".join([w for w in words if w not in _FILLER] or words)


def _bones(text: str) -> str:
    return re.sub(r"(.)\1+", r"\1", re.sub(r"[aeiouy]", "", text.replace("ph", "f").replace("ck", "k").replace("c", "k")))


def _alike(said: str, names: list[str]) -> list[tuple[float, str]]:
    said = _core(said)
    bones, scored = _bones(said), []
    for name in names:
        other = _core(name)
        if not other or abs(len(other) - len(said)) > max(3, len(said) // 2):
            continue
        ratio = difflib.SequenceMatcher(None, said, other).ratio()
        if len(bones) >= 4 and ratio >= 0.69:
            ratio = max(ratio, 0.95 * difflib.SequenceMatcher(None, bones, _bones(other)).ratio())
        if ratio >= 0.72:
            scored.append((ratio, name))
    return sorted(scored, reverse=True)[:5]


_FOLDER_WORDS = {"folder", "folders", "directory", "directories"}
_SKIP = {"node_modules", "Library", "venv", "__pycache__", "site-packages", "DerivedData", "Pods", "vendor"}


def _terms(query: str) -> tuple[list[str], bool]:
    words = [w.strip(".-") if len(w.strip(".-")) > 2 else w for w in re.findall(r"[\w.\-]+", re.sub(r"\b(folders?|directory)(?=\d)", r"\1 ", query.lower()))]
    words = [w for w in words if w]
    kept = [w for w in words if w not in _FILLER]
    return kept or [w for w in words if w not in _FOLDER_WORDS] or words, bool(_FOLDER_WORDS & set(words))


def _visible(path: Path) -> bool:
    try:
        inside = path.relative_to(HOME).parts
    except ValueError:
        return False
    return bool(inside) and not (
        any(p.startswith(".") or p in _SKIP or p.endswith((".app", ".photoslibrary")) for p in inside[:-1])
        or inside[-1].startswith(".") or inside[-1] in _SKIP or is_private(path)
    )


def _score(path: Path, words: list[str], want_folder: bool) -> float:
    name, stem, phrase = path.name.lower(), path.stem.lower(), " ".join(words)
    parts = re.split(r"[\s_.\-]+", name)
    if name == phrase or stem == phrase:
        points = 100.0
    elif name.startswith(phrase):
        points = 70
    else:
        points = 40 * sum(w in parts for w in words) / len(words) + 25 * sum(w in name for w in words) / len(words)
    try:
        info = path.stat()
    except OSError:
        return -1
    folder = path.is_dir()
    points += 30 if folder and want_folder else 6 if folder else 0
    points -= 2.5 * len(path.relative_to(HOME).parts)
    return points + 12 / (1 + (time.time() - info.st_mtime) / 86400 / 30)


async def find(query: str, limit: int = 12, kind: str = "any") -> list[dict]:
    words, said_folder = _terms(query)
    if not words:
        return []
    want_folder = kind == "folder" or said_folder
    only = ' && kMDItemContentType == "public.folder"' if want_folder else ""
    if kind == "file" and not said_folder:
        only = ' && kMDItemContentType != "public.folder"'
    by_words = " && ".join(f'kMDItemFSName == "*{w}*"cd' for w in words)

    async def spotlight(search: str) -> list[Path]:
        if WINDOWS:
            said = "folder" if want_folder else "file" if kind == "file" else "any"
            there = await asyncio.to_thread(windows.search, HOME, words, said, "TextContent" in search, _SKIP)
            return [p for p in there if _visible(p)]
        lines = (await output("/usr/bin/mdfind", "-onlyin", str(HOME), search)).splitlines()
        return [p for p in map(Path, lines) if _visible(p)]

    found = await spotlight(by_words + only)
    ranked_first = max((_score(p, words, want_folder) for p in found[:4000]), default=0)
    close: dict[Path, float] = {}
    if ranked_first < 70:
        by_name: dict[str, list[Path]] = {}
        for p in await asyncio.to_thread(_places):
            by_name.setdefault(p.name, []).append(p)
        for ratio, name in await asyncio.to_thread(_alike, " ".join(words), list(by_name)):
            for p in by_name[name]:
                close[p] = 100 * ratio
        found = [*found, *(p for p in close if p not in found)]
    ranked = await asyncio.to_thread(
        lambda: sorted(((s, p) for p in found[:4000] if (s := max(_score(p, words, want_folder), close.get(p, -1))) >= 0),
                       key=lambda x: -x[0])
    )
    best = ranked[:limit]
    if len(best) < limit and not want_folder:
        inside = await spotlight(" && ".join(f'kMDItemTextContent == "{w}*"cd' for w in words) + only)
        have = {p for _, p in best}
        best += [(0, p) for p in inside if p not in have][: limit - len(best)]
    return [
        {"name": p.name, "path": str(p), "kind": "folder" if p.is_dir() else "file",
         "folder": str(p.parent).replace(str(HOME), "~"), "sure": s >= (82 if p in close else 70)}
        for s, p in best
    ]


async def output(*command: str) -> str:
    proc = await asyncio.create_subprocess_exec(
        *command, stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.DEVNULL
    )
    try:
        out, _ = await asyncio.wait_for(proc.communicate(), 15)
    except TimeoutError:
        proc.kill()
        return ""
    return out.decode(errors="replace")


ADDRESS = re.compile(r"(?:[A-Za-z0-9_][A-Za-z0-9._-]*@)?[A-Za-z0-9][A-Za-z0-9._-]*(?::\d{1,5})?")


async def run_on(address: str, command: str) -> str:
    if not ADDRESS.fullmatch(address):
        raise ActionError("That computer's address isn't valid. Fix it in Settings.")
    host, _, port = address.partition(":")
    ssh = windows.SSH if WINDOWS else "/usr/bin/ssh"
    try:
        return await run_command(
            command, argv=[ssh, "-o", "BatchMode=yes", "-o", "ConnectTimeout=10", "-p", port or "22", "--", host, command]
            if port else [ssh, "-o", "BatchMode=yes", "-o", "ConnectTimeout=10", "--", host, command])
    except ActionError as e:
        if "Host key verification failed" in str(e) or "Permission denied" in str(e):
            raise ActionError(f"This {DEVICE} can't sign in to {host} by itself yet. Connect once in {'PowerShell' if WINDOWS else 'Terminal'} with ssh {host}, using a key.") from None
        raise


async def volume(change: str, level: int) -> int:
    if WINDOWS:
        try:
            return await asyncio.to_thread(windows.volume, change, level)
        except Exception:
            raise ActionError("The current speaker doesn't let the PC change its volume.") from None
    now = "output volume of (get volume settings)"
    do = {"set": f"set volume output volume {max(0, min(100, level))} without output muted",
          "up": f"set volume output volume ({now} + 12) without output muted",
          "down": f"set volume output volume ({now} - 12)",
          "mute": "set volume with output muted", "unmute": "set volume without output muted"}[change]
    said = await output("/usr/bin/osascript", "-e", do, "-e", "set s to get volume settings",
                        "-e", "if output muted of s then return 0", "-e", "return output volume of s")
    try:
        return int(said)
    except ValueError:
        raise ActionError("The current speaker doesn't let the Mac change its volume.") from None


async def status() -> dict:
    if WINDOWS:
        return await asyncio.to_thread(windows.status)
    battery, memory, disk, wifi, radio = await asyncio.gather(
        output("/usr/bin/pmset", "-g", "batt"), output("/usr/bin/vm_stat"), output("/bin/df", "-k", "/System/Volumes/Data"),
        output("/usr/sbin/networksetup", "-getairportpower", "en0"), output("/usr/sbin/system_profiler", "SPBluetoothDataType", "-json"),
    )
    total = int((await output("/usr/sbin/sysctl", "-n", "hw.memsize")).strip() or 0)
    found: dict = {}
    if m := re.search(r"(\d+)%; ([\w ]+?);(?: (\d+:\d+) remaining)?", battery):
        found["battery"] = {"percent": int(m[1]), "state": m[2], **({"time_left": m[3]} if m[3] and m[3] != "0:00" else {})}
    page = int(m[1]) if (m := re.search(r"page size of (\d+)", memory)) else 0
    pages = {k: int(v) for k, v in re.findall(r"Pages ([\w ]+?)(?: by compressor)?:\s+(\d+)", memory)}
    if total and page:
        used = (pages.get("active", 0) + pages.get("wired down", 0) + pages.get("occupied", 0)) * page
        found["memory_gb"] = {"used": round(used / 2**30, 1), "total": round(total / 2**30)}
    if (rows := disk.strip().splitlines()) and len(sizes := rows[-1].split()) > 3 and sizes[3].isdigit():
        found["disk_gb"] = {"free": round(int(sizes[3]) * 1024 / 1e9), "total": round(int(sizes[1]) * 1024 / 1e9)}
    if "Power" in wifi:
        found["wifi"] = "on" if wifi.strip().endswith("On") else "off"
    try:
        bluetooth = json.loads(radio)["SPBluetoothDataType"][0]
        found["bluetooth"] = "on" if bluetooth["controller_properties"]["controller_state"] == "attrib_on" else "off"
        found["bluetooth_connected"] = [name for device in bluetooth.get("device_connected", []) for name in device]
    except (ValueError, KeyError, IndexError):
        pass
    return found


class _TooMuch(Exception):
    pass


KEPT = 32_000
MOST_PRINTED = 50_000_000


async def run_command(command: str, timeout: float = 120, argv: list[str] | None = None) -> str:
    proc = await asyncio.create_subprocess_exec(
        *(argv or (windows.powershell(command) if WINDOWS else ["/bin/zsh", "-lc", command])), cwd=HOME, start_new_session=not WINDOWS,
        stdin=asyncio.subprocess.DEVNULL, stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.STDOUT,
    )
    job = windows.Job(proc.pid) if WINDOWS else None
    first, last, size = b"", b"", 0

    async def collect() -> None:
        nonlocal first, last, size
        while piece := await proc.stdout.read(65536):
            size += len(piece)
            if len(first) < KEPT:
                first, piece = first + piece[: KEPT - len(first)], piece[KEPT - len(first):]
            last = (last + piece)[-KEPT:]
            if size > MOST_PRINTED:
                raise _TooMuch
        await proc.wait()

    try:
        await asyncio.wait_for(collect(), timeout)
    except (TimeoutError, asyncio.CancelledError, _TooMuch) as e:
        try:
            if job:
                job.end()
            else:
                os.killpg(proc.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
        if isinstance(e, asyncio.CancelledError):
            raise
        await proc.wait()
        if isinstance(e, _TooMuch):
            raise ActionError("It printed far too much, so Eevee stopped it.") from None
        raise ActionError(f"It was still running after {timeout:.0f} seconds, so Eevee stopped it.") from None
    if job:
        job.let_go()
    text = (first + (b"\n...\n" if size > 2 * KEPT else b"") + last).decode(errors="replace").strip()
    text = text if len(text) <= 8000 else text[:4000] + "\n…\n" + text[-4000:]
    if proc.returncode:
        raise ActionError(f"It ended with an error. {text[-600:]}".strip())
    return text or "Done. It printed nothing."
