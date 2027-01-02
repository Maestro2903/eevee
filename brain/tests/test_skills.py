import json
import shutil
from pathlib import Path

import httpx
import pytest

from eevee_brain import windows
from eevee_brain.approvals import ActionError
from eevee_brain.skills import Skills, fetch, parse, raw, taught, written
from test_brain import HELLO, Rig


@pytest.fixture
def skills(tmp_path, monkeypatch):
    monkeypatch.setattr(windows, "recycle", lambda at: shutil.move(at, Path.home() / ".Trash" / at.name))
    (tmp_path / "data").mkdir()
    return Skills(tmp_path / "Eevee", tmp_path / "data")


def test_the_common_format_is_read():
    assert parse("---\nname: tidy-notes\ndescription: >\n  Tidies notes.\n  Use it for notes.\nlicense: MIT\n---\n# Tidy\nDo it.") == ("tidy-notes", "Tidies notes. Use it for notes.", "# Tidy\nDo it.")
    assert parse('---\nname: "A: b"\ndescription: \'x\'\n---\nHow')[:2] == ("A: b", "x")
    assert parse("Just do it") == ("", "", "Just do it")
    odd = 'When I say "weekly report" or C:\\x'
    assert parse(written("A", parse(written("A", odd, "x"))[1], "x"))[1] == odd
    assert parse(written("A “b”: c", "When: x", "1. Do")) == ("A “b”: c", "When: x", "1. Do")


def test_skills_are_kept_changed_and_turned_off(skills, monkeypatch, tmp_path):
    assert skills.all() == []
    made = skills.save("Weekly report", "For the Friday report.", "1. Look at the calendar.")
    assert skills.read("weekly report")["how"].startswith("1. Look") and skills.ready() == [("Weekly report", "For the Friday report.")]
    with pytest.raises(ActionError):
        skills.save("weekly report", "New.", "2. Do it.")
    home = tmp_path / "home"
    (home / ".Trash").mkdir(parents=True)
    monkeypatch.setattr("pathlib.Path.home", lambda: home)
    assert skills.save("weekly report", "New.", "2. Do it.", replace=True)["id"] == made["id"] and len(skills.all()) == 1
    assert "1. Look" in (home / ".Trash" / made["id"] / "SKILL.md").read_text()
    (skills.folder / made["id"] / "example.txt").write_text("x")
    assert skills.read("weekly")["its_files"][0].endswith("example.txt")
    skills.turn(made["id"], False)
    assert skills.ready() == [] and not skills.all()[0]["on"]
    with pytest.raises(ActionError):
        skills.read("weekly report")
    monkeypatch.setattr("pathlib.Path.home", lambda: tmp_path)
    (tmp_path / ".Trash").mkdir()
    skills.remove(made["id"])
    assert skills.all() == [] and (tmp_path / ".Trash" / made["id"] / "SKILL.md").exists()
    for bad in (("", "a", "b"), ("a", "b", " "), ("a", "b", "x" * 50_000)):
        with pytest.raises(ActionError):
            skills.save(*bad)
    with pytest.raises(ActionError):
        skills.remove("../data")


def test_a_folder_is_brought_in_whole_and_links_are_refused(skills, tmp_path):
    source = tmp_path / "tidy"
    (source / "more").mkdir(parents=True)
    (source / "SKILL.md").write_text("---\nname: Tidy\ndescription: Tidies.\n---\nDo it.")
    (source / "more" / "a.md").write_text("A")
    made = skills.bring(source)
    assert (skills.folder / made["id"] / "more" / "a.md").read_text() == "A" and skills.all()[0]["about"] == "Tidies."
    (source / "secret").symlink_to("/etc/passwd")
    with pytest.raises(ActionError):
        skills.bring(source)
    with pytest.raises(ActionError):
        skills.bring(tmp_path / "data")


async def test_a_link_to_github_is_read_and_nothing_else():
    assert raw("https://github.com/a/b/tree/main/skills/tidy") == "https://raw.githubusercontent.com/a/b/main/skills/tidy/SKILL.md"
    assert raw("https://github.com/a/b/blob/main/x/SKILL.md") == "https://raw.githubusercontent.com/a/b/main/x/SKILL.md" and raw("https://github.com/a/b").endswith("/a/b/HEAD/SKILL.md")
    for bad in ("https://example.com/SKILL.md", "http://github.com/a/b", "https://github.com/a", "https://github.com.evil.com/a/b"):
        with pytest.raises(ActionError):
            raw(bad)
    http = httpx.AsyncClient(transport=httpx.MockTransport(lambda r: httpx.Response(200 if "tidy" in r.url.path else 404, text="---\nname: Tidy\ndescription: T\n---\nDo it.")))
    assert await fetch("https://github.com/a/b/tree/main/tidy", http) == {"name": "Tidy", "about": "T", "how": "Do it."}
    with pytest.raises(ActionError):
        await fetch("https://github.com/a/b/tree/main/gone", httpx.AsyncClient(transport=httpx.MockTransport(lambda r: httpx.Response(404))))


def test_only_the_user_teaches():
    assert taught("Learn this as a skill") and taught("from now on do it like this") and not taught("what does this page say")


async def test_the_window_and_the_conversation_know_them():
    async with Rig([HELLO]) as rig:
        await rig.control.send(json.dumps({"type": "skill_save", "name": "Report", "about": "For the Friday report.", "how": "1. Do it."}))
        await rig.until(lambda e: e["type"] == "skills" and e["items"] and e["items"][0]["name"] == "Report")
        await rig.control.send(json.dumps({"type": "skill_save", "name": "", "about": "", "how": ""}))
        await rig.until(lambda e: e["type"] == "skills" and e.get("problem"))
        await rig.open_voice()
        await rig.control.send(json.dumps({"type": "text", "text": "Hello there"}))
        await rig.until(lambda e: e["type"] == "eevee_done")
        asked = rig.fake.state.requests[-1]
        names = {t["name"] for t in asked["tools"]}
        assert "“Report”: For the Friday report." in json.dumps(asked["system"], ensure_ascii=False) and "use_skill" in names and "use_service" not in names
