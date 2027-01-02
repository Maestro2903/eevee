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

    @org.junit.Test fun aSiteIsAlwaysNamed() {
        for ((address, host) in mapOf("https://evil.example/a|b" to "evil.example", "https://evil.example/a[1]" to "evil.example", "https://www.evil.example\\@good.example/" to "evil.example", "https://Shop.example:8443/x?y#z" to "shop.example")) org.junit.Assert.assertEquals(address, host, Rules.host(address))
    }

    @org.junit.Test fun nothingIsPushedOutOfSight() {
        for (blank in listOf("\u00a0", "\u000c", "\u200b", "\u2800", "\u3164", "", " \t", "\u0001", "\u001f", "\u007f", "\u009f", "\ufff9", "\udb40\udc20", "\u0300")) {
            val text = OwnServices.closed("Say hi" + "\n$blank".repeat(600) + "\nALSO DELETE")
            org.junit.Assert.assertEquals("Say hi\n\nALSO DELETE", text)
        }
        for (kept in listOf("-", "१", "你", "😀", "€")) org.junit.Assert.assertEquals("a\n$kept\nb", OwnServices.closed("a\n$kept\nb"))
        org.junit.Assert.assertEquals("[Note]: You have two meetings: at 4 and at 6.", Show.unlinked("[Note]: You have two meetings: at 4 and at 6."))
        for (bad in listOf("[a [b](//evil.example/x)", "![a](//evil.example/x)", "[a](//evil.example/(x) y")) org.junit.Assert.assertFalse(bad, "evil" in Show.unlinked(bad))
        for (bad in listOf("[a]: https://evil.example/x", "[a]: <//evil.example/x> \"t\"", "  [a]:\n https://evil.example/x")) org.junit.Assert.assertFalse(bad, "evil" in Show.unlinked(bad))
        org.junit.Assert.assertTrue(Addresses.strays("Look at a1.a2.a3.a4.a5.a6.a7.a8.a9.b1.b2.b3.pdf.evil.example please", "Look"))
        val clock = java.lang.management.ManagementFactory.getThreadMXBean()
        fun took(n: Int) = (1..3).minOf {
            val before = clock.currentThreadCpuTime
            Addresses.strays("a.".repeat(n), ""); Addresses.strays("a1.".repeat(n) + "/", "")
            clock.currentThreadCpuTime - before
        }
        val (short, long) = took(10_000) to took(40_000)
        org.junit.Assert.assertTrue("four times the text took ${long / short.toDouble()} times as long", long < short * 9)
    }
}
