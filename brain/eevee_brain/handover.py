import contextlib
import hashlib
import os
import re
import shutil
import stat
import subprocess
import tempfile
from collections.abc import Callable
from dataclasses import dataclass, field
from pathlib import Path

from . import computer
from .approvals import ActionError
from .here import WINDOWS

MOST = 2_000_000_000
MANY = 100_000
NEW = 5_000
BIG = 100_000_000
HISTORY = 500_000_000
LATE = 120
FEW = 20
QUIET = ("-c", "core.fsmonitor=false", "-c", f"core.hooksPath={os.devnull if not WINDOWS else 'NUL'}", "-c", "protocol.allow=never", "-c", "core.untrackedCache=false")
LONE = {"GIT_NO_LAZY_FETCH": "1", "GIT_TERMINAL_PROMPT": "0", "GIT_OPTIONAL_LOCKS": "0"}
PILE = 1_000
CODE = {".py", ".pyi", ".js", ".jsx", ".mjs", ".cjs", ".ts", ".tsx", ".mts", ".cts", ".vue", ".svelte", ".go", ".rs", ".cs", ".java", ".kt", ".kts", ".swift", ".rb", ".php", ".c", ".h", ".cc", ".cpp", ".hpp", ".m", ".mm", ".scala", ".dart", ".ex", ".exs", ".lua", ".css", ".scss", ".html"}
POINTER = b"version https://git-lfs.github.com/spec/"
_LEADS = re.compile(rb"\s*(?:ref:|[0-9a-f]{40})", re.IGNORECASE)
_ODD = re.compile(r'[\x00-\x1f<>:"|?*\\]|[. ]$')
_TAKEN = re.compile(r"(?:con|prn|aux|nul|com[0-9¹²³]|lpt[0-9¹²³]|conin\$|conout\$)(?:\..*)?", re.IGNORECASE)
_HIDDEN = {"creationflags": 0x08000000} if WINDOWS else {}


@dataclass
class Out:
    kept: dict[str, str] = field(default_factory=dict)
    dirty: set[str] = field(default_factory=set)
    hidden: list[str] = field(default_factory=list)


@dataclass
class Back:
    changed: list[str] = field(default_factory=list)
    left: dict[str, str] = field(default_factory=dict)
    aside: Path | None = None
    before: Path | None = None


def git(folder: Path, *what: str, feed: bytes | None = None, quiet: bool = True) -> bytes:
    run = subprocess.run(["git", "--no-optional-locks", *(calm(folder) if quiet else QUIET), "-C", str(folder), *what], capture_output=True, input=feed, timeout=LATE, env={**os.environ, **LONE}, check=False,
                         **({} if feed is not None else {"stdin": subprocess.DEVNULL}), **_HIDDEN)
    if run.returncode not in (0, 1) or run.returncode and what[0] != "check-ignore":
        raise ActionError("Git couldn't read that project, so its changes couldn't be followed.")
    return run.stdout


def calm(folder: Path) -> list[str]:
    run = subprocess.run(["git", *QUIET, "-C", str(folder), "config", "--name-only", "--list", "-z"], capture_output=True, timeout=LATE, stdin=subprocess.DEVNULL, env={**os.environ, **LONE}, check=False, **_HIDDEN)
    how = list(QUIET)
    for name in {n.rpartition(".")[0] for n in run.stdout.decode("utf-8", "replace").split("\0") if n.startswith("filter.") and n.count(".") > 1}:
        if "=" in name or "\n" in name:
            raise ActionError("Git couldn't read that project, so its changes couldn't be followed.")
        how += ["-c", f"{name}.clean=", "-c", f"{name}.process=", "-c", f"{name}.smudge=", "-c", f"{name}.required=false"]
    return how


def _names(out: bytes) -> list[str]:
    return [n for n in out.decode("utf-8", "surrogateescape").split("\0") if n]


def _plain(info: os.stat_result) -> bool:
    if stat.S_ISLNK(info.st_mode):
        return False
    tag = getattr(info, "st_reparse_tag", 0)
    return not getattr(info, "st_file_attributes", 0) & 0x400 or bool(tag) and not tag & 0x20000000


def _gits(part: str) -> bool:
    low = part.rstrip(". ").casefold()
    return low == ".git" or low.startswith("git~")


def fine(name: str) -> bool:
    parts = name.split("/")
    try:
        name.encode()
    except UnicodeEncodeError:
        return False
    return bool(name) and len(name) < 1000 and not name.startswith("/") and all(p and p not in (".", "..") and not _ODD.search(p) and not _TAKEN.fullmatch(p) and not _gits(p) for p in parts)


def hidden(name: str) -> bool:
    last = name.rsplit("/", 1)[-1]
    return bool(computer._PRIVATE_NAMES.fullmatch(last)) and Path(last).suffix.lower() not in CODE | {".example", ".sample", ".template"}


def _print(path: Path) -> str:
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def _inside(root: Path, name: str) -> Path | None:
    at = root
    *above, last = name.split("/")
    for part in above:
        at /= part
        try:
            info = at.lstat()
        except FileNotFoundError:
            continue
        except OSError:
            return None
        if not stat.S_ISDIR(info.st_mode) or not _plain(info):
            return None
    return at / last


def _regular(path: Path) -> os.stat_result | None:
    try:
        info = path.lstat()
    except (OSError, ValueError):
        return None
    return info if stat.S_ISREG(info.st_mode) and _plain(info) else None


def copy_out(project: Path, work: Path, over: Callable[[], bool] = lambda: False) -> Out:
    tracked = _names(git(project, "ls-files", "-z", "--cached"))
    listed = [*tracked, *_names(git(project, "ls-files", "-z", "--others", "--exclude-standard"))]
    out, size = Out(), 0
    for name in dict.fromkeys(listed):
        if over():
            raise ActionError("It was stopped.")
        if name.endswith("/"):
            continue
        if hidden(name) or not fine(name):
            out.hidden.append(name)
            continue
        if (at := _inside(project, name)) is None or (info := _regular(at)) is None:
            continue
        size += info.st_size
        if size > MOST or len(out.kept) >= MANY:
            raise ActionError("That project is too large to hand to a coding agent. Files that Git ignores don't count.")
        to = work / name
        to.parent.mkdir(parents=True, exist_ok=True)
        try:
            shutil.copyfile(at, to, follow_symlinks=False)
        except OSError as e:
            raise ActionError(f"{name} couldn't be read, so the project wasn't handed over.") from e
        out.kept[name] = _print(to)
    changed = {n[3:] for n in _names(git(project, "status", "--porcelain=v1", "-z", "--no-renames", "--untracked-files=all", "--ignore-submodules=all"))}
    out.dirty = changed & out.kept.keys()
    for line in _names(git(project, "ls-files", "-v", "-z")):
        if (line[0] == "S" or line[0].islower()) and line[2:] in out.kept:
            out.dirty.add(line[2:])
    _history(project, work, over)
    return out


def _said(project: Path, key: str) -> str:
    run = subprocess.run(["git", *QUIET, "-C", str(project), "config", "--get", key], capture_output=True, timeout=LATE, stdin=subprocess.DEVNULL, env={**os.environ, **LONE}, check=False, **_HIDDEN)
    said = run.stdout.decode("utf-8", "replace").strip()
    return said if re.fullmatch(r"[a-z0-9]{1,12}", said) else ""


def _in_git(project: Path, name: str) -> Path:
    return project / git(project, "rev-parse", "--git-path", name).decode("utf-8", "surrogateescape").strip()


def _history(project: Path, work: Path, over: Callable[[], bool]) -> None:
    shape = "".join(f"\t{k} = {v}\n" for k in ("autocrlf", "eol", "symlinks", "ignorecase") if (v := _said(project, f"core.{k}")))
    kind = "sha256" if _said(project, "extensions.objectformat") == "sha256" else "sha1"
    git(work.parent, "init", "-q", f"--object-format={kind}", str(work), quiet=False)
    with (work / ".git/config").open("a") as f:
        f.write(f"[core]\n{shape}" if shape else "")
    with contextlib.suppress(OSError, ActionError):
        if _regular(at := _in_git(project, "info/exclude")):
            (work / ".git/info").mkdir(exist_ok=True)
            shutil.copyfile(at, work / ".git/info/exclude")
    try:
        newest = git(project, "rev-parse", "--verify", "-q", "HEAD^{commit}").decode().strip()
        size = git(project, "rev-list", "--objects", "--disk-usage", "HEAD").strip()
        if over() or int(size or 0) > HISTORY or any(hidden(line.partition(b" ")[2].decode("utf-8", "surrogateescape")) for line in git(project, "rev-list", "--objects", "--filter=object:type=blob", "HEAD").splitlines()):
            return
        pack = git(project, "pack-objects", "--revs", "--stdout", "-q", feed=b"HEAD\n")
        if over():
            return
        git(work, "index-pack", "--stdin", feed=pack, quiet=False)
        if _regular(at := _in_git(project, "shallow")):
            shutil.copyfile(at, work / ".git/shallow")
        if branch := git(project, "branch", "--show-current").decode("utf-8", "surrogateescape").strip():
            git(work, "symbolic-ref", "HEAD", f"refs/heads/{branch}", quiet=False)
        git(work, "update-ref", "HEAD", newest, quiet=False)
        git(work, "read-tree", "HEAD", quiet=False)
    except (ActionError, OSError, ValueError, subprocess.SubprocessError):
        return


def _below(root: Path):
    stack = [str(root)]
    while stack:
        with os.scandir(stack.pop()) as found:
            for e in found:
                info = e.stat(follow_symlinks=False)
                if not _plain(info):
                    continue
                if stat.S_ISDIR(info.st_mode):
                    stack.append(e.path)
                elif stat.S_ISREG(info.st_mode):
                    yield e


def _found(work: Path) -> tuple[list[str], bool]:
    names, whole, stack = [], True, [""]
    while stack:
        here = stack.pop()
        try:
            with os.scandir(work / here) as found:
                entries = list(found)
        except OSError:
            whole = False
            continue
        for e in entries:
            name = f"{here}/{e.name}" if here else e.name
            try:
                info = e.stat(follow_symlinks=False)
            except OSError:
                whole = False
                continue
            if _gits(e.name) or not _plain(info):
                continue
            if stat.S_ISDIR(info.st_mode):
                stack.append(name)
            elif stat.S_ISREG(info.st_mode):
                names.append(name)
            if len(names) > MANY * 5:
                return names, False
    return names, whole


def _ignored(project: Path, work: Path, every: list[str], new: list[str], room: Path) -> set[str]:
    if not new:
        return set()
    with tempfile.TemporaryDirectory(dir=room, ignore_cleanup_errors=True) as made:
        rules = Path(made)
        git(rules.parent, "init", "-q", str(rules), quiet=False)
        for name in every:
            if name.rsplit("/", 1)[-1] == ".gitignore" and fine(name) and (info := _regular(work / name)) and info.st_size < 1_000_000:
                (rules / name).parent.mkdir(parents=True, exist_ok=True)
                with contextlib.suppress(OSError):
                    shutil.copyfile(work / name, rules / name, follow_symlinks=False)
        (rules / ".git/info").mkdir(parents=True, exist_ok=True)
        if _regular(at := _in_git(project, "info/exclude")):
            shutil.copyfile(at, rules / ".git/info/exclude")
        fed = b"\0".join(n.encode("utf-8", "surrogateescape") for n in new) + b"\0"
        return set(_names(git(rules, "check-ignore", "--no-index", "-z", "--stdin", feed=fed, quiet=False)))


def _leads(project: Path, work: Path, name: str, data: bytes) -> bool:
    above, _, last = name.rpartition("/")
    low = last.casefold()
    if low == "config":
        return any(n.casefold() == "head" for at in (project / above, work / above) if at.is_dir() for n in os.listdir(at))
    return low in ("commondir", "gitdir") or low == "head" and bool(_LEADS.match(data[:200]))


def _piles(new: list[str], kept: dict[str, str]) -> dict[str, list[str]]:
    known, piles = {""}, {}
    for name in kept:
        while (name := name.rpartition("/")[0]) and name not in known:
            known.add(name)
    for name in new:
        parts = name.split("/")
        root = next((r for i in range(1, len(parts)) if (r := "/".join(parts[:i])) not in known), None)
        if root:
            piles.setdefault(root, []).append(name)
    return {k: v for k, v in piles.items() if len(v) > PILE}


def _loose(name: str, folders: set[str]) -> bool:
    above, _, last = name.rpartition("/")
    return Path(last).suffix.lower() not in (".log", ".pyc", ".tmp") and last not in (".DS_Store", "Thumbs.db") and above in folders


def rescue(work: Path, out: Out, aside: Path) -> Back:
    back = Back()
    for name in _found(work)[0]:
        if len(back.left) >= NEW:
            break
        with contextlib.suppress(OSError, ValueError):
            if out.kept.get(name) != _print(work / name):
                _keep(work, name, aside, back, "it couldn't be put in")
    return back


def _keep(work: Path, name: str, aside: Path, back: Back, why: str) -> None:
    back.left[name] = why
    try:
        if not fine(name) or _regular(work / name) is None:
            return
        (aside / name).parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(work / name, aside / name, follow_symlinks=False)
        back.aside = aside
    except OSError:
        back.left[name] = f"{why}, and the agent's version couldn't be kept"


def bring_back(project: Path, work: Path, out: Out, aside: Path, room: Path, recycle: Callable[[Path], None] = Path.unlink) -> Back:
    back, kept = Back(), out.kept
    every, whole = _found(work)
    there = set(every)
    low = {k.lower(): k for k in kept if k not in there}
    known = {n: n if n in kept else low[n.lower()] for n in every if n in kept or n.lower() in low}
    new = [n for n in every if n not in known]
    ignored = _ignored(project, work, every, [n for n in new if fine(n)], room)
    folders = {k.rpartition("/")[0] for k in kept} | {""}
    for name in [n for n in new if n in ignored and _loose(n, folders)][:FEW]:
        _keep(work, name, aside, back, "Git ignores it")
    new = [n for n in new if n not in ignored]
    for root, names in _piles(new, kept).items():
        back.left[f"{root}/"] = f"it holds {len(names)} new files, so it looks like something that was installed"
        new = [n for n in new if not n.startswith(f"{root}/")]
    if len(new) > NEW:
        for name in new:
            _keep(work, name, aside, back, "there were too many new files")
        new = []
    gone = [k for k in kept if k not in known.values()]
    if gone and (not whole or len(gone) > FEW and len(gone) * 2 > len(kept)):
        back.left["deleted files"] = f"{len(gone)} of them stay in your project, to be safe" if whole else "not all of its files could be read"
        gone = []
    for name in gone:
        try:
            _gone(project, work, name, kept[name], back, recycle)
        except (OSError, ValueError):
            back.left[name] = "it couldn't be deleted"
    fresh = set(new)
    for name in sorted(every):
        if name not in known and name not in fresh:
            continue
        try:
            _one(project, work, name, known.get(name), out, aside, back)
        except (OSError, ValueError):
            _keep(work, name, aside, back, "it couldn't be written")
    back.changed.sort()
    return back


def _gone(project: Path, work: Path, name: str, was: str, back: Back, recycle: Callable[[Path], None]) -> None:
    if os.path.lexists(work / name) and not (work / name).is_dir():
        back.left[name] = "it became a link, so yours stays"
        return
    at = _inside(project, name)
    if at is None or _regular(at) is None:
        return
    if _print(at) != was:
        back.left[name] = "you changed it meanwhile, so it wasn't deleted"
        return
    recycle(at)
    back.changed.append(name)


def _one(project: Path, work: Path, name: str, old: str | None, out: Out, aside: Path, back: Back) -> None:
    if not fine(name) or old is None and hidden(name):
        _keep(work, name, aside, back, "a file with that name isn't taken over")
        return
    info = _regular(work / name)
    if info is None:
        return
    if info.st_size > BIG:
        if old is None or _print(work / name) != out.kept[old]:
            _keep(work, name, aside, back, "it's too large")
        return
    try:
        data = (work / name).read_bytes()
    except OSError:
        back.left[name] = "it couldn't be read"
        return
    now, was = hashlib.sha256(data).hexdigest(), out.kept.get(old or "")
    if now == was:
        if old != name:
            back.left[name] = f"only its name changed, from {old}"
        return
    if _leads(project, work, name, data):
        back.left[name] = "a file like that could start a hidden Git project"
        return
    at = _inside(project, old or name)
    there = _regular(at) if at else None
    if at is None or there is None and os.path.lexists(at) or (_print(at) if there else None) not in (was, now):
        _keep(work, name, aside, back, "it changed in your project meanwhile")
        return
    if there and data.startswith(POINTER) and not at.read_bytes()[:len(POINTER)] == POINTER:
        back.left[name] = "the agent had only Git LFS's note in place of it, so yours stays"
        return
    at.parent.mkdir(parents=True, exist_ok=True)
    handle, made = tempfile.mkstemp(prefix=".eevee-", dir=at.parent)
    try:
        with os.fdopen(handle, "wb") as f:
            f.write(data)
        os.chmod(made, stat.S_IMODE(there.st_mode) if there else 0o644)
        if there and (old or name) in out.dirty:
            (aside / "before" / name).parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(at, aside / "before" / name, follow_symlinks=False)
            back.before = aside / "before"
        last = _regular(at)
        if (last is None) != (there is None) or last and there and (last.st_mtime_ns, last.st_size) != (there.st_mtime_ns, there.st_size):
            _keep(work, name, aside, back, "it changed in your project meanwhile")
            return
        os.replace(made, at)
        back.changed.append(old or name)
    finally:
        with contextlib.suppress(OSError):
            if os.path.lexists(made):
                os.chmod(made, 0o600)
                os.unlink(made)
