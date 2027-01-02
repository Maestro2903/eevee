import asyncio
import base64
import contextlib
import ctypes
import os
import re
import shutil
from ctypes import wintypes
from pathlib import Path

ROOT = Path(os.environ.get("SystemRoot") or r"C:\Windows")
POWERSHELL = str(ROOT / r"System32\WindowsPowerShell\v1.0\powershell.exe")
SSH = str(ROOT / r"System32\OpenSSH\ssh.exe")
EXPLORER = str(ROOT / "explorer.exe")
_BEFORE = "$ProgressPreference='SilentlyContinue';[Console]::OutputEncoding=[Text.UTF8Encoding]::new($false);$OutputEncoding=[Console]::OutputEncoding;"
_OPENS = ("http://", "https://", "spotify:")


def powershell(command: str) -> list[str]:
    return [POWERSHELL, "-NoLogo", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-OutputFormat", "Text", "-EncodedCommand",
            base64.b64encode((_BEFORE + command).encode("utf-16-le")).decode()]


def strange(path: str) -> bool:
    there = path.replace("/", "\\")
    return there.startswith("\\\\") or ":" in there[2:] or there[1:2] == ":" and there[2:3] not in ("\\", "") or any(ord(c) < 32 for c in there)


class Job:
    def __init__(self, pid: int):
        import win32api
        import win32con
        import win32job

        self._job = win32job.CreateJobObject(None, "")
        self._limit(win32job.JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE)
        with contextlib.suppress(Exception):
            held = win32api.OpenProcess(win32con.PROCESS_SET_QUOTA | win32con.PROCESS_TERMINATE, False, pid)
            win32job.AssignProcessToJobObject(self._job, held)

    def _limit(self, flags: int) -> None:
        import win32job

        limits = win32job.QueryInformationJobObject(self._job, win32job.JobObjectExtendedLimitInformation)
        limits["BasicLimitInformation"]["LimitFlags"] = flags
        win32job.SetInformationJobObject(self._job, win32job.JobObjectExtendedLimitInformation, limits)

    def let_go(self) -> None:
        with contextlib.suppress(Exception):
            self._limit(0)

    def end(self) -> None:
        import win32job

        with contextlib.suppress(Exception):
            win32job.TerminateJobObject(self._job, 1)


def recycle(path: Path) -> None:
    from win32com.shell import shell, shellcon

    how = shellcon.FOF_ALLOWUNDO | shellcon.FOF_NOCONFIRMATION | shellcon.FOF_SILENT | shellcon.FOF_NOERRORUI
    failed, stopped = shell.SHFileOperation((0, shellcon.FO_DELETE, str(path), None, how, None, None))
    if failed or stopped or path.exists():
        raise OSError(failed, "The Recycle Bin didn't take it.")


def processes(name: str) -> set[int]:
    import win32com.client
    import pythoncom

    pythoncom.CoInitialize()
    try:
        there = win32com.client.GetObject("winmgmts:")
        return {int(p.Properties_("ProcessId").Value) for p in there.ExecQuery(f"SELECT ProcessId FROM Win32_Process WHERE Name = '{name}'")}
    finally:
        pythoncom.CoUninitialize()


def _shown(name: str) -> list[int]:
    import win32gui
    import win32process

    mine, found = processes(name), []

    def look(window: int, _) -> bool:
        if win32gui.IsWindowVisible(window) and win32gui.GetWindowText(window) and win32process.GetWindowThreadProcessId(window)[1] in mine:
            found.append(window)
        return True

    win32gui.EnumWindows(look, None)
    return found


def seen(name: str) -> bool:
    import win32gui

    return any(not win32gui.IsIconic(w) for w in _shown(name))


def tuck(name: str) -> None:
    import win32gui

    for window in _shown(name):
        if not win32gui.IsIconic(window):
            win32gui.ShowWindow(window, 7)


def knows(scheme: str) -> bool:
    import winreg

    try:
        winreg.CloseKey(winreg.OpenKey(winreg.HKEY_CLASSES_ROOT, scheme))
    except OSError:
        return False
    return True


def terminal() -> tuple[str, dict[str, str], str]:
    import win32api
    import win32con
    import win32profile
    import win32security

    mine = win32security.OpenProcessToken(win32api.GetCurrentProcess(), win32con.TOKEN_QUERY | win32con.TOKEN_DUPLICATE)
    around = {**win32profile.CreateEnvironmentBlock(mine, False), "TERM_PROGRAM": "Eevee", "COLORTERM": "truecolor"}
    new = Path(around.get("ProgramFiles") or r"C:\Program Files") / "PowerShell" / "7" / "pwsh.exe"
    return str(new) if new.is_file() else POWERSHELL, around, str(Path.home())


def _index(question: str, most: int) -> list[str]:
    import pythoncom
    import win32com.client
    pythoncom.CoInitialize()
    try:
        link = win32com.client.Dispatch("ADODB.Connection")
        link.CommandTimeout = 8
        link.Open("Provider=Search.CollatorDSO;Extended Properties='Application=Windows';")
        try:
            rows, _ = link.Execute(question)
            out = []
            while not rows.EOF and len(out) < most:
                out.append(str(rows.Fields.Item(0).Value))
                rows.MoveNext()
            return out
        finally:
            link.Close()
    finally:
        pythoncom.CoUninitialize()


def _walked(home: Path, skip: set[str], most: int = 60_000, deep: int = 7) -> list[Path]:
    found, level = [], [home]
    for _ in range(deep):
        inside = []
        for folder in level:
            try:
                with os.scandir(folder) as there:
                    for item in there:
                        if item.name.startswith(".") or item.name in skip or item.is_symlink() or item.is_junction():
                            continue
                        found.append(Path(item.path))
                        if item.is_dir():
                            inside.append(Path(item.path))
            except OSError:
                continue
            if len(found) > most:
                return found
        level = inside
    return found


def search(home: Path, words: list[str], kind: str, inside: bool, skip: set[str]) -> list[Path]:
    safe = [re.sub(r"[^\w.\-]", "", w) for w in words]
    safe = [w for w in safe if w]
    if not safe:
        return []
    scope = str(home).replace("'", "''")
    what = [f"CONTAINS(System.Search.Contents, '\"{w}*\"')" for w in safe] if inside else [f"System.FileName LIKE '%{w}%'" for w in safe]
    what += {"folder": ["System.ItemType = 'Directory'"], "file": ["System.ItemType <> 'Directory'"]}.get(kind, [])
    try:
        found = [Path(p) for p in _index(f"SELECT System.ItemPathDisplay FROM SystemIndex WHERE SCOPE = 'file:{scope}' AND " + " AND ".join(what), 4000)]
    except Exception:
        found = []
    if found or inside:
        return found
    low = [w.lower() for w in safe]
    return [p for p in _walked(home, skip | {"AppData"}) if all(w in p.name.lower() for w in low) and (kind == "any" or p.is_dir() == (kind == "folder"))]


async def open_app(name: str) -> bool:
    asked = base64.b64encode(name.encode("utf-16-le")).decode()
    find = (f"$n=[Text.Encoding]::Unicode.GetString([Convert]::FromBase64String('{asked}'));$all=Get-StartApps;"
            "$one=@($all|Where-Object{$_.Name -eq $n})+@($all|Where-Object{$_.Name.StartsWith($n,'OrdinalIgnoreCase')})|Select-Object -First 1;if($one){$one.AppID}")
    run = await asyncio.create_subprocess_exec(*powershell(find), stdin=asyncio.subprocess.DEVNULL, stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.DEVNULL)
    try:
        async with asyncio.timeout(20):
            app = (await run.communicate())[0].decode("utf-8", "replace").strip()
    except TimeoutError:
        run.kill()
        return False
    if not app or "\n" in app:
        return False
    await (await asyncio.create_subprocess_exec(EXPLORER, "shell:AppsFolder\\" + app)).wait()
    return True


def open_address(url: str) -> None:
    if url.lower().startswith(_OPENS):
        os.startfile(url)


def _power() -> dict | None:
    class Power(ctypes.Structure):
        _fields_ = [("plugged", ctypes.c_ubyte), ("flag", ctypes.c_ubyte), ("percent", ctypes.c_ubyte), ("saver", ctypes.c_ubyte), ("left", wintypes.DWORD), ("full", wintypes.DWORD)]

    now = Power()
    if not ctypes.windll.kernel32.GetSystemPowerStatus(ctypes.byref(now)) or now.flag & 128 or now.percent > 100:
        return None
    state = "charging" if now.flag & 8 and now.flag != 255 else "plugged in" if now.plugged == 1 else "discharging"
    return {"percent": now.percent, "state": state, **({"time_left": f"{now.left // 3600}:{now.left % 3600 // 60:02}"} if now.left != 0xFFFFFFFF else {})}


def _memory() -> dict | None:
    class Memory(ctypes.Structure):
        _fields_ = [("size", wintypes.DWORD), ("load", wintypes.DWORD), *((n, ctypes.c_ulonglong) for n in ("total", "free", "page", "page_free", "virtual", "virtual_free", "more"))]

    now = Memory()
    now.size = ctypes.sizeof(now)
    if not ctypes.windll.kernel32.GlobalMemoryStatusEx(ctypes.byref(now)):
        return None
    return {"used": round((now.total - now.free) / 2**30, 1), "total": round(now.total / 2**30)}


def status() -> dict:
    disk = shutil.disk_usage(Path.home().anchor)
    found = {"battery": _power(), "memory_gb": _memory(), "disk_gb": {"free": round(disk.free / 1e9), "total": round(disk.total / 1e9)}}
    return {k: v for k, v in found.items() if v}


def volume(change: str, level: int) -> int:
    from comtypes import CoInitialize, CoUninitialize
    from pycaw.pycaw import AudioUtilities

    CoInitialize()
    try:
        out = AudioUtilities.GetSpeakers().EndpointVolume
        now = round(out.GetMasterVolumeLevelScalar() * 100)
        if change in ("mute", "unmute"):
            out.SetMute(change == "mute", None)
        else:
            now = max(0, min(100, {"set": level, "up": now + 12, "down": now - 12}[change]))
            out.SetMasterVolumeLevelScalar(now / 100, None)
            if change != "down":
                out.SetMute(False, None)
        return 0 if out.GetMute() else now
    finally:
        CoUninitialize()


def picture(path: Path, most: int = 1568, quality: int = 85) -> bytes:
    import io

    from PIL import Image, ImageOps

    with Image.open(path) as raw:
        raw.draft("RGB", (most, most))
        image = ImageOps.exif_transpose(raw)
        image.thumbnail((most, most))
        out = io.BytesIO()
        image.convert("RGB").save(out, "JPEG", quality=quality)
        return out.getvalue()


def rtf(path: Path) -> str:
    text = path.read_bytes().decode("latin-1")
    text = re.sub(r"\{\\(?:\*|fonttbl|colortbl|stylesheet|info|pict)[^{}]*+(?:\{[^{}]*+\}[^{}]*+)*+\}", "", text)
    text = re.sub(r"\\u(-?\d{1,6})\s?\??", lambda m: chr(int(m[1]) % 65536), text)
    text = re.sub(r"\\'([0-9a-fA-F]{2})", lambda m: bytes([int(m[1], 16)]).decode("cp1252", "replace"), text)
    text = re.sub(r"\\(?:par|line|row)\b ?", "\n", text)
    text = re.sub(r"\\(?:tab|cell)\b ?", "\t", text)
    text = re.sub(r"\\([{}\\])", lambda m: {"{": "\0", "}": "\1", "\\": "\2"}[m[1]], text)
    text = re.sub(r"\\[a-zA-Z]{1,32}-?\d{0,10} ?|\\\*|[{}\r]", "", text)
    return text.translate({0: "{", 1: "}", 2: "\\"}).encode("utf-16", "surrogatepass").decode("utf-16", "replace").strip()
