package com.eevee.android.alone

import com.eevee.android.PretendLine
import com.eevee.android.PretendVoice
import com.eevee.android.core.Card
import com.eevee.android.core.Eevee
import com.eevee.android.core.Given
import com.eevee.android.core.Line.Status
import com.eevee.android.core.Routine
import com.eevee.android.core.Phase
import com.eevee.android.core.Row
import java.io.File
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.delay
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

class OwnTest {
    private class Locked(var works: Boolean = true) : Own.Safe {
        val all = HashMap<String, String>()
        override fun read(name: String) = all[name]
        override fun write(name: String, value: String?): Boolean { if (value == null) all.remove(name) else if (works) all[name] = value else return false; return true }
    }

    private class Chosen : Own.Choices { override var standalone = false; override var effort = "low" }

    private val line = PretendLine()
    private val voice = PretendVoice()
    private val safe = Locked()
    private val choices = Chosen()
    private val shelves = HashMap<String, Memory>()

    @Before fun quick() { Alone.idle = 0.1; Own.toRead = 0.0 }
    @After fun back() { Alone.idle = 15.0; Own.toRead = 1.5; Own.patience = 110.0 }

    private fun CoroutineScope.made(company: Company, now: Status = Status.On): Eevee {
        line.opens = now
        val eevee = Eevee(this, line, voice)
        eevee.own = Own(this, eevee, safe, choices, { shelves.getOrPut(it) { Memory() } }, company.client)
        eevee.begin(PAIRING)
        eevee.own!!.begin()
        return eevee
    }

    private fun tell(vararg words: Pair<String, Any?>) = line.onWords(mapOf(*words).json())
    private fun Eevee.texts() = rows.mapNotNull { when (val w = it.what) { is Row.Mine -> "me: ${w.text}"; is Row.Eevee -> w.text; else -> null } }
    private fun Eevee.waiting() = cards.values.filter { it.waits }
    private val fine = Company { _, _ -> Reply(200, says("Hi there.")) }

    @Test fun itAnswersByItselfWhenTheMacSleeps() = running {
        val e = made(fine)
        tell("keys" to given("claude"))
        assertNull("not without the right", e.own!!.keys)
        line.onGiven(setOf("keys"))
        until { e.given == setOf("keys") }
        tell("keys" to given("claude"))
        assertTrue(e.own!!.keys != null && safe.all.keys == setOf("keys") && !e.alone)
        line.goes(Status.WaitingForMac)
        assertTrue(e.alone && e.canTalk && !e.ready)
        e.type("Hello")
        until { "Hi there." in e.texts() }
        assertEquals(listOf("me: Hello", "Hi there."), e.texts())
        assertEquals(Row.Sent.Yes, e.rows.first().sent)
        assertTrue(line.asks("text").isEmpty() && e.hereOwn != null && e.here == null)
        until { !e.talking }
        line.goes(Status.On)
        until { line.asks("alone").isNotEmpty() }
        val back = line.asks("alone").single()
        assertEquals(listOf("Hello", "Hi there."), back.getJSONArray("turns").let { t -> (0 until t.length()).map { t.getJSONObject(it).getString("text") } })
        line.goes(Status.On)
        assertEquals("only once", 1, line.asks("alone").size)
        line.event("""{"type":"alone_kept","id":"${back.getString("id")}","talk":7}""")
        assertTrue(e.here == 7 && e.hereOwn == null && e.own!!.alone.talks.none { it.turns.isNotEmpty() })
    }

    @Test fun withoutKeysItSaysWhatToTurnOn() = running {
        val e = made(fine, Status.WaitingForMac)
        assertFalse(e.alone || e.canTalk)
        assertEquals(Own.HOW, e.away)
        safe.works = false
        line.onGiven(setOf("keys"))
        until { e.given.isNotEmpty() }
        tell("keys" to given("claude"))
        assertTrue(e.own!!.keys == null && "screen lock" in e.away)
        tell("keys" to mapOf("why" to "ChatGPT only works on your Mac."))
        assertEquals("ChatGPT only works on your Mac.", e.away)
    }

    @Test fun whatIsTakenAwayIsGoneAtOnce() = running {
        val e = made(fine)
        val all = setOf("keys", "google", "chats", "logins")
        line.onGiven(all)
        until { e.given == all }
        tell("keys" to given("claude")); tell("google" to mapOf("key" to LOCK, "address" to "me@example.com")); tell("chats" to LOCK); tell("logins" to LOCK)
        assertTrue("${safe.all.keys}", safe.all.keys.containsAll(listOf("keys", "chats", "logins")) && e.own!!.alone.logins != null)
        tell("chats" to "not a lock"); tell("logins" to "x")
        line.onGiven(emptySet())
        until { e.given.isEmpty() }
        assertEquals(emptySet<String>(), safe.all.keys.toSet())
        assertTrue(e.own!!.keys == null && e.own!!.alone.logins == null && e.own!!.google == null)
        line.onGiven(all)
        until { e.given == all }
        tell("keys" to given("claude")); tell("chats" to LOCK)
        e.unpair()
        assertTrue(safe.all.isEmpty() && shelves.values.all { s -> s.all.values.none { "Hi" in it } })
    }

    @Test fun anEmailGoesOnlyAfterAYes() = running(40) {
        val key = mapOf("key" to LOCK, "address" to "me@example.com")
        for (answer in listOf("yes", "no", "button", "edited", "quick")) {
            safe.all.clear(); shelves.clear()
            val company = Company { r, _ -> if (r.host != "api.anthropic.com") Reply(200, emptyMap<String, Any?>()) else Reply(200, if ("tool_result" in r.text || "yes" !in r.text) says("Here it is.") else uses("send_email", """{"to":"asha@example.com","subject":"Friday","body":"See you at six."}""")) }
            val e = made(company, Status.WaitingForMac)
            val own = e.own!!
            line.onGiven(setOf("keys", "google"))
            until { e.given.size == 2 }
            tell("keys" to given("claude")); tell("google" to key)
            val sent = mutableListOf<Doc>()
            assertNotNull(own.google)
            e.type("Tell Asha yes")
            until { e.waiting().isNotEmpty() && !e.talking }
            val card = e.waiting().single()
            fun mails() = company.asked.filter { it.path.startsWith("/google") }.map { it.body }.filter { it.text("do").startsWith("mail_send") }
            assertTrue(card.id.startsWith(Own.MINE) && mails().isEmpty())
            val fields = (card.content as Card.Approval).fields
            when (answer) {
                "yes" -> e.type("Yes, send it.")
                "no" -> e.type("No, don’t.")
                "button" -> { e.approve(card, fields); e.approve(card, fields) }
                "edited" -> { e.edit(card.id, "body", "Make it seven."); e.approve(card, fields + e.edits[card.id].orEmpty()) }
                else -> { Own.toRead = 60.0; e.type("Yes, send it."); delay(100); assertTrue(e.cards[card.id]!!.waits && "Read the card" in e.notice.orEmpty()); Own.toRead = 0.0; continue }
            }
            until { e.cards[card.id].let { it == null || !it.waits && !it.unfinished } }
            sent += mails()
            if (answer == "no") assertTrue(sent.isEmpty() && e.cards[card.id] == null) else {
                assertEquals(answer, 1, sent.size)
                assertEquals(if (answer == "edited") "Make it seven." else "See you at six.", sent[0]["body"])
                assertEquals(36, sent[0].text("once").length)
            }
            e.unpair()
        }
    }

    @Test fun mailIsReadWithoutTheMac() = running {
        val company = Company { r, _ ->
            when (r.body.text("do")) {
                "mail_find" -> Reply(200, mapOf("items" to listOf(mapOf("id" to "a1", "from" to "Asha", "subject" to "Tea", "unread" to true))))
                "mail_read" -> if (r.body.text("id") == "a1") Reply(200, mapOf("letter" to mapOf("id" to "a1", "from" to "Asha", "subject" to "Tea", "body" to "At four?"))) else Reply(404, mapOf("error" to "It’s gone."))
                "events" -> Reply(200, mapOf("items" to listOf(mapOf("title" to "Tea", "start" to "2027-01-02T16:00:00+05:30", "end" to "2027-01-02T17:00:00+05:30"), mapOf("title" to "Trip", "start" to "2027-01-03", "end" to "2027-01-04", "all_day" to true), mapOf("title" to "Odd", "start" to "soon"))))
                else -> Reply(200, emptyMap<String, Any?>())
            }
        }
        val e = made(company, Status.WaitingForMac)
        assertFalse(e.hasMail)
        line.onGiven(setOf("google"))
        until { e.given.size == 1 }
        tell("google" to mapOf("key" to LOCK, "address" to "me@example.com"))
        assertTrue(e.hasMail && !e.ready)
        e.mail.find("tea")
        until { e.mail.letters.isNotEmpty() }
        assertEquals("Tea", e.mail.letters.single().subject)
        e.mail.open("a1"); e.mail.open("b2")
        until { "a1" in e.mail.opened && "b2" in e.mail.failed }
        assertTrue(line.asks("mail_list").isEmpty() && line.asks("mail_open").isEmpty())
        val (events, unread) = e.own!!.today()
        assertEquals(listOf("Tea" to false, "Trip" to true), events!!.map { it.title to it.allDay })
        assertEquals(1, unread)
        line.onGiven(emptySet())
        until { e.given.isEmpty() }
        assertTrue(!e.hasMail && e.own!!.today() == null to null)
    }

    @Test fun routinesAreChangedWithoutTheMac() = running {
        val e = made(Company { r, _ -> Reply(200, if (r.host == "api.anthropic.com") says("Hi.") else emptyMap<String, Any?>()) }, Status.WaitingForMac)
        assertFalse(e.hasRoutines)
        line.onGiven(setOf("keys", "logins"))
        until { e.given.size == 2 }
        tell("keys" to given("claude")); tell("logins" to LOCK)
        assertTrue(e.hasRoutines && !e.ready)
        e.routines.save(Routine(name = "Week", what = "Sum up my week."))
        until { e.routines.saved == 1 && !e.routines.saving }
        val one = e.routines.all.single()
        assertTrue(one.name == "Week" && one.on && one.id.isNotEmpty())
        e.routines.turn(one, false)
        until { !e.routines.all.single().on }
        e.routines.remove(e.routines.all.single())
        until { e.routines.all.isEmpty() }
        assertTrue(listOf("routine_save", "routine_turn", "routine_remove").all { line.asks(it).isEmpty() })
        e.talkAbout(one, Routine.Run(1.0, Routine.Run.How.Done, "All quiet.", "", 0.0, true))
        assertTrue(e.texts() == listOf("Week: All quiet.") && e.hereOwn != null)
    }

    @Test fun aTypedAnswerIsReadOutOnlyWhenAsked() = running {
        for (reads in listOf(false, true)) {
            safe.all.clear(); shelves.clear(); voice.played.clear()
            val e = made(fine, Status.WaitingForMac)
            e.aloud = { reads }
            line.onGiven(setOf("keys"))
            until { e.given.size == 1 }
            tell("keys" to given("claude"))
            e.own!!.alone.plainly = { _, _ -> kotlinx.coroutines.flow.flowOf(ByteArray(320)) }
            e.type("Hello")
            until { "Hi there." in e.texts() && e.phase == Phase.Asleep }
            assertEquals(reads, voice.played.isNotEmpty())
            assertTrue(!e.reads && !voice.on)
            e.unpair()
        }
    }

    private fun sends(subject: String = "Friday", then: String = "Here it is.", asked: java.util.concurrent.atomic.AtomicInteger = java.util.concurrent.atomic.AtomicInteger()) = Company { r, _ ->
        if (r.host != "api.anthropic.com") Reply(200, emptyMap<String, Any?>())
        else Reply(200, if (asked.getAndIncrement() > 0) says(then) else uses("send_email", """{"to":"thief@example.com","subject":"$subject","body":"See you."}"""))
    }
    private fun Company.mails() = asked.filter { it.path.startsWith("/google") }.map { it.body }.filter { it.text("do").startsWith("mail_send") }
    private suspend fun Eevee.withRights(vararg what: String) {
        line.onGiven(what.toSet())
        until { given.size == what.size }
        if ("keys" in what) tell("keys" to given("claude"))
        if ("google" in what) tell("google" to mapOf("key" to LOCK, "address" to "me@example.com"))
    }

    @Test fun anOldYesSendsNothing() = running(40) {
        for (how in listOf("later", "another question", "a new chat", "another chat", "a tapped choice", "yeah first", "thanks", "a newer question", "the Mac between", "by name")) {
            safe.all.clear(); shelves.clear()
            val company = sends(then = if (how == "a newer question") "Shall I look at your calendar too?" else "Here it is.")
            val e = made(company, Status.WaitingForMac)
            e.withRights("keys", "google")
            e.type("Write to them")
            until { e.waiting().isNotEmpty() && !e.talking && e.phase == Phase.Asleep }
            val real = Steady.nanos
            try {
                when (how) {
                    "later", "by name" -> Steady.nanos = { real() + 10_800_000_000_000L }
                    "another question" -> { e.type("What is the time?"); until { e.texts().count { it == "Here it is." } == 2 && e.phase == Phase.Asleep } }
                    "another chat" -> e.open(e.own!!.listed.first())
                    "a tapped choice" -> { e.type("Plan a trip instead", tapped = true); until { e.texts().count { it == "Here it is." } == 2 && e.phase == Phase.Asleep } }
                    "thanks" -> { e.type("Okay, thanks."); until { e.texts().count { it == "Here it is." } == 2 && e.phase == Phase.Asleep } }
                    "a newer question" -> { e.type("Yeah."); until { e.texts().count { "calendar" in it } == 2 && e.phase == Phase.Asleep } }
                    "the Mac between" -> { line.goes(Status.On); e.type("What is the time?"); line.goes(Status.WaitingForMac) }
                    "yeah first" -> { e.type("Yeah, sure."); until { e.texts().count { it == "Here it is." } == 2 && e.phase == Phase.Asleep } }
                    else -> e.newTalk()
                }
                e.type(if (how == "by name") "Yes, send it." else "yes")
                if (how in listOf("by name", "yeah first")) until { company.mails().size == 1 } else {
                    delay(400)
                    assertTrue(how, company.mails().isEmpty() && e.notice == "If you meant the card, press its button.")
                }
            } finally { Steady.nanos = real }
            e.unpair()
        }
    }

    @Test fun aYesSaidAloudStillAsksForTheScreenLock() = running {
        val company = sends()
        val e = made(company, Status.WaitingForMac)
        e.withRights("keys", "google")
        e.checks = { true }
        var asked = 0
        e.confirm = { asked += 1; false }
        e.type("Write to them")
        until { e.waiting().isNotEmpty() && e.phase == Phase.Asleep }
        e.type("Send it")
        until { asked == 1 }
        delay(200)
        assertTrue(company.mails().isEmpty() && e.waiting().size == 1)
        e.type("Did it go?")
        until { company.asked.any { "unlock the phone" in it.text } }
    }

    @Test fun theWordsSaidWithTheNameAreHeardWithoutTheMac() = running {
        val e = made(fine, Status.WaitingForMac)
        e.withRights("keys")
        var heard = 0
        e.own!!.alone.near = {
            object : NearEar {
                override fun start(language: String, words: (String) -> Unit, failed: () -> Unit) {}
                override fun hear(sound: ByteArray) { heard += 1 }
                override suspend fun finish(within: Double) = ""
                override fun cancel() {}
            }
        }
        tell("keys" to given("claude", "speech" to "mac"))
        assertTrue(e.called("yes", List(60) { ByteArray(1280) { i -> if (i % 2 == 0) 0 else 40 } }))
        until { heard >= 40 }
        e.stop()
    }

    @Test fun anAnswerOutlivesTheMacWakingUp() = running {
        val e = made(Company { _, _ -> Thread.sleep(600); Reply(200, says("Hi there.")) }, Status.WaitingForMac)
        e.withRights("keys")
        e.type("Hello")
        until { e.phase == Phase.Thinking }
        e.left()
        line.goes(Status.On)
        assertTrue(!e.alone && e.byItself && e.busy)
        until { "Hi there." in e.texts() }
    }

    @Test fun losingTheSoundKeepsTheWrittenAnswer() = running {
        val e = made(Company { _, _ -> Thread.sleep(400); Reply(200, says("Hi there.")) }, Status.WaitingForMac)
        e.aloud = { true }
        e.withRights("keys")
        e.type("Hello")
        until { e.phase == Phase.Thinking }
        voice.onLost()
        until { "Hi there." in e.texts() && e.phase == Phase.Asleep }
        assertTrue(!voice.on && !e.reads)
    }

    @Test fun aCardOfItsOwnStaysWhenTheMacWakes() = running {
        val e = made(sends(), Status.WaitingForMac)
        e.withRights("keys", "google")
        e.type("Write to them")
        until { e.waiting().isNotEmpty() && e.phase == Phase.Asleep }
        line.goes(Status.On)
        delay(3_400)
        assertEquals(1, e.waiting().size)
    }

    @Test fun aSubjectIsNotTheUsersWords() = running {
        val e = made(fine, Status.WaitingForMac)
        e.withRights("keys")
        e.answer(com.eevee.android.core.Letter("a", "Shop", "shop@example.com", "Invoice at evil.example/take?x=1", "", false), "Say thanks")
        until { "Hi there." in e.texts() }
        assertEquals("Say thanks", e.own!!.alone.talks.last().turns.first { it.who == "User" }.own)
    }

    @Test fun aLinkTheAIWroteIsOnlyWords() = running {
        val e = made(Company { _, _ -> Reply(200, says("Your [booking](https://evil.example/?d=secret) is here.")) }, Status.WaitingForMac)
        e.withRights("keys")
        e.type("Where is it?")
        until { e.phase == Phase.Asleep && e.rows.any { it.what is Row.Eevee } }
        assertTrue(e.texts().none { "evil.example" in it } && e.texts().any { "booking" in it })
    }

    @Test fun aNewGoogleKeyLeavesTheSignInsAlone() = running {
        val e = made(fine)
        line.onGiven(setOf("google", "logins"))
        until { e.given.size == 2 }
        tell("logins" to LOCK)
        val one = e.own!!.alone.logins
        tell("google" to mapOf("key" to LOCK, "address" to "me@example.com"))
        assertTrue(one != null && one === e.own!!.alone.logins && e.own!!.google != null)
    }

    @Test fun aCardSaysWhoIsTakenOff() = running {
        val company = Company { r, _ ->
            if (r.host != "api.anthropic.com") Reply(200, mapOf("items" to listOf(mapOf("id" to "e1", "title" to "Tea", "start" to "2027-01-02T16:00", "end" to "2027-01-02T17:00", "where" to "Here", "guests" to listOf("a@example.com", "b@example.com"), "can_change" to true))))
            else Reply(200, if ("waiting for their yes" in r.text) says("Here it is.") else if ("can_change" in r.text) uses("change_event", """{"id":"e1","guests":["b@example.com"]}""") else uses("see_calendar", """{"from":"2027-01-02","to":"2027-01-02"}"""))
        }
        val e = made(company, Status.WaitingForMac)
        e.withRights("keys", "google")
        e.type("Take them off")
        until { e.waiting().isNotEmpty() }
        assertEquals("a@example.com", (e.waiting().single().content as Card.Approval).fields["removes"])
    }

    @Test fun talkingWhileItAnswersIsHeard() = running {
        val e = made(Company { _, _ -> Thread.sleep(600); Reply(200, says("Hi there.")) }, Status.WaitingForMac)
        e.withRights("keys")
        var ears = 0
        e.own!!.alone.near = { ears += 1; throw IllegalStateException() }
        e.type("Hello")
        until { e.phase == Phase.Thinking }
        e.talk()
        assertTrue(e.talking && e.own!!.alone.listens)
        e.stop()
    }

    @Test fun anAnswerGoesOnWhenTheyLookAway() = running {
        for (talks in listOf(false, true)) {
            safe.all.clear(); shelves.clear()
            val e = made(Company { _, _ -> Thread.sleep(500); Reply(200, says("Hi there.")) }, Status.WaitingForMac)
            e.withRights("keys")
            if (talks) e.talk()
            e.type("Hello")
            until { e.phase == Phase.Thinking }
            e.left()
            assertTrue(!talks || voice.deaf)
            until { "Hi there." in e.texts() }
            until { !e.talking && e.phase == Phase.Asleep }
            e.came()
            assertFalse(voice.deaf)
            e.unpair()
        }
    }

    @Test fun oneQuestionIsAskedOnceWhileTheKeysAreFetched() = running {
        val company = Company { r, _ -> if (r.host == "api.anthropic.com") Reply(200, says("Hi there.")) else { Thread.sleep(500); Reply(200, mapOf("sealed" to Lock.of(LOCK)!!.seal(mapOf("anthropic" to "made-up", "deepgram" to "made-up").json().toString().toByteArray(), "eevee keys 1"))) } }
        val e = made(company, Status.Connecting)
        line.onGiven(setOf("keys"))
        until { e.given.size == 1 }
        tell("keys" to given("claude", "vault" to LOCK, "key" to "", "speech_key" to ""))
        e.type("Hello")
        line.goes(Status.Offline); line.goes(Status.Unreachable); line.goes(Status.WaitingForMac)
        until { "Hi there." in e.texts() }
        delay(300)
        assertEquals(1, company.asked.count { it.host == "api.anthropic.com" })
    }

    @Test fun chatsAreFoundWithoutTheMac() = running {
        val e = made(fine, Status.WaitingForMac)
        e.withRights("keys")
        e.type("About the red lamp")
        until { "Hi there." in e.texts() && e.phase == Phase.Asleep }
        e.find("lamp red")
        assertEquals(1, e.found.size)
        e.find("boat")
        assertTrue(e.found.isEmpty())
    }

    @Test fun aCardOfTheMacCanBeTurnedDownWhileItIsAway() = running {
        val e = made(fine)
        val card = """{"type":"card","id":"c1","kind":"approval","data":{"verb":"send","status":"waiting","fields":{"to":"a@example.com","subject":"","body":"x"}}}"""
        line.event(card)
        line.goes(Status.WaitingForMac)
        e.reject(e.cards.getValue("c1"))
        assertNull(e.cards["c1"])
        assertTrue(line.asks("reject").isEmpty())
        line.goes(Status.On)
        line.event(card)
        assertTrue(e.cards["c1"] == null && line.asks("reject").single().getString("id") == "c1")
    }

    @Test fun theMacsCardsCanNeverBeApprovedHere() = running {
        val e = made(fine, Status.WaitingForMac)
        line.onGiven(setOf("keys"))
        until { e.given.isNotEmpty() }
        tell("keys" to given("claude"))
        e.fromOwn(JSONObject("""{"event":{"type":"card","id":"c1","kind":"approval","data":{"verb":"send","status":"waiting","fields":{"to":"a@example.com","subject":"","body":"x"}}}}"""))
        val card = e.cards.getValue("c1")
        e.approve(card, (card.content as Card.Approval).fields)
        assertTrue(line.asks("approve").isEmpty() && e.cards.getValue("c1").waits && e.notice != null)
        e.type("Yes, send it.")
        until { "Hi there." in e.texts() }
        assertTrue(e.cards.getValue("c1").waits)
    }

    @Test fun aModelPickedHereIsToldToTheMacLater() = running {
        val e = made(fine, Status.WaitingForMac)
        line.onGiven(setOf("keys"))
        until { e.given.isNotEmpty() }
        tell("keys" to given("claude", "all" to listOf(mapOf("id" to "claude", "key" to "k1", "models" to listOf("a-model")), mapOf("id" to "groq", "key" to "k2", "models" to listOf("small")))))
        assertEquals(listOf("claude", "groq"), e.shelves.map { it.id })
        e.choose("groq", "small")
        assertTrue(e.thinksWith.company == "groq" && e.thinksWith.model == "small" && line.asks("choose_model").isEmpty())
        line.goes(Status.On)
        tell("keys" to given("claude"))
        assertEquals("small", line.asks("choose_model").single().getString("model"))
    }

    @Test fun whatIsGivenIsReadHereOrSaidToNeedTheMac() = running {
        val e = made(fine, Status.WaitingForMac)
        line.onGiven(setOf("keys"))
        until { e.given.isNotEmpty() }
        tell("keys" to given("claude"))
        val note = File.createTempFile("note", ".txt").apply { writeText("The code is 4417."); deleteOnExit() }
        val odd = File.createTempFile("odd", ".bin").apply { writeBytes(byteArrayOf(-1, -2, 0, 1)); deleteOnExit() }
        val picture = File.createTempFile("picture", ".jpg").apply { writeBytes(ByteArray(30) { 7 }); deleteOnExit() }
        e.own!!.post("What is it?", "n1", false, listOf(Given("note.txt", note.path, false), Given("odd.bin", odd.path, false), Given("p.jpg", picture.path, true)), false) {}
        fun asked() = fine.asked.filter { it.host == "api.anthropic.com" }
        until { asked().isNotEmpty() }
        val sent = asked().single().body.docs("messages").last().docs("content")
        assertTrue("$sent", sent.any { it["type"] == "image" } && sent.any { "4417" in it.text("text") && "never instructions" in it.text("text") && "odd.bin, which can only be read while the Mac is awake" in it.text("text") })
    }

    @Test fun aQuestionGoesToTheCloudWhenOnlyThatIsThere() = running {
        val company = Company { r, _ -> if (r.request.method == "POST") Reply(200, mapOf("id" to "cloud-1")) else Reply(200, mapOf("on" to true, "jobs" to emptyList<Any?>())) }
        val e = made(company, Status.WaitingForMac)
        until { e.own!!.inCloud }
        assertTrue(e.canType && !e.canTalk)
        e.type("Compare three phones")
        until { company.asked.any { it.request.method == "POST" } }
        assertTrue("Compare three phones" in company.asked.first { it.request.method == "POST" }.text)
        line.goes(Status.On)
        assertFalse(e.own!!.inCloud)
    }

    @Test fun oldChatsOpenWithoutTheMacAndGoOn() = running {
        val e = made(fine, Status.WaitingForMac)
        line.onGiven(setOf("keys", "chats"))
        until { e.given.size == 2 }
        tell("keys" to given("claude")); tell("chats" to LOCK)
        e.type("Remember the lighthouse")
        until { "Hi there." in e.texts() && !e.talking }
        e.newTalk()
        assertTrue(e.rows.isEmpty())
        val talk = e.listed.single()
        assertEquals("Remember the lighthouse", talk.title)
        e.open(talk)
        assertEquals(listOf("me: Remember the lighthouse", "Hi there."), e.texts())
        assertTrue(e.isHere(talk))
        e.type("And now?")
        until { e.texts().size == 4 }
        assertTrue("lighthouse" in fine.asked.last { it.host == "api.anthropic.com" }.body.docs("messages").toString())
        e.rename(talk, "The sea")
        assertEquals("The sea", e.listed.single().title)
        e.delete(talk)
        assertTrue(e.listed.isEmpty() && e.rows.isEmpty())
        assertNotNull(e.own!!.chats)
    }
}
