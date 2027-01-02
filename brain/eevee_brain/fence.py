import base64
import contextlib
import hashlib
import json
import os
import secrets
import shutil
import subprocess
import sys
from pathlib import Path

READ = 0x1200A9
CHANGE = 0x1301FF
SEEN = 0x120080
DOWN = 0x3
NAMES = 0x2000F
LOW = "S-1-16-4096"
OFF = {"S-1-5-11", "S-1-5-4", "S-1-5-15", "S-1-2-0", "S-1-2-1", "S-1-5-113", "S-1-5-64-10", "S-1-5-32-559"}
LATE = 97

SETUP = r"""
$ErrorActionPreference = 'Stop'
$env:PSModulePath = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\Modules"
$name = '{name}'
$file = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('{file}'))
$secret = ConvertTo-SecureString ([IO.File]::ReadAllText($file)) -AsPlainText -Force
$made = Get-LocalUser -Name $name -ErrorAction SilentlyContinue
if ($made) {{ Set-LocalUser -Name $name -Password $secret; Enable-LocalUser -Name $name }}
else {{ New-LocalUser -Name $name -Password $secret -PasswordNeverExpires -UserMayNotChangePassword -AccountNeverExpires -Description 'Runs coding agents for Eevee' | Out-Null }}
$sid = (Get-LocalUser -Name $name).SID.Value
try {{ Add-LocalGroupMember -SID S-1-5-32-545 -Member $sid }} catch {{ if ($_.FullyQualifiedErrorId -notlike 'MemberExists*') {{ throw }} }}
$list = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon\SpecialAccounts\UserList'
if (-not (Test-Path $list)) {{ New-Item -Path $list -Force | Out-Null }}
New-ItemProperty -Path $list -Name $name -Value 0 -PropertyType DWord -Force | Out-Null
$work = Join-Path $env:SystemRoot ('Temp\eevee-' + [guid]::NewGuid())
New-Item -ItemType Directory -Path $work | Out-Null
try {{
    secedit /export /cfg "$work\now.inf" /areas USER_RIGHTS | Out-Null
    $now = Get-Content "$work\now.inf"
    $rights = foreach ($right in 'SeDenyNetworkLogonRight', 'SeDenyRemoteInteractiveLogonRight', 'SeDenyBatchLogonRight', 'SeDenyServiceLogonRight') {{
        $line = $now | Where-Object {{ $_ -like "$right*" }} | Select-Object -First 1
        $who = if ($line) {{ @(($line -split '=', 2)[1].Trim() -split ',' | Where-Object {{ $_ -and $_ -ne "*$sid" }}) }} else {{ @() }}
        "$right = " + ((@($who) + "*$sid") -join ',')
    }}
    @('[Unicode]', 'Unicode=yes', '[Version]', 'signature="$CHICAGO$"', 'Revision=1', '[Privilege Rights]') + $rights | Set-Content "$work\new.inf" -Encoding Unicode
    secedit /configure /db "$work\new.sdb" /cfg "$work\new.inf" /areas USER_RIGHTS | Out-Null
    if ($LASTEXITCODE -ne 0) {{ throw 'rights' }}
}} finally {{ Remove-Item -Recurse -Force $work }}
"""

REMOVE = r"""
$ErrorActionPreference = 'Stop'
$env:PSModulePath = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\Modules"
$made = Get-LocalUser -Name '{name}' -ErrorAction SilentlyContinue
if ($made) {{
    Get-CimInstance Win32_UserProfile | Where-Object {{ $_.SID -eq $made.SID.Value }} | Remove-CimInstance
    Remove-LocalUser -Name '{name}'
}}
Remove-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon\SpecialAccounts\UserList' -Name '{name}' -ErrorAction SilentlyContinue
"""


class Shut(Exception):
    pass


def me() -> str:
    import win32api
    import win32security as w

    return w.ConvertSidToStringSid(w.GetTokenInformation(w.OpenProcessToken(win32api.GetCurrentProcess(), 0x8), w.TokenUser)[0])


def account() -> str:
    return "Eevee-" + hashlib.sha256(me().encode()).hexdigest()[:10]


def who() -> str | None:
    import pywintypes
    import win32api
    import win32security as w

    try:
        return w.ConvertSidToStringSid(w.LookupAccountName(win32api.GetComputerName(), account())[0])
    except pywintypes.error:
        return None


def _elevated(script: str) -> None:
    import pywintypes
    import win32con
    import win32event
    import win32process
    from win32com.shell import shell, shellcon

    at = Path(os.environ["SystemRoot"]) / r"System32\WindowsPowerShell\v1.0\powershell.exe"
    said = base64.b64encode(script.encode("utf-16-le")).decode()
    try:
        ran = shell.ShellExecuteEx(fMask=shellcon.SEE_MASK_NOCLOSEPROCESS, lpVerb="runas", lpFile=str(at), nShow=win32con.SW_HIDE,
                                   lpParameters=f"-NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand {said}")
    except pywintypes.error as e:
        raise Shut("You said no to Windows." if e.winerror == 1223 else "Windows didn't start the setup.") from e
    win32event.WaitForSingleObject(ran["hProcess"], win32event.INFINITE)
    if win32process.GetExitCodeProcess(ran["hProcess"]):
        raise Shut("Windows couldn't make the account. A work or school PC may not allow it.")


def set_up(kept: Path) -> None:
    import win32crypt

    said = "aA1!" + secrets.token_urlsafe(36)
    kept.parent.mkdir(parents=True, exist_ok=True)
    told = kept.with_suffix(".new")
    told.write_text(said)
    try:
        _elevated(SETUP.format(name=account(), file=base64.b64encode(str(told).encode()).decode()))
    finally:
        told.unlink(missing_ok=True)
    kept.write_bytes(win32crypt.CryptProtectData(said.encode(), None, None, None, None, 1))


def remove(kept: Path) -> None:
    if who():
        _elevated(REMOVE.format(name=account()))
    kept.unlink(missing_ok=True)


_works: dict[tuple[str, int], bool] = {}


def _word(kept: Path) -> str:
    import win32crypt

    return win32crypt.CryptUnprotectData(kept.read_bytes(), None, None, None, 0)[1].decode()


def ready(kept: Path) -> bool:
    import win32con
    import win32security as w

    try:
        mark = str(kept), kept.stat().st_mtime_ns
    except OSError:
        return False
    if who() is None:
        return False
    if not _works.get(mark):
        try:
            w.LogonUser(account(), ".", _word(kept), win32con.LOGON32_LOGON_INTERACTIVE, win32con.LOGON32_PROVIDER_DEFAULT).Close()
            _works[mark] = True
        except Exception:
            return False
    return True


def _sid(text: str):
    import win32security

    return win32security.ConvertStringSidToSid(text)


def _has(acl, sid, rights: int, flags: int) -> bool:
    for i in range(acl.GetAceCount() if acl else 0):
        (its, how), mask, who = acl.GetAce(i)[:3]
        if its == 0 and who == sid and mask & rights == rights and how & 0xF == flags:
            return True
    return False


def rule(path: Path, who: str, rights: int, flags: int = DOWN) -> None:
    import win32security as w

    sid, text, info = _sid(who), str(path), w.DACL_SECURITY_INFORMATION
    given = w.GetNamedSecurityInfo(text, w.SE_FILE_OBJECT, info) if flags else w.GetFileSecurity(text, info)
    acl = given.GetSecurityDescriptorDacl()
    if acl is None or _has(acl, sid, rights, flags):
        return
    acl.SetEntriesInAcl([{"AccessPermissions": rights, "AccessMode": 1, "Inheritance": flags,
                          "Trustee": {"TrusteeForm": 0, "TrusteeType": 0, "Identifier": sid, "MultipleTrustee": None, "MultipleTrusteeOperation": 0}}])
    if flags:
        w.SetNamedSecurityInfo(text, w.SE_FILE_OBJECT, info, None, None, acl, None)
        return
    was = given.GetSecurityDescriptorControl()[0]
    given.SetSecurityDescriptorDacl(1, acl, 0)
    if was & 0x0400:
        given.SetSecurityDescriptorControl(0x0500, 0x0500)
    if was & 0x1000:
        given.SetSecurityDescriptorControl(0x1000, 0x1000)
    w.SetFileSecurity(text, info, given)


def up(path: Path, top: Path, who: str) -> None:
    for p in path.parents:
        if p != top and not p.is_relative_to(top):
            return
        rule(p, who, SEEN, 0)


def _low(flags: int):
    import win32security as w

    acl = w.ACL()
    acl.AddMandatoryAce(w.ACL_REVISION_DS, flags, 1, _sid(LOW))
    return acl


def readable(path: Path, top: Path, who: str) -> None:
    if path.exists():
        rule(path, who, READ, DOWN if path.is_dir() else 0)
        up(path, top, who)


def given_over(path: Path, top: Path, who: str) -> None:
    import win32security as w

    rule(path, who, CHANGE)
    w.SetNamedSecurityInfo(str(path), w.SE_FILE_OBJECT, 0x10, None, None, None, _low(DOWN))
    up(path, top, who)


def command(kept: Path, program: list[str]) -> list[str]:
    return [sys.executable, "-I", str(Path(__file__).resolve()), "out", str(kept), *program]


def wiping(kept: Path, box: str) -> list[str]:
    return [sys.executable, "-I", str(Path(__file__).resolve()), "wipe", str(kept), box]


def _token():
    import win32api
    import win32con
    import win32security as w

    mine = w.OpenProcessToken(win32api.GetCurrentProcess(), win32con.TOKEN_ALL_ACCESS)
    user = w.GetTokenInformation(mine, w.TokenUser)[0]
    groups = [g for g, _ in w.GetTokenInformation(mine, w.TokenGroups) if w.ConvertSidToStringSid(g) in OFF]
    less = w.CreateRestrictedToken(mine, 0x1 | 0x4, [(g, 0) for g in groups], [], [])
    acl = w.ACL()
    for s in (user, _sid("S-1-5-18")):
        acl.AddAccessAllowedAce(w.ACL_REVISION, win32con.GENERIC_ALL, s)
    w.SetTokenInformation(less, w.TokenDefaultDacl, acl)
    w.SetTokenInformation(less, w.TokenIntegrityLevel, (_sid(LOW), 0x20))
    return less


def _stage(sid: str):
    import win32con
    import win32security as w
    import win32service

    acl = w.ACL()
    for s in (me(), sid, "S-1-5-18"):
        acl.AddAccessAllowedAce(w.ACL_REVISION, win32con.GENERIC_ALL, _sid(s))
    about = w.SECURITY_DESCRIPTOR()
    about.SetSecurityDescriptorDacl(1, acl, 0)
    about.SetSecurityDescriptorSacl(1, _low(0), 0)
    may = w.SECURITY_ATTRIBUTES()
    may.bInheritHandle = False
    may.SECURITY_DESCRIPTOR = about
    before, called = win32service.GetProcessWindowStation(), f"eevee-{secrets.token_hex(8)}"
    place = win32service.CreateWindowStation(called, 0, win32con.GENERIC_ALL, may)
    place.SetProcessWindowStation()
    try:
        desk = win32service.CreateDesktop("default", 0, win32con.GENERIC_ALL, may)
    finally:
        before.SetProcessWindowStation()
    return (place, desk), f"{called}\\default"


def _names(sid: str) -> None:
    import ctypes
    from ctypes import wintypes as t

    import win32security as w

    class Text(ctypes.Structure):
        _fields_ = [("long", t.USHORT), ("most", t.USHORT), ("text", t.LPWSTR)]

    class About(ctypes.Structure):
        _fields_ = [("size", t.ULONG), ("root", t.HANDLE), ("name", ctypes.POINTER(Text)), ("how", t.ULONG), ("security", t.LPVOID), ("quality", t.LPVOID)]

    session = t.DWORD()
    ctypes.windll.kernel32.ProcessIdToSessionId(os.getpid(), ctypes.byref(session))
    for name in (f"\\Sessions\\{session.value}\\BaseNamedObjects", f"\\Sessions\\BNOLINKS\\{session.value}"):
        text, held = Text(len(name) * 2, len(name) * 2 + 2, name), t.HANDLE()
        about = About(ctypes.sizeof(About), None, ctypes.pointer(text), 0x40, None, None)
        if ctypes.windll.ntdll.NtOpenDirectoryObject(ctypes.byref(held), 0x60000, ctypes.byref(about)) < 0:
            continue
        try:
            given = w.GetKernelObjectSecurity(held.value, w.DACL_SECURITY_INFORMATION)
            acl = given.GetSecurityDescriptorDacl()
            if acl is not None and not _has(acl, _sid(sid), NAMES, 0):
                acl.AddAccessAllowedAce(w.ACL_REVISION, NAMES, _sid(sid))
                given.SetSecurityDescriptorDacl(1, acl, 0)
                w.SetKernelObjectSecurity(held.value, w.DACL_SECURITY_INFORMATION, given)
        except Exception:
            continue
        finally:
            ctypes.windll.kernel32.CloseHandle(held)


def _job():
    import win32job

    job = win32job.CreateJobObject(None, "")
    limits = win32job.QueryInformationJobObject(job, win32job.JobObjectExtendedLimitInformation)
    limits["BasicLimitInformation"]["LimitFlags"] = win32job.JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
    win32job.SetInformationJobObject(job, win32job.JobObjectExtendedLimitInformation, limits)
    return job


def _shared() -> list[int]:
    import win32api
    import win32con

    held = [win32api.GetStdHandle(h) for h in (win32api.STD_INPUT_HANDLE, win32api.STD_OUTPUT_HANDLE, win32api.STD_ERROR_HANDLE)]
    for h in held:
        if h:
            win32api.SetHandleInformation(h, win32con.HANDLE_FLAG_INHERIT, win32con.HANDLE_FLAG_INHERIT)
    return [int(h or 0) for h in held]


def _let_go() -> None:
    import win32api

    for which in (win32api.STD_INPUT_HANDLE, win32api.STD_OUTPUT_HANDLE):
        with contextlib.suppress(Exception):
            win32api.CloseHandle(win32api.GetStdHandle(which))


def _started(name: str, word: str, line: str, desk: str, env: dict[str, str]) -> tuple[int, int]:
    import ctypes
    from ctypes import wintypes as t

    class Startup(ctypes.Structure):
        _fields_ = [("cb", t.DWORD), ("r", t.LPWSTR), ("desk", t.LPWSTR), ("title", t.LPWSTR), *[(f"n{i}", t.DWORD) for i in range(7)], ("flags", t.DWORD),
                    ("show", t.WORD), ("more", t.WORD), ("bytes", t.LPVOID), ("input", t.HANDLE), ("output", t.HANDLE), ("error", t.HANDLE)]

    class Made(ctypes.Structure):
        _fields_ = [("process", t.HANDLE), ("thread", t.HANDLE), ("pid", t.DWORD), ("tid", t.DWORD)]

    start, made = Startup(cb=ctypes.sizeof(Startup), desk=desk, flags=0x100), Made()
    start.input, start.output, start.error = _shared()
    block = ctypes.create_unicode_buffer("".join(f"{k}={v}\0" for k, v in sorted(env.items(), key=lambda x: x[0].upper())) + "\0")
    begin = ctypes.WinDLL("advapi32", use_last_error=True).CreateProcessWithLogonW
    begin.argtypes = [t.LPCWSTR, t.LPCWSTR, t.LPCWSTR, t.DWORD, t.LPCWSTR, t.LPWSTR, t.DWORD, t.LPVOID, t.LPCWSTR, t.LPVOID, t.LPVOID]
    if not begin(name, ".", word, 1, None, ctypes.create_unicode_buffer(line, 1024), 0x4 | 0x400 | 0x08000000, block, os.getcwd(), ctypes.byref(start), ctypes.byref(made)):
        raise ctypes.WinError(ctypes.get_last_error())
    return made.process, made.thread


def outside(kept: Path, what: dict) -> int:
    import win32api
    import win32event
    import win32job
    import win32process

    sid = who()
    if sid is None or not kept.is_file():
        raise Shut("Coding agents aren't set up on this PC.")
    word = _word(kept)
    _names(sid)
    stage, desk = _stage(sid)
    job = _job()
    line = subprocess.list2cmdline([sys.executable, "-I", str(Path(__file__).resolve()), "in"])
    process, thread = _started(account(), word, line, desk, {**os.environ, "EEVEE_RUNS": json.dumps(what)})
    try:
        win32job.AssignProcessToJobObject(job, process)
    except Exception:
        win32api.TerminateProcess(process, 1)
        raise
    win32process.ResumeThread(thread)
    _let_go()
    win32event.WaitForSingleObject(process, win32event.INFINITE)
    code = win32process.GetExitCodeProcess(process)
    del stage
    return code


def _wipe(box: str) -> int:
    import win32api
    import win32process
    import win32security as w

    for pid in win32process.EnumProcesses():
        if pid not in (0, os.getpid(), os.getppid()):
            with contextlib.suppress(Exception):
                win32api.TerminateProcess(win32api.OpenProcess(1, False, pid), 1)
    import win32profile

    mine = Path(win32profile.GetUserProfileDirectory(w.OpenProcessToken(win32process.GetCurrentProcess(), w.TOKEN_QUERY)))
    everyone = w.ACL()
    everyone.AddAccessAllowedAceEx(w.ACL_REVISION, DOWN, 0x1F01FF, _sid("S-1-1-0"))

    def again(do, where, _):
        for at in (os.path.dirname(where), where):
            with contextlib.suppress(Exception):
                w.SetNamedSecurityInfo(at, w.SE_FILE_OBJECT, w.DACL_SECURITY_INFORMATION, None, None, everyone, None)
            with contextlib.suppress(OSError):
                os.chmod(at, 0o700)
        with contextlib.suppress(OSError):
            shutil.rmtree(where) if do in (os.scandir, os.listdir, os.open) else do(where)

    for one in [o for at in (box, mine / "AppData/LocalLow", mine / "AppData/Local/Temp") if at and os.path.isdir(at) for o in Path(at).iterdir()]:
        if one.is_dir() and not one.is_symlink() and not one.is_junction():
            shutil.rmtree(one, onexc=again)
        else:
            with contextlib.suppress(OSError):
                one.rmdir() if one.is_junction() else one.unlink()
    return 0


def inside() -> int:
    import win32api
    import win32con
    import win32event
    import win32process
    import win32security as w

    what = json.loads(os.environ.pop("EEVEE_RUNS"))
    alone = w.ACL()
    alone.AddAccessAllowedAce(w.ACL_REVISION, win32con.GENERIC_ALL, _sid("S-1-5-18"))
    alone.AddAccessAllowedAce(w.ACL_REVISION, win32con.READ_CONTROL, _sid("S-1-3-4"))
    w.SetSecurityInfo(win32api.GetCurrentProcess(), w.SE_KERNEL_OBJECT, w.DACL_SECURITY_INFORMATION - 0x80000000, None, None, alone, None)
    if "wipe" in what:
        return _wipe(what["wipe"])
    start = win32process.STARTUPINFO()
    start.dwFlags = win32con.STARTF_USESTDHANDLES
    start.hStdInput, start.hStdOutput, start.hStdError = _shared()
    process, _, _, _ = win32process.CreateProcessAsUser(_token(), None, subprocess.list2cmdline(what["run"]), None, None, True, win32con.CREATE_NO_WINDOW | win32con.CREATE_UNICODE_ENVIRONMENT, dict(os.environ), None, start)
    _let_go()
    win32event.WaitForSingleObject(process, win32event.INFINITE)
    return win32process.GetExitCodeProcess(process)


if __name__ == "__main__":
    try:
        code = inside() if sys.argv[1] == "in" else outside(Path(sys.argv[2]), {"wipe": sys.argv[3]} if sys.argv[1] == "wipe" else {"run": sys.argv[3:]})
    except Exception as e:
        print(f"{type(e).__name__}: {e}", file=sys.stderr, flush=True)
        code = LATE
    os._exit(code & 0xFF)
