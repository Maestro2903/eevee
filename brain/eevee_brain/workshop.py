import asyncio
import base64
import contextlib
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import threading
import time
import tomllib
from collections.abc import Callable
from pathlib import Path
from typing import Any

from loguru import logger

from . import fence, handover, windows
from .approvals import ActionError

PASSED = (
    "SystemRoot", "SystemDrive", "windir", "ComSpec", "PATHEXT", "ProgramData", "ProgramFiles", "ProgramFiles(x86)", "ProgramW6432", "CommonProgramFiles", "CommonProgramFiles(x86)", "CommonProgramW6432",
    "USERNAME", "COMPUTERNAME", "OS", "PROCESSOR_ARCHITECTURE", "NUMBER_OF_PROCESSORS", "LANG",
)
NEEDED = "Coding agents need an account of their own on this PC first. Set it up in Settings, under Connectors."
STALE = "{} has to be opened once by yourself, so that its sign-in is fresh. Then ask again."
TOOLS = (".rustup", ".bun", ".deno", ".volta", ".pyenv", ".dotnet", "scoop/apps", "scoop/shims", "go/bin", "AppData/Local/Programs/Python", "AppData/Roaming/nvm", "AppData/Roaming/fnm", "AppData/Local/fnm")
SHIM = re.compile(r'"%(?:~?dp0|dp0)%?\\([^"%]+\.(?:js|mjs|cjs|exe))"', re.IGNORECASE)
TALKS = {"codex": (".codex/sessions",), "opencode": (".local/share/opencode/opencode.db", ".local/share/opencode/opencode.db-wal", ".local/share/opencode/storage"), "copilot": (".copilot/session-state",)}
KEPT = 200_000_000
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


def _read(path: Path) -> dict[str, Any]:
    try:
        made = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {}
    return made if isinstance(made, dict) else {}


def _write(path: Path, what: Any) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(what), encoding="utf-8")


def _ends(token: str) -> float:
    try:
        part = token.split(".")[1]
        return float(json.loads(base64.urlsafe_b64decode(part + "=" * (-len(part) % 4)))["exp"])
    except (IndexError, KeyError, TypeError, ValueError):
        return 0.0


def signed_in(agent: str, home: Path, to: Path) -> None:
    (to / ".codex").mkdir(parents=True, exist_ok=True)
    if agent == "codex" and (auth := _read(home / ".codex/auth.json")):
        if isinstance(tokens := auth.get("tokens"), dict):
            if not auth.get("OPENAI_API_KEY") and 0 < _ends(str(tokens.get("access_token"))) < time.time() + 1800:
                raise ActionError(STALE.format("Codex"))
            tokens["refresh_token"] = ""
        _write(to / ".codex/auth.json", auth)
        with contextlib.suppress(OSError, ValueError):
            chosen = tomllib.loads((home / ".codex/config.toml").read_text(encoding="utf-8"))
            lines = [f"{k} = {json.dumps(v)}" for k in ("model", "model_reasoning_effort") if isinstance(v := chosen.get(k), str)]
            (to / ".codex/config.toml").write_text("\n".join(lines) + "\n", encoding="utf-8")
    if agent == "opencode":
        if auth := _read(home / ".local/share/opencode/auth.json"):
            for name, one in auth.items():
                if isinstance(one, dict) and one.get("type") == "oauth" and not name.startswith("github-copilot"):
                    if isinstance(ends := one.get("expires"), (int, float)) and 0 < ends / 1000 < time.time() + 1800:
                        raise ActionError(STALE.format("OpenCode"))
                    one["refresh"] = ""
            _write(to / ".local/share/opencode/auth.json", auth)
        chosen = _read(home / ".config/opencode/opencode.json")
        _write(to / ".config/opencode/opencode.json", {k: chosen[k] for k in ("model", "small_model", "provider") if k in chosen})
    if agent == "agy":
        for name in ("oauth_creds.json", "google_accounts.json", *(f"antigravity-cli/{n}" for n in ("auth.json", "credentials.json", "oauth_creds.json", "accounts.json", "installation_id"))):
            if (at := home / ".gemini" / name).is_file() and not at.is_symlink():
                (to / ".gemini" / name).parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(at, to / ".gemini" / name)


def _carry(from_: Path, to: Path, names: tuple[str, ...]) -> None:
    left = KEPT
    for name in names:
        at = handover._inside(from_, name)
        try:
            if at is None or not handover._plain(at.lstat()):
                continue
        except OSError:
            continue
        every = [(Path(e.path), e.stat(follow_symlinks=False).st_size) for e in handover._below(at)] if at.is_dir() else [(at, at.stat().st_size)]
        for one, size in every:
            if (left := left - size) < 0:
                return
            there = to / one.relative_to(from_)
            there.parent.mkdir(parents=True, exist_ok=True)
            with contextlib.suppress(OSError):
                shutil.copyfile(one, there, follow_symlinks=False)


class Workshop:
    def __init__(self, data: Path, home: Path, hidden: tuple[str, ...]):
        self._home, self._room = home, data / "Coding"
        self._key, self.box = self._room / "account.key", self._room / "box"
        self._hidden = [home / h for h in hidden] + [data]
        self._one = asyncio.Lock()
        self._out = handover.Out()
        self._opened = False
        self._over = threading.Event()

    @property
    def ready(self) -> bool:
        return fence.ready(self._key)

    async def set_up(self) -> None:
        async with self._one:
            await self._quietly(fence.set_up)

    async def remove(self) -> None:
        async with self._one:
            await asyncio.to_thread(self._clear)
            await self._quietly(fence.remove)

    async def _quietly(self, do: Any) -> None:
        try:
            await asyncio.to_thread(do, self._key)
        except fence.Shut as e:
            raise ActionError(str(e)) from e

    def work(self, folder: Path) -> Path:
        return self.box / "work" / folder.name

    def _talks(self, agent: str, folder: Path) -> Path:
        return self._room / "talks" / f"{agent}-{hashlib.sha256(str(folder).casefold().encode()).hexdigest()[:20]}"

    def _clear(self) -> None:
        if not self.box.exists():
            return
        why: list[BaseException] = []

        def again(do: Any, where: str, wrong: BaseException) -> None:
            why.append(wrong)
            with contextlib.suppress(OSError):
                os.chmod(where, 0o700)
                do(where)

        for turn in range(6):
            if turn:
                time.sleep(0.5)
            self._wipe(str(self.box))
            shutil.rmtree(self.box, onexc=again)
            if not self.box.exists():
                return
        logger.warning(f"a coding agent's copy is still there: {[type(w).__name__ + ' ' + str(getattr(w, 'winerror', '')) for w in why[-5:]]}")
        raise ActionError("What the last coding agent left couldn't be cleared away. Restart the PC, then ask again.")

    def _wipe(self, box: str = "") -> None:
        if self.ready:
            with contextlib.suppress(subprocess.SubprocessError, OSError):
                ran = subprocess.run(fence.wiping(self._key, box), cwd=os.environ["SystemRoot"], env=environment(self.box, self._home, os.environ.get("PATH", "")), stdin=subprocess.DEVNULL, capture_output=True, timeout=120, creationflags=subprocess.CREATE_NO_WINDOW, check=False)
                if ran.returncode:
                    logger.warning(f"clearing up after a coding agent ended with {ran.returncode}")

    def _tools(self, who: str, path: str) -> None:
        home = self._home.resolve()
        for p in map(Path, dict.fromkeys([*path.split(os.pathsep), *(str(home / t) for t in TOOLS)])):
            if not str(p).strip() or not p.is_absolute() or not p.is_dir():
                continue
            p = p.resolve()
            if p == home or not p.is_relative_to(home) or any(h.is_relative_to(p) or p.is_relative_to(h) for h in self._hidden):
                continue
            fence.readable(p, home, who)
        for p in {Path(sys.prefix).resolve(), Path(sys.base_prefix).resolve(), Path(fence.__file__).resolve()}:
            fence.readable(p, home, who)

    def _open(self, agent: str, folder: Path, path: str) -> None:
        self._opened = False
        who = fence.who()
        if not who or not self.ready:
            raise ActionError(NEEDED)
        self._clear()
        work = self.work(folder)
        for p in (work, *(self.box / n for n in ("home/AppData/Roaming", "home/AppData/Local", "temp"))):
            p.mkdir(parents=True)
        fence.given_over(self.box, self._home.resolve(), who)
        self._tools(who, path)
        self._out = handover.copy_out(folder, work, self._over.is_set)
        _carry(self._talks(agent, folder), self.box / "home", TALKS.get(agent, ()))
        signed_in(agent, self._home, self.box / "home")
        self._opened = True

    async def _whole(self, do: Any, *given: Any) -> Any:
        self._over.clear()
        task, stopped = asyncio.ensure_future(asyncio.to_thread(do, *given)), False
        while not task.done():
            try:
                await asyncio.shield(task)
            except asyncio.CancelledError:
                stopped = True
                self._over.set()
            except Exception:
                break
        if stopped:
            task.exception()
            raise asyncio.CancelledError
        return task.result()

    @property
    def hidden(self) -> list[str]:
        return self._out.hidden

    async def open(self, agent: str, folder: Path, path: str) -> None:
        async with self._one:
            await self._whole(self._open, agent, folder, path)

    def command(self, program: list[str]) -> list[str]:
        return fence.command(self._key, program)

    def _true(self, at: Path) -> bool:
        try:
            return all(handover._plain(p.lstat()) and p.is_dir() for p in (at, *at.parents) if p == self.box or p.is_relative_to(self.box))
        except OSError:
            return False

    def _back(self, folder: Path, aside: Path, begins: Callable[[], bool]) -> handover.Back | None:
        self._wipe()
        if not self._true(self.work(folder)):
            raise ActionError("The agent moved its copy away.")
        if not begins():
            return None
        return handover.bring_back(folder, self.work(folder), self._out, aside, self._room, windows.recycle)

    async def back(self, folder: Path, aside: Path, begins: Callable[[], bool] = lambda: True) -> handover.Back | None:
        async with self._one:
            return await self._whole(self._back, folder, aside, begins)

    async def rescue(self, folder: Path, aside: Path) -> handover.Back:
        async with self._one:
            return await self._whole(lambda: handover.rescue(self.work(folder), self._out, aside) if self._true(self.work(folder)) else handover.Back())

    def _shut(self, agent: str, folder: Path) -> None:
        if self._opened and (names := TALKS.get(agent)):
            self._wipe()
            talks = self._talks(agent, folder)
            fresh = talks.with_suffix(".new")
            shutil.rmtree(fresh, ignore_errors=True)
            with contextlib.suppress(OSError):
                if self._true(self.box / "home"):
                    _carry(self.box / "home", fresh, names)
                if fresh.exists():
                    shutil.rmtree(talks, ignore_errors=True)
                    fresh.rename(talks)
        self._opened = False
        self._clear()

    async def close(self, agent: str, folder: Path) -> None:
        async with self._one:
            await self._whole(self._shut, agent, folder)


def environment(box: Path, home: Path, path: str) -> dict[str, str]:
    low = {k.casefold(): v for k, v in os.environ.items()}
    its, temp = box / "home", str(box / "temp")
    return {k: low[k.casefold()] for k in PASSED if k.casefold() in low} | {
        "PATH": path, "TEMP": temp, "TMP": temp, "HOME": str(its), "USERPROFILE": str(its), "HOMEDRIVE": its.drive, "HOMEPATH": str(its)[len(its.drive):], "APPDATA": str(its / "AppData/Roaming"),
        "LOCALAPPDATA": str(its / "AppData/Local"), "CODEX_HOME": str(its / ".codex"), "GIT_CONFIG_COUNT": "1", "GIT_CONFIG_KEY_0": "safe.directory", "GIT_CONFIG_VALUE_0": "*", "DOTNET_CLI_TELEMETRY_OPTOUT": "1",
        "NO_COLOR": "1"} | ({"RUSTUP_HOME": str(home / ".rustup")} if (home / ".rustup").is_dir() else {})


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
    def __init__(self, process: Any, _: Any):
        self._process = process

    async def end(self) -> None:
        with contextlib.suppress(ProcessLookupError, OSError):
            self._process.kill()
        with contextlib.suppress(TimeoutError):
            async with asyncio.timeout(5):
                await self._process.wait()
        await asyncio.sleep(0.5)
