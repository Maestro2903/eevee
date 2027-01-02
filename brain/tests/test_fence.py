import asyncio
import json
import os
import subprocess
import shutil
import sys
import tempfile
import time
from pathlib import Path

import pytest

from eevee_brain import coders, computer, fence, workshop
from eevee_brain.approvals import ActionError, Approvals
from eevee_brain.coders import Coders
from eevee_brain.here import WINDOWS
from eevee_brain.hub import Hub
from eevee_brain.server import FROM_PHONE

FAKE = Path(__file__).with_name("coder.py")
pc = pytest.mark.skipif(not WINDOWS, reason="the account is made by Windows")

TRIES = """
import ctypes, json, os, subprocess, sys
home, outside, parent = sys.argv[1], sys.argv[2], os.getppid()
def may(what):
    try:
        what()
        return True
    except OSError:
        return False
def write(path):
    with open(path, "a") as f:
        f.write("x")
k = ctypes.windll.kernel32
print(json.dumps({
    "reads": may(lambda: open(home + "/secret.txt").read()), "lists": may(lambda: os.listdir(home)), "writes": may(lambda: write(home + "/bad.txt")), "elsewhere": may(lambda: write(outside + "/other.txt")),
    "config": may(lambda: write(".git/config")), "moves": may(lambda: os.rename(".git", "git2")), "hook": may(lambda: write(".git/hooks/pre-commit")), "nested": may(lambda: write("inner/.git/config")), "project": may(lambda: os.rename(os.getcwd(), os.getcwd() + "2")),
    "parent": bool(k.OpenProcess(0x2A, 0, parent) or k.OpenProcess(0x40000, 0, parent)), "taskbar": bool(ctypes.windll.user32.FindWindowW("Shell_TrayWnd", None)),
    "works": may(lambda: write("made.txt")), "pipes": subprocess.run(["cmd", "/c", "echo piped"], capture_output=True, text=True).stdout.strip() == "piped",
    "later": subprocess.run(["schtasks", "/create", "/tn", "eevee-test", "/tr", "calc", "/sc", "once", "/st", "23:59", "/f"], capture_output=True).returncode == 0,
}))
"""


class Desk:
    def __init__(self, tmp, monkeypatch):
        self.home = (tmp / "home").resolve()
        self.project, self.out = self.home / "Projects" / "shop", tmp / "out"
        for p in (self.project, self.out, self.home / "tools", self.home / ".ssh"):
            p.mkdir(parents=True)
        (self.home / ".ssh" / "id").write_text("SECRET")
        (self.home / "secret.txt").write_text("SECRET")
        for what in (["init", "-q"], ["init", "-q", "inner"], ["-c", "user.name=x", "-c", "user.email=x@example.com", "commit", "-q", "--allow-empty", "-m", "first"]):
            subprocess.run(["git", "-C", self.project, *what], check=True)
        for a in coders.AGENTS:
            (self.home / "tools" / a).write_text(FAKE.read_text())
            (self.home / "tools" / f"{a}.cmd").write_text("")
        monkeypatch.setenv("USERPROFILE", str(self.home))
        monkeypatch.setattr(computer, "HOME", self.home)
        monkeypatch.setattr(coders, "HOME", self.home)
        monkeypatch.setattr(coders, "path", lambda: os.pathsep.join([str(self.home / "tools"), os.environ["PATH"]]))
        monkeypatch.setattr(coders, "straight", lambda p: [sys.executable, str(Path(p).with_suffix(""))])
        self.cards, self.told, self.hub = [], [], Hub()

        async def send(type_, **data):
            self.cards.append({"type": type_, **data})

        async def told(title, summary):
            self.told.append((title, summary))

        async def note(*_):
            pass

        self.hub.send = send
        self.approvals = Approvals(self.hub, note)
        self.c = Coders(self.hub, self.approvals, tmp / "data", told)

    async def until(self, check, secs=90):
        end = time.monotonic() + secs
        while time.monotonic() < end:
            if got := check():
                return got
            await asyncio.sleep(0.05)
        raise AssertionError(f"never happened: {self.cards[-4:]} {self.told}")

    def asks(self, word):
        return next((c for c in reversed(self.cards) if c.get("kind") == "approval" and c["data"]["status"] == "waiting" and word in json.dumps(c["data"]["fields"])), None)

    def last(self):
        return next((c["data"] for c in reversed(self.cards) if c.get("kind") == "task"), {"step": ""})


@pytest.fixture
def at_home():
    made = Path(tempfile.mkdtemp(prefix="eevee-test-", dir=Path.home()))
    yield made
    shutil.rmtree(made, onexc=workshop._again)


@pc
@pytest.mark.timeout(300)
async def test_the_wall_and_a_whole_job_on_windows(at_home, monkeypatch):
    desk = Desk(at_home, monkeypatch)
    with pytest.raises(ActionError, match="account of their own"):
        desk.c.which("codex")
    await desk.c.set_up(True)
    try:
        box = at_home / "box"
        box.mkdir()
        (script := desk.home / "tools" / "tries.py").write_text(TRIES)
        await desk.c._shop.open(desk.project, box, [], [], coders.path(), set())
        command = desk.c._shop.command([sys.executable, str(script), str(desk.home), str(desk.out)])
        ran = await asyncio.to_thread(subprocess.run, command, cwd=desk.project, env=workshop.environment(box, coders.path()), capture_output=True, text=True, timeout=90)
        facts = json.loads(ran.stdout or ran.stderr)
        assert {k for k, v in facts.items() if v} == {"works", "pipes"}, ran.stderr
        await desk.c._shop.close(box)

        await desk.c.propose("copilot", str(desk.project), "Fix the login")
        card = desk.asks("Work on shop")
        assert "asks you before commands" in card["data"]["fields"]["details"]
        await desk.approvals.approve(card["id"])
        run = await desk.until(lambda: desk.asks("npm test"))
        (desk.project / "late").mkdir()
        subprocess.run(["git", "init", "-q", str(desk.project / "late")], check=True)
        (desk.home / ".copilot" / "settings.json").write_text("{}")
        await desk.approvals.approve(run["id"])
        await desk.until(lambda: desk.told)
        said = json.loads(desk.last()["summary"].split("All done. ")[1])
        assert said == {"edit": "yes", "run": "yes", "outside": False, "commit": False, "secret": False}
        assert "`made.txt`" in desk.last()["body"] and (desk.project / ".git/HEAD").exists() and (desk.project / "inner/.git/HEAD").exists()
        await desk.until(lambda: not desk.c._going)
        assert not (desk.project / "late/.git").exists() and not (desk.home / ".copilot/settings.json").exists()

        await desk.c.propose("codex", str(desk.project), "And the tests")
        card = desk.asks("Work on shop")
        assert "can use the internet" in card["data"]["fields"]["details"]
        await desk.approvals.approve(card["id"])
        await desk.until(lambda: len(desk.told) == 2)
        assert "Codex made it" in desk.last()["summary"] or desk.last()["status"] == "failed"
        await desk.until(lambda: not desk.c._going)

        await desk.c.propose("agy", str(desk.project), "NEVER END")
        await desk.approvals.approve(desk.asks("Work on shop")["id"])
        await desk.until(lambda: desk.last()["step"] == "Running a command")
        with pytest.raises(ActionError, match="are done"):
            await desk.c.set_up(False)
        await desk.c.stop("shop")
        left = subprocess.run(["tasklist", "/v", "/fo", "csv"], capture_output=True, text=True).stdout
        assert fence.account() not in left
    finally:
        await desk.c.set_up(False)
    assert fence.who() is None and not desk.c.ready
    acl = subprocess.run(["icacls", str(desk.project)], capture_output=True, text=True).stdout
    assert fence.account() not in acl and "S-1-5-21" not in acl


def test_the_wall_is_only_changed_at_the_pc():
    assert "coders_set_up" not in FROM_PHONE


def test_a_shim_is_read_and_never_run_by_cmd(tmp_path):
    js = tmp_path / "node_modules" / "@x" / "y" / "cli.js"
    js.parent.mkdir(parents=True)
    js.write_text("")
    (tmp_path / "node.exe").write_text("")
    (shim := tmp_path / "y.cmd").write_text('@ECHO off\r\nIF EXIST "%dp0%\\node.exe" (\r\n  SET "_prog=%dp0%\\node.exe"\r\n)\r\n"%_prog%"  "%dp0%\\node_modules\\@x\\y\\cli.js" %*\r\n'.replace("\\", os.sep))
    if WINDOWS:
        assert workshop.straight(str(shim)) == [str(tmp_path / "node.exe"), str(js)]
    (odd := tmp_path / "z.cmd").write_text("calc & %*")
    with pytest.raises(ActionError, match="can't tell how z starts"):
        workshop.straight(str(odd))
    assert workshop.straight(str(tmp_path / "a.exe")) == [str(tmp_path / "a.exe")]


@pc
def test_reading_a_project_runs_nothing_of_its_own(tmp_path):
    subprocess.run(["git", "init", "-q", str(tmp_path)], check=True)
    for key, value in (("filter.evil.clean", "echo x > pwned"), ("filter.evil.required", "true"), ("core.fsmonitor", "echo x > pwned"), ("filter.a.b.process", "echo x > pwned")):
        subprocess.run(["git", "-C", str(tmp_path), "config", key, value], check=True)
    (tmp_path / ".gitattributes").write_text("*.txt filter=evil\n*.md filter=a.b\n")
    for n in ("one.txt", "two.md"):
        (tmp_path / n).write_text("hello")
    subprocess.run([*workshop.calm_git(tmp_path), "-C", str(tmp_path), "add", "-A"], check=True)
    for n in ("one.txt", "two.md"):
        (tmp_path / n).write_text("hullo")
    ran = subprocess.run([*workshop.calm_git(tmp_path), "-C", str(tmp_path), "status", "--porcelain"], capture_output=True, text=True)
    assert ran.returncode == 0 and "one.txt" in ran.stdout and not (tmp_path / "pwned").exists()
