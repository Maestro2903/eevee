package com.eevee.android.alone

import java.time.LocalDateTime
import java.time.ZoneId
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class RoutinesTest {
    private val every = mapOf("kind" to "days", "days" to (0..6).toList(), "at" to "08:00")
    private fun at(text: String) = LocalDateTime.parse(text.replace(' ', 'T')).atZone(ZoneId.systemDefault()).toEpochSecond().toDouble()
    private val due = at("2027-01-05 08:00")

    private class Two(scope: CoroutineScope, val shore: Shore = Shore(), file: Array<String?> = arrayOf(null), ends: suspend () -> OwnRoutines.End = { OwnRoutines.End.Told("Two meetings.", "All of it") }) {
        val logins = CloudLogins.of(scope, PAIRING, LOCK, shore.company.client)!!
        val one = OwnRoutines(scope, { file[0] }) { file[0] = it }.also {
            it.logins = { logins }
            it.away = { true }
            it.does = { _, _, _ -> ends() }
        }
        val doc get() = shore.spec("routines").docs("routines")
        fun mac(vararg routines: Doc, gone: Map<String, Double> = emptyMap()) = shore.put("routines", mapOf("v" to 1, "routines" to routines.toList(), "gone" to gone), emptyMap())
    }

    private fun made(vararg more: Pair<String, Any?>): Doc = mapOf("id" to "abababababab", "name" to "Morning", "what" to "Tell me my calendar.", "when" to every, "on" to true, "aloud" to true, "changed" to 100.0, "ran" to 0.0, "runs" to emptyList<Any?>()) + more

    @Test fun routinesComeAtTheSameTimesAsOnTheMac() {
        fun next(w: Doc, now: String) = Times.next(w, at(now))
        assertEquals(at("2026-12-31 08:00"), next(every, "2026-12-31 07:59"))
        assertEquals(at("2027-01-01 08:00"), next(every, "2026-12-31 08:00"))
        assertEquals(at("2027-01-08 17:00"), next(mapOf("kind" to "days", "days" to listOf(4), "at" to "17:00"), "2027-01-01 17:00"))
        val hours = mapOf("kind" to "hours", "every" to 3, "at" to "09:30")
        assertEquals(listOf("2026-12-31 09:30", "2026-12-31 12:30", "2026-12-31 21:30", "2027-01-01 09:30").map(::at), listOf("06:00", "09:30", "21:29", "21:30").map { next(hours, "2026-12-31 $it") })
        val once = mapOf("kind" to "once", "date" to "2027-01-02", "at" to "10:00")
        assertEquals(at("2027-01-02 10:00"), next(once, "2027-01-02 09:59"))
        assertNull(next(once, "2027-01-02 10:00"))
        assertEquals(listOf("2027-01-31 09:00", "2027-02-28 09:00", "2027-03-31 09:00").map(::at), listOf("2027-01-30", "2027-01-31", "2027-02-28").map { next(mapOf("kind" to "month", "day" to 31, "at" to "09:00"), "$it 09:00") })
        for ((w, words) in listOf(
            every to "Every day at 8:00 AM", every + ("days" to listOf(0, 1, 2, 3, 4)) to "Weekdays at 8:00 AM", every + ("days" to listOf(0, 2, 4)) to "Mondays, Wednesdays and Fridays at 8:00 AM", mapOf("kind" to "days", "days" to listOf(6), "at" to "18:05") to "Sundays at 6:05 PM",
            mapOf("kind" to "hours", "every" to 1, "at" to "00:00") to "Every hour from 12:00 AM", mapOf("kind" to "month", "day" to 22, "at" to "09:00") to "Every month on the 22nd at 9:00 AM", mapOf("kind" to "month", "day" to 11, "at" to "09:00") to "Every month on the 11th at 9:00 AM",
            once to "Once, on Saturday 2 January at 10:00 AM",
        )) assertEquals(words, Times.said(w))
    }

    @Test fun routinesAreMadeChangedAndRemovedWithoutTheMac() = running {
        val two = Two(this)
        val one = two.one
        assertTrue(runCatching { one.sync() }.exceptionOrNull() is Trouble)
        two.mac()
        one.put(mapOf("id" to "", "name" to "", "what" to "Tell me the news about space.", "when" to every, "on" to true))
        one.sync()
        assertTrue(two.doc.single()["name"] == "Tell me the news about" && one.shown[0]["said"] == "Every day at 8:00 AM" && one.shown[0]["next"] is Double)
        val id = one.all[0].text("id")
        val turn = two.shore.turn
        one.sync()
        assertEquals("nothing new is nothing sent", turn, two.shore.turn)
        one.turn(id, false)
        one.sync()
        assertTrue(two.doc[0]["on"] == false && one.shown[0]["next"] == null)
        one.remove(id)
        one.sync()
        assertTrue(two.doc.isEmpty() && one.all.isEmpty())
        two.mac(made("id" to id, "changed" to 5.0), gone = mapOf(id to nowSecs()))
        one.sync()
        assertTrue(one.all.isEmpty())
        assertTrue(runCatching { one.put(mapOf("what" to "x", "when" to mapOf("kind" to "once", "date" to "2020-01-01", "at" to "08:00"), "on" to true)) }.isFailure && runCatching { one.put(mapOf("what" to " ", "when" to every)) }.isFailure)
    }

    @Test fun aRoutineThatIsDueRunsOnceAndOnlyOnOneDevice() = running {
        var ran = 0
        val two = Two(this) { ran += 1; OwnRoutines.End.Told("Two meetings.", "All of it") }
        val one = two.one
        two.mac(made("changed" to due - 3600))
        one.now = { due + 10 }
        one.sync()
        one.look()
        assertEquals("the Mac goes first", 0, ran)
        one.now = { due + 40 }
        two.mac(made("changed" to due - 3600, "claim" to mapOf("due" to due, "by" to "other", "until" to due + 300, "tries" to 1)))
        one.look()
        assertEquals("another phone has it", 0, ran)
        two.mac(made("changed" to due - 3600, "ran" to due, "runs" to listOf(mapOf("at" to due + 20, "how" to "done", "line" to "From the Mac.", "body" to "", "cost" to 0.0, "seen" to true))))
        one.sync()
        one.look()
        assertTrue(ran == 0 && one.all[0].docs("runs")[0]["line"] == "From the Mac.")
        val later = due + 86_400
        one.now = { later + 40 }
        one.look()
        assertTrue("$ran ${two.doc}", ran == 1 && two.doc[0].number("ran") == later && two.doc[0]["claim"] == null && two.doc[0].docs("runs")[0]["line"] == "Two meetings.")
        one.look()
        assertEquals(1, ran)
        one.now = { later + 3 * 86_400 - 3600 }
        one.look()
        assertTrue(ran == 1 && one.all[0].docs("runs")[0]["how"] == "missed")
        one.away = { false }
        one.now = { later + 3 * 86_400 + 40 }
        one.look()
        assertEquals("with the Mac there it’s the Mac’s", 1, ran)
    }

    @Test fun whatOnlyTheMacCanDoIsLeftToItUntilThePhoneCanDoMore() = running {
        var can = ""
        var ran = 0
        val two = Two(this) { ran += 1; if (can == "google") OwnRoutines.End.Nothing else OwnRoutines.End.NeedsMac }
        val one = two.one
        one.could = { can }
        two.mac(made("changed" to due - 3600))
        one.now = { due + 40 }
        one.sync()
        can = "none"
        one.look()
        assertTrue(two.doc[0].number("ran") == 0.0 && two.doc[0]["claim"] == null && two.doc[0].number("mac") == due - 3600 && "your Mac" in one.shown[0].text("why") && one.shown[0]["next"] == null)
        one.look()
        assertEquals(1, ran)
        can = "google"
        one.look()
        assertTrue(ran == 2 && two.doc[0].number("ran") == due)
        assertEquals(OwnRoutines.End.NeedsMac, Alone.ended("**NEEDS THE MAC**"))
        assertEquals(OwnRoutines.End.Nothing, Alone.ended("Nothing new."))
        assertEquals(OwnRoutines.End.Told("Two meetings.", "- One\n- Two"), Alone.ended("**Two** meetings.\n\n- One\n- Two"))
        assertEquals(OwnRoutines.End.Told("Nothing needs the Mac today.", ""), Alone.ended("Nothing needs the Mac today."))
        assertNull(Alone.ended("  "))
    }

    @Test fun aBadConnectionIsTriedAgainLater() = running {
        var ran = 0
        var clock = due + 40
        val two = Two(this) { ran += 1; throw Refusal(if (ran == 2) 529 else 0, "Claude") }
        val one = two.one
        two.mac(made("changed" to due - 3600))
        one.now = { clock }
        one.sync()
        two.shore.down = true
        one.look()
        two.shore.down = false
        one.prepare = { false }
        one.look()
        assertTrue(ran == 0 && two.doc[0]["claim"] == null)
        one.prepare = { true }
        one.look()
        assertEquals("it rests a little when the keys can’t be had", 0, ran)
        clock += 301
        one.look()
        assertTrue(ran == 1 && two.doc[0]["claim"] == null && two.doc[0].number("ran") == 0.0)
        one.look()
        assertEquals(1, ran)
        one.put(made("aloud" to false))
        clock = due + 86_400 + 40
        repeat(12) { clock += 1000; one.look() }
        assertTrue("$ran", ran == 6 && one.all[0].docs("runs")[0]["how"] == "failed" && two.doc[0].number("ran") == due + 86_400)
    }

    @Test fun aClaimLeftBehindDoesntBlockItAndDaysAwayCountOnce() = running {
        var ran = 0
        var clock = due + 40
        val two = Two(this) { ran += 1; OwnRoutines.End.Nothing }
        two.mac(made("changed" to due - 3600, "claim" to mapOf("due" to due, "by" to "closed", "until" to due + 300, "tries" to 1)))
        two.one.now = { clock }
        two.one.sync()
        two.one.look()
        assertEquals(0, ran)
        clock = due + 301
        two.one.look()
        assertTrue(ran == 1 && two.doc[0]["claim"] == null)
        clock = due + 5 * 86_400 + 600
        two.one.look()
        assertEquals(2, ran)
    }

    @Test fun lookingAwayDoesntStopARunAndStoppingItLeavesItsClaim() = running {
        var ran = 0
        val file = arrayOf<String?>(null)
        val two = Two(this, file = file) { ran += 1; if (ran < 3) delay(30_000); OwnRoutines.End.Told("Done.", "") }
        val first = two.one
        first.now = { due + 40 }
        two.mac(made("changed" to due - 3600))
        first.sync()
        val watch = launch { first.look() }
        until { ran == 1 }
        watch.cancelAndJoin()
        assertTrue(first.running.isNotEmpty())
        first.stop()
        until { first.running.isEmpty() }
        assertTrue(two.doc[0]["claim"] != null && first.all[0].docs("runs").isEmpty())
        val again = Two(this, two.shore, file) { ran = 3; OwnRoutines.End.Told("Done.", "") }.one
        again.now = { due + 40 }
        again.look()
        assertTrue(again.all[0].docs("runs")[0]["line"] == "Done." && two.doc[0]["claim"] == null)
    }

    @Test fun takenAwayMeansNothingIsKept() = running {
        val file = arrayOf<String?>(null)
        val two = Two(this, file = file)
        var here: CloudLogins? = two.logins
        two.one.logins = { here }
        two.mac(made())
        two.one.sync()
        assertTrue(file[0] != null)
        val late = launch { runCatching { two.one.sync() } }
        here = null
        two.one.forget()
        late.join()
        assertTrue(file[0] == null && two.one.all.isEmpty())
    }
}
