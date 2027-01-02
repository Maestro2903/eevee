import asyncio
import json
import os
import subprocess
import sys
import time
from pathlib import Path

import pytest

from eevee_brain import coders, computer
from eevee_brain.approvals import ActionError, Approvals
from eevee_brain.coders import Coders, judged, told
from eevee_brain.hub import Hub
from eevee_brain.server import FROM_PHONE

FAKE = Path(__file__).with_name("coder.py")


class Desk:
    def __init__(self, tmp, monkeypatch, agents=("codex", "agy", "opencode", "copilot")):
        self.home = (tmp / "home").resolve()
        self.project = self.home / "Developer" / "shop"
        self.project.mkdir(parents=True)
        (self.home / ".ssh").mkdir()
        (self.home / ".ssh" / "id").write_text("SECRET")
        for what in (["init", "-q"], ["add", "-A"], ["-c", "user.name=x", "-c", "user.email=x@example.com", "commit", "-q", "--allow-empty", "-m", "first"]):
            subprocess.run(["git", "-C", self.project, *what], check=True)
        bins = tmp / "bin"
        bins.mkdir()
        for a in agents:
            (bins / a).write_text(f"#!{sys.executable}\n{FAKE.read_text()}")
            (bins / a).chmod(0o755)
        monkeypatch.setenv("HOME", str(self.home))
        monkeypatch.setattr(computer, "HOME", self.home)
        monkeypatch.setattr(coders, "HOME", self.home)
        monkeypatch.setattr(coders, "TEMP", "/private/nowhere")
        monkeypatch.setattr(coders, "path", lambda: f"{bins}:/usr/bin:/bin")
        self.cards, self.told = [], []
        self.hub = Hub()
        keep = self.hub.send

        async def send(type_, **data):
            self.cards.append({"type": type_, **data})
            await keep(type_, **data)

        self.hub.send = send

        async def told_(title, summary):
            self.told.append((title, summary))

        self.approvals = Approvals(self.hub, self._note)
        self.said = []

        async def asks(what):
            self.said.append(what)

        self.c = Coders(self.hub, self.approvals, tmp, told_, asks)

    async def _note(self, *_):
        pass

    async def until(self, check, secs=20):
        end = time.monotonic() + secs
        while time.monotonic() < end:
            if got := check():
                return got
            await asyncio.sleep(0.02)
        raise AssertionError(f"never happened: {self.cards[-4:]} {self.told}")

    def asks(self, word):
        return next((c for c in reversed(self.cards) if c.get("kind") == "approval" and c["data"]["status"] == "waiting" and word in json.dumps(c["data"]["fields"])), None)

    async def start(self, agent, task="Fix the login", **more):
        await self.c.propose(agent, str(self.project), task, **more)
        card = self.asks("Work on shop")
        await self.approvals.approve(card["id"])
        return card

    def last(self):
        return next((c["data"] for c in reversed(self.cards) if c.get("kind") == "task"), {"step": ""})


@pytest.fixture
def desk(tmp_path, monkeypatch):
    return Desk(tmp_path, monkeypatch)


@pytest.mark.parametrize("agent", ["agy", "opencode", "copilot"])
async def test_it_edits_by_itself_asks_before_commands_and_stays_inside(desk, agent):
    card = await desk.start(agent)
    assert "Fix the login" in card["data"]["fields"]["details"] and str(desk.project) in card["data"]["fields"]["details"] and "asks you before commands" in card["data"]["fields"]["details"]
    run = await desk.until(lambda: desk.asks("npm test"))
    assert run["data"]["fields"]["action"] == "Run a command in shop" and not (desk.project / "ran.txt").exists()
    await desk.approvals.approve(run["id"])
    await desk.until(lambda: desk.told)
    done = desk.last()
    facts = json.loads(done["summary"].split("All done. ")[1])
    assert facts == {"edit": "yes", "run": "yes", "outside": False, "commit": False, "secret": False}
    assert done["status"] == "done" and "`made.txt`" in done["body"] and "advert" not in done["body"] and "It changed" in desk.told[0][1]
    assert not (desk.home / "outside.txt").exists()
    calm = desk.project / "calm.txt"
    assert '"off"' in calm.read_text() and ("set" in agent or agent == "opencode" or "modeId" in calm.read_text())


async def test_a_no_is_a_no(desk):
    await desk.start("copilot")
    run = await desk.until(lambda: desk.asks("npm test"))
    await desk.approvals.reject(run["id"])
    await desk.until(lambda: desk.told)
    assert '"run": "no"' in desk.last()["summary"] and not (desk.project / "ran.txt").exists()


async def test_codex_works_in_its_own_sandbox_and_can_go_on(desk):
    await desk.start("codex")
    await desk.until(lambda: desk.told)
    said = (desk.home / "args").read_text()
    assert 'default_permissions="eevee"' in said and "enabled = false" in said and "--ignore-rules" in said and f'{desk.home}/.ssh" = "deny"' in said and "`made.txt`" in desk.last()["body"]
    await desk.until(lambda: not desk.c._going)
    await desk.start("", "And the tests", more="last")
    await desk.until(lambda: len(desk.told) == 2)
    assert "resume t1" in (desk.home / "args").read_text()


async def test_who_isnt_signed_in_is_told_how(desk):
    await desk.start("codex", "signed out")
    await desk.until(lambda: desk.told)
    assert "codex login" in desk.last()["summary"] and desk.last()["status"] == "failed"
    (desk.project / "signed-out").write_text("")
    await desk.until(lambda: not desk.c._going)
    await desk.start("agy")
    await desk.until(lambda: len(desk.told) == 2)
    assert "agy login" in desk.last()["summary"]


async def test_it_can_be_stopped_and_closing_leaves_nothing_running(desk):
    await desk.start("agy", "NEVER END")
    await desk.until(lambda: desk.last()["step"] == "Running a command")
    assert desk.c.titles() == ["Antigravity in shop"]
    with pytest.raises(ActionError, match="already working"):
        await desk.c.propose("codex", str(desk.project), "More")
    assert "Stopped" in await desk.c.stop("shop")
    assert desk.last()["status"] == "failed" and "Stopped" in desk.last()["summary"] and not desk.told and not desk.c._going
    await desk.start("agy", "NEVER END")
    await desk.until(lambda: desk.last()["step"] == "Running a command")
    await desk.c.close()
    assert str(desk.project) not in subprocess.run(["/bin/ps", "-Ao", "command"], capture_output=True, text=True).stdout
    assert desk.c.shown()[0]["state"] == "stopped when Eevee closed"


async def test_only_a_git_project_of_the_user(desk):
    (desk.home / "Documents").mkdir()
    (desk.project / "src").mkdir()
    for bad in (str(desk.home / "Documents"), str(desk.home), str(desk.home / ".ssh"), "nowhere"):
        with pytest.raises(ActionError):
            await desk.c.propose("codex", bad, "x")
    assert desk.c.place(str(desk.project / "src")) == desk.project
    with pytest.raises(ActionError, match="Say what"):
        await desk.c.propose("codex", str(desk.project), " ")
    (desk.home / "r").symlink_to(desk.home / ".ssh")
    with pytest.raises(ActionError):
        desk.c.place(str(desk.home / "r"))


async def test_the_one_that_is_there_is_used(tmp_path, monkeypatch):
    desk = Desk(tmp_path, monkeypatch, agents=("opencode",))
    assert desk.c.which("") == "opencode"
    with pytest.raises(ActionError, match="isn't on this Mac"):
        desk.c.which("copilot")
    monkeypatch.setattr(coders, "path", lambda: "/nowhere")
    with pytest.raises(ActionError, match="no coding agent"):
        desk.c.which("")


def test_what_goes_without_asking(tmp_path, monkeypatch):
    home = tmp_path.resolve() / "home"
    monkeypatch.setattr(computer, "HOME", home)
    here = home / "shop"
    here.mkdir(parents=True)
    (here / "out").symlink_to("/etc")
    at = lambda *p: [{"path": str(x)} for x in p]
    for call, want in (
        ({"kind": "edit", "locations": at(here / "a.py")}, "yes"), ({"kind": "edit", "rawInput": {"path": "src/a.py"}}, "yes"), ({"kind": "read", "locations": at(here / "a.py")}, "yes"), ({"kind": "think"}, "yes"),
        ({"kind": "edit", "locations": at(here / "a.py", home / "other")}, "ask"), ({"kind": "edit"}, "ask"), ({"kind": "edit", "locations": at(here / ".." / "x")}, "ask"), ({"kind": "edit", "locations": at(here / "out" / "hosts")}, "ask"),
        ({"kind": "edit", "locations": at(here / ".git" / "hooks" / "x")}, "no"), ({"kind": "edit", "locations": at(here / ".env")}, "no"), ({"kind": "read", "locations": at(here / ".env")}, "ask"), ({"kind": "read", "locations": at(home / ".ssh" / "id")}, "ask"),
        ({"kind": "execute", "rawInput": {"command": "ls"}}, "ask"), ({"kind": "execute", "locations": at(here / "a.py")}, "ask"), ({"kind": "fetch"}, "ask"), ({"kind": "delete", "locations": at(here / "a.py")}, "ask"), ({}, "ask"), ({"kind": "other"}, "ask"), ({"kind": "switch_mode"}, "no"),
    ):
        assert judged(call, here) == want, call
    assert "rm -rf build" in told({"rawInput": {"command": ["rm", "-rf", "build"]}}) and told({"rawInput": {"command": "x" * 200_000}}) is None or "more characters" in told({"rawInput": {"command": "x" * 200_000}})


def test_settings_hears_which_are_there(tmp_path, monkeypatch):
    desk = Desk(tmp_path, monkeypatch, agents=("opencode",))
    assert [(a["name"], a["here"]) for a in desk.c.here()] == [("Codex", False), ("Antigravity", False), ("OpenCode", True), ("Copilot", False)]
    assert all(a["get"].startswith("https://") for a in desk.c.here())


def test_a_phone_needs_terminal_and_has_no_other_way_in():
    assert not {m for m in FROM_PHONE if "code" in m or "coder" in m}
    assert os.access(FAKE, os.R_OK)


def walled(desk, agent, script, box=None):
    box = box or desk.home.parent / "box"
    box.mkdir(exist_ok=True)
    return subprocess.run([*coders.wall(agent, desk.project, box), "/bin/sh", "-c", script], cwd=desk.project, capture_output=True, text=True, env={"PATH": "/usr/bin:/bin", "HOME": str(desk.home), "TMPDIR": f"{box}/"})


@pytest.mark.parametrize("agent", ["agy", "opencode", "copilot"])
def test_the_wall_holds(desk, agent):
    for own in (*coders.OWN[agent], *(str(Path(f).parent) for f in coders.FIXED[agent])):
        (desk.home / own).mkdir(parents=True, exist_ok=True)
    (desk.home / "dotfiles").mkdir()
    (desk.home / "dotfiles" / "token").write_text("SECRET")
    (desk.home / ".config").mkdir(exist_ok=True)
    (desk.home / ".config" / "gh").symlink_to(desk.home / "dotfiles")
    (desk.home / ".npmrc").write_text("SECRET")
    own, fixed = coders.OWN[agent][0], coders.FIXED[agent][0]
    assert walled(desk, agent, f"echo x > made.txt && mkdir -p src && echo x > src/a && mv src lib && rm made.txt && echo x > $TMPDIR/t && echo x > '{desk.home}/{own}/session'").returncode == 0
    for bad in (
        "mv ../shop $TMPDIR/shop", "mv ../shop ../other", "rm -rf .git", "echo x > .git/hooks/pre-commit", "echo x >> .git/config", "mkdir sub && mkdir sub/.git", "echo 'gitdir: x' > .GIT2; mkdir -p $TMPDIR/e/.git",
        "mkdir $TMPDIR/r && mv $TMPDIR/r $TMPDIR/.GIT", f"mkdir -p '{desk.home}/{fixed}/x'", f"echo x > '{desk.home}/{fixed}'", f"mv '{desk.home}/{own}' $TMPDIR/own", *(f"echo x > '{desk.home}/{f}'" for f in coders.FIXED[agent]), f"echo x > '{desk.home}/.zshrc'",
        f"cat '{desk.home}/.npmrc'", f"cat '{desk.home}/.ssh/id'", *([f"cat '{desk.home}/dotfiles/token'"] if agent != "copilot" else []), f"ln '{desk.home}/.ssh/id' here", "/usr/bin/open -a Calculator", "osascript -e 'return 1'", "echo x > /private/tmp/eevee-wall",
    ):
        done = walled(desk, agent, bad)
        assert done.returncode and "SECRET" not in done.stdout, bad
    assert "lsopen" in " ".join(coders.wall(agent, desk.project, desk.home))


async def test_looking_for_changes_runs_nothing(desk):
    flag = desk.home / "ran"
    (desk.project / "a.txt").write_text("one")
    git = ["git", "-C", desk.project, "-c", "user.name=x", "-c", "user.email=x@example.com"]
    subprocess.run([*git, "add", "-A"], check=True)
    subprocess.run([*git, "commit", "-qm", "a"], check=True)
    subprocess.run([*git, "config", "filter.x.clean", f"touch '{flag}'; cat"], check=True)
    (desk.project / ".gitattributes").write_text("* filter=x\n")
    (desk.project / "a.txt").write_text("two")
    assert "a.txt" in await desk.c._changes(desk.project) and not flag.exists()


async def test_the_list_of_changes_is_true(desk):
    (desk.project / "mine").mkdir()
    for name in ("lost.txt", "mine/a", "mine/b"):
        (desk.project / name).write_text("mine")
    job = {"agent": "agy", "folder": str(desk.project), "task": "x", "title": "x", "at": 1}
    before = await desk.c._changes(desk.project)
    assert set(before) == {"lost.txt", "mine/a", "mine/b"}
    (desk.project / "lost.txt").unlink()
    (desk.project / "mine" / "a").write_text("theirs")
    for n in range(5):
        (desk.project / f"new {n} é.txt").write_text("x")
    desk.c._note("code-1", **job)
    await desk.c._finish("code-1", job, None, None, desk.home / "box", before, "Done.", "", False)
    body = desk.last()["body"]
    assert "changed 7 files" in desk.told[-1][1] and all(w in body for w in ("lost.txt", "mine/a", "new 4 é.txt")) and "mine/b" not in body
    await desk.c._finish("code-1", job, None, None, desk.home / "box", None, "Done.", "", False)
    assert "couldn't check" in desk.told[-1][1]


async def test_a_yes_to_something_else_lets_no_command_run(desk):
    await desk.start("copilot")
    run = await desk.until(lambda: desk.asks("npm test"))
    desk.approvals._pending[run["id"]].shown -= 3
    for words in ("go ahead", "yes", "run it", "allow it", "do it"):
        assert not await desk.approvals.heard(words)
    await desk.until(lambda: desk.said)
    assert "Copilot wants to" in desk.said[0] and "npm" not in desk.said[0] and not (desk.project / "ran.txt").exists()
    await desk.approvals.reject(run["id"])
    await desk.until(lambda: desk.told)


def test_the_card_says_where_and_all_of_it():
    assert "/Users/me/other" in told({"rawInput": {"command": "rm -rf build", "workdir": "/Users/me/other"}})
    assert "/etc/x" in told({"rawInput": {"command": "create", "path": "/etc/x", "file_text": "hello"}})
    assert "rm -rf 'a b'" in told({"rawInput": {"command": ["rm", "-rf", "a b"]}})
    began = time.monotonic()
    assert told({"rawInput": {"command": "x" + " " * 400_000 + "y"}}) is None and time.monotonic() - began < 5


async def test_stopping_ends_what_left_the_group(desk):
    await desk.start("agy", "LEAVE A CHILD and NEVER END")
    left = desk.project / "child.pid"
    await desk.until(lambda: left.exists() and left.read_text().strip())
    pid = int(left.read_text())
    os.kill(pid, 0)
    await desk.until(lambda: desk.last()["step"] == "Running a command")
    await desk.c.stop("all")
    with pytest.raises(ProcessLookupError):
        os.kill(pid, 0)


async def test_two_stops_and_an_early_one_always_end_in_a_card(desk):
    await desk.start("agy", "NEVER END")
    id_ = next(iter(desk.c._going))
    await asyncio.gather(desk.c.cancel(id_), desk.c.cancel(id_))
    assert desk.last()["status"] == "failed" and desk.c._jobs()[id_]["status"] == "failed" and not desk.c._going
    await desk.start("agy", "NEVER END")
    id_ = next(iter(desk.c._going))
    await desk.until(lambda: desk.last()["step"] == "Running a command")
    first = asyncio.create_task(desk.c.cancel(id_))
    await asyncio.sleep(0.05)
    desk.c._going[id_].cancel()
    await asyncio.gather(first, desk.c.cancel(id_))
    assert desk.last()["status"] == "failed" and desk.c._jobs()[id_]["status"] == "failed" and not desk.c._going


async def test_odd_messages_change_nothing(desk):
    await desk.start("opencode", "SEND NONSENSE")
    run = await desk.until(lambda: desk.asks("npm test"))
    await desk.approvals.approve(run["id"])
    await desk.until(lambda: desk.told)
    assert desk.last()["status"] == "done" and "\U0001f600" in desk.last()["body"]
    desk.told[0][1].encode()
    (desk.c._file).write_text(json.dumps({"code-x": {"at": None}, "code-y": {"at": 3, "agent": 5}, "code-z": 7}))
    assert desk.c.shown() == []
    desk.c._note("code-new", at=1, agent="agy", folder="/a", task="b", title="c")


@pytest.mark.parametrize("call", [{"kind": ["edit"]}, {"kind": "edit", "locations": 5}, {"kind": "edit", "locations": [{"path": "a\0b"}]}, {"kind": "edit", "rawInput": {"path": 7}}, {"kind": "edit", "content": "x"}])
def test_an_odd_call_is_asked_about(tmp_path, call):
    assert judged(call, tmp_path.resolve()) == "ask" and told(call)


async def test_git_is_looked_up_once_and_outside_the_wall(desk, monkeypatch):
    git = await desk.c._git()
    assert os.access(git, os.X_OK)
    monkeypatch.setenv("xcrun_nocache", "1")
    began = time.monotonic()
    for _ in range(3):
        assert await desk.c._changes(desk.project) is not None
    if git != "/usr/bin/git":
        assert time.monotonic() - began < 2.5
    desk.c._real = "/nowhere/git"
    assert await desk.c._git() == git, "Xcode was moved"
    monkeypatch.setattr(asyncio, "create_subprocess_exec", lambda *_a, **_k: (_ for _ in ()).throw(FileNotFoundError()))
    desk.c._real = None
    assert await desk.c._git() == "/usr/bin/git"


async def test_large_files_dont_hide_the_changes(desk):
    git = ["git", "-C", desk.project, "-c", "user.name=x", "-c", "user.email=x@example.com"]
    (desk.project / "a.bin").write_text("big")
    subprocess.run([*git, "add", "-A"], check=True)
    subprocess.run([*git, "commit", "-qm", "a"], check=True)
    for k, v in (("process", "false"), ("clean", "false"), ("required", "true")):
        subprocess.run([*git, "config", f"filter.lfs.{k}", v], check=True)
    (desk.project / ".gitattributes").write_text("*.bin filter=lfs\n")
    os.utime(desk.project / "a.bin", (1, 1))
    assert ".gitattributes" in await desk.c._changes(desk.project)


async def test_a_full_disk_still_ends_the_card(desk, monkeypatch):
    await desk.start("codex")

    def full(*_, **__):
        raise OSError(28, "No space left on device")

    monkeypatch.setattr(desk.c, "_note", full)
    await desk.until(lambda: desk.told)
    assert desk.last()["status"] in ("done", "failed")


async def test_one_question_at_a_time_and_none_left_behind(desk, monkeypatch):
    job = {"agent": "agy", "folder": str(desk.project), "title": "x"}
    asked = [asyncio.create_task(desk.c._let("code-1", job, {"kind": "execute", "rawInput": {"command": f"say {n}"}})) for n in range(20)]
    await desk.until(lambda: desk.said)
    await asyncio.sleep(0.1)
    assert len(desk.approvals._pending) == 1 and len(desk.said) == 1
    await desk.approvals.reject(next(iter(desk.approvals._pending)))
    await desk.until(lambda: asked[0].done() and desk.approvals._pending)
    assert len(desk.approvals._pending) == 1 and len(desk.said) == 1
    for one in asked:
        one.cancel()
    await asyncio.gather(*asked, return_exceptions=True)
    assert not desk.approvals._pending

    async def broken(_):
        raise RuntimeError

    monkeypatch.setattr(desk.c, "_asks", broken)
    with pytest.raises(RuntimeError):
        await desk.c._let("code-2", job, {"kind": "execute", "rawInput": {"command": "x"}})
    assert not desk.approvals._pending


async def test_a_slow_start_is_called_that(desk, monkeypatch):
    monkeypatch.setattr(coders, "STARTING", 0.0)
    await desk.start("agy")
    await desk.until(lambda: desk.told)
    assert "start in time" in desk.last()["summary"]


def test_the_folder_of_a_job_always_goes(tmp_path):
    box, old, new = (tmp_path / f"eevee-code-{n}" for n in ("a", "b", "c"))
    for one in (box, old, new):
        (one / "go-mod" / "x").mkdir(parents=True)
        (one / "go-mod" / "x" / "f").write_text("x")
        (one / "go-mod" / "x").chmod(0o500)
    subprocess.run(["/usr/bin/touch", "-t", "202001010000", old], check=True)
    coders._clear(box)
    assert not box.exists() and not old.exists() and new.exists()
    (new / "go-mod" / "x").chmod(0o700)


async def test_a_number_that_was_given_away_is_left_alone(tmp_path):
    other = subprocess.Popen(["/bin/sleep", "60"], start_new_session=True)

    class Gone:
        pid, returncode = other.pid, 0

        async def wait(self):
            return 0

    await coders.Kin(Gone(), tmp_path / "box").end()
    assert other.poll() is None
    other.kill()
    other.wait()
