import pytest

from eevee_brain.echo import OwnVoice


def talking(*said, ended=None):
    now = [100.0]
    own = OwnVoice(lambda: now[0])
    own.started()
    for text in said:
        own.says(text)
    if ended is not None:
        own.stopped()
        now[0] += ended
    return own


CALENDAR = "You've nothing on your calendar today."


@pytest.mark.parametrize("heard", ["Nothing on your calendar.", "nothing on your calender today", "You've nothing on", "Nothing", "you have nothing on your calendar today", "On your calendar"])
def test_its_own_words_are_let_go_while_it_speaks(heard):
    assert talking(CALENDAR).without(heard) == ""


@pytest.mark.parametrize("heard", ["Nothing on your calendar today.", "on your calendar today", "today", "calendar today"])
def test_the_end_of_it_is_let_go_just_after(heard):
    assert talking(CALENDAR, ended=1.0).without(heard) == ""


@pytest.mark.parametrize("said,heard", [
    (CALENDAR, "What about tomorrow?"), (CALENDAR, "Add lunch with Asha on Friday"), (CALENDAR, "Is there anything on my calendar tomorrow"),
    ("I can stop the music or play something else.", "stop"), ("I can stop the music.", "Never mind"), ("It's nine degrees in Tokyo.", "And in Osaka?"),
])
def test_the_user_is_heard_while_it_speaks(said, heard):
    assert talking(said).without(heard) == heard


def test_an_answer_that_repeats_a_few_words_is_heard():
    asked = talking("Do you want me to play Midnight City by M83?", ended=0.8)
    assert asked.without("Play Midnight City") == "Play Midnight City"
    assert asked.without("Yes please") == "Yes please"
    assert talking("I've written it. Say send the message when it's right.", ended=1.0).without("Send the message") == "Send the message"
    assert talking("I've written it. Say send the message when it's right.").without("send the message") == ""


def test_the_users_words_after_its_own_are_kept():
    own = talking(CALENDAR)
    assert own.without("nothing on your calendar today what about tomorrow") == "what about tomorrow"
    assert own.without("Nothing on your calendar today. Stop.") == "Stop."


def test_later_anything_goes():
    assert talking(CALENDAR, ended=3).without("Nothing on your calendar today") == "Nothing on your calendar today"
    assert OwnVoice().without("Nothing on your calendar") == "Nothing on your calendar"
