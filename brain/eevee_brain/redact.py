import math
import re
from collections import Counter

GONE = "(a key, left out by Eevee)"
_KEYS = re.compile(
    r"-----BEGIN[ A-Z0-9_-]{0,100}PRIVATE KEY(?: BLOCK)?-----[\s\S]*?(?:-----END[ A-Z0-9_-]{0,100}KEY(?: BLOCK)?-----|\Z)"
    r"|\bsk-(?:ant|proj|svcacct|admin|or-v\d)-[\w-]{16,}|\bsk-[A-Za-z0-9]{32,}\b"
    r"|\b(?:A3T[A-Z0-9]|AKIA|ASIA|ABIA|ACCA)[A-Z2-7]{16}\b"
    r"|\bgh[pousr]_[0-9A-Za-z]{36,}|\bgithub_pat_\w{40,}|\bglpat-[\w-]{20,}"
    r"|\bAIza[\w-]{35}|\bya29\.[\w-]{20,}|\bAQ\.[\w-]{30,}|\bGOCSPX-[\w-]{20,}"
    r"|\bgsk_[A-Za-z0-9]{40,}|\bnvapi-[\w-]{40,}|\bbb_(?:live|test)_[\w-]{16,}|\bxai-[A-Za-z0-9]{40,}|\bcsk-[a-z0-9]{40,}|\bpplx-[A-Za-z0-9]{40,}"
    r"|\b(?:ntn|secret)_[A-Za-z0-9]{40,}|\blin_(?:api|oauth)_[A-Za-z0-9]{32,}|\bvc[pkiar]_[A-Za-z0-9]{24,}|\btskey-[a-z]+-[\w-]{16,}|\b\d{8,10}:AA[\w-]{32,}"
    r"|\bfigd_[\w-]{36,}|\bglsa_[\w]{32,}|\bsbp_[a-f0-9]{40}|\bpypi-[\w-]{40,}|\bdapi[a-f0-9]{32}|\bsntry[su]_[\w+/=-]{40,}"
    r"|\bxox[abeprs]-[\w-]{20,}|\bxapp-[\w-]{20,}"
    r"|\b(?:sk|rk|whsec)_(?:(?:test|live|prod)_)?[A-Za-z0-9]{20,}"
    r"|\bcf(?:k|ut|at|oat)_[\w-]{30,}|\bnpm_[A-Za-z0-9]{36}|\bhf_[A-Za-z]{34}|\bSG\.[\w.-]{40,}|\bdop_v1_[a-f0-9]{64}|\bhvs\.[\w-]{60,}"
    r"|\bey[A-Za-z0-9]{17,}\.ey[\w/-]{17,}\.[\w/-]{10,}={0,2}"
)
_BASIC = re.compile(r"(authorization[\"']?\s*[:=]\s*[\"']?basic\s+)[A-Za-z0-9+/]{8,}={0,2}", re.IGNORECASE)
_NAMED = re.compile(
    r"""(?P<name>[\w.-]{0,50}?(?:access|auth|api|credential|creds|key|passw(?:or)?d|passphrase|secret|token)[\w.-]{0,20}["']?\s{0,3}(?:=>|:=|=|:)\s{0,3}(?:bearer\s+)?["'`]?)"""
    r"""(?P<value>[\w.=+/~!@#$%^&*-]{10,200})""",
    re.IGNORECASE,
)
_IN_ADDRESS = re.compile(r"(?P<name>\b[a-z][a-z0-9+.-]{1,20}://[^\s:/@]{0,80}:)(?P<value>[^\s/@]{3,200})(?=@)", re.IGNORECASE)


def _random(text: str) -> bool:
    if not re.search(r"\d", text) or not re.search(r"[A-Za-z]", text):
        return False
    n = len(text)
    return -sum(c / n * math.log2(c / n) for c in Counter(text).values()) >= 3.2


_AN_ID = re.compile(r"[A-Z][A-Z0-9_]{1,12}-\d{1,8}")
_PAGES = {"nextpagetoken", "pagetoken", "prevpagetoken", "previouspagetoken", "nexttoken", "synctoken", "nextsynctoken", "continuationtoken", "cursortoken"}
_IDS = {"key", "issuekey", "projectkey", "parentkey", "epickey"}


def _left_out(m: re.Match) -> str:
    bare = re.split(r"[\"'\s:=]", m["name"], maxsplit=1)[0]
    name = "" if bare.isupper() or m["value"].startswith("EAA") else re.sub(r"[^a-z]", "", bare.lower())
    plain = name in _PAGES or name in _IDS and _AN_ID.fullmatch(m["value"])
    return m["name"] + GONE if _random(m["value"]) and not plain else m[0]


def redact(text: str) -> str:
    text = _BASIC.sub(rf"\1{GONE}", _KEYS.sub(GONE, text))
    text = _IN_ADDRESS.sub(lambda m: m["name"] + GONE, text)
    return _NAMED.sub(_left_out, text)
