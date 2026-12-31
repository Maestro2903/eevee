import pytest

from eevee_brain import pictures


@pytest.fixture(autouse=True)
def nothing_from_the_internet(monkeypatch):
    async def nowhere(_address):
        return False

    monkeypatch.setattr(pictures, "_public", nowhere)
    for name in ("OPENVERSE", "WIKIPEDIA", "YOUTUBE", "DUCK", "BING"):
        monkeypatch.setattr(pictures, name, "http://127.0.0.1:9")
