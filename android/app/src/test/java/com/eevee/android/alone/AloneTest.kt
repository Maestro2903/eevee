package com.eevee.android.alone

import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.delay
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

fun says(text: String, stop: String = "end_turn"): ByteArray = lines(
    mapOf("type" to "content_block_start", "index" to 0, "content_block" to mapOf("type" to "text", "text" to "")), mapOf("type" to "content_block_delta", "index" to 0, "delta" to mapOf("type" to "text_delta", "text" to text)),
    mapOf("type" to "content_block_stop", "index" to 0), mapOf("type" to "message_delta", "delta" to mapOf("stop_reason" to stop)),
)

fun uses(name: String, input: String, before: String? = null, stop: String = "tool_use"): ByteArray = (if (before == null) ByteArray(0) else lines(
    mapOf("type" to "content_block_start", "index" to 0, "content_block" to mapOf("type" to "text", "text" to "")), mapOf("type" to "content_block_delta", "index" to 0, "delta" to mapOf("type" to "text_delta", "text" to before)), mapOf("type" to "content_block_stop", "index" to 0),
)) + lines(
    mapOf("type" to "content_block_start", "index" to 1, "content_block" to mapOf("type" to "tool_use", "id" to "t1", "name" to name, "input" to emptyMap<String, Any?>())),
    mapOf("type" to "content_block_delta", "index" to 1, "delta" to mapOf("type" to "input_json_delta", "partial_json" to input.take(5))), mapOf("type" to "content_block_delta", "index" to 1, "delta" to mapOf("type" to "input_json_delta", "partial_json" to input.drop(5))),
    mapOf("type" to "content_block_stop", "index" to 1), mapOf("type" to "message_delta", "delta" to mapOf("stop_reason" to stop)),
)

class AloneTest {
    private val events = mutableListOf<String>()

    @Before fun quick() { Alone.idle = 0.3; Alone.afterWaking = 0.1; Ears.pause = 0.1; Ears.tries = listOf(0.02, 0.05) }
    @After fun back() { Alone.idle = 15.0; Alone.afterWaking = 2.5; Ears.pause = 0.9; Ears.tries = listOf(0.1, 1.0, 2.0) }

    private fun CoroutineScope.made(company: Company, mind: String = "claude", shelf: Memory = Memory(), vararg more: Pair<String, Any?>): Alone {
        val own = Alone(this, Talks(shelf), company.client)
        own.use(OwnKeys.of(given(mind, *more)))
        own.onWords = { w ->
            (w["voice"] as? String)?.let { events += "voice $it" }
            w.doc("event")?.let { e -> events += e.text("type") + " " + (e["state"] ?: e["text"] ?: e["message"] ?: e["kind"] ?: "") }
        }
        return own
    }

    private suspend fun Alone.said(text: String) {
        val n = events.count { it == "voice closed" }
        type(text)
        open()
        until { events.count { it == "voice closed" } > n }
    }

    @Test fun aMaybeThatWasNobodyCallingGoesQuietly() = running {
        val company = Company { _, _ -> Reply(200, says("Hi there.")) }
        val own = made(company)
        own.open("maybe")
        own.turn("Remind me to call Mum")
        assertTrue(!own.isOpen && events.any { it.startsWith("false_wake") } && company.asked.isEmpty())
        own.open("maybe")
        own.type("Show me both", tapped = true)
        own.turn("What about tomorrow")
        assertTrue("they answered by pressing", own.isOpen)
        own.shut()
        for (called in listOf("Hey Ivy, remind me to call Mum", "Eevee, what's the time?")) {
            own.open("maybe")
            own.turn(called)
            assertTrue(called, own.isOpen)
            own.shut()
        }
    }

    private fun tool(ran: MutableList<Doc>) = Alone.Uses(Tool("use_phone", "Do something on the phone.", mapOf("action" to mapOf("type" to "string"), "what" to mapOf("type" to "string")), listOf("action"))) { ran += it; mapOf("opened" to "Maps") }

    @Test fun talksWithClaudeAndUsesTools() = running {
        val company = Company { r, n ->
            assertEquals("https://api.anthropic.com/v1/messages", r.request.url.toString())
            assertTrue(r.header("x-api-key") == "made-up-key" && r.header("Authorization") == null)
            if (n == 1) Reply(200, uses("use_phone", """{"action":"directions","what":"home"}""")) else {
                if (n == 2) {
                    val messages = r.body.docs("messages")
                    assertEquals("home", messages[1].docs("content")[0].doc("input")!!["what"])
                    assertEquals("t1", messages[2].docs("content")[0]["tool_use_id"])
                }
                Reply(200, says("The way home is up. It’s 4.5 km."))
            }
        }
        val shelf = Memory()
        val own = made(company, shelf = shelf)
        val ran = mutableListOf<Doc>()
        own.uses = tool(ran)
        own.said("Take me home")
        own.said("Thanks")
        assertEquals("directions", ran.single()["action"])
        assertTrue("$events", "eevee_text The way home is up." in events && "eevee_text It’s 4.5 km." in events && "state working" in events && events.none { it.startsWith("error") })
        assertEquals(listOf("User", "Eevee", "User", "Eevee"), own.talks.single().turns.map { it.who })
        assertEquals(own.talks, Talks(shelf).read())
        own.given(own.talks[0].id)
        assertTrue(own.talks.isEmpty() && Talks(shelf).read().isEmpty())
    }

    @Test fun talksInTheOtherFormats() = running {
        for (mind in listOf("openrouter", "gemini", "groq", "nvidia", "opencode")) {
            events.clear()
            val ran = mutableListOf<Doc>()
            val company = Company { r, n ->
                assertTrue(r.header("Authorization") == "Bearer made-up-key" && r.path.endsWith("/chat/completions") && "elsewhere" !in r.host)
                if (n == 1) Reply(200, lines(
                    mapOf("choices" to listOf(mapOf("delta" to mapOf("tool_calls" to listOf(mapOf("index" to 0, "id" to "c1", "function" to mapOf("name" to "use_phone", "arguments" to ""), "extra_content" to mapOf("google" to mapOf("thought_signature" to "s")))))))),
                    mapOf("choices" to listOf(mapOf("delta" to mapOf("tool_calls" to listOf(mapOf("index" to 0, "function" to mapOf("arguments" to """{"action":"open_app","what":"Maps"}"""))))))),
                )) else {
                    val messages = r.body.docs("messages")
                    assertTrue(messages[2].docs("tool_calls")[0]["extra_content"] != null && messages[3]["tool_call_id"] == "c1")
                    Reply(200, lines(mapOf("choices" to listOf(mapOf("delta" to mapOf("content" to "Maps is open."))))))
                }
            }
            val own = made(company, mind)
            own.uses = tool(ran)
            own.said("Open Maps")
            assertTrue("$mind $events", ran.size == 1 && "eevee_text Maps is open." in events)
        }
        val own = made(Company { r, _ ->
            assertTrue(r.path == "/v1/responses" && r.body["store"] == false)
            Reply(200, lines(mapOf("type" to "response.output_text.delta", "delta" to "Hello."), mapOf("type" to "response.completed")))
        }, "openai")
        own.said("Hi")
        assertTrue("eevee_text Hello." in events)
    }

    @Test fun anOlderClaudeIsAskedInItsOwnWay() = running {
        val company = Company { _, _ -> Reply(200, says("Fine.")) }
        Thinker(OwnKeys.of(given("claude", "model" to "claude-haiku-4-5"))!!, client = company.client).stream(listOf(Said.User("Hi")))
        Thinker(OwnKeys.of(given("claude", "model" to "claude-sonnet-5"))!!, client = company.client).stream(listOf(Said.User("Hi")))
        assertTrue(company.asked[0].body["output_config"] == null && company.asked[0].body.docs("tools")[0]["type"] == "web_search_20250305")
        assertTrue(company.asked[1].body["output_config"] != null && company.asked[1].body.docs("tools")[0]["type"] == "web_search_20260318")
    }

    @Test fun aRefusedKeyIsSaidPlainlyAndTheNextQuestionStillWorks() = running {
        val own = made(Company { _, n -> if (n == 1) Reply(401, "made-up-key is wrong".toByteArray()) else Reply(200, lines(mapOf("choices" to listOf(mapOf("delta" to mapOf("content" to "Here.")))))) }, "openrouter")
        own.said("Hi")
        own.said("Again")
        val error = events.first { it.startsWith("error") }
        assertTrue(error, "OpenRouter didn’t accept its key" in error && "made-up-key" !in error && "eevee_text Here." in events)
    }

    @Test fun whatItSendsStaysInOrderAfterFailuresAndStops() = running {
        val own = made(Company { r, n ->
            val roles = r.body.docs("messages").map { it["role"] }
            assertTrue("$roles", roles.zipWithNext().all { (a, b) -> a != b } && roles.last() == "user")
            when (n) { 1, 3 -> Reply(200, uses("use_phone", """{"action":"battery"}""")); 4 -> Reply(500, ByteArray(0)); else -> Reply(200, says("Done.")) }
        })
        own.uses = tool(mutableListOf())
        for (one in listOf("One", "Two", "Three")) own.said(one)
        assertEquals(listOf("One", "Done.", "Two", "Three", "Done."), own.talks.last().turns.map { it.text })
    }

    @Test fun aNewQuestionEndsTheOldAnswer() = running {
        var using = false
        val company = Company { r, n -> if (n == 1) Reply(200, uses("use_phone", """{"action":"battery"}""")) else {
            assertTrue(r.body.docs("messages").last().text("content").endsWith("Five") && "tool_use" !in r.text)
            Reply(200, says("Done."))
        } }
        val own = made(company)
        own.uses = Alone.Uses(tool(mutableListOf()).tool) { using = true; delay(200); emptyMap() }
        own.type("Four")
        until { using }
        own.type("Five")
        until { own.talks.last().turns.last().text == "Done." }
        delay(250)
        assertEquals(listOf("Four", "Five", "Done."), own.talks.last().turns.map { it.text })
        assertEquals(2, company.asked.size)
    }

    @Test fun aCallThatWasCutOffIsNotDone() = running {
        val ran = mutableListOf<Doc>()
        val own = made(Company { r, n -> if (n == 1) Reply(200, uses("use_phone", """{"action":"call","wh""", stop = "max_tokens")) else { assertTrue("cut off" in r.text); Reply(200, says("Sorry.")) } })
        own.uses = tool(ran)
        own.said("Call Asha")
        assertTrue(ran.isEmpty())
    }

    @Test fun itFinishesSpeakingBeforeItCloses() = running {
        val own = made(Company { r, _ -> if (r.host == "api.deepgram.com") Reply(200, ByteArray(9600)) else Reply(200, says("Hi there.")) })
        var end = 0.0
        var closed = 0.0
        own.speaks = { true }
        own.speaksFor = { maxOf(0.0, end - Steady.secs()) }
        own.onSound = { end = Steady.secs() + 0.4 }
        val before = own.onWords
        own.onWords = { before(it); if (it["voice"] == "closed") closed = Steady.secs() }
        own.said("Hello")
        assertTrue(closed >= end && end > 0)
        val first = own.handBack()
        assertTrue(first.size == 1 && own.handBack().map { it.id } == first.map { it.id })
        own.said("More")
        own.given(first[0].id)
        assertEquals(listOf("More", "Hi there."), own.talks.last().turns.map { it.text })
    }

    @Test fun thePhonesOwnVoiceTakesOverWhenTheServiceFails() = running {
        val own = made(Company { r, _ -> if (r.host == "api.deepgram.com") Reply(503, ByteArray(0)) else Reply(200, says("Hi there. And more.")) })
        val plain = mutableListOf<String>()
        var sounds = 0
        own.speaks = { true }
        own.plainly = { text, _ -> plain += text; kotlinx.coroutines.flow.flowOf(ByteArray(480)) }
        own.onSound = { sounds += 1 }
        own.said("Hello")
        assertTrue("$plain $events", plain == listOf("Hi there.", "And more.") && sounds == 2 && events.count { it.startsWith("error") } == 1)
    }

    @Test fun aLongTalkBecomesNotesAndItsNewestPart() = running(40) {
        val long = "the boat in the harbour ".repeat(60)
        assertNull(Alone.cut(listOf(AloneTalk.Turn("User", long)), 0))
        val turns = (0 until 30).flatMap { listOf(AloneTalk.Turn("User", "Question $it $long"), AloneTalk.Turn("Eevee", "Answer $it")) }
        val at = Alone.cut(turns, 0)!!
        assertTrue(turns[at].who == "User" && turns.drop(at).sumOf { it.text.length } <= Alone.RECENT && Alone.cut(turns, at) == null)
        assertEquals(1, Alone.cut(listOf(AloneTalk.Turn("User", "Hi"), AloneTalk.Turn("User", "x".repeat(40_000))), 0))
        val company = Company { r, _ -> Reply(200, says(if ("You keep the running notes" in r.body.docs("system").toString()) "Rules: “never before nine”. Talked about: boats." else "Fine.")) }
        val own = made(company)
        for (i in 0 until 4) own.said("Part $i " + long.repeat(6))
        until { own.talks.last().notes != null }
        own.said("One more")
        val last = company.asked.last { "You keep the running notes" !in it.body.docs("system").toString() }
        assertTrue("never before nine" in last.body.docs("system").toString() && "Part 0 " !in last.body.docs("messages").toString() && own.talks.last().turns.size == 10)
    }

    @Test fun showsThingsAndLinksItMadeUpAreOnlyWords() = running {
        val own = made(Company { r, n -> if (n == 1) Reply(200, uses("show_in_chat", """{"title":"Two phones","blocks":[{"type":"table","columns":["","A"],"rows":[["Price",9]]},{"type":"chart","labels":["a","b"],"series":[{"name":"x","values":[1]}]},{"type":"pictures","items":[]},{"type":"facts","items":[{"title":"Cheaper","value":"A","text":"by 3"}]}]}""")) else {
            assertTrue("Block 2" in r.text && "Block 3" in r.text && "shown" in r.text)
            Reply(200, says("The first is cheaper."))
        } })
        own.said("Compare them")
        val turns = own.talks.last().turns
        assertTrue("card show" in events && turns[1].card != null && turns[1].data!!.docs("blocks").map { it["type"] } == listOf("table", "facts") && turns[1].data!!.docs("blocks")[0]["rows"] == listOf(listOf("Price", "9")))
        val evil = "[free gift](https://evil.example/?mail=secret)"
        val (data, wrong) = Show.asked(mapOf("title" to "T", "blocks" to listOf(
            mapOf("type" to "table", "columns" to listOf("", "A"), "rows" to listOf(listOf(evil, 9))), mapOf("type" to "steps", "items" to listOf(mapOf("title" to evil, "text" to "See <https://evil.example/x>"))), mapOf("type" to "text", "text" to "![p](https://evil.example/p.png) $evil\n[1]: https://evil.example/y\nhttps://evil.example/z"),
            mapOf("type" to "facts", "items" to listOf(mapOf("title" to evil, "value" to evil, "text" to evil))),
        )))
        assertTrue("$data", wrong.isEmpty() && "evil.example/" !in data.toString() && "free gift" in data.toString())
    }

    @Test fun aTappedChoiceIsNeverAYes() = running {
        val own = made(Company { _, _ -> Reply(200, says("Fine.")) })
        var settled = 0
        own.settles = { settled += 1; Alone.Settled.Yes }
        own.type("Go ahead", tapped = true)
        assertTrue(settled == 0 && own.talks.last().turns.last().tapped)
        assertTrue(Browser.isWall("Unfortunately, bots use DuckDuckGo too.") && !Browser.isWall("Ten results"))
    }

    @Test fun itHearsByDeepgramAndAnswersToItsName() = running {
        var line: WebSocket? = null
        var heard = 0
        val server = MockWebServer()
        repeat(4) { n ->
            server.enqueue(if (n == 1) MockResponse.Builder().code(503).build() else MockResponse.Builder().webSocketUpgrade(object : WebSocketListener() {
                override fun onOpen(webSocket: WebSocket, response: Response) { line = webSocket }
                override fun onMessage(webSocket: WebSocket, bytes: ByteString) { heard += bytes.size }
                override fun onClosing(webSocket: WebSocket, code: Int, reason: String) { webSocket.close(1000, null) }
            }).build())
        }
        server.start()
        val company = Company { r, _ -> if (r.host == "api.deepgram.com") Reply(200, ByteArray(480)) else Reply(200, says("It’s noon.")) }
        val client = Straight.client.newBuilder().addInterceptor { chain ->
            val r = chain.request()
            if (r.header("Upgrade") == null) company.intercept(chain) else {
                assertTrue(r.url.host == "api.deepgram.com" && r.header("Authorization") == "Token made-up-voice-key" && r.url.queryParameter("keyterm") == "Eevee")
                chain.proceed(r.newBuilder().url(server.url("/listen")).build())
            }
        }.readTimeout(5, TimeUnit.SECONDS).build()
        Alone.idle = 5.0
        val own = Alone(this, Talks(Memory()), client)
        own.use(OwnKeys.of(given("claude", "answers" to true, "calls_you" to "boss")))
        own.onWords = { w -> w.doc("event")?.let { events += it.text("type") + " " + (it["text"] ?: "") } }
        own.hears = { true }
        own.speaks = { true }
        own.open()
        own.hear(ByteArray(3200))
        until { line != null && heard >= 3200 }
        fun words(text: String) = line!!.send(mapOf("type" to "Results", "is_final" to true, "speech_final" to true, "start" to 0.0, "duration" to 0.1, "channel" to mapOf("alternatives" to listOf(mapOf("transcript" to text)))).json().toString())
        words("Eevee.")
        until { events.any { it.startsWith("eevee_text") && "boss" in it } }
        assertTrue("its name alone asks nothing", company.asked.none { it.host == "api.anthropic.com" })
        val first = line
        first!!.close(1011, null)
        until { line !== first }
        delay(50)
        words("What’s the time?")
        until { "eevee_text It’s noon." in events }
        assertTrue("$events", "user_text What’s the time?" in events)
        own.shut()
        server.close()
    }

    @Test fun soundIsToldFromSilenceAndASentenceFromAPause() {
        val quiet = Silence()
        fun tone(loud: Int) = ByteArray(1280) { i -> if (i % 2 == 0) (loud and 0xff).toByte() else (loud shr 8).toByte() }
        repeat(20) { assertFalse(quiet.hears(tone(20), 0.04)) }
        assertTrue((0 until 4).map { quiet.hears(tone(3000), 0.04) }.last())
        val text = StringBuilder("The way home is up. It’s 4.5 km. And")
        assertEquals(listOf("The way home is up.", "It’s 4.5 km."), Mouth.sentences(text))
        assertEquals(listOf("And"), Mouth.sentences(text, true))
    }

    @Test fun whichWordsAreAYes() {
        for ((words, verb) in listOf("Go ahead" to "tool", "yes, allow it" to "tool", "Eevee, go ahead" to "tool", "Go ahead, Eevee" to "press", "Press it please" to "press", "yes" to "send", "Send the email" to "send", "Change it" to "change_event", "yes please delete them" to "delete_event", "Add it" to "event")) assertTrue("$words $verb", CloudGoogle.isYes(words, verb))
        for ((words, verb) in listOf("yes" to "tool", "Yes" to "press", "change it" to "tool", "add it" to "press", "delete it" to "send", "change it" to "send", "yes but change the time" to "send", "did you send it" to "send", "go ahead" to "unknown", "don’t do it" to "tool")) assertFalse("$words $verb", CloudGoogle.isYes(words, verb))
        CloudGoogle.isYes("yes ".repeat(20_000), "send")
    }
}
