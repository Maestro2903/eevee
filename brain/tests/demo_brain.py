import asyncio
import datetime as dt

from eevee_brain import mail, music
from eevee_brain.__main__ import main as run

TRACK = {"playing": True, "title": "Midnight City", "artist": "M83", "album": "Hurry Up, We're Dreaming",
         "artwork": None, "position": 74.0, "duration": 243.0, "volume": 60.0}
LETTERS = [
    ("Nachos", "nachos@example.com", "Friday lunch?", "Are you free on Friday? I found a place near the beach that does a good thali.\n\nNachos", 1, True),
    ("Orbit Labs", "people@orbit.example", "Your references", "Hi Asha,\n\nWe have sent the reference letter you asked for. Tell us if you need it on paper.\n\nRegards,\nPeople team", 4, True),
    ("Indian Railways", "tickets@rail.example", "Booking confirmed: Chennai to Puducherry", "Coach C2, seat 41. Departs 06:35.", 26, False),
    ("Ravi Kumar", "ravi@example.com", "Re: Payments talk", "The slides look good. I would cut the third section.", 50, False),
]


def letter(i):
    name, address, subject, text, hours, unread = LETTERS[i]
    at = dt.datetime.now().astimezone() - dt.timedelta(hours=hours)
    return {"id": f"i{i}", "from": name, "address": address, "subject": subject, "unread": unread,
            "date": at.isoformat(timespec="seconds"), "text": text, "attachments": [], "to": "you@gmail.com",
            "message_id": "", "references": "", "reply_to": address}


async def control(action):
    if action in ("toggle", "play", "pause"):
        TRACK["playing"] = action == "play" or (action == "toggle" and not TRACK["playing"])
    return dict(TRACK)


async def adjust(what, value):
    TRACK["position" if what == "seek" else "volume"] = value
    return dict(TRACK)


async def now_playing():
    return dict(TRACK)


async def play_uri(_uri):
    return dict(TRACK)


async def find(_self, query="", limit=8):
    return [m for m in map(letter, range(len(LETTERS))) if query.lower() in str(m).lower()][:limit]


async def read(_self, id_):
    return letter(int(id_[1:]))


async def send(_self, to, _subject, _body, _answering=None):
    return f"Sent to {to}."


music.control, music.adjust, music.now_playing, music.play_uri = control, adjust, now_playing, play_uri
mail.Mail.find, mail.Mail.read, mail.Mail.send = find, read, send
mail.Mail.connected = property(lambda _self: True)
asyncio.run(run())
