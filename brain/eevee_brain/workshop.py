import asyncio
import contextlib
import json
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path
from typing import Any

from . import fence, store
from .approvals import ActionError

PASSED = (
    "SystemRoot", "SystemDrive", "windir", "ComSpec", "PATHEXT", "ProgramData", "ProgramFiles", "ProgramFiles(x86)", "ProgramW6432", "CommonProgramFiles", "CommonProgramFiles(x86)", "CommonProgramW6432",
    "USERPROFILE", "HOMEDRIVE", "HOMEPATH", "USERNAME", "COMPUTERNAME", "OS", "PROCESSOR_ARCHITECTURE", "NUMBER_OF_PROCESSORS", "LANG",
)
NEEDED = "Coding agents need an account of their own on this PC first. Set it up in Settings, under Connectors."
TOOLS = (".rustup", ".bun", ".deno", ".volta", ".pyenv", ".dotnet", "scoop/apps", "scoop/shims", "go/bin", "AppData/Local/Programs/Python", "AppData/Roaming/nvm", "AppData/Roaming/fnm", "AppData/Local/fnm")
SHIM = re.compile(r'"%(?:~?dp0|dp0)%?\\([^"%]+\.(?:js|mjs|cjs|exe))"', re.IGNORECASE)
LATE = 20


def straight(program: str) -> list[str]:
    at = Path(program)
    if at.suffix.casefold() not in (".cmd", ".bat"):
        return [str(at)]
    try:
        found = SHIM.findall(at.read_text(errors="replace")[:20_000])
    except OSError:
        found = []
    for inside in reversed(found):
        real = at.parent / inside
        if not real.is_file() or real.name.casefold() == "node.exe":
            continue
        if real.suffix.casefold() == ".exe":
            return [str(real)]
        node = at.parent / "node.exe"
        if node.is_file():
            return [str(node), str(real)]
        if on := shutil.which("node"):
            return [on, str(real)]
    raise ActionError(f"Eevee can't tell how {at.stem} starts on this PC. Install it again with npm.")


def calm_git(folder: Path) -> list[str]:
    how = ["-c", "core.fsmonitor=false", "-c", "core.hooksPath=NUL"]
    run = subprocess.run(["git", *how, "-C", str(folder), "config", "--name-only", "--list", "-z"], capture_output=True, timeout=LATE, stdin=subprocess.DEVNULL, creationflags=subprocess.CREATE_NO_WINDOW, check=False)
    for name in {n.rpartition(".")[0] for n in run.stdout.decode("utf-8", "replace").split("\0") if n.startswith("filter.") and n.count(".") > 1}:
        if "=" in name or "\n" in name:
            raise ActionError("Git couldn't read that project, so its changes couldn't be followed.")
        how += ["-c", f"{name}.clean=", "-c", f"{name}.process=", "-c", f"{name}.smudge=", "-c", f"{name}.required=false"]
    return ["git", "--no-optional-locks", *how]


class Workshop:
    def __init__(self, data: Path, home: Path, hidden: tuple[str, ...]):
        self._home, self._key, self._notes = home.resolve(), data / "Coding" / "account.key", data / "Coding" / "open.json"
        self._hidden = [self._home / h for h in hidden] + [data]
        self._one = asyncio.Lock()

    @property
    def ready(self) -> bool:
        return fence.ready(self._key)

    async def set_up(self) -> None:
        async with self._one:
            await self._quietly(fence.set_up)

    async def remove(self) -> None:
        async with self._one:
            await asyncio.to_thread(self._close, set())
            await self._quietly(fence.remove)

    async def _quietly(self, do: Any) -> None:
        try:
            await asyncio.to_thread(do, self._key)
        except fence.Shut as e:
            raise ActionError(str(e)) from e

    def _noted(self) -> dict[str, Any]:
        try:
            kept = json.loads(self._notes.read_text())
        except (OSError, ValueError):
            return {}
        return kept if isinstance(kept, dict) else {}

    def _note(self, what: dict[str, Any]) -> None:
        self._notes.parent.mkdir(parents=True, exist_ok=True)
        store.write(self._notes, json.dumps(what))

    def _close(self, still: set[str]) -> None:
        who, kept = fence.who(), self._noted()
        for place in [p for p in kept.get("places", []) if p not in still]:
            if who:
                with contextlib.suppress(Exception):
                    fence.closed(Path(place), who)
        self._note({**kept, "places": [p for p in kept.get("places", []) if p in still]})

    def _tools(self, who: str, path: str) -> None:
        for p in map(Path, dict.fromkeys([*path.split(os.pathsep), *(str(self._home / t) for t in TOOLS)])):
            if not str(p).strip() or not p.is_absolute() or not p.is_dir():
                continue
            p = p.resolve()
            if p == self._home or not p.is_relative_to(self._home) or any(h.is_relative_to(p) or p.is_relative_to(h) for h in self._hidden):
                continue
            fence.opened(p, self._home, who, fence.READ)
        for p in {Path(sys.prefix).resolve(), Path(sys.base_prefix).resolve()}:
            fence.opened(p, self._home, who, fence.READ)
        fence.opened(Path(fence.__file__).resolve(), self._home, who, fence.READ)

    def _open(self, folder: Path, box: Path, own: list[Path], fixed: list[Path], path: str, going: set[str]) -> None:
        who = fence.who()
        if not who or not self._key.is_file():
            raise ActionError(NEEDED)
        self.swept()
        self._close(going | {str(folder)})
        self._tools(who, path)
        there = [str(p) for p in fixed if p.exists()]
        kept = self._noted()
        self._note({"places": sorted({*kept.get("places", []), str(folder)}),
                    "work": {**kept.get("work", {}), str(box): {"folder": str(folder), "gits": [str(g) for g in fence.gits(folder, True)], "fixed": [str(p) for p in fixed], "there": there}}})
        for g in fence.gits(folder, True):
            fence.shut(g, who)
        for p in own:
            p.mkdir(parents=True, exist_ok=True)
        for p in there:
            fence.shut(Path(p), who)
        for p in (*own, folder, box):
            fence.opened(p, self._home, who, fence.CHANGE)

    async def open(self, *what: Any) -> None:
        async with self._one:
            await asyncio.to_thread(self._open, *what)

    def command(self, program: list[str]) -> list[str]:
        return fence.command(self._key, program)

    def _after(self, job: dict[str, Any]) -> None:
        folder, before = Path(job["folder"]), {g.casefold() for g in job["gits"]}
        for g in fence.gits(folder, True) if folder.is_dir() else []:
            if str(g).casefold() not in before:
                _gone(g)
        there = {p.casefold() for p in job["there"]}
        for p in map(Path, job["fixed"]):
            if str(p).casefold() not in there:
                _gone(p)

    def swept(self, box: str | None = None) -> None:
        kept = self._noted()
        for at in [box] if box else [b for b in kept.get("work", {}) if not Path(b).exists()]:
            if job := kept.get("work", {}).get(at):
                with contextlib.suppress(OSError, KeyError, TypeError):
                    self._after(job)
                kept = self._noted()
                kept.get("work", {}).pop(at, None)
                self._note(kept)

    async def close(self, box: Path) -> None:
        async with self._one:
            await asyncio.to_thread(self.swept, str(box))


def _gone(p: Path) -> None:
    with contextlib.suppress(OSError):
        if p.is_dir() and not p.is_symlink() and not p.is_junction():
            shutil.rmtree(p, onexc=_again)
        elif p.is_junction():
            p.rmdir()
        else:
            p.unlink(missing_ok=True)


def _again(do: Any, where: str, _: Exception) -> None:
    with contextlib.suppress(OSError):
        os.chmod(where, 0o700)
        do(where)


def environment(box: Path, path: str) -> dict[str, str]:
    low = {k.casefold(): v for k, v in os.environ.items()}
    for name in ("Roaming", "Local"):
        (box / name).mkdir(exist_ok=True)
    (box / "gitconfig").write_text("[safe]\n\tdirectory = *\n")
    return {k: low[k.casefold()] for k in PASSED if k.casefold() in low} | {
        "PATH": path, "TEMP": str(box), "TMP": str(box), "HOME": low.get("userprofile", ""), "APPDATA": str(box / "Roaming"), "LOCALAPPDATA": str(box / "Local"),
        "GIT_CONFIG_GLOBAL": str(box / "gitconfig"), "npm_config_userconfig": str(box / "npmrc"), "NUGET_PACKAGES": str(box / "nuget"), "DOTNET_CLI_HOME": str(box / "dotnet"), "DOTNET_CLI_TELEMETRY_OPTOUT": "1"}


async def gh_token() -> str:
    if not (gh := shutil.which("gh")):
        return ""
    run = await asyncio.create_subprocess_exec(gh, "auth", "token", stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
    try:
        async with asyncio.timeout(LATE):
            return (await run.communicate())[0].decode("utf-8", "replace").strip()
    except TimeoutError:
        run.kill()
        return ""


class Alone:
    def __init__(self, process: Any, box: Path):
        self._process = process

    async def end(self) -> None:
        with contextlib.suppress(ProcessLookupError, OSError):
            self._process.kill()
        with contextlib.suppress(TimeoutError):
            async with asyncio.timeout(5):
                await self._process.wait()
        await asyncio.sleep(0.5)
