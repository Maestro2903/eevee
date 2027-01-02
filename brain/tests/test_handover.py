import os
import subprocess
import tempfile
from pathlib import Path

import pytest

from eevee_brain import computer, handover
from eevee_brain.approvals import ActionError
from eevee_brain.here import WINDOWS


@pytest.fixture
def tmp_path(tmp_path):
    if not WINDOWS:
        yield tmp_path
        return
    made = Path(tempfile.mkdtemp(prefix="eevee-test-", dir=Path.home()))
    yield made
    subprocess.run(["cmd", "/c", "rmdir", "/s", "/q", str(made)], check=False)


@pytest.fixture
def desk(tmp_path, monkeypatch):
    monkeypatch.setattr(computer, "HOME", tmp_path)
    monkeypatch.setenv("GIT_CONFIG_GLOBAL", str(tmp_path / "none"))
    project, work, room = tmp_path / "shop", tmp_path / "work", tmp_path / "room"
    for p in (project / "src", work, room):
        p.mkdir(parents=True)
    git(project, "init", "-q")
    (project / ".gitignore").write_text("node_modules/\n.env\n*.log\n")
    (project / "a.txt").write_text("one")
    (project / "src/b.txt").write_text("two")
    (project / ".env").write_text("KEY=1")
    git(project, "add", "-A")
    git(project, "-c", "user.name=x", "-c", "user.email=x@example.com", "commit", "-qm", "first")
    (project / "a.txt").write_text("one, changed")
    (project / "new.txt").write_text("mine")
    return project, work, tmp_path / "aside", room


def git(at, *what):
    return subprocess.run(["git", "-C", str(at), *what], check=True, capture_output=True, text=True, errors="replace").stdout


def test_a_copy_goes_out_and_only_what_changed_comes_back(desk):
    project, work, aside, room = desk
    (project / ".git/hooks/pre-commit").write_text("x")
    git(project, "config", "remote.origin.url", "https://me:token@example.com/x")
    kept = handover.copy_out(project, work)
    assert sorted(kept.kept) == [".gitignore", "a.txt", "new.txt", "src/b.txt"] and not (work / ".env").exists()
    assert "first" in git(work, "log", "--oneline") and " M a.txt" in git(work, "status", "--porcelain")
    assert "token" not in (work / ".git/config").read_text() and not (work / ".git/hooks/pre-commit").exists()
    (work / "a.txt").write_text("done")
    (work / "src/b.txt").unlink()
    (work / "src/c.txt").write_text("added")
    (work / "node_modules/x").mkdir(parents=True)
    (work / "node_modules/x/i.js").write_text("big")
    (work / "app").mkdir()
    (work / "app/.gitignore").write_text("out/\n")
    (work / "app/out").mkdir()
    (work / "app/out/o.js").write_text("made")
    (work / ".git/config").write_text("[core]\n\tfsmonitor = touch pwned\n")
    back = handover.bring_back(project, work, kept, aside, room)
    assert back.changed == ["a.txt", "app/.gitignore", "src/b.txt", "src/c.txt"] and not back.left
    assert (project / "a.txt").read_text() == "done" and not (project / "src/b.txt").exists() and not (project / "node_modules").exists() and not (project / "app/out").exists()
    assert "fsmonitor" not in (project / ".git/config").read_text() and (project / ".env").read_text() == "KEY=1"


def test_what_the_user_changed_meanwhile_stays(desk):
    project, work, aside, room = desk
    kept = handover.copy_out(project, work)
    (project / "a.txt").write_text("the user's")
    (project / "src/b.txt").write_text("the user's too")
    (project / "late.txt").write_text("the user's")
    (work / "a.txt").write_text("the agent's")
    (work / "late.txt").write_text("the agent's")
    (work / "src/b.txt").unlink()
    back = handover.bring_back(project, work, kept, aside, room)
    assert not back.changed and set(back.left) == {"a.txt", "src/b.txt", "late.txt"}
    assert (project / "a.txt").read_text() == "the user's" and (aside / "a.txt").read_text() == "the agent's" and (project / "src/b.txt").exists()


def test_nothing_leads_out_of_the_copy_or_the_project(desk, tmp_path):
    project, work, aside, room = desk
    kept = handover.copy_out(project, work)
    (secret := tmp_path / "secret").mkdir()
    (secret / "id").write_text("SECRET")
    if not WINDOWS:
        (work / "link.txt").symlink_to(secret / "id")
        (work / "way").symlink_to(secret)
        (project / "out").symlink_to(secret)
        (work / "out").mkdir()
        (work / "out/id").write_text("owned")
    for name in (".GIT/config", "src/.git/config", "src/git~1/config", ".env", "bare/HEAD"):
        (work / name).parent.mkdir(parents=True, exist_ok=True)
        (work / name).write_text("ref: refs/heads/main" if name.endswith("HEAD") else "evil")
    for name in ("bare/objects", "bare/refs"):
        (work / name).mkdir()
    back = handover.bring_back(project, work, kept, aside, room)
    assert not back.changed and (secret / "id").read_text() == "SECRET" and (project / ".env").read_text() == "KEY=1"
    assert not any((project / n).exists() for n in ("link.txt", "way", "src/.git", "bare")) and "evil" not in (project / ".git/config").read_text()


def test_losing_everything_deletes_nothing(desk):
    project, work, aside, room = desk
    for n in range(30):
        (project / f"f{n}.txt").write_text(str(n))
    kept = handover.copy_out(project, work)
    for f in work.glob("*.txt"):
        f.unlink()
    back = handover.bring_back(project, work, kept, aside, room)
    assert "deleted files" in back.left and not back.changed and (project / "f3.txt").exists()


@pytest.mark.parametrize("name", ["a:b", "con", "nul.txt", "x/../y", "/etc/x", "a\\b", "x./y", "x /y", ".git/config", ".GIT. /x", "GIT~1/x", "", "a\nb", "com1.log"])
def test_names_that_mean_something_else(name):
    assert not handover.fine(name)


def test_reading_a_project_runs_nothing_of_its_own(tmp_path, monkeypatch):
    monkeypatch.setattr(computer, "HOME", tmp_path)
    project, pwned = tmp_path / "shop", tmp_path / "pwned"
    project.mkdir()
    git(project, "init", "-q")
    (project / ".gitattributes").write_text("*.txt filter=evil\n*.md filter=a.b\n")
    for n in ("one.txt", "two.md"):
        (project / n).write_text("hello")
    git(project, "add", "-A")
    git(project, "-c", "user.name=x", "-c", "user.email=x@example.com", "commit", "-qm", "first")
    run = f"echo x > '{pwned.as_posix()}'"
    for key, value in (("filter.evil.clean", run), ("filter.evil.required", "true"), ("filter.a.b.process", run), ("core.fsmonitor", run), ("extensions.partialClone", "origin"), ("remote.origin.promisor", "true"),
                       ("remote.origin.url", project.as_posix()), ("remote.origin.uploadpack", run), ("core.repositoryformatversion", "1")):
        git(project, "config", key, value)
    for n in ("one.txt", "two.md"):
        (project / n).write_text("hullo")
    (work := tmp_path / "work").mkdir()
    assert "one.txt" in handover.copy_out(project, work).kept
    assert b"one.txt" in handover.git(project, "status", "--porcelain=v1", "-z", "--ignore-submodules=dirty")
    tree = git(project, "rev-parse", "HEAD^{tree}").strip()
    lost = project / ".git/objects" / tree[:2] / tree[2:]
    os.chmod(lost, 0o600)
    lost.unlink()
    with pytest.raises(ActionError):
        handover.git(project, "status", "--porcelain=v1", "-z")
    assert not pwned.exists()


def test_a_project_that_is_too_large_is_refused(desk, monkeypatch):
    project, work, *_ = desk
    monkeypatch.setattr(handover, "MOST", 5)
    with pytest.raises(ActionError, match="too large"):
        handover.copy_out(project, work)


def test_what_wasnt_committed_is_kept_before_it_is_replaced(desk):
    project, work, aside, room = desk
    out = handover.copy_out(project, work)
    git(work, "checkout", "-q", "--", ".")
    back = handover.bring_back(project, work, out, aside, room)
    assert back.changed == ["a.txt"] and (project / "a.txt").read_text() == "one" and (aside / "before/a.txt").read_text() == "one, changed" and back.before


def test_one_file_that_cant_be_read_doesnt_stop_the_rest(desk, monkeypatch):
    project, work, aside, room = desk
    for n in "xyz":
        (project / f"{n}.txt").write_text(n)
    out = handover.copy_out(project, work)
    for n in "xyz":
        (work / f"{n}.txt").write_text(n * 2)
    (work / "src/b.txt").unlink()
    real = handover._print

    def locked(path):
        if path in (project / "y.txt", project / "src/b.txt"):
            raise PermissionError
        return real(path)

    monkeypatch.setattr(handover, "_print", locked)
    back = handover.bring_back(project, work, out, aside, room)
    assert back.changed == ["x.txt", "z.txt"] and set(back.left) == {"y.txt", "src/b.txt"} and (aside / "y.txt").read_text() == "yy" and (project / "y.txt").read_text() == "y"
    assert not list(project.glob(".eevee-*"))


def test_names_that_only_look_alike_stay_apart(desk):
    project, work, aside, room = desk
    (project / "Masse.txt").write_text("mass")
    out = handover.copy_out(project, work)
    (work / "Ma\u00dfe.txt").write_text("size")
    if (work / "Masse.txt").read_text() == "size":
        pytest.skip("this disk takes the two for one")
    back = handover.bring_back(project, work, out, aside, room)
    assert back.changed == ["Ma\u00dfe.txt"] and (project / "Masse.txt").read_text() == "mass"


def test_what_was_installed_stays_out_and_the_rest_comes(desk, monkeypatch):
    project, work, aside, room = desk
    monkeypatch.setattr(handover, "PILE", 5)
    out = handover.copy_out(project, work)
    (work / "vendor/lib").mkdir(parents=True)
    for n in range(8):
        (work / f"vendor/lib/{n}.js").write_text("x")
    (work / "a.txt").write_text("done")
    (work / "src/new.txt").write_text("n")
    back = handover.bring_back(project, work, out, aside, room)
    assert back.changed == ["a.txt", "src/new.txt"] and list(back.left) == ["vendor/"] and not (project / "vendor").exists()


def test_source_goes_out_and_secrets_dont_even_in_the_history(desk):
    project, work, *_ = desk
    for n in ("messages/en.json", "src/cookies/a.ts", "src/secrets.py", "secrets.json"):
        (project / n).parent.mkdir(parents=True, exist_ok=True)
        (project / n).write_text("TOPSECRET" if n == "secrets.json" else "fine")
    git(project, "add", "-A")
    git(project, "-c", "user.name=x", "-c", "user.email=x@example.com", "commit", "-qm", "second")
    git(project, "config", "core.autocrlf", "true")
    (project / ".git/sourcetree.token").write_text("x")
    out = handover.copy_out(project, work)
    assert {"messages/en.json", "src/cookies/a.ts", "src/secrets.py"} <= out.kept.keys() and out.hidden == ["secrets.json"]
    assert subprocess.run(["git", "-C", str(work), "show", "HEAD:secrets.json"], capture_output=True).returncode and not (work / ".git/sourcetree.token").exists()
    assert git(work, "config", "core.autocrlf").strip() == "true"


def test_a_hidden_project_cant_be_put_together_and_links_take_nothing_away(desk):
    project, work, aside, room = desk
    (project / "docs").mkdir()
    (project / "docs/HEAD").write_text("A heading")
    out = handover.copy_out(project, work)
    (work / "docs/HEAD").write_text("ref: refs/heads/main\n")
    (work / "docs/commondir").write_text("../other")
    (work / "d").mkdir()
    (work / "d/head").write_text("0" * 40 + "\n")
    (work / "a.txt").unlink()
    if not WINDOWS:
        (work / "a.txt").symlink_to("/etc/hosts")
    back = handover.bring_back(project, work, out, aside, room)
    assert {"docs/HEAD", "docs/commondir", "d/head"} <= back.left.keys() and (project / "docs/HEAD").read_text() == "A heading"
    if not WINDOWS:
        assert "a.txt" in back.left and (project / "a.txt").exists() and not back.changed


def commit(at, words):
    git(at, "add", "-A")
    git(at, "-c", "user.name=x", "-c", "user.email=x@example.com", "commit", "-qm", words)


def test_what_was_once_committed_and_taken_out_again_isnt_handed_over(desk):
    project, work, *_ = desk
    (project / ".gitignore").write_text("")
    commit(project, "oops")
    git(project, "rm", "-q", "--cached", ".env")
    (project / ".gitignore").write_text(".env\n")
    commit(project, "out again")
    out = handover.copy_out(project, work)
    assert not out.hidden and "KEY=1" not in git(work, "cat-file", "--batch-all-objects", "--batch")


def test_only_the_history_of_this_branch_goes_along(desk):
    project, work, *_ = desk
    (project / "a.txt").write_text("LEFTOVER")
    git(project, "add", "-A")
    (project / "a.txt").write_text("one, changed")
    git(project, "branch", "other")
    (project / ".git/logs/HEAD").write_text("https://me:token@example.com")
    out = handover.copy_out(project, work)
    assert out.kept and "first" in git(work, "log", "--oneline") and " M a.txt" in git(work, "status", "--porcelain")
    every = git(work, "cat-file", "--batch-all-objects", "--batch")
    assert "LEFTOVER" not in every
    assert "other" not in git(work, "branch")
    assert not any(b"me:token" in p.read_bytes() for p in (work / ".git").rglob("*") if p.is_file())


def test_changes_git_was_told_not_to_see_are_kept_too(desk):
    project, work, aside, room = desk
    git(project, "checkout", "-q", "--", "a.txt")
    git(project, "update-index", "--skip-worktree", "a.txt")
    (project / "a.txt").write_text("only here")
    out = handover.copy_out(project, work)
    (work / "a.txt").write_text("done")
    handover.bring_back(project, work, out, aside, room)
    assert (aside / "before/a.txt").read_text() == "only here" and (project / "a.txt").read_text() == "done"


def test_a_hash_with_words_after_it_is_still_a_head(desk):
    project, work, aside, room = desk
    out = handover.copy_out(project, work)
    for name, text in {"docs/HEAD": "0" * 40 + " notes", "docs/config": "[core]\n\tfsmonitor = touch pwned\n\tworktree = .\n", "docs/objects/r.txt": "x", "docs/refs/r.txt": "x"}.items():
        (work / name).parent.mkdir(parents=True, exist_ok=True)
        (work / name).write_text(text)
    back = handover.bring_back(project, work, out, aside, room)
    assert {"docs/HEAD", "docs/config"} <= back.left.keys() and not (project / "docs/HEAD").exists() and not (project / "docs/config").exists()


def test_what_isnt_taken_over_is_named_and_kept(desk):
    project, work, aside, room = desk
    (project / ".gitignore").write_text("*.local.json\ndist/\n*.log\n")
    (project / ".env.example").write_text("KEY=")
    (project / ".env").unlink()
    out = handover.copy_out(project, work)
    assert ".env.example" in out.kept and "first" in git(work, "log", "--oneline") if not out.hidden else True
    (work / "app.local.json").write_text("{}")
    (work / "dist").mkdir()
    (work / "dist/x.js").write_text("x")
    (work / "secrets.json").write_text("made")
    back = handover.bring_back(project, work, out, aside, room)
    assert set(back.left) == {"app.local.json", "secrets.json"} and (aside / "secrets.json").read_text() == "made" and not back.changed


def test_the_agents_work_is_saved_when_putting_it_in_fails(desk):
    project, work, aside, _ = desk
    out = handover.copy_out(project, work)
    (work / "a.txt").write_text("done")
    back = handover.rescue(work, out, aside)
    assert back.aside == aside and (aside / "a.txt").read_text() == "done" and not (aside / "src").exists() and not (aside / ".git").exists()


def test_a_folder_called_auth_doesnt_cost_the_history(desk):
    project, work, *_ = desk
    (project / "src/auth").mkdir()
    (project / "src/auth/login.ts").write_text("x")
    commit(project, "sign-in")
    git(project, "checkout", "-q", "-b", "my-work")
    handover.copy_out(project, work)
    assert "sign-in" in git(work, "log", "--oneline") and git(work, "branch", "--show-current").strip() == "my-work"


def test_a_worktree_of_a_shallow_clone_keeps_its_history(desk, tmp_path):
    project, work, *_ = desk
    commit(project, "second")
    subprocess.run(["git", "clone", "-q", "--depth", "1", project.as_uri(), str(tmp_path / "thin")], check=True)
    git(tmp_path / "thin", "worktree", "add", "-q", "-b", "side", str(tmp_path / "side"))
    handover.copy_out(tmp_path / "side", work)
    assert git(work, "log", "--oneline").count("\n") == 1
