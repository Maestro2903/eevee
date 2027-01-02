import asyncio
import io
import os
import sys
import time

import pytest
from PIL import Image

from eevee_brain import computer, here, windows
from eevee_brain.approvals import ActionError

only_windows = pytest.mark.skipif(sys.platform != "win32", reason="needs Windows")


def test_it_speaks_of_a_pc():
    said = here.words("Anything else that changes the Mac: do_on_mac. It can't use System Settings or Terminal. macOS, Finder and Touch ID on your MacBook.", windows=True)
    assert said == "Anything else that changes the PC: do_on_mac. It can't use Windows Settings or PowerShell. Windows, File Explorer and Windows Hello on your laptop."
    assert here.words("the Mac", windows=False) == "the Mac"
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
    with pytest.raises(ActionError, match="ended with an error"):
        await computer.run_command("Get-Item C:\\nowhere-at-all")
    mark = f"eevee-{os.getpid()}"
    with pytest.raises(ActionError, match="still running"):
        await computer.run_command(f"$host.UI.RawUI | Out-Null; cmd /c \"title {mark} & ping -n 60 127.0.0.1 > nul\"", timeout=6)
    await asyncio.sleep(1)
    left = await computer.run_command("(Get-CimInstance Win32_Process -Filter \"Name='ping.exe'\" | Measure-Object).Count")
    assert left == "0"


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
