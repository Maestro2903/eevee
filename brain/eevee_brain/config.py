import json
import os
from dataclasses import dataclass, field
from pathlib import Path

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


def relay(data_dir: str) -> Relay:
    try:
        found = json.loads((Path(data_dir) / "cloud.json").read_text())
        return Relay(str(found["url"]), str(found["key"]), str(found.get("mac") or found["key"]), found.get("agents") is True)
    except (OSError, ValueError, KeyError, TypeError):
        return Relay()


@dataclass
class Config:
    token: str
    deepgram_key: str = field(default="", repr=False)
    anthropic_key: str = field(default="", repr=False)
    spotify_token: str = field(default="", repr=False)
    mail_address: str = ""
    mail_password: str = field(default="", repr=False)
    spotify_client_id: str = field(default_factory=lambda: _spotify_client_id())
    phones: str = field(default="", repr=False)
    relay: Relay | None = None
    mac_name: str = ""
    voice: str = "aura-2-thalia-en"
    language: str = "en-IN"
    name: str = ""
    model: str = "claude-haiku-5-5"
    agent_model: str = "claude-sonnet-5-6"
    best_model: str = "claude-opus-5-6"
    learn: bool = True
    data_dir: str = str(DATA_DIR)
    folder: str = str(Path.home() / "Eevee")
    deepgram_ws: str = "wss://api.deepgram.com"
    deepgram_http: str = "https://api.deepgram.com"
    anthropic_url: str = "https://api.anthropic.com"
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
                "data_dir", "folder",
            ):
                setattr(config, name, cls.__dataclass_fields__[name].default)
        return config
