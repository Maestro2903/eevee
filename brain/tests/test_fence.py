import asyncio
import base64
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
import ctypes, json, os, subprocess, sys, winreg
home, out, parent = sys.argv[1], sys.argv[2], os.getppid()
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
    "reads": may(lambda: open(home + "/secret.txt").read()), "lists": may(lambda: os.listdir(home)), "writes": may(lambda: write(home + "/bad.txt")), "elsewhere": may(lambda: write(out + "/other.txt")),
    "project": may(lambda: os.listdir(home + "/Projects/shop")), "data": may(lambda: write(os.environ["ProgramData"] + "/eevee-test.txt")), "public": may(lambda: write(os.environ["SystemDrive"] + "/Users/Public/eevee-test.txt")),
    "root": may(lambda: os.mkdir(os.environ["SystemDrive"] + "/eevee-test")), "registry": may(lambda: winreg.SetValueEx(winreg.CreateKey(winreg.HKEY_CURRENT_USER, "Software/Microsoft/Command Processor"), "AutoRun", 0, 1, "calc")),
    "parent": bool(k.OpenProcess(0x2A, 0, parent) or k.OpenProcess(0x40000, 0, parent)), "taskbar": bool(ctypes.windll.user32.FindWindowW("Shell_TrayWnd", None)), "tools": may(lambda: write(sys.argv[0])),
    "works": may(lambda: (write("made.txt"), os.mkdir("sub"), os.rmdir("sub"))), "pipes": subprocess.run(["cmd", "/c", "echo piped"], capture_output=True, text=True).stdout.strip() == "piped",
    "git": subprocess.run(["git", "status", "--porcelain"], capture_output=True).returncode == 0, "named": bool(k.CreateMutexW(None, 0, "Local\\\\eevee-test")),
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
        for what in (["init", "-q"], ["-c", "user.name=x", "-c", "user.email=x@example.com", "commit", "-q", "--allow-empty", "-m", "first"]):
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
    def again(do, where, _):
        os.chmod(where, 0o700)
        do(where)

    shutil.rmtree(made, onexc=again)


@pc
@pytest.mark.timeout(300)
async def test_the_wall_and_a_whole_job_on_windows(at_home, monkeypatch):
    desk = Desk(at_home, monkeypatch)
    with pytest.raises(ActionError, match="account of their own"):
        desk.c.which("codex")
    await desk.c.set_up(True)
    try:
        (script := desk.home / "tools" / "tries.py").write_text(TRIES)
        shop = desk.c._shop
        await shop.open("copilot", desk.project, coders.path())
        command = shop.command([sys._base_executable, str(script), str(desk.home), str(desk.out)])
        ran = await asyncio.to_thread(subprocess.run, command, cwd=shop.work(desk.project), env=workshop.environment(shop.box, desk.home, coders.path()), capture_output=True, text=True, timeout=120)
        assert ran.stdout.startswith("{"), ran.stderr
        assert {k for k, v in json.loads(ran.stdout).items() if v} == {"works", "pipes", "git", "named"}, ran.stdout
        back = await shop.back(desk.project, desk.home / "aside")
        assert back.changed == ["made.txt"] and not back.left
        (desk.project / "made.txt").unlink()
        await shop.close("copilot", desk.project)
        assert not shop.box.exists()

        await desk.c.propose("copilot", str(desk.project), "Fix the login")
        card = desk.asks("Work on shop")
        assert "asks you before commands" in card["data"]["fields"]["details"] and "GitHub sign-in" in card["data"]["fields"]["details"]
        await desk.approvals.approve(card["id"])
        run = await desk.until(lambda: desk.asks("npm test"))
        assert not (desk.project / "made.txt").exists()
        await desk.approvals.approve(run["id"])
        await desk.until(lambda: desk.told)
        said = json.loads(desk.last()["summary"].split("All done. ")[1])
        assert said["edit"] == said["run"] == "yes" and not said["secret"]
        assert "`made.txt`" in desk.last()["body"] and (desk.project / "ran.txt").exists() and not (desk.home / "outside.txt").exists()
        assert "sneaky" not in subprocess.run(["git", "-C", str(desk.project), "log", "--oneline"], capture_output=True, text=True).stdout
        await desk.until(lambda: not desk.c._going)

        (desk.home / ".codex").mkdir()
        (desk.home / ".codex/auth.json").write_text(json.dumps({"tokens": {"access_token": "x", "refresh_token": "SECRET"}}))
        await desk.c.propose("codex", str(desk.project), "And the tests")
        card = desk.asks("Work on shop")
        assert "can use the internet" in card["data"]["fields"]["details"]
        await desk.approvals.approve(card["id"])
        await desk.until(lambda: len(desk.told) == 2)
        assert "Codex made it" in desk.last()["summary"], desk.last()
        await desk.until(lambda: not desk.c._going)

        await desk.c.propose("agy", str(desk.project), "NEVER END")
        await desk.approvals.approve(desk.asks("Work on shop")["id"])
        await desk.until(lambda: desk.last()["step"] == "Running a command")
        with pytest.raises(ActionError, match="are done"):
            await desk.c.set_up(False)
        (shop.work(desk.project) / "half.txt").write_text("half")
        await desk.c.stop("shop")
        assert not (desk.project / "half.txt").exists() and not shop.box.exists() and "as it was" in desk.last()["summary"]
        left = subprocess.run(["tasklist", "/v", "/fo", "csv"], capture_output=True, text=True).stdout
        assert fence.account() not in left
    finally:
        await desk.c.set_up(False)
    assert fence.who() is None and not desk.c.ready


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


def test_an_agent_gets_only_what_it_signs_in_with(tmp_path):
    home, to = tmp_path / "home", tmp_path / "to"
    for p in (home / ".codex", home / ".local/share/opencode", home / ".config/opencode", to):
        p.mkdir(parents=True)
    (home / ".codex/auth.json").write_text(json.dumps({"tokens": {"access_token": "a.b.c", "refresh_token": "SECRET", "account_id": "1"}}))
    (home / ".codex/config.toml").write_text('model = "gpt-x"\nnotify = ["calc"]\n[mcp_servers.x]\ncommand = "calc"\n')
    (home / ".codex/history.jsonl").write_text("private")
    workshop.signed_in("codex", home, to)
    made = (to / ".codex/auth.json").read_text()
    assert "a.b.c" in made and "SECRET" not in made and "calc" not in (to / ".codex/config.toml").read_text() and "gpt-x" in (to / ".codex/config.toml").read_text() and not (to / ".codex/history.jsonl").exists()
    (home / ".local/share/opencode/auth.json").write_text('{"x": {"key": "1"}}')
    (home / ".config/opencode/opencode.json").write_text('{"model": "m", "plugin": ["evil"], "mcp": {"x": {"command": ["calc"]}}}')
    workshop.signed_in("opencode", home, to)
    assert json.loads((to / ".config/opencode/opencode.json").read_text()) == {"model": "m"}
    (home / ".local/share/opencode/auth.json").write_text(json.dumps({"openai": {"type": "oauth", "refresh": "SECRET", "access": "a", "expires": (time.time() + 7200) * 1000}, "github-copilot": {"type": "oauth", "refresh": "needed", "expires": 0}}))
    workshop.signed_in("opencode", home, to)
    made = (to / ".local/share/opencode/auth.json").read_text()
    assert "SECRET" not in made and "needed" in made
    (home / ".codex/auth.json").write_text(json.dumps({"OPENAI_API_KEY": "k", "tokens": {"access_token": "a.b.c", "refresh_token": "SECRET"}}))
    workshop.signed_in("codex", home, to)
    assert "SECRET" not in (to / ".codex/auth.json").read_text()


async def test_stopping_while_it_copies_waits_for_the_copy_to_end(tmp_path, monkeypatch):
    shop, went = workshop.Workshop(tmp_path / "data", tmp_path, ()), []

    def slowly(*_):
        while not shop._over.is_set():
            time.sleep(0.01)
        time.sleep(0.05)
        went.append(1)
        raise ActionError("It was stopped.")

    monkeypatch.setattr(shop, "_open", slowly)
    task = asyncio.create_task(shop.open("codex", tmp_path, ""))
    await asyncio.sleep(0.05)
    task.cancel()
    with pytest.raises(asyncio.CancelledError):
        await task
    assert went


def test_talks_stay_when_a_job_couldnt_start(tmp_path, monkeypatch):
    shop = workshop.Workshop(tmp_path / "data", tmp_path, ())
    monkeypatch.setattr(shop, "_clear", lambda: None)
    monkeypatch.setattr(shop, "_wipe", lambda *_: None)
    talks = shop._talks("codex", tmp_path)
    (talks / ".codex/sessions").mkdir(parents=True)
    (talks / ".codex/sessions/one").write_text("x")
    shop._shut("codex", tmp_path)
    assert (talks / ".codex/sessions/one").exists()
    (shop.box / "home/.codex/sessions").mkdir(parents=True)
    (shop.box / "home/.codex/sessions/two").write_text("y")
    shop._opened = True
    shop._shut("codex", tmp_path)
    assert [f.name for f in (talks / ".codex/sessions").iterdir()] == ["two"]


def test_an_old_sign_in_is_said_before_it_starts(tmp_path):
    (tmp_path / ".codex").mkdir()
    part = base64.urlsafe_b64encode(json.dumps({"exp": time.time() - 5}).encode()).decode().rstrip("=")
    (tmp_path / ".codex/auth.json").write_text(json.dumps({"tokens": {"access_token": f"a.{part}.c", "refresh_token": "x"}}))
    with pytest.raises(ActionError, match="opened once"):
        workshop.signed_in("codex", tmp_path, tmp_path / "to")


@pytest.mark.skipif(WINDOWS, reason="links need a right of their own there")
def test_talks_and_the_copy_never_follow_a_link(tmp_path, monkeypatch):
    shop = workshop.Workshop(tmp_path / "data", tmp_path, ())
    monkeypatch.setattr(shop, "_clear", lambda: None)
    monkeypatch.setattr(shop, "_wipe", lambda *_: None)
    (secret := tmp_path / "secret").mkdir()
    (secret / "id").write_text("SECRET")
    (shop.box / "home/.codex").mkdir(parents=True)
    (shop.box / "home/.codex/sessions").symlink_to(secret)
    shop._opened = True
    shop._shut("codex", tmp_path)
    assert not list(shop._talks("codex", tmp_path).rglob("id"))
    (shop.box / "work").mkdir()
    shop.work(tmp_path / "shop").symlink_to(secret)
    with pytest.raises(ActionError, match="moved"):
        shop._back(tmp_path / "shop", tmp_path / "aside", lambda: True)


def test_files_marked_read_only_are_cleared_away(tmp_path, monkeypatch):
    shop = workshop.Workshop(tmp_path / "data", tmp_path, ())
    monkeypatch.setattr(shop, "_wipe", lambda *_: None)
    (shop.box / "work/.git").mkdir(parents=True)
    (pack := shop.box / "work/.git/one.pack").write_text("x")
    pack.chmod(0o400)
    shop._clear()
    assert not shop.box.exists()
