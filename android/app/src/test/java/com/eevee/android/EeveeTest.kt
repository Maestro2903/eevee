package com.eevee.android

import com.eevee.android.core.Card
import com.eevee.android.core.Eevee
import com.eevee.android.core.Line
import com.eevee.android.core.Pairing
import com.eevee.android.core.Phase
import com.eevee.android.core.MacFile
import kotlinx.coroutines.async
import com.eevee.android.core.Model
import com.eevee.android.core.Chosen
import com.eevee.android.core.Row
import com.eevee.android.core.Talk
import com.eevee.android.sound.Voice
import java.time.LocalDate
import java.time.ZoneOffset
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runTest
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

internal class PretendLine : Line {
    override val status = MutableStateFlow(Line.Status.Off)
    override var onWords: (JSONObject) -> Unit = {}
    override var onSound: (ByteArray) -> Unit = {}
    override var onShell: (ByteArray) -> Unit = {}
    override var onFile: (ByteArray) -> Unit = {}
    val typed = mutableListOf<String>()
    override var onGiven: (Set<String>) -> Unit = {}
    override var onPairing: (Pairing) -> Boolean = { true }
    override var onStatus: (Line.Status) -> Unit = {}
    var resets = 0
    fun goes(now: Line.Status) { status.value = now; onStatus(now) }
    val said = mutableListOf<JSONObject>()
    var sounds = 0
    var opens = Line.Status.On
    override fun open(pairing: Pairing) { closed = false; if (status.value == Line.Status.Off) goes(opens) }
    override fun close() { goes(Line.Status.Off); closed = true }
    var closed = false; private set
    override fun hurry() {}
    override fun again() { resets += 1 }
    override fun moved(network: Long?) {}
    override fun say(words: JSONObject) { if (!closed) said += words }
    override fun hear(sound: ByteArray) { sounds += 1 }
    override fun type(keys: ByteArray) { typed += String(keys) }
    fun asks(type: String) = said.mapNotNull { it.optJSONObject("ask") }.filter { it.optString("type") == type }
    fun voice() = said.filter { it.has("voice") }
    fun event(json: String) = onWords(JSONObject().put("event", JSONObject(json)))
    fun voice(what: String) = onWords(JSONObject().put("voice", what))
}

internal class PretendVoice : Voice {
    var on = false
    var works = true
    val played = mutableListOf<ByteArray>()
    override val heard = 0f
    override val said = 0f
    override var speaksFor = 0.0
    override var onMic: (ByteArray) -> Unit = {}
    override var onLost: () -> Unit = {}
    override fun start(hears: Boolean): Boolean { on = works; return works }
    var deaf = false
    override fun stop() { on = false; deaf = false }
    override fun deafen(deaf: Boolean) { this.deaf = deaf }
    override fun play(sound: ByteArray) { played += sound }
    val spoken = mutableListOf<String>()
    override fun say(text: String) { spoken += text }
    override fun hush() { played.clear(); spoken.clear() }
}

@OptIn(ExperimentalCoroutinesApi::class)
class EeveeTest {
    private val line = PretendLine()
    private val voice = PretendVoice()
    private val box = object : Eevee.Box { override var unsent: String? = null }
    private var kept: Pairing? = null
    private var saves = true
    private var now = 0L
    private val pairing = Pairing("https://eevee.example.dev", "a".repeat(40), "0011223344556677", "A".repeat(43), "Mac", false)

    private fun test(what: suspend TestScope.(Eevee) -> Unit) = runTest(UnconfinedTestDispatcher()) {
        val eevee = Eevee(backgroundScope, line, voice, 5.seconds, { kept = it; saves }, box) { now }
        eevee.begin(pairing)
        what(eevee)
    }

    private fun Eevee.agree(id: String) = cards.getValue(id).let { approve(it, (it.content as Card.Approval).fields + edits[id].orEmpty()) }

    private fun Eevee.texts() = rows.map { when (val w = it.what) { is Row.Mine -> "me: ${w.text}"; is Row.Eevee -> w.text; is Row.Shows -> "[${w.card}]"; is Row.Failed -> "! ${w.text}" } }

    private fun until(what: () -> Boolean) {
        val end = System.nanoTime() + 5_000_000_000
        while (!what()) { check(System.nanoTime() < end) { "it never came" }; Thread.sleep(2) }
    }

    @Test fun unmutingAfterComingBackHearsAgain() = test { e ->
        e.stays = { true }
        line.goes(Line.Status.On)
        e.talk()
        line.event("""{"type":"state","state":"listening"}""")
        e.mute()
        e.left()
        e.came()
        e.mute()
        assertTrue(e.talking && !e.muted && !voice.deaf)
    }

    @Test fun anEarlierLeavingDoesNotCountLater() = test { e ->
        line.goes(Line.Status.On)
        e.talk()
        e.left()
        advanceTimeBy(1_000)
        e.came()
        e.left()
        advanceTimeBy(15_000)
        e.came()
        val before = line.closed
        e.left()
        advanceTimeBy(6_000)
        assertEquals(before, line.closed)
    }

    @Test fun aTypedQuestionGetsItsAnswer() = test { e ->
        e.type("  Hello  ")
        val ask = line.asks("text").single()
        assertEquals("Hello", ask.getString("text"))
        assertEquals("written", line.voice().single().getString("called"))
        assertEquals("new", line.voice().single().getString("talk"))
        assertEquals(Row.Sent.Going, e.rows.single().sent)
        line.event("""{"type":"user_text","text":"Hello","final":true,"n":"${ask.getString("n")}"}""")
        assertEquals(Row.Sent.Yes, e.rows.single().sent)
        line.event("""{"type":"state","state":"thinking"}""")
        line.event("""{"type":"eevee_text","text":"Hi","written":true}""")
        line.event("""{"type":"eevee_text","text":" there.","written":true}""")
        line.event("""{"type":"eevee_line","text":"Hi there."}""")
        line.event("""{"type":"state","state":"asleep"}""")
        assertEquals(listOf("me: Hello", "Hi there."), e.texts())
        assertEquals(Phase.Asleep, e.phase)
        assertFalse(voice.on)
        line.event("""{"type":"user_text","text":"Hello","final":true,"n":"${ask.getString("n")}"}""")
        assertEquals(2, e.rows.size)
    }

    @Test fun whatNeverArrivedCanBeSentAgainOrTakenBack() = test { e ->
        e.type("Hello")
        advanceTimeBy(6_000)
        assertEquals(Row.Sent.Failed, e.rows.single().sent)
        assertEquals(Phase.Asleep, e.phase)
        e.again(e.rows.single().id)
        assertEquals(2, line.asks("text").size)
        assertEquals(Row.Sent.Going, e.rows.single().sent)
        line.goes(Line.Status.Connecting)
        assertEquals(Row.Sent.Failed, e.rows.single().sent)
        line.goes(Line.Status.On)
        e.discard(e.rows.single().id)
        assertEquals(1, line.asks("unsend").size)
        assertTrue(e.rows.isEmpty())
    }

    @Test fun aQuestionWaitsForTheLine() = test { e ->
        line.goes(Line.Status.Connecting)
        e.type("Hello")
        assertTrue(line.asks("text").isEmpty())
        line.goes(Line.Status.On)
        assertEquals(1, line.asks("text").size)
        line.goes(Line.Status.Refused)
        e.type("Two")
        assertEquals(Row.Sent.Failed, e.rows.last().sent)
        assertTrue(e.notice!!.contains("Pair it again"))
    }

    @Test fun aConversationKeepsTheFirstWordsAndEndsCleanly() = test { e ->
        e.talk()
        assertTrue(voice.on && e.talking)
        repeat(3) { voice.onMic(ByteArray(4)) }
        assertEquals(0, line.sounds)
        line.voice("open")
        assertEquals(3, line.sounds)
        e.mute()
        voice.onMic(ByteArray(4))
        assertEquals(3, line.sounds)
        line.onSound(ByteArray(8))
        assertEquals(1, voice.played.size)
        line.voice("flush")
        assertTrue(voice.played.isEmpty())
        e.stop()
        assertFalse(voice.on || e.talking)
        assertEquals("close", line.voice().last().getString("voice"))
        e.talk()
        line.voice("closed")
        assertTrue("the old one's end doesn't end the new one", e.talking)
        line.voice("open")
        line.voice("closed")
        assertFalse(e.talking)
    }

    @Test fun itsLastWordsAreHeardToTheEnd() = test { e ->
        e.talk()
        line.voice("open")
        voice.speaksFor = 1.0
        line.voice("closed")
        assertTrue(voice.on)
        voice.onMic(ByteArray(4))
        assertEquals(0, line.sounds)
        advanceTimeBy(1_000)
        voice.speaksFor = 0.0
        advanceTimeBy(500)
        assertFalse(voice.on || e.talking)
        e.talk()
        voice.speaksFor = 1.0
        line.voice("open")
        line.voice("closed")
        e.stop()
        assertFalse(voice.on)
    }

    @Test fun calledByItsNameItHearsWhatWasSaidWithIt() = test { e ->
        line.goes(Line.Status.On)
        e.called("maybe", listOf(ByteArray(4) { 1 }))
        assertTrue(e.talking && line.voice().last().getString("called") == "maybe")
        line.onWords(JSONObject().put("voice", "open"))
        assertEquals(1, line.sounds)
        e.called("yes", emptyList())
        e.stop()
        e.talk()
        assertFalse(line.voice().last().has("called"))
        e.stop()
        e.dictating = true
        e.called("yes", emptyList())
        assertFalse(e.talking)
    }

    @Test fun aBusyMacIsOnlySaidToSomeoneWhoCalled() = test { e ->
        line.goes(Line.Status.On)
        for ((how, says) in listOf("maybe" to false, "yes" to true)) {
            e.notice = null
            assertTrue(e.called(how, emptyList()))
            line.onWords(JSONObject().put("voice", "busy"))
            assertEquals(how, says, e.notice != null)
        }
        voice.works = false
        assertFalse(e.called("yes", emptyList()))
        com.eevee.android.sound.Noise.began()
        assertFalse(e.awaitsName)
        com.eevee.android.sound.Noise.ended()
        assertTrue(e.awaitsName)
    }

    @Test fun talkingWaitsForTheConnection() = test { e ->
        line.goes(Line.Status.Connecting)
        e.talk()
        assertTrue(!e.talking && e.notice == null && !voice.on)
        line.goes(Line.Status.On)
        assertTrue(e.talking && voice.on)
        e.stop()
        line.goes(Line.Status.Connecting)
        e.talk(); e.left(); e.came()
        line.goes(Line.Status.On)
        assertFalse("not after they left the app", e.talking)
        line.goes(Line.Status.Connecting)
        e.talk()
        line.goes(Line.Status.WaitingForMac)
        assertTrue(!e.talking && e.notice != null)
    }

    @Test fun nothingIsHeardWhenTheMacDoesNotAnswer() = test { e ->
        e.talk()
        advanceTimeBy(6_000)
        assertFalse(voice.on || e.talking)
        assertTrue(e.notice!!.contains("didn’t answer"))
        voice.works = false
        e.talk()
        assertFalse(e.talking)
    }

    @Test fun leavingTheAppTurnsTheMicrophoneOff() = test { e ->
        e.talk()
        line.voice("open")
        e.left()
        assertFalse(voice.on)
        voice.onMic(ByteArray(4))
        assertEquals(0, line.sounds)
    }

    @Test fun aCardIsAnsweredOnlyByTheButtons() = test { e ->
        line.event("""{"type":"card","id":"a1","kind":"approval","data":{"verb":"send","status":"waiting","fields":{"to":"a@example.com","subject":"Hi","body":"Text"}}}""")
        val card = e.cards.getValue("a1")
        assertTrue(line.asks("approve").isEmpty())
        e.edit("a1", "subject", "Hello")
        e.agree("a1")
        assertEquals("Hello", line.asks("approve").single().getJSONObject("fields").getString("subject"))
        assertEquals("acting", (e.cards.getValue("a1").content as Card.Approval).status)
        line.event("""{"type":"card","id":"a2","kind":"approval","data":{"verb":"run","status":"waiting","fields":{"command":"ls"}}}""")
        e.reject(e.cards.getValue("a2"))
        assertEquals("a2", line.asks("reject").single().getString("id"))
        assertEquals(listOf("[a1]"), e.texts())
        line.goes(Line.Status.WaitingForMac)
        line.event("""{"type":"card","id":"a3","kind":"approval","data":{"verb":"run","status":"waiting","fields":{"command":"ls"}}}""")
        e.agree("a3")
        assertEquals(1, line.asks("approve").size)
    }

    @Test fun anOldChatOpensWithItsCardsInPlace() = test { e ->
        line.event("""{"type":"talks","items":[{"id":7,"title":"Lamp","started":5},{"id":6,"title":"Trip","started":4}],"more":true}""")
        e.open(e.talks.first())
        assertEquals(7, line.asks("continue_talk").single().getInt("id"))
        line.event("""{"type":"talk","id":7,"turns":[{"who":"User","text":"A lamp"},{"who":"Eevee","text":"Here."}],"shown":[{"id":"s1","after":1,"kind":"show","data":{"title":"","blocks":[{"type":"text","text":"x"}]}}]}""")
        assertEquals(listOf("me: A lamp", "[s1]", "Here."), e.texts())
        e.type("And red?")
        assertEquals("7", line.voice().last().getString("talk"))
        line.event("""{"type":"talk","id":6,"turns":[{"who":"User","text":"Another"}]}""")
        assertEquals(4, e.rows.size)
        e.newTalk()
        assertNull(e.here)
        assertEquals("a question on its way stays", listOf("me: And red?"), e.texts())
    }

    @Test fun aLimitIsShownWithAWayToTryAgain() = test { e ->
        e.type("Hello")
        line.event("""{"type":"user_text","text":"Hello","final":true,"n":"${line.asks("text").single().getString("n")}"}""")
        line.event("""{"type":"error","failed":true,"message":"The limit is reached."}""")
        assertEquals(listOf("me: Hello", "! The limit is reached."), e.texts())
        e.retry()
        assertTrue(line.asks("text").last().getBoolean("again"))
        assertEquals(listOf("me: Hello"), e.texts())
    }

    @Test fun nonsenseFromOutsideChangesNothing() = test { e ->
        for (odd in listOf("{}", """{"type":"card"}""", """{"type":"card","id":"x","kind":"approval","data":{}}""", """{"type":"card","id":"x","kind":"show","data":{"blocks":[{"type":"chart","labels":["a"],"series":[{"values":[1,2]}]},5]}}""", """{"type":"talks","items":[{"title":"x"},5,null]}""",
            """{"type":"talk","turns":"x"}""", """{"type":"state","state":"odd"}""", """{"type":"user_text"}""", """{"type":"models","companies":[{}]}""", """{"type":"now_playing","track":5}""")) line.event(odd)
        assertTrue(e.cards.isEmpty() && e.talks.isEmpty())
    }

    @Test fun unpairingForgetsEverything() = test { e ->
        line.event("""{"type":"talks","items":[{"id":7,"title":"Lamp","started":5}]}""")
        e.type("Hello")
        e.unpair()
        assertTrue(e.rows.isEmpty() && e.talks.isEmpty() && e.pairing == null)
        assertEquals(Line.Status.Off, e.link)
    }

    private fun card(id: String, verb: String, fields: String, status: String = "waiting") = line.event("""{"type":"card","id":"$id","kind":"approval","data":{"verb":"$verb","status":"$status","fields":$fields}}""")
    private fun PretendLine.echo() = asks("text").last().let { event("""{"type":"user_text","text":"${it.getString("text")}","final":true,"n":"${it.getString("n")}"}""") }

    @Test fun aCommandNeedsTheOwnerOfThePhone() = test { e ->
        card("r1", "run", """{"command":"rm -rf x"}""")
        e.agree("r1")
        assertTrue("nobody confirmed", line.asks("approve").isEmpty())
        var asked = 0
        e.confirm = { asked += 1; card("r1", "run", """{"command":"something else"}"""); delay(50); true }
        fun after() = advanceTimeBy(100)
        e.agree("r1")
        after()
        assertTrue("it changed while the phone asked", line.asks("approve").isEmpty() && e.notice!!.contains("changed"))
        e.confirm = { asked += 1; true }
        e.agree("r1")
        assertEquals(2, asked)
        assertEquals("something else", line.asks("approve").single().getJSONObject("fields").getString("command"))
        e.agree("r1")
        assertEquals("once is enough", 1, line.asks("approve").size)
    }

    @Test fun whatWasChangedOnACardStaysUntilTheCardChanges() = test { e ->
        card("a1", "send", """{"to":"a@example.com","body":"One"}""")
        e.edit("a1", "body", "Two")
        card("a1", "send", """{"to":"a@example.com","body":"One"}""")
        assertEquals("Two", e.edits["a1"]!!["body"])
        card("a1", "send", """{"to":"b@example.com","body":"One"}""")
        assertNull(e.edits["a1"])
    }

    @Test fun aNewKeyIsSavedBeforeTheMacIsTold() = test { e ->
        val new = pairing.copy(key = "B".repeat(43))
        saves = false
        assertFalse(line.onPairing(new))
        assertEquals(pairing.key, e.pairing!!.key)
        saves = true
        assertTrue(line.onPairing(new) && kept == new && e.pairing == new)
        e.unpair()
        assertFalse("an old line can't bring it back", line.onPairing(new))
        assertNull(kept)
    }

    @Test fun anAnswerTypedOverTheLastWordsEndsTheConversation() = test { e ->
        e.talk()
        line.voice("open")
        voice.speaksFor = 4.0
        line.voice("closed")
        e.type("And tomorrow?")
        assertFalse(e.talking || voice.on)
        line.echo()
        assertEquals(Phase.Thinking, e.phase)
    }

    @Test fun anotherChatOpenedMeanwhileWins() = test { e ->
        line.event("""{"type":"talks","items":[{"id":7,"title":"Lamp","started":5},{"id":6,"title":"Trip","started":4}]}""")
        line.event("""{"type":"talk_now","id":6,"turns":1}""")
        e.open(e.talks.first())
        line.event("""{"type":"talk","id":6,"turns":[{"who":"User","text":"Trip"}]}""")
        assertEquals(7, e.here)
        assertTrue(e.opening && e.rows.isEmpty())
        line.goes(Line.Status.Connecting)
        line.goes(Line.Status.On)
        assertEquals("asked again", 2, line.asks("talk").count { it.getInt("id") == 7 })
        line.event("""{"type":"talk","id":7,"turns":[{"who":"User","text":"Lamp"}]}""")
        assertEquals(listOf("me: Lamp"), e.texts())
        assertFalse(e.opening)
    }

    @Test fun cardsTheMacNoLongerKnowsGoAway() = test { e ->
        card("a1", "send", "{}")
        card("a2", "send", "{}", "acting")
        line.goes(Line.Status.Connecting)
        line.goes(Line.Status.On)
        card("a1", "send", "{}")
        advanceTimeBy(3_500)
        assertEquals(listOf("[a1]"), e.texts())
    }

    @Test fun whatArrivedBeforeTheLineDroppedIsntShownTwice() = test { e ->
        e.type("Hello  there")
        line.goes(Line.Status.Connecting)
        assertEquals(Row.Sent.Failed, e.rows.single().sent)
        line.goes(Line.Status.On)
        line.event("""{"type":"talk_now","id":9,"turns":2}""")
        line.event("""{"type":"talk","id":9,"turns":[{"who":"User","text":"Hello there"},{"who":"Eevee","text":"Hi."}]}""")
        assertEquals(listOf("me: Hello there", "Hi."), e.texts())
        assertTrue(line.asks("unsend").isEmpty() && box.unsent == null)
    }

    @Test fun saidTwiceOnPurposeBothStay() = test { e ->
        line.event("""{"type":"talks","items":[{"id":7,"title":"Lamp","started":5}]}""")
        val turns = """[{"who":"User","text":"thanks"},{"who":"Eevee","text":"Sure."}]"""
        e.open(e.talks.first())
        line.event("""{"type":"talk","id":7,"turns":$turns}""")
        e.type("thanks")
        line.event("""{"type":"talk_now","id":7,"turns":2}""")
        line.event("""{"type":"talk","id":7,"turns":$turns}""")
        assertEquals(listOf("me: thanks", "Sure.", "me: thanks"), e.texts())
        line.goes(Line.Status.Connecting)
        line.goes(Line.Status.On)
        e.open(e.talks.first())
        line.event("""{"type":"talk","id":7,"turns":$turns}""")
        assertEquals("it never got there", Row.Sent.Failed, e.rows.last().sent)
        e.open(e.talks.first())
        line.event("""{"type":"talk","id":7,"turns":[{"who":"User","text":"thanks"},{"who":"Eevee","text":"Sure."},{"who":"User","text":"thanks"},{"who":"Eevee","text":"Any time."}]}""")
        assertEquals("now it did", listOf("me: thanks", "Sure.", "me: thanks", "Any time."), e.texts())
    }

    @Test fun onlyWhatWasDrawnIsApproved() = test { e ->
        card("a1", "send", """{"to":"a@example.com","body":"One"}""")
        val drawn = e.cards.getValue("a1")
        card("a1", "send", """{"to":"b@example.com","body":"One"}""")
        e.approve(drawn, (drawn.content as Card.Approval).fields)
        assertTrue(line.asks("approve").isEmpty() && e.notice!!.contains("changed"))
    }

    @Test fun comingBackAlwaysOpensTheLine() = test { e ->
        e.left()
        e.sleeps()
        e.came()
        assertEquals(Line.Status.On, e.link)
    }

    @Test fun whatWasntSentIsThereAfterARestart() = test { e ->
        line.goes(Line.Status.Offline)
        e.type("Buy milk")
        assertEquals(Row.Sent.Failed, e.rows.single().sent)
        val next = Eevee(backgroundScope, PretendLine(), PretendVoice(), box = box)
        next.begin(pairing)
        assertEquals("Buy milk", (next.rows.single().what as Row.Mine).text)
        next.again(next.rows.single().id)
        next.discard(next.rows.single().id)
        assertNull(box.unsent)
    }

    @Test fun afterFiveMinutesAwayItsANewChat() = test { e ->
        fun talked() { e.type("Hello"); line.echo(); line.event("""{"type":"eevee_text","text":"Hi","written":true}"""); line.event("""{"type":"state","state":"asleep"}""") }
        talked()
        e.left()
        now += 200_000
        e.came()
        assertEquals(2, e.rows.size)
        e.left()
        now += 400_000
        e.came()
        assertTrue(e.newPage && e.rows.isEmpty())
        talked()
        card("a1", "send", "{}")
        e.left()
        now += 400_000
        e.came()
        assertEquals("a waiting card keeps it", 3, e.rows.size)
    }

    @Test fun theSpareVoiceStopsToo() = test { e ->
        e.talk()
        line.voice("open")
        line.event("""{"type":"say","text":"Hello"}""")
        assertEquals(listOf("Hello"), voice.spoken)
        e.interrupt()
        assertTrue(voice.spoken.isEmpty())
    }

    @Test fun tryingAgainWithoutAnAnswerBringsTheRowBack() = test { e ->
        e.type("Hello")
        line.echo()
        line.event("""{"type":"error","failed":true,"message":"The limit is reached."}""")
        e.retry()
        advanceTimeBy(6_000)
        assertEquals(listOf("me: Hello", "! The limit is reached."), e.texts())
        assertEquals(Phase.Asleep, e.phase)
    }

    @Test fun theShellIsDrawnAndCountedAndStartsAgainAfterABreak() = test { e ->
        val drawn = StringBuilder()
        e.shell.draw = { drawn.append(String(it)) }
        e.shell.open()
        assertTrue("it waits until the screen knows its size", line.said.none { it.optString("shell") == "open" })
        e.shell.resized(44, 30)
        assertEquals(44, line.said.last { it.optString("shell") == "open" }.getInt("columns"))
        line.onShell("hello".toByteArray())
        assertTrue(drawn.endsWith("hello"))
        line.onShell(ByteArray(60_000))
        assertEquals(60_005, line.said.last().getInt("n"))
        e.shell.resized(40, 20)
        e.shell.resized(42, 21)
        advanceTimeBy(200)
        assertEquals(42, line.said.last().getInt("columns"))
        assertEquals(1, line.said.count { it.optString("shell") == "size" })
        line.onWords(JSONObject("""{"shell":"closed"}"""))
        assertTrue(e.shell.ended)
        e.shell.open()
        assertFalse(e.shell.ended)
        line.onShell(ByteArray(50_000))
        assertEquals("it counts from nothing in a new one", 50_000, line.said.last().getInt("n"))
        e.shell.type("ls\r".toByteArray())
        assertEquals(listOf("ls\r"), line.typed)
    }

    @Test fun filesOpenOnlyForTheOwnerAndOnlyWhereAllowed() = test { e ->
        val file = """{"name":"a.jpg","path":"/Users/me/a.jpg","kind":"picture","size":5}"""
        line.event("""{"type":"show_file","id":"q1","file":$file}""")
        assertFalse("Files is off", line.asks("phone_reply").last().getBoolean("ok"))
        line.onGiven(setOf("files"))
        line.event("""{"type":"show_file","id":"q2","file":$file}""")
        assertTrue(line.asks("phone_reply").last().getBoolean("ok") && e.showing!!.all.single().name == "a.jpg")
        assertFalse("nobody proved it", e.unlocksFiles())
        var asked = 0
        e.prove = { asked += 1; true }
        assertTrue(e.unlocksFiles() && e.unlocksFiles())
        assertEquals(1, asked)
        now += 301_000
        assertTrue(e.unlocksFiles())
        assertEquals(2, asked)
        line.onGiven(emptySet())
        assertNull("taken away at the Mac", e.showing)
        e.look("/Users/me/a.jpg")
        assertTrue(e.notice!!.contains("Turn on Files"))
    }

    @Test fun whatTheMacSendsIsSavedAndAnswered() = test { e ->
        val saved = mutableListOf<String>()
        e.save = { if (it.name == "bad") throw com.eevee.android.core.MacFiles.Problem("No room.") else saved += it.name }
        line.event("""{"type":"take_files","id":"q1","files":[{"name":"a","path":"/a","kind":"file"},{"name":"b","path":"/b","kind":"file"}]}""")
        assertEquals(listOf("a", "b"), saved)
        assertTrue(line.asks("phone_reply").last().getBoolean("ok"))
        line.event("""{"type":"take_files","id":"q2","files":[{"name":"bad","path":"/a","kind":"file"}]}""")
        assertEquals("No room.", line.asks("phone_reply").last().getString("problem"))
    }

    @Test fun aPhotoReachesTheMacBeforeTheQuestionAboutIt() = test { e ->
        val photo = java.io.File.createTempFile("photo", ".jpg").apply { writeBytes(ByteArray(500_000) { 7 }); deleteOnExit() }
        e.type("", with = listOf(com.eevee.android.core.Given("Photo.jpg", photo.path, true)))
        assertEquals("Look at this.", (e.rows.last().what as Row.Mine).text)
        var got = 0
        until { line.said.any { it.optString("file") == "put" } }
        while (line.asks("text").isEmpty()) {
            val put = line.said.last { it.optString("file") == "put" }
            assertEquals(got, put.getInt("at"))
            got += java.util.Base64.getDecoder().decode(put.getString("data")).size
            val done = if (got == 500_000) ""","path":"/Users/me/Eevee/From iPhone/Photo.jpg"""" else ""
            line.onWords(JSONObject("""{"file":${put.getInt("n")},"at":$got$done}"""))
            until { line.asks("text").isNotEmpty() || line.said.last { it.optString("file") == "put" } !== put }
        }
        val kinds = line.said.mapNotNull { it.optJSONObject("ask")?.optString("type") }.filter { it == "handed" || it == "text" }
        assertEquals(listOf("handed", "text"), kinds)
        assertEquals("/Users/me/Eevee/From iPhone/Photo.jpg", line.asks("handed").single().getJSONArray("paths").getString(0))
    }

    @Test fun aPhotoThatIsGoneIsNotSentAndSaysSo() = test { e ->
        e.type("See this", with = listOf(com.eevee.android.core.Given("Photo.jpg", "/nowhere/Photo.jpg", true)))
        until { e.rows.last().sent == Row.Sent.Failed }
        assertTrue(line.asks("text").isEmpty() && e.notice != null)
    }

    @Test fun aFileAskedForTwiceIsSavedOnce() = test { e ->
        val file = """{"name":"a","path":"/a","kind":"file","size":5,"changed":3}"""
        val going = kotlinx.coroutines.CompletableDeferred<Unit>()
        var saved = 0
        e.save = { saved += 1; going.await() }
        line.event("""{"type":"take_files","id":"q1","files":[$file]}""")
        line.event("""{"type":"take_files","id":"q2","files":[$file]}""")
        e.left()
        e.sleeps()
        assertFalse("the line stays while something is copied", e.link == Line.Status.Off)
        going.complete(Unit)
        assertEquals(1, saved)
        assertEquals(listOf("q1", "q2"), line.asks("phone_reply").map { it.getString("id") })
        assertFalse("the answer has to get out first", e.link == Line.Status.Off)
        advanceTimeBy(13_000)
        assertTrue("and is let go afterwards", e.link == Line.Status.Off)
    }

    @Test fun twoPagesAskingAtOnceShowOnePromptAndShareItsAnswer() = test { e ->
        val answer = kotlinx.coroutines.CompletableDeferred<Boolean?>()
        var asked = 0
        e.prove = { asked += 1; answer.await() }
        val all = List(2) { backgroundScope.async { e.unlocksFiles() } }
        answer.complete(false)
        assertEquals(listOf(false, false), all.map { it.await() })
        assertEquals(1, asked)
    }

    @Test fun aFileThatIsReadyWaitsToBeOpened() = test { e ->
        line.onGiven(setOf("files"))
        val going = kotlinx.coroutines.CompletableDeferred<Unit>()
        var opened = 0
        e.fetch = { _, _, _ -> going.await(); { opened += 1; true } }
        val file = MacFile("a.pdf", "/a.pdf", MacFile.Kind.File, 5, 1)
        e.bring(file)
        assertEquals(file, e.coming)
        e.left()
        going.complete(Unit)
        assertEquals(0, opened)
        assertTrue(e.arrived!!() && opened == 1 && e.coming == null)
        e.bring(file)
        e.stopBringing()
        assertNull(e.coming)
    }

    @Test fun aFolderOrDocumentIsNotOpenedAsAPicture() = test { e ->
        line.onGiven(setOf("files"))
        for (kind in listOf("folder", "file")) {
            line.event("""{"type":"show_file","id":"q","file":{"name":"x","path":"/x","kind":"$kind"}}""")
            assertNull(e.showing)
            assertEquals("x", e.wanted!!.name)
            e.wanted = null
        }
    }

    @Test fun modelsAreNamedAndWeighedAsOnTheIPhone() {
        for ((id, name) in listOf("claude-haiku-5-5" to "Haiku 5.5", "claude-haiku-4-5-20251001" to "Haiku 4.5", "openai/gpt-oss-120b:free" to "GPT OSS 120B", "gpt-6.2-sol" to "GPT-6.2 Sol", "gemini-3.5-pro" to "Gemini 3.5 Pro")) assertEquals(name, Model.short(id))
        for (id in listOf("claude-haiku-5-5", "anthropic/claude-sonnet-4.6", "gpt-6.2", "o4-mini", "openai/gpt-oss-20b", "gemini-2.5-flash")) assertTrue(id, Model.weighs(id))
        for (id in listOf("claude-haiku-4-5", "gpt-4o", "gemini-2.0-flash", "llama-4")) assertFalse(id, Model.weighs(id))
        assertEquals(listOf("950", "33K", "1M", "1.5M"), listOf(950, 32_768, 1_000_000, 1_500_000).map(Model::size))
        val now = Chosen.of(JSONObject("""{"service":"claude","model":"claude-opus-5-6","auto":false,"effort":"high","talk":4,"default":{"service":"openai","model":"","runs":"gpt-6.2"}}"""))
        assertEquals("Opus 5.6 High", now.label)
        assertFalse(now.isFirst)
        assertEquals("openai" to "gpt-6.2", now.onNewPage.company to now.onNewPage.model)
        assertTrue(now.onNewPage.auto && now.onNewPage.isFirst)
    }

    @Test fun chatsAreGroupedByDay() {
        val today = LocalDate.of(2027, 1, 10)
        fun at(days: Long, id: Int, pinned: Boolean = false) = Talk(id, "x", "", today.minusDays(days).atTime(12, 0).toEpochSecond(ZoneOffset.UTC), pinned)
        val groups = Talk.grouped(listOf(at(0, 1), at(1, 2), at(6, 3), at(29, 4), at(90, 5), at(50, 6, true)), today, ZoneOffset.UTC)
        assertEquals(listOf("Pinned", "Today", "Yesterday", "Last 7 days", "Last 30 days", "Older"), groups.map { it.first })
    }
}
