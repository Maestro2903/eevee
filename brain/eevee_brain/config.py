import ipaddress
import json
import os
from dataclasses import dataclass, field
from pathlib import Path
from urllib.parse import urlsplit

from .minds import MINDS

DATA_DIR = Path.home() / "Library/Application Support/Eevee"


def _spotify_client_id() -> str:
    if found := os.environ.get("EEVEE_SPOTIFY_CLIENT_ID", "").strip():
        return found
    try:
        return (DATA_DIR / "spotify_client_id").read_text().strip()
    except OSError:
        return ""


@dataclass
class Relay:

    url: str = ""
    key: str = field(default="", repr=False)
    mac: str = field(default="", repr=False)
    agents: bool = False
    mind: str = "claude"


def relay(data_dir: str) -> Relay:
    try:
        found = json.loads((Path(data_dir) / "cloud.json").read_text())
        return Relay(str(found["url"]), str(found["key"]), str(found.get("mac") or found["key"]), found.get("agents") is True, str(found.get("mind") or "claude"))
    except (OSError, ValueError, KeyError, TypeError):
        return Relay()


@dataclass
class Config:
    token: str
    deepgram_key: str = field(default="", repr=False)
    anthropic_key: str = field(default="", repr=False)
    mind: str = "claude"
    mind_key: str = field(default="", repr=False)
    mind_url: str = ""
    mind_talk: str = ""
    effort: str = "low"
    mind_work: str = ""
    accounts: dict = field(default_factory=dict, repr=False)
    work_mind: str = ""
    work_model: str = ""
    speech: str = "deepgram"
    eleven_key: str = field(default="", repr=False)
    eleven_voice: str = "EXAVITQu4vr4xnSDxMaL"
    mac_voice: str = ""
    spotify_token: str = field(default="", repr=False)
    mail_address: str = ""
    mail_password: str = field(default="", repr=False)
    google_key: str = field(default="", repr=False)
    vault_key: str = field(default="", repr=False)
    chat_lock: str = field(default="", repr=False)
    login_lock: str = field(default="", repr=False)
    google_address: str = ""
    spotify_client_id: str = field(default_factory=lambda: _spotify_client_id())
    phones: str = field(default="", repr=False)
    relay: Relay | None = None
    away: bool = False
    mac_name: str = ""
    voice: str = "aura-2-thalia-en"
    language: str = "en-IN"
    name: str = ""
    answers: bool = True
    calls_you: str = "boss"
    model: str = "claude-haiku-5-5"
    agent_model: str = "claude-sonnet-5-6"
    best_model: str = "claude-opus-5-6"
    learn: bool = True
    data_dir: str = str(DATA_DIR)
    folder: str = str(Path.home() / "Eevee")
    deepgram_ws: str = "wss://api.deepgram.com"
    deepgram_http: str = "https://api.deepgram.com"
    anthropic_url: str = "https://api.anthropic.com"
    eleven_ws: str = "wss://api.elevenlabs.io"
    eleven_http: str = "https://api.elevenlabs.io"
    mind_test_url: str = ""
    spotify_api: str = "https://api.spotify.com"
    spotify_accounts: str = "https://accounts.spotify.com"
    idle_secs: float = 15.0

    @classmethod
    def from_json(cls, line: str) -> "Config":
        data = json.loads(line)
        known = {k: v for k, v in data.items() if k in cls.__dataclass_fields__ and v is not None}
        config = cls(**known)
        if not config.token:
            raise ValueError("a session token is required")
        if os.environ.get("EEVEE_DEMO") != "1":
            for name in (
                "deepgram_ws", "deepgram_http", "anthropic_url", "spotify_api", "spotify_accounts",
                "data_dir", "folder", "eleven_ws", "eleven_http", "mind_test_url",
            ):
                setattr(config, name, cls.__dataclass_fields__[name].default)
        config.settle()
        return config

    def settle(self) -> None:
        if self.mind not in MINDS or self.mind == "own" and not safe_address(self.mind_url):
            self.mind = "claude"
        if self.speech not in ("deepgram", "elevenlabs", "mac"):
            self.speech = "deepgram"
        mind = MINDS[self.mind]
        if self.mind != "own":
            self.mind_url = ""
        if self.mind != "claude" or self.mind_talk or self.mind_work:
            talk = self.mind_talk or mind.talk
            self.model = talk
            self.agent_model = self.mind_work or mind.work or talk
            self.best_model = self.mind_work or mind.best or talk


    @property
    def having(self) -> dict[str, tuple[str, str]]:
        given = {i: (str(a.get("key") or ""), str(a.get("url") or "")) for i, a in self.accounts.items() if i in MINDS and isinstance(a, dict)}
        if (own := given.get("own")) and not safe_address(own[1]):
            del given["own"]
        if not given:
            return {self.mind: (self.anthropic_key if self.mind == "claude" else self.mind_key, self.mind_url)}
        return {i: (key, url if i == "own" else "") for i, (key, url) in given.items()}

    def account(self, company: str) -> tuple[str, str]:
        return self.having.get(company, ("", ""))


def safe_address(url: str) -> bool:
    at = urlsplit(url)
    if not at.hostname or at.username or at.password or at.query or at.fragment:
        return False
    if at.scheme == "https":
        return True
    try:
        near = ipaddress.ip_address(at.hostname)
        return at.scheme == "http" and (near.is_loopback or near.is_private)
    except ValueError:
        return at.scheme == "http" and (at.hostname == "localhost" or at.hostname.endswith(".local"))
