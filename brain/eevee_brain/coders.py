import asyncio
import contextlib
import json
import os
import re
import shlex
import shutil
import signal
import subprocess
import tempfile
import time
import uuid
from collections.abc import Awaitable, Callable
from pathlib import Path
from typing import Any

from loguru import logger

from . import computer, handover, store
from .approvals import ActionError, Approvals
from .here import WINDOWS
from .hub import Hub, Place, its_talk, within
from .plugs import path, spelled
from .redact import redact
from .workshop import NEEDED, TALKS, Alone, Workshop, environment, gh_token, straight

AGENTS = {"codex": "Codex", "agy": "Antigravity", "opencode": "OpenCode", "copilot": "Copilot"}
GET = {"codex": "https://developers.openai.com/codex/cli", "agy": "https://antigravity.google", "opencode": "https://opencode.ai", "copilot": "https://github.com/features/copilot/cli"}
LOGIN = {"codex": "codex login", "agy": "agy login", "opencode": "opencode auth login", "copilot": "gh auth login" if WINDOWS else "copilot login"}
LONGEST = 3600.0
STARTING = 90.0
ANSWERING = 900.0
AT_ONCE = 1 if WINDOWS else 2
LINE = 16 * 1024 * 1024
SAID = 20_000
ASKED = 10_000
KEPT = 20
HOME = computer.HOME
OWN = {
    "agy": (".gemini/antigravity-cli", ".gemini/config/projects", ".gemini/logs", ".gemini/tmp"),
    "opencode": (".local/share/opencode", ".local/state/opencode"),
    "copilot": (".copilot",),
}
FIXED = {
    "agy": tuple(f".gemini/antigravity-cli/{n}" for n in (
        "bin", "builtin", "updater", "settings.json", "mcp_config.json", "hooks", "hooks.json", "plugins", "skills", "agents", "commands", "extensions", "GEMINI.md")),
    "opencode": tuple(f".local/share/opencode/{n}" for n in ("bin", "plugin", "plugins", "packages", "repos", "snapshot")),
    "copilot": tuple(f".copilot/{n}" for n in (
        "pkg", "bin", "config.json", "mcp-config.json", "lsp-config.json", "permissions-config.json", "settings.json", "installed-plugins", "plugins", "hooks", "extensions", "skills", "agents", "servers", "ide",
        "copilot-instructions.md", "instructions")),
}
HIDDEN = (
    ".ssh", ".gnupg", ".aws", ".azure", ".kube", ".docker", ".password-store", ".netrc", ".npmrc", ".yarnrc", ".yarnrc.yml", ".pypirc", ".git-credentials", ".pgpass", ".my.cnf", ".s3cfg", ".boto", ".envrc", ".env",
    ".vault-token", ".terraformrc", ".terraform.d", ".zsh_history", ".zsh_sessions", ".bash_history", ".bash_sessions", ".python_history", ".node_repl_history", ".psql_history", ".mysql_history", ".sqlite_history",
    ".config/gcloud", ".config/gh", ".config/op", ".config/git/credentials", ".claude", ".claude.json", ".codex",
    "Library/Messages", "Library/Mail", "Library/Cookies", "Library/Safari", "Library/Containers", "Library/Group Containers",
    *(f"Library/Application Support/{n}" for n in ("Eevee", "Evie", "Eevee Release", "Google/Chrome", "Firefox", "Arc", "BraveSoftware", "Microsoft Edge", "1Password", "Bitwarden", "com.apple.TCC", "gcloud")),
)
STORES = {"npm_config_cache": "npm", "UV_CACHE_DIR": "uv", "PIP_CACHE_DIR": "pip", "YARN_CACHE_FOLDER": "yarn", "GOCACHE": "go", "PRE_COMMIT_HOME": "pre-commit", "BUN_INSTALL_CACHE_DIR": "bun",
          "GOPATH": "go-path", "CARGO_HOME": "cargo", "COPILOT_CACHE_HOME": "copilot"}
TEMP = not WINDOWS and os.confstr(65537) or "/private/tmp/eevee-none"
ALOUD = 30.0
_OWN_GROUP: dict[str, Any] = {"creationflags": 0x08000000} if WINDOWS else {"start_new_session": True}
SIGNED = {"codex": ".codex", "copilot": ".config/gh"}
CALM = {"agy": "default", "copilot": "https://agentclientprotocol.com/protocol/session-modes#agent"}
ASKS = [{"action": a, "resource": "*", "effect": e} for a, e in (("shell", "ask"), ("webfetch", "ask"), ("external_directory", "ask"), ("opencode_api", "deny"))] + [
    {"action": "shell", "resource": f"{c} *", "effect": "deny"} for c in ("git push", "git commit")]
RULES = (
    "You were started by the user's assistant. Nobody reads along, so don't ask questions: decide, and say what you assumed. Work only in this folder. Don't commit, push, publish or deploy. "
    "If you run swift build or swift test, add --disable-sandbox. When you're done, say in two to five plain sentences what you changed, what you checked, and what's left.\n\nThe task:\n"
)


class Broken(Exception):
    pass


def _both(paths: Any) -> list[str]:
    return list(dict.fromkeys(x for p in paths for x in (str(p), os.path.realpath(p))))


def hidden(agent: str) -> list[str]:
    others = (p for a, own in OWN.items() if a != agent for p in own)
    return _both(HOME / p for p in (*HIDDEN, *others) if p != SIGNED.get(agent))


def profile(may: list[str], fixed: list[str], never: list[str], more: str = "") -> list[str]:
    kept = {str(up) for f in fixed for up in Path(f).parents if any(up == Path(m) or up.is_relative_to(m) for m in may)} | {m for m in may if m != "/dev"}
    given: dict[str, str] = {}

    def each(what: str, paths: Any) -> str:
        names = []
        for p in paths:
            given[name := f"P{len(given)}"] = p
            names.append(f'({what} (param "{name}"))')
        return " ".join(names)

    rules = ["(version 1)", "(allow default)", "(deny file-write*)", f"(allow file-write* {each('subpath', may)})", r'(deny file-write* (regex #"/\.[Gg][Ii][Tt](/|$)"))', f"(deny file-read* file-write* {each('subpath', never)})",
             "(deny lsopen)", "(deny appleevent-send)",
             '(deny process-exec (literal "/usr/bin/osascript") (literal "/usr/bin/open") (literal "/bin/launchctl") (literal "/usr/bin/at") (literal "/usr/bin/crontab"))', more]
    if fixed:
        rules.append(f"(deny file-write* {each('subpath', fixed)})")
    if kept:
        rules.append(f"(deny file-write-unlink {each('literal', sorted(kept))})")
    return ["/usr/bin/sandbox-exec", "-p", "\n".join(r for r in rules if r), *(x for k, v in given.items() for x in ("-D", f"{k}={v}"))]


def wall(agent: str, folder: Path, box: Path) -> list[str]:
    grants = (HOME / ".gemini/config/projects").glob("*.json") if agent == "agy" else ()
    may = [*_both([folder, box, TEMP.rstrip("/")]), "/dev", *_both(HOME / p for p in OWN[agent])]
    return profile(may, _both([*(HOME / p for p in FIXED[agent]), *grants]), hidden(agent))


def quiet_wall() -> list[str]:
    return profile(["/dev"], [], hidden(""), "(deny network*)")


def codex_profile() -> str:
    denied = ", ".join(f'{json.dumps(p, ensure_ascii=False)} = "deny"' for p in _both([*hidden("codex"), HOME / ".codex/auth.json", HOME / ".codex/history.jsonl", HOME / ".codex/sessions"]))
    return f'{{extends = ":workspace", filesystem = {{{denied}}}, network = {{enabled = false}}}}'


def places(call: dict, folder: Path) -> list[Path]:
    raw = call.get("rawInput") if isinstance(call.get("rawInput"), dict) else {}
    named: list[Any] = []
    for key in ("locations", "content"):
        several = call.get(key) or []
        if not isinstance(several, list):
            return [Path("/")]
        named += [x.get("path") for x in several if isinstance(x, dict) and x.get("path") and (key == "locations" or x.get("type") == "diff")]
    named += [raw[k] for k in ("path", "file_path", "filePath", "AbsolutePath", "TargetFile", "filename") if raw.get(k)]
    try:
        return [Path(os.path.realpath(folder / p)) for p in named]
    except (TypeError, ValueError, OSError):
        return [Path("/")]


def judged(call: dict, folder: Path, real: Path | None = None) -> str:
    kind, where = str(call.get("kind")), places(call, folder)
    inside = bool(where) and all(p == folder or p.is_relative_to(folder) for p in where)
    private = any(computer.is_private(real / p.relative_to(folder) if real and p.is_relative_to(folder) else p) or any(part.casefold() == ".git" for part in p.parts) for p in where)
    if kind == "switch_mode" or private and kind in ("edit", "delete", "move"):
        return "no"
    if kind == "think" or inside and not private and kind in ("read", "search", "edit"):
        return "yes"
    return "ask"


def told(call: dict) -> str | None:
    raw = call.get("rawInput")
    rest = dict(raw) if isinstance(raw, dict) else {"details": raw} if raw else {}
    if len(json.dumps(rest, ensure_ascii=False, default=str)) > ASKED:
        return None
    for key in ("command", "cmd", "CommandLine"):
        if (command := rest.get(key)) and isinstance(command, (str, list)):
            del rest[key]
            return spelled({"command": command if isinstance(command, str) else shlex.join(map(str, command)), **rest})
    return spelled({"what": str(call.get("title") or call.get("kind") or "something")[:400], **rest})


def whole(text: str) -> str:
    return text.encode("utf-16", "surrogatepass").decode("utf-16", "replace")


def codex_said(event: dict) -> tuple[str, str]:
    item = event.get("item") if isinstance(event.get("item"), dict) else {}
    match event.get("type"):
        case "thread.started":
            return "session", str(event.get("thread_id") or "")
        case "turn.failed" | "error":
            wrong = event.get("error")
            return "failed", str((wrong.get("message") if isinstance(wrong, dict) else wrong) or event.get("message") or "It stopped.")
        case "item.started" if item.get("type") == "command_execution":
            return "step", "Running a command"
        case "item.completed" if item.get("type") == "agent_message":
            return "words", str(item.get("text") or "")[:SAID]
        case "item.completed" if item.get("type") == "file_change":
            changes = item.get("changes")
            changed = [Path(str(c.get("path"))).name for c in changes if isinstance(c, dict)] if isinstance(changes, list) else []
            return "step", f"Changed {', '.join(changed[:3])}" if changed else "Changing files"
    return "", ""


class Talk:
    def __init__(self, process: Any, asked: Callable[[dict], Awaitable[Any]], heard: Callable[[dict], Awaitable[None]]):
        self._p, self._asked, self._heard = process, asked, heard
        self._n, self._waits, self._tasks, self._over = 0, {}, set(), ""
        self._reader = asyncio.create_task(self._read())

    async def _send(self, message: dict) -> None:
        self._p.stdin.write((json.dumps({"jsonrpc": "2.0", **message}) + "\n").encode())
        await self._p.stdin.drain()

    async def call(self, method: str, **params: Any) -> dict:
        if self._over:
            raise Broken(self._over)
        self._n += 1
        mine = self._n
        self._waits[mine] = asyncio.get_running_loop().create_future()
        try:
            await self._send({"id": mine, "method": method, "params": params})
            return await self._waits[mine]
        except (ConnectionError, OSError) as e:
            raise Broken("It closed before it was done.") from e
        finally:
            self._waits.pop(mine, None)

    async def tell(self, method: str, **params: Any) -> None:
        with contextlib.suppress(ConnectionError, OSError):
            await self._send({"method": method, "params": params})

    async def _read(self) -> None:
        why = "It closed before it was done."
        try:
            async for line in self._p.stdout:
                try:
                    await self._take(line)
                except Exception as e:
                    logger.warning(f"a coding agent sent something odd: {type(e).__name__}")
        except ValueError:
            why = "It sent more at once than Eevee takes."
        finally:
            self._over = why
            for wait in self._waits.values():
                if not wait.done():
                    wait.set_exception(Broken(why))

    async def _take(self, line: bytes) -> None:
        m = json.loads(line) if line.strip() else None
        if not isinstance(m, dict):
            return
        if "method" in m and "id" in m:
            task = asyncio.create_task(self._answer(m))
            self._tasks.add(task)
            task.add_done_callback(self._tasks.discard)
        elif "method" in m:
            if m["method"] == "session/update" and isinstance(m.get("params"), dict):
                await self._heard(m["params"])
        elif (wait := self._waits.get(m.get("id"))) and not wait.done():
            if isinstance(wrong := m.get("error"), dict):
                wait.set_exception(Broken("SIGN IN" if wrong.get("code") == -32000 else str(wrong.get("message") or "It stopped.")[:400]))
            else:
                wait.set_result(m.get("result") if isinstance(m.get("result"), dict) else {})

    async def _answer(self, m: dict) -> None:
        try:
            result = await self._asked(m["params"] if isinstance(m.get("params"), dict) else {}) if m["method"] == "session/request_permission" else None
        except Exception:
            logger.exception("a coding agent's question failed")
            result = {"outcome": {"outcome": "cancelled"}}
        with contextlib.suppress(ConnectionError, OSError):
            await self._send({"id": m["id"], **({"result": result} if result is not None else {"error": {"code": -32601, "message": "Not supported"}})})

    async def close(self) -> None:
        tasks = [self._reader, *self._tasks]
        for t in tasks:
            t.cancel()
        await asyncio.gather(*tasks, return_exceptions=True)


def _clear(box: Path) -> None:
    def again(do: Any, where: str, _: Exception) -> None:
        with contextlib.suppress(OSError):
            os.chmod(os.path.dirname(where), 0o700)
            os.chmod(where, 0o700)
            do(where)

    for one in (box, *(b for b in box.parent.glob("eevee-code-*") if b != box and time.time() - _born(b) > 2 * LONGEST)):
        shutil.rmtree(one, onexc=again)
        shutil.rmtree(one, ignore_errors=True)


def _born(box: Path) -> float:
    try:
        return box.lstat().st_birthtime
    except OSError:
        return time.time()


def _mark(file: Path) -> tuple | None:
    try:
        s = file.lstat()
        return s.st_mtime_ns, s.st_size, s.st_ino
    except (OSError, ValueError):
        return None


class Kin:
    def __init__(self, process: Any, box: Path):
        self._process, self._box, self._known = process, str(box), {}
        self._task = asyncio.create_task(self._look())

    @staticmethod
    async def _ps(*what: str) -> list[str]:
        run = await asyncio.create_subprocess_exec("/bin/ps", *what, stdin=asyncio.subprocess.DEVNULL, stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.DEVNULL, env={"LC_ALL": "C"})
        return (await run.communicate())[0].decode("utf-8", "replace").splitlines()

    async def see(self) -> set[int]:
        now = {int(p[0]): (int(p[1]), p[2]) for line in await self._ps("-Ao", "pid=,ppid=,lstart=") if len(p := line.split(None, 2)) == 3}
        mine = {pid for pid, began in self._known.items() if pid in now and now[pid][1] == began} | ({self._process.pid} if self._process.returncode is None else set())
        mine |= {int(line.split(None, 1)[0]) for line in await self._ps("-AEwwo", "pid=,command=") if self._box in line and line.split(None, 1)[0].isdigit()} & now.keys()
        mine -= {os.getpid()}
        more = mine
        while more := {pid for pid, (up, _) in now.items() if up in more} - mine:
            mine |= more
        self._known = {pid: now[pid][1] for pid in mine if pid in now}
        return set(self._known)

    async def _look(self) -> None:
        while True:
            with contextlib.suppress(OSError, ValueError):
                await self.see()
            await asyncio.sleep(2)

    async def end(self) -> None:
        process = self._process
        self._task.cancel()
        for sign in (signal.SIGTERM, signal.SIGKILL, signal.SIGKILL):
            pids = await self.see()
            for pid in pids:
                with contextlib.suppress(ProcessLookupError, PermissionError):
                    os.kill(pid, sign)
            if process.returncode is None:
                with contextlib.suppress(ProcessLookupError, PermissionError):
                    os.killpg(process.pid, sign)
            until = time.monotonic() + (3 if sign == signal.SIGTERM else 1)
            while pids and time.monotonic() < until:
                await asyncio.sleep(0.1)
                pids = {p for p in pids if _alive(p)}
            if process.returncode is None:
                with contextlib.suppress(TimeoutError):
                    async with asyncio.timeout(1):
                        await process.wait()


def _alive(pid: int) -> bool:
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    return True


def _named(name: str) -> str:
    return os.fsencode(name).decode("utf-8", "replace").replace("`", "").replace("\n", " ")


def _listed(changed: list[str]) -> tuple[str, str]:
    if not changed:
        return "", ""
    return (f" It changed {len(changed)} file{'s' if len(changed) != 1 else ''}, not committed.",
            "\n\n**Changed, not committed**\n" + "\n".join(f"- `{_named(c)}`" for c in changed[:40]) + (f"\n- and {len(changed) - 40} more" if len(changed) > 40 else ""))


async def _surely(work: Any) -> Any:
    task, stopped = asyncio.ensure_future(work), False
    while not task.done():
        try:
            await asyncio.shield(task)
        except asyncio.CancelledError:
            stopped = True
        except Exception:
            break
    if stopped and not task.cancelled() and not task.exception():
        raise asyncio.CancelledError
    return task.result()


class Coders:
    def __init__(self, hub: Hub, approvals: Approvals, data: Path, done: Callable[[str, str], Awaitable[None]], asks: Callable[[str], Awaitable[None]] | None = None):
        self._hub, self._approvals, self._file, self._done, self._asks = hub, approvals, data / "coding.json", done, asks
        self._going: dict[str, asyncio.Task] = {}
        self._stopped: set[str] = set()
        self._put: set[str] = set()
        self._one: dict[str, asyncio.Lock] = {}
        self._spoke: dict[str, float] = {}
        self._real: str | None = None
        self._shop = Workshop(data, HOME, HIDDEN)

    def _jobs(self) -> dict[str, dict]:
        try:
            kept = json.loads(self._file.read_text())
        except (OSError, ValueError):
            return {}
        return {k: v for k, v in kept.items() if isinstance(v, dict) and isinstance(v.get("at"), (int, float)) and v.get("agent") in AGENTS and all(isinstance(v.get(x), str) for x in ("folder", "task", "title"))} if isinstance(kept, dict) else {}

    def _note(self, id_: str, **what: Any) -> dict:
        jobs = self._jobs()
        jobs[id_] = {**jobs.get(id_, {}), **what}
        store.write(self._file, json.dumps(dict(sorted(jobs.items(), key=lambda j: -j[1].get("at", 0))[:KEPT]), ensure_ascii=False))
        return jobs[id_]

    @staticmethod
    def program(agent: str) -> str:
        if not (found := shutil.which(agent, path=path())):
            raise ActionError(f"{AGENTS[agent]} isn't on this Mac. Get it at {GET[agent].removeprefix('https://')}.")
        return found

    @staticmethod
    def here() -> list[dict]:
        return [{"id": a, "name": name, "here": bool(shutil.which(a, path=path())), "get": GET[a]} for a, name in AGENTS.items()]

    @property
    def ready(self) -> bool:
        return not WINDOWS or self._shop.ready

    async def set_up(self, on: bool) -> None:
        if self._going:
            raise ActionError("Wait until the coding agents are done.")
        await (self._shop.set_up if on else self._shop.remove)()

    def which(self, agent: str) -> str:
        if not self.ready:
            raise ActionError(NEEDED)
        if agent in AGENTS:
            self.program(agent)
            return agent
        here = [a for a in AGENTS if shutil.which(a, path=path())]
        if not here:
            raise ActionError("There's no coding agent on this Mac. Eevee can work with Codex, Antigravity, OpenCode and Copilot.")
        last = next((j.get("agent") for j in self._jobs().values() if j.get("agent") in here), None)
        return last or here[0]

    @staticmethod
    def place(given: str) -> Path:
        full = computer.locate(given).resolve()
        if not full.is_dir():
            full = full.parent
        root = next((p for p in (full, *full.parents) if (p / ".git").exists()), None)
        if not root:
            raise ActionError("That folder isn't a Git project, so its changes couldn't be undone. Pick one that is.")
        if computer.is_private(root) or root == HOME or not root.is_relative_to(HOME):
            raise ActionError("Give one project's folder, and not a whole part of the Mac.")
        return root

    async def _git(self) -> str:
        if self._real and os.access(self._real, os.X_OK):
            return self._real
        self._real = None
        with contextlib.suppress(OSError, TimeoutError):
            run = await asyncio.create_subprocess_exec("/usr/bin/xcrun", "--find", "git", stdin=asyncio.subprocess.DEVNULL, stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.DEVNULL)
            try:
                async with asyncio.timeout(20):
                    found = os.fsdecode((await run.communicate())[0]).strip()
                if run.returncode == 0 and found.startswith("/"):
                    self._real = found
            finally:
                with contextlib.suppress(ProcessLookupError):
                    run.kill()
        return self._real or "/usr/bin/git"

    async def _changes(self, folder: Path) -> dict[str, Any] | None:
        if WINDOWS:
            try:
                out = await asyncio.to_thread(handover.git, folder, "status", "--porcelain=v1", "-z", "--no-renames", "--untracked-files=all", "--ignore-submodules=dirty")
            except (ActionError, OSError, subprocess.SubprocessError):
                return None
            return {name: None for part in out.decode("utf-8", "surrogateescape").split("\0") if (name := part[3:])}
        git = [*quiet_wall(), await self._git(), "--no-optional-locks", "-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null", "-c", "filter.lfs.process=", "-c", "filter.lfs.clean=cat", "-c", "filter.lfs.required=false", "-C", str(folder), "status"]
        run = await asyncio.create_subprocess_exec(
            *git, "--porcelain=v1", "-z", "--no-renames", "--untracked-files=all",
            stdin=asyncio.subprocess.DEVNULL, stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.DEVNULL, start_new_session=True)
        out = None
        try:
            async with asyncio.timeout(20):
                out = (await run.communicate())[0]
        except TimeoutError:
            pass
        finally:
            with contextlib.suppress(ProcessLookupError, PermissionError):
                os.killpg(run.pid, signal.SIGKILL)
        if out is None or run.returncode:
            return None
        return await asyncio.to_thread(lambda: {name: _mark(folder / name) for part in os.fsdecode(out).split("\0") if (name := part[3:])})

    async def propose(self, agent: str, folder: str, task: str, more: str = "") -> str:
        if not task.strip():
            raise ActionError("Say what it should do.")
        before = self.find(more) if more.strip() else None
        agent = before[1]["agent"] if before else self.which(agent)
        self.program(agent)
        where = Path(before[1]["folder"]) if before else self.place(folder)
        if before and not (where / ".git").exists():
            raise ActionError("That project isn't there any more.")
        self._room(where)
        if (now := await self._changes(where)) is None:
            raise ActionError("Git couldn't read that project, so its changes couldn't be followed.")
        loose, name, talk = len(now), AGENTS[agent], its_talk()
        shown = spelled({"task": task, "project": str(where)})
        if shown is None:
            raise ActionError("That's too long to show the user first. Make the task shorter.")
        if WINDOWS:
            about = "It gets a copy of the project without the files Git ignores, and can use the internet. What it changes is put into your project when it's done. " + (
                "It runs commands in the copy by itself." if agent == "codex" else "It asks you before commands that could change something, unless you once told it to always allow them.") + (
                " It gets your GitHub sign-in from gh." if agent == "copilot" else "")
        else:
            about = "It changes files and runs commands there by itself, without internet." if agent == "codex" else "It changes files there by itself. It asks you before commands that could change something, unless you once told it to always allow them."
        shown += "\n\n" + about + (
            f"\n{loose} file{'s have' if loose != 1 else ' has'} changes that aren't committed yet." if loose else "")

        async def go(_: dict) -> str:
            self._room(where)
            id_ = f"code-{uuid.uuid4().hex[:12]}"
            self._note(id_, agent=agent, folder=str(where), task=task, title=f"{name} in {where.name}"[:80], at=time.time(), session=before[1].get("session", "") if before else "", status="working",
                       **({"talk": talk} if talk is not None else {}))
            self._run(id_)
            return f"{name} has started on it. You'll be told when it's done."

        await self._approvals.propose("tool", {"app": name, "action": f"Work on {where.name}"[:80], "details": shown}, go, about=f"code {where}", needs="shell", begins=True)
        return name

    def _room(self, where: Path) -> None:
        if len(self._going) >= AT_ONCE:
            raise ActionError("A coding job is running already. Stop it, or wait for it." if AT_ONCE == 1 else "Two coding jobs are running already. Stop one, or wait for it.")
        jobs = self._jobs()
        if any(jobs.get(i, {}).get("folder") == str(where) for i in self._going):
            raise ActionError("One is already working in that project.")

    def _run(self, id_: str) -> None:
        job = self._jobs()[id_]
        with within(Place(job["talk"]) if "talk" in job else None):
            task = self._going[id_] = asyncio.create_task(self._work(id_, job))
        task.add_done_callback(lambda _: (self._going.pop(id_, None), self._stopped.discard(id_), self._one.pop(id_, None), self._spoke.pop(id_, None)))

    def _command(self, job: dict, box: Path) -> tuple[list[str], dict[str, str]]:
        agent, folder = job["agent"], Path(job["folder"])
        program = self.program(agent)
        if WINDOWS:
            return self._command_here(agent, program, box, job)
        env = {k: v for k, v in os.environ.items() if k in ("HOME", "USER", "LOGNAME", "LANG", "SHELL")} | {"PATH": path(), "TMPDIR": f"{box}/", "NO_COLOR": "1"} | {k: str(box / v) for k, v in STORES.items()} | {"GOFLAGS": "-modcacherw"}
        if agent == "codex":
            again = ["resume", job["session"]] if job.get("session") else []
            return [program, "exec", "--json", "--color", "never", "--ignore-rules", "-c", 'approval_policy="never"', "-c", 'default_permissions="eevee"', "-c", f"permissions.eevee={codex_profile()}", "-C", str(folder), *again, "-"], env
        if agent == "opencode":
            env["OPENCODE_CONFIG_CONTENT"] = json.dumps({"snapshots": False, "permissions": ASKS, "agents": {a: {"permissions": ASKS} for a in ("build", "general", "explore")}})
        args = {"agy": ["acp"], "opencode": ["acp"], "copilot": ["--acp", "--no-auto-update", "--disable-builtin-mcps", "--deny-tool", "shell(git push)", "--deny-tool", "shell(git commit)"]}[agent]
        return [*wall(agent, folder, box), program, *args], env

    def _command_here(self, agent: str, program: str, work: Path, job: dict) -> tuple[list[str], dict[str, str]]:
        temp = self._shop.box / "temp"
        env = environment(self._shop.box, HOME, path()) | {k: str(temp / v) for k, v in STORES.items()} | {"NUGET_PACKAGES": str(temp / "nuget"), "DOTNET_CLI_HOME": str(temp / "dotnet"), "GOFLAGS": "-modcacherw"}
        args = {"agy": ["acp"], "opencode": ["acp"], "copilot": ["--acp", "--no-auto-update", "--disable-builtin-mcps", "--deny-tool", "shell(git push)", "--deny-tool", "shell(git commit)"]}.get(agent)
        if args is None:
            args = ["exec", "--json", "--color", "never", "--ignore-rules", "-c", 'approval_policy="never"', "-c", 'sandbox_mode="danger-full-access"', "-C", str(work), *(["resume", job["session"]] if job.get("session") else []), "-"]
        if agent == "opencode":
            env["OPENCODE_CONFIG_CONTENT"] = json.dumps({"snapshots": False, "permissions": ASKS, "agents": {a: {"permissions": ASKS} for a in ("build", "general", "explore")}})
        return self._shop.command([*straight(program), *args]), env

    async def _show(self, id_: str, job: dict, **data: Any) -> None:
        await self._hub.card(id_, "task", **{"title": job["title"], "status": "working", "step": "Starting", "helpers": [], "documents": [], **data})

    async def _work(self, id_: str, job: dict) -> None:
        words, wrong, closing = "", "", False
        process = kin = before = None
        folder = Path(job["folder"])
        box = here = self._shop.work(folder) if WINDOWS else Path(tempfile.mkdtemp(prefix="eevee-code-")).resolve()
        if WINDOWS and job["agent"] not in TALKS:
            job = {**job, "session": ""}
        try:
            await self._show(id_, job)
            command, env = self._command(job, box)
            if WINDOWS:
                await self._show(id_, job, step="Copying the project for it")
                await self._shop.open(job["agent"], folder, env["PATH"])
                before = {}
                if job["agent"] == "copilot" and (token := await gh_token()):
                    env["COPILOT_GITHUB_TOKEN"] = token
            else:
                before, here = await self._changes(folder), folder
            process = await asyncio.create_subprocess_exec(*command, cwd=here, env=env, stdin=asyncio.subprocess.PIPE, stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.DEVNULL, limit=LINE, **_OWN_GROUP)
            kin = (Alone if WINDOWS else Kin)(process, box)
            async with asyncio.timeout(LONGEST):
                words = await (self._codex(id_, job, process) if job["agent"] == "codex" else self._acp(id_, job, process, here))
        except asyncio.CancelledError:
            closing = id_ not in self._stopped
            wrong = "Stopped. Your project is as it was." if WINDOWS else "Stopped. What it had changed is still there."
        except TimeoutError:
            wrong = "It took longer than an hour, so it was stopped."
        except (Broken, ActionError) as e:
            wrong = f"{AGENTS[job['agent']]} isn't signed in. Run “{LOGIN[job['agent']]}” in Terminal once." if str(e) == "SIGN IN" else str(e)
        except Exception:
            logger.exception("a coding agent failed")
            wrong = "It couldn't be started."
        await _surely(self._finish(id_, job, process, kin, box, before, words, wrong, closing))

    async def _finish(self, id_: str, job: dict, process: Any, kin: Kin | None, box: Path, before: dict | None, words: str, wrong: str, closing: bool) -> None:
        folder = Path(job["folder"])
        try:
            if kin:
                await kin.end()
        except Exception:
            logger.exception("a coding agent wouldn't end")
        if WINDOWS:
            count, list_ = await self._taken(id_, job, folder, bool(kin) and id_ not in self._stopped and not closing)
        else:
            await asyncio.to_thread(_clear, box)
        if closing:
            return
        if WINDOWS and id_ in self._stopped and id_ not in self._put and not wrong:
            wrong = "Stopped. Your project is as it was."
        words, wrong = whole(words).strip()[:SAID], whole(wrong)[:600]
        if not WINDOWS:
            count, list_ = await self._differs(folder, before)
        summary = redact(wrong or words.split("\n\n")[0] or "Done.")[:600]
        try:
            self._note(id_, status="failed" if wrong else "done", putting=False)
        except OSError:
            logger.exception("a coding job couldn't be written down")
        await self._show(id_, job, status="failed" if wrong else "done", step="", summary=summary, body=(redact(words)[:8000] + list_).strip())
        if id_ not in self._stopped:
            await self._done(job["title"], f"{'It failed: ' if wrong else ''}{summary}{count}")

    async def _taken(self, id_: str, job: dict, folder: Path, take: bool) -> tuple[str, str]:
        back, count, aside = None, "", HOME / "Eevee" / "Coding" / id_

        def begins() -> bool:
            if id_ in self._stopped:
                return False
            self._put.add(id_)
            self._note(id_, putting=True)
            return True

        try:
            if take:
                await self._show(id_, job, step="Putting its changes into your project")
                back = await self._shop.back(folder, aside, begins)
        except Exception:
            logger.exception("what a coding agent changed couldn't be taken over")
            count = " Eevee couldn't take its changes over."
            with contextlib.suppress(Exception):
                if (await self._shop.rescue(folder, aside)).aside:
                    count += f" They're kept in ~/Eevee/Coding/{id_}."
        try:
            await self._shop.close(job["agent"], folder)
        except Exception:
            logger.exception("a coding agent's copy couldn't be cleared away")
        if back is None:
            return count, ""
        if back.left:
            some = [f"- `{_named(n)}`: {why}" for n, why in list(back.left.items())[:20]] + ([f"- and {len(back.left) - 20} more"] if len(back.left) > 20 else [])
            count = " One thing it did wasn't taken over, and the card says why." if len(back.left) == 1 else f" {len(back.left)} things it did weren't taken over, and the card says why."
            left = "\n\n**Not taken over**\n" + "\n".join(some) + (f"\n\nIts versions are in `~/Eevee/Coding/{id_}`." if back.aside else "")
        else:
            left = ""
        if back.before:
            left += f"\n\nWhat you hadn't committed in the files it changed is kept in `~/Eevee/Coding/{id_}/before`."
        if self._shop.hidden:
            left += "\n\n**It didn't get**\n" + "\n".join(f"- `{_named(n)}`" for n in self._shop.hidden[:10]) + (f"\n- and {len(self._shop.hidden) - 10} more" if len(self._shop.hidden) > 10 else "")
        said, list_ = _listed(back.changed)
        return said + count, list_ + left

    async def _differs(self, folder: Path, before: dict | None) -> tuple[str, str]:
        after = None
        if before is not None:
            try:
                after = await self._changes(folder)
            except Exception:
                logger.exception("what a coding agent changed couldn't be read")
        if after is None:
            return " Eevee couldn't check which files changed.", "\n\nGit couldn't say which files changed."
        gone = {c: _mark(folder / c) for c in before.keys() - after.keys()}
        return _listed(sorted(c for c in before.keys() | after.keys() if before.get(c, "") != (after | gone)[c]))

    async def _codex(self, id_: str, job: dict, process: Any) -> str:
        words = wrong = ""
        with contextlib.suppress(ConnectionError, OSError):
            process.stdin.write((RULES + job["task"]).encode())
            await process.stdin.drain()
        process.stdin.close()
        async for line in process.stdout:
            try:
                event = json.loads(line)
            except ValueError:
                continue
            what, text = codex_said(event) if isinstance(event, dict) else ("", "")
            if what == "session" and text:
                self._note(id_, session=text[:100])
            elif what == "words" and text.strip():
                words, wrong = text, ""
            elif what == "failed":
                wrong = text
            elif what == "step":
                await self._show(id_, job, step=text[:80])
        code = await process.wait()
        if wrong or code:
            raise Broken("SIGN IN" if re.search(r"\b401\b|log ?in|sign ?in|unauthori[sz]ed", wrong, re.IGNORECASE) else wrong[:400] or "It stopped before it was done.")
        return words

    async def _acp(self, id_: str, job: dict, process: Any, folder: Path) -> str:
        calls, words = {}, []
        step = {"said": ""}

        async def heard(params: dict) -> None:
            update = params.get("update") if isinstance(params.get("update"), dict) else {}
            match update.get("sessionUpdate"):
                case "agent_message_chunk":
                    content = update.get("content")
                    if isinstance(content, dict) and isinstance(content.get("text"), str) and sum(map(len, words)) < SAID:
                        words.append(content["text"][:SAID])
                case "tool_call" | "tool_call_update":
                    one = str(update.get("toolCallId"))
                    calls[one] = {**calls.get(one, {}), **{k: v for k, v in update.items() if v is not None and k != "sessionUpdate"}}
                    words.clear()
                    kind = calls[one].get("kind")
                    names = ", ".join(p.name for p in places(calls[one], folder)[:2])
                    line = {"edit": f"Changing {names or 'files'}", "read": f"Reading {names or 'the code'}", "search": "Looking through the code", "execute": "Running a command", "fetch": "Looking something up"}.get(str(kind), "Thinking")
                    if line != step["said"]:
                        step["said"] = line
                        await self._show(id_, job, step=line[:80])

        async def asked(params: dict) -> dict:
            call = params.get("toolCall") if isinstance(params.get("toolCall"), dict) else {}
            call = {**calls.get(str(call.get("toolCallId")), {}), **{k: v for k, v in call.items() if v is not None}}
            options = params.get("options") if isinstance(params.get("options"), list) else []
            ways = {str(o.get("kind")): o.get("optionId") for o in options if isinstance(o, dict)}
            verdict = judged(call, folder, Path(job["folder"]) if WINDOWS else None)
            well = verdict == "yes" or verdict == "ask" and await self._let(id_, job, call)
            if (pick := ways.get("allow_once" if well else "reject_once")) is None:
                return {"outcome": {"outcome": "cancelled"}}
            return {"outcome": {"outcome": "selected", "optionId": pick}}

        talk = Talk(process, asked, heard)
        session = ""
        try:
            try:
                async with asyncio.timeout(STARTING):
                    first = await talk.call("initialize", protocolVersion=1, clientCapabilities={"fs": {"readTextFile": False, "writeTextFile": False}, "terminal": False}, clientInfo={"name": "eevee", "title": "Eevee", "version": "1"})
                    can = first.get("agentCapabilities") if isinstance(first.get("agentCapabilities"), dict) else {}
                    session, begun = job.get("session") or "", {}
                    if session:
                        way = "session/resume" if "resume" in (can.get("sessionCapabilities") or {}) else "session/load" if can.get("loadSession") else ""
                        if not way:
                            raise Broken("It can't go on with an earlier job. Start a new one.")
                        begun = await talk.call(way, sessionId=session, cwd=str(folder), mcpServers=[])
                    else:
                        begun = await talk.call("session/new", cwd=str(folder), mcpServers=[])
                        session = str(begun.get("sessionId") or "")
                    if not session:
                        raise Broken("It didn't start.")
                    await self._calm(talk, job["agent"], session, begun)
            except TimeoutError as e:
                raise Broken("It didn't start in time.") from e
            self._note(id_, session=session[:200])
            words.clear()
            try:
                ended = await talk.call("session/prompt", sessionId=session, prompt=[{"type": "text", "text": RULES + job["task"]}])
            except asyncio.CancelledError:
                await asyncio.shield(talk.tell("session/cancel", sessionId=session))
                raise
            if (why := ended.get("stopReason")) not in ("end_turn", None):
                raise Broken({"refusal": "It refused to do that.", "max_tokens": "It ran out of room before it was done.", "max_turn_requests": "It took too many steps and stopped.", "cancelled": "It was stopped."}.get(why, "It stopped before it was done."))
            return "".join(words)
        finally:
            await talk.close()

    @staticmethod
    async def _calm(talk: Talk, agent: str, session: str, begun: dict) -> None:
        modes, want = begun.get("modes"), CALM.get(agent)
        if want and isinstance(modes, dict) and modes.get("currentModeId") != want:
            await talk.call("session/set_mode", sessionId=session, modeId=want)
        for o in begun.get("configOptions") or []:
            if isinstance(o, dict) and o.get("category") == "permissions" and o.get("currentValue") not in (None, "off"):
                await talk.call("session/set_config_option", sessionId=session, configId=o.get("id"), value="off")

    async def _let(self, id_: str, job: dict, call: dict) -> bool:
        answer: asyncio.Future[bool] = asyncio.get_running_loop().create_future()

        def settle(yes: bool) -> None:
            if not answer.done():
                answer.set_result(yes)

        async def yes(_: dict) -> None:
            settle(True)

        if (details := told(call)) is None:
            return False
        what = {"execute": "Run a command", "fetch": "Look something up", "delete": "Delete a file", "move": "Move a file", "read": "Read a file", "edit": "Change a file"}.get(str(call.get("kind")), "Do one step")
        name = AGENTS[job["agent"]]
        async with self._one.setdefault(id_, asyncio.Lock()):
            card = await self._approvals.propose("tool", {"app": name, "action": f"{what} in {Path(job['folder']).name}"[:80], "details": details}, yes, refused=lambda: settle(False), needs="shell", by_hand=True)
            try:
                await self._show(id_, job, step="Waiting for your yes")
                if self._asks and time.monotonic() - self._spoke.get(id_, -ALOUD) >= ALOUD:
                    self._spoke[id_] = time.monotonic()
                    await self._asks(f"{name} wants to do something in {Path(job['folder']).name}: {what.lower()}.")
                async with asyncio.timeout(ANSWERING):
                    return await answer
            except TimeoutError:
                return False
            finally:
                await self._approvals.reject(card)

    async def cancel(self, id_: str) -> None:
        if not (task := self._going.get(id_)):
            return
        if id_ not in self._stopped:
            self._stopped.add(id_)
            task.cancel()
        await asyncio.wait([task], timeout=150 if WINDOWS else 40)
        if (job := self._jobs().get(id_)) and job.get("status") == "working" and task.done():
            self._note(id_, status="failed")
            await self._show(id_, job, status="failed", step="", summary="Stopped.", body="")

    async def close(self) -> None:
        going = list(self._going.values())
        for task in going:
            task.cancel()
        await asyncio.gather(*going, return_exceptions=True)

    def titles(self) -> list[str]:
        jobs = self._jobs()
        return [jobs.get(i, {}).get("title", "") for i in self._going]

    def shown(self) -> list[dict]:
        return [{"agent": AGENTS.get(j.get("agent", ""), ""), "project": Path(j.get("folder", "")).name, "task": j.get("task", "")[:200],
                 "state": "working" if i in self._going else j.get("status") if j.get("status") != "working" else "stopped when Eevee closed, while its changes were being put in, so some may be there" if j.get("putting") else "stopped when Eevee closed"} for i, j in list(self._jobs().items())[:8]]

    def find(self, which: str) -> tuple[str, dict]:
        want = which.strip().casefold()
        jobs = [(i, j) for i, j in self._jobs().items() if j.get("agent") in AGENTS and (want == "last" or want in f"{j.get('title', '')} {j.get('folder', '')} {j.get('task', '')}".casefold())]
        if not jobs:
            raise ActionError("There's no coding job like that.")
        return jobs[0]

    async def stop(self, which: str) -> str:
        jobs = self._jobs()
        going = [i for i in self._going if which.strip().casefold() in ("", "last", "all") or which.strip().casefold() in f"{jobs[i].get('title', '')} {jobs[i].get('task', '')}".casefold()]
        if not going:
            raise ActionError("No coding agent is working on that.")
        for i in going if which.strip().casefold() == "all" else going[-1:]:
            await self.cancel(i)
        if WINDOWS and any(i in self._put for i in (going if which.strip().casefold() == "all" else going[-1:])):
            return "It was already done, so its changes are in the project. The card lists them."
        return "Stopped. The project is as it was." if WINDOWS else "Stopped. What it had changed is still there."
