package com.eevee.android.alone

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AlikeTest {
    @Test fun addressesAreJudgedAsOnTheMac() {
        val all = doc(shared("addresses"))!!
        for (one in all.docs("names")) assertEquals("$one", one["out"], Rules.names(one.text("host"), one.text("said")))
        for (one in all.docs("opens")) assertEquals("$one", one["out"], Rules.mayOpen(one.text("address"), one.texts("known").toSet(), one.text("said")))
    }

    @Test fun itsOwnVoiceIsLetGoAsOnTheMac() {
        for (one in list(shared("echo"))!!.map { asDoc(it)!! }) {
            var time = 0.0
            val voice = OwnVoice { time }
            voice.says(one.text("said"))
            time = OwnVoice.SETTLING + 0.1
            assertEquals("$one", one["out"], voice.theirs(one.text("heard"), one.yes("speaking"), one.number("since")!!).trim())
        }
    }

    @Test fun routinesAreJoinedAsOnTheMac() = running {
        val all = doc(shared("routines"))!!
        val mine = OwnRoutines(this)
        mine.now = { all.number("now")!! }
        all.docs("docs").zip(all.docs("out")).forEachIndexed { n, (given, out) ->
            val made = doc(mine.take(given).json().toString())!!
            made.docs("routines").zip(out.docs("routines")).forEach { (a, b) -> for (k in a.keys + b.keys) assertTrue("$n ${a["id"]} $k: ${a[k]} | ${b[k]}", alike(a[k], b[k])) }
            assertTrue("$n", alike(made, out))
        }
    }

    @Test fun aChatIsLockedAsOnTheMac() {
        val all = doc(shared("chat"))!!
        val lock = Lock.of(all.text("lock"))!!
        val given = all.doc("doc")!!
        val chat = KeptChat.open(all["sealed"], all.text("id"), lock)!!
        assertEquals(all["tag"], lock.tag("chat"))
        assertEquals(given["title"], chat.title)
        assertEquals(given.docs("turns").map { it["text"] }, chat.turns.map { it.text })
        assertNull(KeptChat.open(all["sealed"], "cd".repeat(16), lock))
        assertEquals(chat, KeptChat.open(chat.sealed(lock), chat.id, lock))
        assertNotNull(KeptChat.end(chat.id, lock).takeIf { KeptChat.isEnd(it, chat.id, lock) && !KeptChat.isEnd(it, "cd".repeat(16), lock) })
    }

    @Test fun thePageIsReadByTheSameScript() {
        val there = repo("app/Sources/Eevee/BrowserRules.swift").readText()
        for ((name, mine) in listOf("watch" to Script.WATCH, "tools" to Script.TOOLS, "read" to Script.READ, "about" to Script.ABOUT, "click" to Script.CLICK, "fill" to Script.FILL, "choose" to Script.CHOOSE)) {
            val theirs = there.substringAfter("static let $name = #\"\"\"\n").substringBefore("\n    \"\"\"#").lines().joinToString("\n") { it.removePrefix("    ") }
            assertEquals(name, theirs, mine)
        }
    }
}
