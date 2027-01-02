import asyncio
import io
import os
import sys
import time
from datetime import UTC, datetime, timedelta
from pathlib import Path
from types import SimpleNamespace

import pytest
from PIL import Image

from eevee_brain import computer, here, music, windows, winmusic
from eevee_brain.approvals import ActionError
from eevee_brain.shell import opened

only_windows = pytest.mark.skipif(sys.platform != "win32", reason="needs Windows")


def test_it_speaks_of_a_pc():
    said = here.words("Anything else that changes the Mac: do_on_mac. It can't use System Settings or Terminal. macOS, Finder and Touch ID on your MacBook.", windows=True)
    assert said == "Anything else that changes the PC: do_on_mac. It can't use Windows Settings or PowerShell. Windows, File Explorer and Windows Hello on your laptop."
    assert here.words("the Mac", windows=False) == "the Mac"
    tools = here.words((Path(here.__file__).parent / "tools.py").read_text("utf-8"), windows=True)
    assert "~/.Trash" not in tools and "osascript" not in tools and "SendToRecycleBin" in tools
    assert here.when("%-d %B, %-I:%M %p", time.mktime((2026, 3, 4, 9, 5, 0, 0, 0, -1))) == "4 March, 9:05 AM"


def test_places_that_arent_files_on_this_pc():
    for bad in (r"\\evil.example\share\x", "//evil.example/share", r"\\?\C:\x", r"\\.\PhysicalDrive0", r"C:\notes.txt:hidden", r"C:\x::$DATA", "C:secret", "a\0b", r"\??\C:\x:y"):
        assert windows.strange(bad), bad
    for good in (r"C:\Users\asha\notes.txt", "C:/Users/asha", "~/Desktop", "notes.txt", "C:\\", "~"):
        assert not windows.strange(good), good


def test_rich_text_is_read(tmp_path):
    there = tmp_path / "a.rtf"
    there.write_bytes(rb"{\rtf1\ansi{\fonttbl{\f0 Arial;}}{\colortbl;\red0\green0\blue0;}\f0\fs24 Caf\'e9 \u8377?50\par {\b Bold} \{kept\}\tab x}")
    assert windows.rtf(there) == "Café ₹50\nBold {kept}\tx"


def test_pictures_get_smaller(tmp_path):
    there = tmp_path / "a.png"
    Image.new("RGBA", (3000, 1500), (110, 79, 198, 120)).save(there)
    with Image.open(io.BytesIO(windows.picture(there))) as made:
        assert made.format == "JPEG" and made.size == (1568, 784)


@only_windows
def test_what_windows_keeps_private():
    home = computer.HOME
    for bad in (home / "AppData/Roaming/x.txt", home / "appdata/Local/Google/Chrome/User Data/Default/Login Data", home / "NTUSER.DAT", home / ".ssh/id_rsa", home / "Documents/Passwords.xlsx", windows.ROOT / "System32/config/SAM"):
        assert computer.is_private(bad), bad
    for good in (home / "Documents/notes.txt", home / "Desktop"):
        assert not computer.is_private(good), good
    for bad in (r"\\localhost\c$\Users", str(home / "AppData")):
        with pytest.raises(ActionError):
            computer.locate(bad)


@only_windows
async def test_commands_run_in_powershell_and_end_with_everything_they_started():
    assert await computer.run_command("Write-Output \"naïve ₹ $(40+2)\"") == "naïve ₹ 42"
    with pytest.raises(ActionError, match="(?s)ended with an error.*nowhere-at-all") as wrong:
        await computer.run_command("Get-Item C:\\nowhere-at-all -ErrorAction Stop")
    assert "CLIXML" not in str(wrong.value)
    mark = f"eevee-{os.getpid()}"
    with pytest.raises(ActionError, match="still running"):
        await computer.run_command(f"$host.UI.RawUI | Out-Null; cmd /c \"title {mark} & ping -n 60 127.0.0.7 > nul\"", timeout=6)
    await asyncio.sleep(1)
    left = await computer.run_command("(Get-CimInstance Win32_Process -Filter \"CommandLine LIKE '%127.0.0.7%' AND Name='ping.exe'\" | Measure-Object).Count")
    assert left == "0"


@only_windows
async def test_what_a_command_opened_stays_open_after_it():
    pid = int(await computer.run_command("(Start-Process ping.exe -ArgumentList '-n 30 127.0.0.1' -WindowStyle Hidden -PassThru).Id"))
    await asyncio.sleep(1)
    assert await computer.run_command(f"(Get-Process -Id {pid}).ProcessName") == "PING"
    await computer.run_command(f"Stop-Process -Id {pid}")


@only_windows
def test_what_is_thrown_away_goes_to_the_recycle_bin(tmp_path):
    (tmp_path / "skill").mkdir()
    (tmp_path / "skill" / "SKILL.md").write_text("x")
    windows.recycle(tmp_path / "skill")
    assert not (tmp_path / "skill").exists()
    with pytest.raises(OSError):
        windows.recycle(tmp_path / "never-there")


def test_a_full_path_is_known_on_both_systems(monkeypatch):
    assert here.is_path("/Users/me/a.png") and here.is_path("~/a.png") and not here.is_path("picture 2")
    monkeypatch.setattr(here, "WINDOWS", True)
    assert here.is_path("C:\\Users\\me\\a.png") and here.is_path("d:/a.png") and not here.is_path("picture: 2") and not here.is_path("C:a.png")


@only_windows
async def test_files_are_found_and_the_pc_is_described(monkeypatch, tmp_path):
    (tmp_path / "Work" / "Lantern project").mkdir(parents=True)
    (tmp_path / "Work" / "lantern budget.txt").write_text("x")
    monkeypatch.setattr(computer, "HOME", tmp_path)
    monkeypatch.setattr(windows, "_index", lambda *_: [])
    found = await computer.find("lantern")
    assert {f["name"] for f in found} == {"Lantern project", "lantern budget.txt"}
    assert [f["name"] for f in await computer.find("lantern", kind="folder")] == ["Lantern project"]
    now = await computer.status()
    assert now["memory_gb"]["total"] >= 1 and now["disk_gb"]["total"] > 10


@only_windows
async def test_an_app_that_isnt_there():
    assert not await windows.open_app("No such app '; Remove-Item x; '")


@only_windows
async def test_the_terminal_is_powershell_and_is_shown_again_to_a_phone_that_comes_back():
    seen, over = bytearray(), asyncio.Event()

    async def came(data: bytes) -> None:
        seen.extend(data)
        shell.drawn(len(seen))

    async def ended() -> None:
        over.set()

    async def until(text: bytes) -> None:
        for _ in range(1500):
            if text in seen:
                return
            await asyncio.sleep(0.02)
        raise AssertionError(bytes(seen[-800:]))

    shell = opened(100, 30, ended)
    await shell.attach(came, 100, 30)
    await until(b"PS ")
    shell.type("'na\u00efve ' + (40+2) + ' \u20b9'\r".encode())
    await until("na\u00efve 42 \u20b9".encode())
    shell.type(b"ping -t 127.0.0.1\r")
    await until(b"TTL=")
    shell.type(b"\x03")
    await until(b"Control-C")
    await shell.detach()
    seen.clear()
    await shell.attach(came, 80, 24)
    await until(b"Control-C")
    shell.type(b"ping -n 60 127.0.0.8\r")
    await asyncio.sleep(1)
    await shell.close()
    await asyncio.wait_for(over.wait(), 10)
    assert await computer.run_command("(Get-CimInstance Win32_Process -Filter \"CommandLine LIKE '%127.0.0.8%' AND Name='ping.exe'\" | Measure-Object).Count") == "0"


class Player:
    def __init__(self, app="Spotify.exe", playing=True):
        start = datetime(2027, 1, 2, tzinfo=UTC)
        self.source_app_user_model_id, self.did = app, []
        self.info = SimpleNamespace(playback_status=4 if playing else 5, is_shuffle_active=False, auto_repeat_mode=0)
        self.line = SimpleNamespace(position=timedelta(seconds=30), end_time=timedelta(seconds=200), last_updated_time=start)
        self.about = SimpleNamespace(title="Midnight City", artist="M83", album_artist="", album_title="Hurry Up")

    def get_playback_info(self):
        return self.info

    def get_timeline_properties(self):
        return self.line

    async def try_get_media_properties_async(self):
        return self.about

    def __getattr__(self, name):
        async def done(*given):
            self.did.append((name, *given))
            return True
        return done


async def test_music_is_steered_through_windows_itself(monkeypatch):
    spotify, film = Player(playing=False), Player("chrome.exe")

    async def there():
        return [film, spotify]

    monkeypatch.setattr(winmusic, "_sessions", there)
    monkeypatch.setattr(winmusic, "_volume", lambda level=None: 0.4)
    monkeypatch.setattr(winmusic, "_running", lambda: True)
    monkeypatch.setattr(music, "WINDOWS", True)
    now = await music.now_playing()
    assert now == {"playing": False, "title": "Midnight City", "artist": "M83", "album": "Hurry Up", "artwork": None, "position": 30.0, "duration": 200.0, "volume": 40, "shuffling": False, "repeating": False}
    await music.control("next")
    await music.control("shuffle")
    await music.adjust("seek", 12.5)
    assert spotify.did == [("try_skip_next_async",), ("try_change_shuffle_active_async", True), ("try_change_playback_position_async", 125_000_000)] and film.did == []
    start = datetime(2027, 1, 2, tzinfo=UTC)
    assert winmusic.where(timedelta(seconds=30), start, True, timedelta(seconds=200), start + timedelta(seconds=7)) == 37
    assert winmusic.where(timedelta(seconds=30), start, True, timedelta(seconds=200), start + timedelta(hours=1)) == 200
    assert winmusic.where(timedelta(seconds=30), datetime(1601, 1, 1, tzinfo=UTC), True, timedelta(0), start) == 30

    async def nothing():
        return [film]

    monkeypatch.setattr(winmusic, "_sessions", nothing)
    assert await music.now_playing() is None
    with pytest.raises(music.MusicError, match="nothing to play"):
        await music.control("pause")


@only_windows
async def test_windows_says_what_plays_and_runs():
    assert await winmusic.now_playing() is None and not winmusic._running() and not windows.seen("spotify.exe")
    assert os.getpid() in windows.processes("python.exe") and windows.knows("http") and not windows.knows("eevee-never")
