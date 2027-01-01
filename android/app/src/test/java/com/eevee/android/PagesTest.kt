package com.eevee.android

import com.eevee.android.core.Eevee
import com.eevee.android.core.Glance
import com.eevee.android.core.Letter
import com.eevee.android.core.Mail
import com.eevee.android.core.Music
import com.eevee.android.core.PhoneApps
import com.eevee.android.core.PhoneApps.Person
import com.eevee.android.core.Routine
import com.eevee.android.core.Routines
import com.eevee.android.core.Spending
import com.eevee.android.core.Track
import com.eevee.android.core.isLive
import com.eevee.android.ui.ticks
import com.eevee.android.ui.whenSent
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId
import java.time.ZoneOffset
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runTest
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class PagesTest {
    private val asked = mutableListOf<Pair<String, Map<String, Any?>>>()
    private var ready = true
    private fun ask(type: String, more: Array<out Pair<String, Any?>>) { asked += type to more.toMap() }

    @Test fun onlyTheNewestSearchOfMailCounts() {
        val mail = Mail(::ask) { ready }
        mail.find("rent")
        mail.find("dinner ")
        fun came(query: String, id: String) = mail.came(JSONObject("""{"type":"mail_list","query":"$query","items":[{"id":"$id","from":"Asha"},{"id":"$id"},{"from":"nobody"}]}"""))
        came("rent", "old")
        assertTrue(mail.letters.isEmpty() && mail.loading)
        came("dinner", "new")
        assertEquals(listOf("new"), mail.letters.map { it.id })
        assertFalse(mail.loading)
        mail.open("new")
        mail.came(JSONObject("""{"type":"mail_letter","id":"new","problem":"Gone"}"""))
        assertEquals("Gone", mail.failed["new"])
        mail.open("new")
        mail.came(JSONObject("""{"type":"mail_letter","letter":{"id":"new","text":"All of it"}}"""))
        assertEquals("All of it", mail.opened["new"]?.text)
        assertNull(mail.failed["new"])
        mail.open("new")
        assertEquals(2, asked.count { it.first == "mail_open" })
        mail.clear()
        assertTrue(mail.letters.isEmpty() && mail.opened.isEmpty())
    }

    @Test fun nothingIsAskedWhileTheMacIsAway() {
        ready = false
        Mail(::ask) { ready }.run { find("x"); open("y"); assertFalse(loading) }
        Music(::ask) { ready }.run { find("x"); does("next"); assertFalse(loading) }
        assertTrue(asked.isEmpty())
    }

    @Test fun datesOfLetters() {
        val zone = ZoneId.of("Asia/Kolkata")
        val today = LocalDate.of(2027, 1, 2)
        fun at(text: String) = whenSent(Letter.of(JSONObject("""{"id":"1","date":"$text"}"""))!!.at, today, zone)
        assertEquals("Yesterday", at("2027-01-01T10:00:00+05:30"))
        assertEquals("30 Dec", at("2026-12-30T10:00:00+05:30"))
        assertEquals("4 Jan 2026", at("2026-01-04T10:00:00+05:30"))
        assertEquals("", at("rubbish"))
    }

    @Test fun musicTakesOnlyWhatItAskedFor() {
        val music = Music(::ask) { ready }
        music.find("")
        music.find("rain")
        music.found(JSONObject("""{"query":"","items":[{"uri":"spotify:playlist:a","title":"A"}]}"""))
        assertTrue(music.playlists.isEmpty())
        music.found(JSONObject("""{"query":"rain","items":[{"uri":"spotify:track:a","title":"Rain","artwork":"javascript:x"},{"title":"no address"}]}"""))
        assertEquals(1, music.songs.size)
        assertNull(music.songs[0].artwork)
    }

    @Test fun aSongsTimeStaysWithinIt() {
        val track = Track.of(JSONObject("""{"title":"A","playing":true,"position":10,"duration":20,"where":"iPhone"}"""))!!
        assertTrue(track.onPhone)
        assertEquals(15.0, track.elapsed(track.at + 5_000), 0.01)
        assertEquals(20.0, track.elapsed(track.at + 90_000), 0.01)
        assertEquals("1:01:05", Track.clock(3665.0))
        assertEquals("0:00", Track.clock(-3.0))
        assertNull(Track.of(JSONObject("""{"artist":"x"}""")))
    }

    @Test fun everyKindOfRoutineComesBackAsItWas() {
        val at = LocalTime.of(7, 5)
        val all = listOf(
            Routine(what = "a", kind = Routine.Kind.Daily), Routine(what = "a", kind = Routine.Kind.Weekdays), Routine(what = "a", kind = Routine.Kind.Weekends), Routine(what = "a", kind = Routine.Kind.Chosen, days = setOf(4, 0)),
            Routine(what = "a", kind = Routine.Kind.Month, date = 31), Routine(what = "a", kind = Routine.Kind.Hours, every = 6), Routine(what = "a", kind = Routine.Kind.Once, day = LocalDate.of(2027, 3, 1)),
        ).map { it.copy(id = "r", name = "N", time = at) }
        for (one in all) {
            val back = Routine.of(JSONObject(one.sent.toString()))!!
            assertEquals(one.kind, back.kind)
            assertEquals(at, back.time)
            assertTrue(one.same(back))
        }
        assertEquals("""[0,4]""", all[3].sent.getJSONObject("when").getJSONArray("days").toString())
        assertFalse(Routine(what = "x", kind = Routine.Kind.Chosen, days = emptySet()).ready)
    }

    @Test fun oddRoutinesDoNotStopTheRest() {
        val line = Routines(kotlinx.coroutines.CoroutineScope(kotlinx.coroutines.Dispatchers.Unconfined), ::ask) { ready }
        line.came(JSONObject("""{"type":"routines","items":[{"name":"no time"},{"id":"a","name":"A","when":{"kind":"days","days":["x",9,-1,2],"at":"99:99"},"next":1e300,"runs":[{"at":"x","how":"done"},{"at":5,"how":"odd"},{"at":5,"how":"DONE","cost":"y"}]},{"id":"b","name":"B","when":{"kind":"once","date":"never","at":""}}]}"""))
        assertEquals(listOf("a", "b"), line.all.map { it.id })
        assertEquals(setOf(2), line.all[0].days)
        assertNull(line.all[0].next)
        assertEquals(1, line.all[0].runs.size)
    }

    @Test fun aRoutineIsSavedOnlyWhenTheMacSaysSo() = runTest {
        val routines = Routines(backgroundScope, ::ask) { ready }
        val one = Routine(name = "N", what = "Do it")
        routines.save(one)
        val n = asked.last().second["n"] as String
        routines.came(JSONObject("""{"type":"routines","items":[],"saved":"another"}"""))
        assertTrue(routines.saving && routines.saved == 0)
        routines.came(JSONObject("""{"type":"routines","items":[],"unsaved":"another","problem":"Not yours"}"""))
        assertNull(routines.problem)
        routines.came(JSONObject("""{"type":"routines","items":[],"unsaved":"$n","problem":"Too many"}"""))
        assertEquals("Too many", routines.problem)
        assertFalse(routines.saving)
        routines.save(one)
        routines.came(JSONObject().put("type", "routines").put("items", JSONArray()).put("saved", asked.last().second["n"]))
        assertEquals(1, routines.saved)
        routines.save(one)
        advanceTimeBy(21_000)
        assertFalse(routines.saving)
        assertTrue(routines.problem!!.contains("didn’t answer"))
    }

    @Test fun anOldDraftIsNotTaken() = runTest {
        val routines = Routines(backgroundScope, ::ask) { ready }
        routines.draft("one")
        advanceTimeBy(61_000)
        assertFalse(routines.drafting)
        routines.draft("two")
        fun made(n: Int, name: String) = routines.came(JSONObject("""{"type":"routine_drafted","n":$n,"routine":{"name":"$name","what":"x","when":{"kind":"days","days":[1],"at":"08:00"}}}"""))
        made(1, "old")
        assertNull(routines.drafted)
        made(2, "new")
        assertEquals("new", routines.drafted?.name)
    }

    @Test fun usageAddsUp() {
        val spent = Spending.of(JSONObject("""{"rows":[{"day":"2027-01-01","work":"Talking","model":"m","cost":0.5},{"day":"2026-12-01","work":"Talking","model":"m","cost":9},{"day":"2027-01-02","work":"Voice","model":"n","cost":"odd"}],"models":[{"id":"m","name":"Haiku"}],"work":["Voice","Talking"]}"""))
        val week = Spending.days(7, LocalDate.of(2027, 1, 2)).toSet()
        assertEquals(0.5, spent.cost(week), 1e-9)
        assertEquals(listOf("Haiku"), spent.byModel(week).map { it.name })
        assertEquals(listOf("Talking"), spent.byWork(week).map { it.name })
        assertEquals("under 1¢", Spending.dollars(0.004))
    }

    @Test fun marksOnAChartAreRound() {
        assertEquals(listOf(0.0, 0.1, 0.2, 0.3), ticks(0.0, 0.25).map { Math.round(it * 1000) / 1000.0 })
        assertEquals(listOf(-50.0, 0.0, 50.0, 100.0), ticks(-20.0, 90.0))
        for ((low, high) in listOf(0.0 to 0.0, 5.0 to 5.0, Double.NaN to 1.0, 0.0 to 1e300, 1e-12 to 2e-12)) assertTrue(ticks(low, high).let { it.size in 2..12 && it.first() < it.last() })
    }

    @Test fun peopleAreFoundOnlyWhenItIsClear() {
        val all = listOf(Person("Asha Rao", "1"), Person("Asha", "2"), Person("Kabir", "3"))
        assertEquals("2", PhoneApps.choose(all, "asha").number)
        assertEquals("3", PhoneApps.choose(listOf(all[2]), "Kab").number)
        for (found in listOf(emptyList(), listOf(all[0], Person("Asha Nair", "4")), listOf(all[1], Person("Asha", "5")))) assertThrows(PhoneApps.Problem::class.java) { PhoneApps.choose(found, "Asha") }
        assertTrue(PhoneApps.named("asha", "Dr. Asha Rao"))
        assertFalse(PhoneApps.named("ash", "Natasha"))
        assertFalse(PhoneApps.named("", "Anyone"))
    }

    @Test fun appsAreFoundByTheirName() {
        val all = listOf("Google Maps" to "maps", "Maps Go" to "go", "WhatsApp" to "wa", "WhatsApp Business" to "wab", "Files" to "files")
        assertEquals("wa", PhoneApps.named("Whats App", all).second)
        assertEquals("wa", PhoneApps.named("WhatsApp app", all).second)
        assertEquals("files", PhoneApps.named("files", all).second)
        for (odd in listOf("maps", "Telegram", "", "!!")) assertThrows(PhoneApps.Problem::class.java) { PhoneApps.named(odd, all) }
    }

    @Test fun whatIsClosedIsWhatWasMeant() {
        val open = listOf("Mail" to listOf("mail", "email", "page"), "report.pdf" to listOf("file", "document"))
        assertEquals(1, Eevee.picked("close the report", open))
        assertEquals(0, Eevee.picked("my email", open))
        assertEquals(1, Eevee.picked("that document", open))
        assertEquals(-1, Eevee.picked("the calculator", open))
    }

    @Test fun onlyBrowserbaseIsShownLive() {
        assertTrue(isLive("https://www.browserbase.com/devtools?wss=x"))
        for (bad in listOf("http://browserbase.com", "https://browserbase.com.evil.net", "https://evilbrowserbase.com", "https://browserbase.com@evil.net/", "https://a@browserbase.com/", "https://browserbase.com:8443/", "javascript:alert(1)", "https://evil.net/#browserbase.com", "", "https://browserbase.com\\@evil.net")) assertFalse(bad, isLive(bad))
    }

    @Test fun theWidgetForgetsOldThings() {
        val now = Instant.parse("2027-01-02T10:00:00Z").toEpochMilli()
        val hour = 3_600_000L
        val glance = Glance(listOf(Glance.Event("Past", now - 3 * hour, now - hour), Glance.Event("Whole day", now - 10 * hour, now + 14 * hour, allDay = true), Glance.Event("Tea", now + hour, now + 2 * hour, "Blue Door"), Glance.Event("Tomorrow", now + 20 * hour, now + 21 * hour)), true, 3, now - hour, "A, B", now - 10 * 60_000)
        assertEquals("Tea", glance.next(now, ZoneOffset.UTC)?.first)
        assertEquals("Whole day" to "All day", glance.next(now + 3 * hour, ZoneOffset.UTC))
        assertEquals("3 new emails", glance.mail(now))
        assertEquals("Mail", glance.mail(now + 12 * hour))
        assertEquals("A, B", glance.playing(now))
        assertNull(glance.playing(now + hour))
        assertEquals(glance, Glance.of(JSONObject(glance.json.toString())))
    }
}

class SealedTest {
    private val shut = listOf("link", "iframe", "frame", "object", "embed", "base", "meta")

    @Test fun nothingThatReachesOutIsLeftInACard() {
        for (one in shut) for (way in listOf("<$one>", "<${one.uppercase()} a=b>", "<$one/a=b>", "<$one\na=b>", "<h:$one a=b/>", "</$one>", "<$one")) assertFalse(way, Regex("</?([\\w.-]+:)?$one[\\s/>]?", RegexOption.IGNORE_CASE).containsMatchIn(com.eevee.android.ui.Sealed.clean(way).replace("x-$one", "", ignoreCase = true)))
        val fine = "<h1>Links</h1><button onclick=\"f()\">Base</button><script>for(let i=0;i<base;i++){if(t<frame)g()}</script><linker></linker>"
        assertEquals(fine, com.eevee.android.ui.Sealed.clean(fine))
    }
}
