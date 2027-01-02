import sys

import pytest

from eevee_brain import music, pictures

ON_THE_MAC = {
    "test_the_mac_is_checked_without_asking", "test_finding_folders_and_files", "test_devices_are_not_read", "test_spending_adds_up_and_keeps_no_words", "test_names_are_expected_when_they_are_likely",
    "test_whatsapp_reads_freely_and_sends_only_after_a_yes", "test_instagram_looks_when_asked_and_sends_after_a_yes", "test_everything_comes_back_on_a_new_mac", "test_reading_the_mac", "test_a_picture_is_made_small_enough_to_look_at",
    "test_an_alias_never_shows_what_it_points_to", "test_a_phone_that_comes_back_gets_the_screen_but_no_old_questions", "test_a_terminal_only_where_this_mac_allows_it", "test_a_terminal_that_prints_without_end_waits_for_the_phone",
    "test_files_are_shown_only_where_allowed_and_a_part_at_a_time", "test_a_flight_and_the_clock_change_are_followed", "test_a_sleeping_mac_catches_up_once",
}


def pytest_collection_modifyitems(items):
    for item in items if sys.platform == "win32" else ():
        if item.path.name == "test_coders.py" or item.originalname in ON_THE_MAC:
            item.add_marker(pytest.mark.skip(reason="only on a Mac"))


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
