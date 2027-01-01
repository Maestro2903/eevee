import asyncio
import sqlite3
import time

import aiosqlite
from langgraph.checkpoint.sqlite.aio import AsyncSqliteSaver

from eevee_brain import texts
from eevee_brain.agent import Agent
from eevee_brain.news import New, News
from eevee_brain.thread import deed
from eevee_brain.tools import build_tools
from test_again import asked_of, ended, write
from test_backup import WORDS
from test_backup import Mac as Desk
from test_brain import HELLO, Rig
from test_texts import Mac


async def test_what_is_watched_holds_other_peoples_words():
    async with Rig([HELLO]) as rig:
        given = {"action": "list"}
        assert "ivory" not in deed("tell_me_when", given, {"watching": [{"said": "x", "last": {"line": "the ivory code"}}]})
        rig.kit.outside = rig.kit.tainted = False
        tool = next(f for f in build_tools(rig.kit, None) if f.__name__ == "tell_me_when")

        class Params:
            arguments = given

            async def result_callback(self, result, **_):
                self.result = result

        await tool(Params(), action="list")
        assert rig.kit.outside and rig.kit.tainted


async def test_a_tapped_choice_asked_again_is_still_no_word_of_theirs():
    async with Rig([HELLO]) as rig:
        await rig.open_voice(**{"x-eevee-mode": "written"})
        await write(rig, "Send it now", tapped=True)
        await ended(rig)
        talk = rig.kit.knowledge.newest_talk()[0]
        row = next(r for r in rig.kit.knowledge.story(talk) if r["who"] == "User")
        assert not rig.kit.knowledge.was_given(row["id"])
        rig.kit.said, rig.kit.outside = "", False
        rig.brain.state.current["session"].said.clear()
        count = len(asked_of(rig))
        await write(rig, "Send it now", again=True)
        await rig.until(lambda _: len(asked_of(rig)) > count, 15)
        assert rig.kit.said == "" and rig.kit.outside


async def test_texts_begin_where_they_are_even_if_the_first_look_failed(tmp_path, monkeypatch):
    monkeypatch.setattr(texts, "LOOKS", 0.05)
    mac = Mac(tmp_path)
    for i in range(120):
        mac.add(1, f"old {i}", ago=9000)
    mac.db.commit()
    ask, heard, down = mac.t._ask, [], [True]

    def sometimes(question, given=()):
        if down[0]:
            raise texts.ActionError("locked")
        return ask(question, given)

    monkeypatch.setattr(mac.t, "_ask", sometimes)
    mac.t.arrived = heard.append
    await mac.t.turn(True)
    await asyncio.sleep(0.2)
    down[0] = False
    await asyncio.sleep(0.3)
    mac.add(1, "new one", ago=0)
    mac.db.commit()
    end = time.monotonic() + 3
    while not heard and time.monotonic() < end:
        await asyncio.sleep(0.02)
    await mac.t.close()
    assert [n.text for n in heard] == ["new one"]


def test_a_reply_goes_back_the_way_it_came():
    news = News(None, None, None, None, lambda: [])
    for app, tool in (("Messages", "send_text"), ("WhatsApp", "send_whatsapp"), ("Instagram", "send_instagram")):
        news._told = (time.monotonic(), [New(app, "1", "Mona", False, "Mona", "hi")])
        assert f"use {tool} with" in news.note()


async def test_an_old_backup_undoes_no_newer_correction(tmp_path):
    (tmp_path / "a").mkdir()
    (tmp_path / "b").mkdir()
    old, new = Desk(tmp_path / "a"), Desk(tmp_path / "b")
    old.k.add_word("Shreya", "shria")
    new.k.add_word("Shriya", "shria")
    await old.save(tmp_path / "x.eevee", WORDS)
    await new.restore(tmp_path / "x.eevee", WORDS)
    assert [w["meant"] for w in new.k.vocabulary()] == ["Shriya"]




async def test_a_busy_database_is_waited_for(tmp_path):
    db = sqlite3.connect(tmp_path / "agent.db", isolation_level=None, timeout=0)
    db.execute("CREATE TABLE x(a)")
    db.execute("BEGIN EXCLUSIVE")
    asyncio.get_running_loop().call_later(0.5, db.execute, "COMMIT")
    async with aiosqlite.connect(tmp_path / "agent.db", timeout=0) as conn:
        await Agent._set_up(AsyncSqliteSaver(conn))
        assert await (await conn.execute("SELECT count(*) FROM checkpoints")).fetchone() == (0,)
    db.close()
