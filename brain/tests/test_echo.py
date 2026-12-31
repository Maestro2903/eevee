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


SAID = ("It's 82% and charging. You've nothing on your calendar today, but tomorrow at 9:30 you have a review with Asha at the harbour office. "
        "Your portfolio folder is open. I found three laptops under ₹60,000 and the second one lasts longest.")


@pytest.mark.parametrize("heard", [
    "Eighty two percent and charging", "Nothing on your table.", "nothing on your calender", "You have nothing on your calendar today but tomorrow at nine thirty",
    "a review with Usher at the harbor office", "port folio folder is open", "found three laptops under sixty thousand", "I found three lap tops under 60000 rupees and the second",
    "second one last longest", "review with Asha at the hardware office",
])
def test_misheard_echoes_are_let_go(heard):
    assert talking(SAID).theirs(heard) == ""


@pytest.mark.parametrize("heard", ["What about Friday evening?", "Stop", "Open the downloads folder", "Is the first one cheaper", "No", "wait", "Eevee", "move it to ten o'clock", "who is Asha then"])
def test_the_user_still_gets_through(heard):
    assert talking(SAID).theirs(heard) == heard


def test_scraps_and_faint_words_dont_interrupt():
    now = [100.0]
    own = OwnVoice(lambda: now[0])
    own.started()
    own.says(SAID)
    assert own.theirs("lantern") == own.theirs("green lantern") == ""
    now[0] += 4
    assert own.theirs("lantern") == "" and own.theirs("green lantern") == "green lantern"
    assert own.theirs("green lantern please", 0.4) == "" and own.theirs("stop", 0.4) == "stop"
    own.stopped()
    assert own.theirs("Lantern", 0.4) == "Lantern", "a one-word answer counts once it's quiet"


def test_a_yes_is_never_taken_from_the_loudspeaker():
    assert talking("Shall I send it? Say yes or send it.").theirs("yes") == ""
    assert talking("I've written it.").theirs("yes") == ""
    assert talking("I've written it.", ended=0.3).theirs("yes") == "yes"


def test_an_iphone_may_answer_later():
    now = [0.0]
    for far, left in ((False, "Nothing on your calendar today"), (True, "")):
        own = OwnVoice(lambda: now[0], far=far)
        own.started()
        own.says(CALENDAR)
        own.stopped()
        now[0] += 3.2
        assert own.theirs("Nothing on your calendar today") == left


@pytest.mark.parametrize("asked,answer", [
    ("Do you want the red one or the blue one?", "the red one"), ("Should I open it on the Mac or on the iPhone?", "on the Mac"), ("Tomorrow at five or at six?", "tomorrow at five"),
    ("Tomorrow at five or at six?", "at seven"), ("Shall I send it?", "yes send it to Ravi"), ("Should I delete the old file?", "don't delete the old file"), ("Is it nine or ten?", "ten thirty"),
])
def test_an_answer_that_uses_its_words_is_kept(asked, answer):
    assert talking(asked, ended=1.0).theirs(answer) == answer


@pytest.mark.parametrize("asked,answer", [("Do you want the red one or the blue one?", "the blue one"), ("Want me to open the calendar?", "open the calendar"), ("On the Mac or on the iPhone?", "on the iPhone")])
def test_the_last_words_are_its_own_only_for_a_moment(asked, answer):
    assert talking(asked, ended=0.6).theirs(answer) == ""
    assert talking(asked, ended=1.3).theirs(answer) == answer


def test_numbers_are_the_same_however_theyre_written():
    from eevee_brain.echo import _words

    for a, b in (("eighty two percent", "82%"), ("nine thirty", "9:30"), ("sixty thousand", "60,000"), ("twenty five", "25")):
        assert _words(a)[0][0] == _words(b)[0][0], (a, b)
    assert talking("It's at nine thirty.", ended=0.5).theirs("at 9:30") == ""
