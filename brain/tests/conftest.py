import pytest

from eevee_brain import music, pictures


@pytest.fixture(autouse=True)
def nothing_from_the_internet(monkeypatch):
    async def nowhere(_address):
        return False

    monkeypatch.setattr(pictures, "_public", nowhere)
    for name in ("OPENVERSE", "WIKIPEDIA", "YOUTUBE", "DUCK", "BING"):
        monkeypatch.setattr(pictures, name, "http://127.0.0.1:9")


@pytest.fixture(autouse=True)
def no_real_spotify(monkeypatch):
    async def ready():
        pass

    async def script(_script, timeout=10):
        return "off"

    monkeypatch.setattr(music, "ready", ready)
    monkeypatch.setattr(music, "_osascript", script)
