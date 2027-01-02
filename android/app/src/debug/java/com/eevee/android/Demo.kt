package com.eevee.android

import android.content.Context
import com.eevee.android.alone.Straight
import com.eevee.android.core.Eevee
import com.eevee.android.core.Line
import com.eevee.android.core.Pairing
import com.eevee.android.core.Phase
import com.eevee.android.sound.Sound
import com.eevee.android.sound.Voice
import java.io.File
import kotlin.concurrent.thread
import kotlin.math.abs
import kotlin.math.sin
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient
import org.json.JSONArray
import org.json.JSONObject

object Demo {
    var attack = ""
    class Nobody : Line {
        override val status = MutableStateFlow(Line.Status.Off)
        override var onWords: (JSONObject) -> Unit = {}
        override var onSound: (ByteArray) -> Unit = {}
        override var onShell: (ByteArray) -> Unit = {}
        override var onFile: (ByteArray) -> Unit = {}
        override var onGiven: (Set<String>) -> Unit = {}
        override var onPairing: (Pairing) -> Boolean = { true }
        override var onStatus: (Line.Status) -> Unit = {}
        val said = mutableListOf<JSONObject>()
        var letters = JSONArray()

        override fun open(pairing: Pairing) { status.value = Line.Status.On; onStatus(Line.Status.On) }
        override fun close() {}
        override fun hurry() {}
        override fun again() {}
        override fun moved(network: Long?) {}
        override fun hear(sound: ByteArray) {}
        override fun type(keys: ByteArray) {}
        override fun say(words: JSONObject) {
            said += words
            if (words.optString("voice") == "open") onWords(JSONObject().put("voice", "open"))
            words.optJSONObject("ask")?.let { ask ->
                when (ask.optString("type")) {
                    "text" -> onWords(event("user_text", "text" to ask.optString("text"), "final" to true, "n" to ask.optString("n")))
                    "mail_list" -> onWords(event("mail_list", "query" to ask.optString("query"), "items" to letters))
                    "mail_open" -> (0 until letters.length()).map(letters::getJSONObject).firstOrNull { it.optString("id") == ask.optString("id") }?.let { onWords(event("mail_letter", "letter" to JSONObject(it.toString()).put("text", it.optString("text") + "\n\nI’ll bring the cake. Tell me if anyone doesn’t eat nuts, and whether I should pick you up on the way.\n\nSee you then"))) }
                    "music_find" -> onWords(event("music_found", "query" to ask.optString("query"), "items" to JSONArray((if (ask.optString("query").isEmpty()) listOf("Evening walk", "Focus", "Old favorites", "Rain") else listOf("Midnight City", "Wait", "Outro", "Solitude")).mapIndexed { i, n -> JSONObject().put("uri", "spotify:track:demo$i").put("title", n).put("by", "M83") })))
                    "spending" -> onWords(event("spending", "rows" to JSONArray((0L..29L).flatMap { d -> listOf("Talking" to "claude-haiku-5-5", "Voice" to "speaking", "Longer work" to "claude-opus-5-6").mapIndexed { i, (w, m) -> JSONObject().put("day", java.time.LocalDate.now().minusDays(d).toString()).put("work", w).put("model", m).put("cost", (1 + (d * 7 + i * 5) % 9) * 0.012) } }), "models" to JSONArray("""[{"id":"claude-haiku-5-5","name":"Haiku 5.5"},{"id":"claude-opus-5-6","name":"Opus 5.6"},{"id":"speaking","name":"Deepgram voice"}]"""), "work" to JSONArray(listOf("Talking", "Voice", "Longer work"))))
                    "reject" -> onWords(event("card_removed", "id" to ask.optString("id")))
                }
            }
        }
    }

    object Quiet : Voice {
        private val wave get() = abs(sin(System.currentTimeMillis() / 320.0) * sin(System.currentTimeMillis() / 130.0)).toFloat() * 0.9f
        override val heard get() = wave
        override val said get() = wave
        override val speaksFor = 0.0
        override var onMic: (ByteArray) -> Unit = {}
        override var onLost: () -> Unit = {}
        override fun start(hears: Boolean) = true
        override fun stop() {}
        override fun deafen(deaf: Boolean) {}
        override fun play(sound: ByteArray) {}
        override fun say(text: String) {}
        override fun hush() {}
    }

    class Recorded(private val real: Voice, private val file: File) : Voice by real {
        private var going = false
        override var onMic: (ByteArray) -> Unit = {}

        override fun start(hears: Boolean): Boolean {
            if (!hears) return real.start(false)
            if (going || !real.start(true)) return going
            going = true
            thread {
                val all = file.readBytes().let { it.copyOfRange(44, it.size) }
                var at = 0
                while (going) {
                    onMic(if (at + 1280 <= all.size) all.copyOfRange(at, at + 1280) else ByteArray(1280))
                    at += 1280
                    Thread.sleep(40)
                }
            }
            return true
        }

        override fun stop() {
            going = false
            real.stop()
        }
    }

    fun voice(app: Context): Voice = File(app.filesDir, "attack.html").let { if (it.exists()) attack = it.readText(); File(app.filesDir, "said.wav").let { if (it.exists()) Recorded(Sound(app), it) else Sound(app) } }

    fun event(type: String, vararg more: Pair<String, Any?>) = JSONObject().put("event", JSONObject().put("type", type).also { e -> more.forEach { (k, v) -> e.put(k, v) } })
    private fun card(id: String, kind: String, data: String) = event("card", "id" to id, "kind" to kind, "data" to JSONObject(data))

    fun said(app: Context): ((ByteArray) -> Unit)? {
        val all = File(app.filesDir, "name.wav").takeIf { it.exists() }?.readBytes()?.let { it.copyOfRange(44, it.size) } ?: return null
        var at = 0
        return { piece -> if (at + piece.size <= all.size) all.copyInto(piece, 0, at, at + piece.size) else piece.fill(0); at += piece.size }
    }

    fun client(app: Context): OkHttpClient {
        val at = File(app.filesDir, "ai").takeIf { it.exists() }?.readText()?.trim()?.toHttpUrlOrNull() ?: return Straight.client
        return Straight.client.newBuilder().addInterceptor { chain ->
            val asked = chain.request()
            val moved = setOf("api.anthropic.com", "api.deepgram.com", "api.github.com", "github.com")
            try { chain.proceed(if (asked.url.host in moved) asked.newBuilder().url(asked.url.newBuilder().scheme("http").host(at.host).port(at.port).build()).build() else asked) } catch (e: java.io.IOException) { android.util.Log.i("eevee does", "${asked.url.host}: $e"); throw e }
        }.build()
    }

    fun made(scope: CoroutineScope, part: String): Eevee {
        val line = Nobody()
        val eevee = Eevee(scope, line, Quiet)
        if (part == "pair") return eevee
        eevee.begin(Pairing("https://eevee.example.dev", "a".repeat(40), "0011223344556677", "A".repeat(43), "Studio Mac", false))
        scope.launch { fill(eevee, line, part) }
        return eevee
    }

    private suspend fun fill(eevee: Eevee, line: Nobody, part: String) {
        val now = System.currentTimeMillis() / 1000
        val day = 86_400L
        val talks = listOf("Trip to the coast" to 0L, "Invoice for the studio" to 0L, "Why the build was slow" to day, "Birthday ideas" to 3 * day, "Reading list" to 5 * day, "New lamp for the desk" to 12 * day, "Router settings" to 20 * day, "Recipe for dal" to 50 * day)
        eevee.told(event("talks", "items" to JSONArray(talks.mapIndexed { i, (t, ago) -> JSONObject().put("id", 100 - i).put("title", t).put("started", now - ago).put("pinned", i == 4) }), "more" to false))
        eevee.told(event("models", "companies" to JSONArray("""[{"id":"claude","name":"Claude","models":[{"id":"claude-haiku-5-5","name":"Haiku 5.5","about":"Fast and cheap","room":1000000},{"id":"claude-sonnet-5-6","name":"Sonnet 5.6","about":"A good middle","room":1000000},{"id":"claude-opus-5-6","name":"Opus 5.6","about":"Strong","room":1000000}]},{"id":"openai","name":"OpenAI","models":[{"id":"gpt-6.2","name":"GPT-6.2","room":400000}]},{"id":"gemini","name":"Gemini","models":[{"id":"gemini-3.5-pro","name":"Gemini 3.5 Pro","room":1000000}]}]""")))
        eevee.told(event("model_now", "service" to "claude", "model" to "claude-sonnet-5-6", "auto" to false, "effort" to "medium", "talk" to 1, "default" to JSONObject("""{"service":"claude","model":"claude-haiku-5-5","runs":"claude-haiku-5-5"}""")))
        eevee.told(event("room", "used" to 48_200))
        if (part != "pair") line.onGiven(setOf("files", "shell"))
        val today = java.time.LocalDate.now()
        fun letter(id: Int, from: String, address: String, subject: String, text: String, unread: Boolean, ago: Long, at: String) = JSONObject().put("id", "m$id").put("from", from).put("address", address).put("subject", subject).put("text", text).put("unread", unread).put("date", "${today.minusDays(ago)}T$at:00+05:30")
        line.letters = JSONArray(listOf(
            letter(1, "Meera Iyer", "meera@example.com", "Dinner on Saturday", "Shall we say eight? The place by the water has a table outside, and it should stay dry.", true, 0, "09:12"),
            letter(2, "Blue Door Studio", "hello@bluedoor.example", "Your invoice for December", "Thank you for your order. The invoice is attached, and it’s due on the 15th.", true, 0, "08:40"),
            letter(3, "Asha", "asha@example.com", "Re: Photos from the trip", "These are lovely! Can you send me the one on the bridge in full size?", false, 1, "21:05"),
            letter(4, "City Library", "desk@library.example", "A book you asked for is here", "We keep it for you until next Friday.", false, 1, "16:30"),
            letter(5, "Dr. Rao’s practice", "practice@example.org", "Your appointment on Tuesday at half past four, and what to bring along", "Please bring your card and the last report.", false, 3, "11:00"),
            letter(6, "Kabir", "kabir@example.com", "", "Call me when you’re free?", false, 6, "19:20"),
        ))
        eevee.told(event("routines", "items" to JSONArray("""[
            {"id":"r1","name":"Morning briefing","what":"Tell me what’s on my calendar today, who has emailed me and needs an answer, and today’s weather.","said":"Every day at 8:00","on":true,"aloud":true,"next":${now + 50_000},"when":{"kind":"days","days":[0,1,2,3,4,5,6],"at":"08:00"},"runs":[{"at":${now - 9_000},"how":"done","line":"Two things today, and Meera is waiting for an answer.","body":"- The dentist at **4:30**\n- Dinner at 8\n\nMeera asks if Saturday still works. It stays dry until six.","cost":0.012,"seen":false},{"at":${now - 95_000},"how":"quiet","line":"Nothing new.","body":"","cost":0.004,"seen":true}]},
            {"id":"r2","name":"Evening email","what":"Tell me who is waiting for an answer from me.","said":"Weekdays at 18:00","on":true,"aloud":false,"next":${now + 90_000},"when":{"kind":"days","days":[0,1,2,3,4],"at":"18:00"},"runs":[]},
            {"id":"r3","name":"News on a topic","what":"This week’s news about batteries.","said":"Fridays at 17:00","on":false,"aloud":true,"when":{"kind":"days","days":[4],"at":"17:00"},"runs":[{"at":${now - 400_000},"how":"failed","line":"The search didn’t work.","body":"","cost":0,"seen":true}]}]""")))
        if (part in setOf("music", "welcome")) eevee.told(event("now_playing", "track" to JSONObject("""{"title":"Midnight City","artist":"M83","album":"Hurry Up, We’re Dreaming","playing":true,"position":63,"duration":243,"volume":60,"shuffling":true}""")))
        line.onGiven(setOf("shell", "files"))
        when (part) {
            "chat", "chats", "settings", "models", "thinking" -> {
                eevee.type("What’s on tomorrow, and will it rain?")
                eevee.told(event("eevee_text", "written" to true, "text" to "You have **two things** tomorrow:\n\n- The dentist at 4:30\n- Dinner with Meera at 8\n\nIt stays dry until about six, then it rains. Take a jacket for dinner."))
                eevee.told(event("eevee_line", "text" to ""))
                eevee.told(event("state", "state" to "asleep"))
                eevee.type("Write to Meera that I’ll be ten minutes late")
                eevee.told(card("a1", "approval", """{"verb":"send","status":"waiting","fields":{"to":"meera@example.com","subject":"Dinner tomorrow","body":"Hi Meera,\n\nI’ll be about ten minutes late tomorrow. See you at ten past eight!"}}"""))
                delay(300)
                eevee.told(event("state", "state" to if (part == "thinking") "thinking" else "asleep"))
            }
            "shown" -> {
                eevee.type("How did the week go?")
                eevee.told(card("s1", "show", """{"title":"Your week","blocks":[{"type":"facts","items":[{"name":"Steps","value":"61,240","note":"8% more"},{"name":"Sleep","value":"7 h 10","note":""}]},{"type":"chart","kind":"bar","unit":" km","labels":["Mon","Tue","Wed","Thu","Fri","Sat","Sun"],"series":[{"name":"Walked","values":[5.2,6.1,3.4,7.7,4.9,11.2,8]}]},{"type":"table","columns":["Day","Started","Done"],"rows":[["Monday","08:10","17:40"],["Tuesday","09:05","18:20"]]},{"type":"steps","items":[{"title":"Go to bed earlier on Wednesday","text":"That was the short night."},{"title":"Keep the Saturday walk","text":""}]},{"type":"choices","text":"What next?","items":[{"title":"Plan next week"},{"title":"Compare with June"}]}]}"""))
                delay(300)
                eevee.told(event("state", "state" to "asleep"))
            }
            "cards" -> {
                eevee.told(card("m1", "music", """{"title":"Blue in Green","artist":"Miles Davis","playing":true,"position":74,"duration":337}"""))
                eevee.told(card("t1", "task", """{"title":"Compare three desk lamps","status":"working","step":"Reading reviews","helpers":[{"name":"Prices in India"},{"name":"Reviews"}]}"""))
                eevee.told(card("r1", "approval", """{"verb":"run","status":"waiting","fields":{"what":"Show how full the disk is","command":"df -h /","on":"your Mac"}}"""))
            }
            "sealed", "widget" -> {
                eevee.type("Make me something to split a bill")
                val html = if (part == "sealed") attack else """<label>Bill <input id="b" type="number" value="1200"></label><p>People: <b id="n">4</b></p><input id="r" type="range" min="1" max="12" value="4"><h2 id="o"></h2><button class="main" onclick="eevee.ask('Write Meera what her part is: ' + o.textContent)">Tell Meera</button><script>const f=()=>{n.textContent=r.value;o.textContent='Each pays ₹'+(b.value/r.value).toFixed(0)};b.oninput=r.oninput=f;f()</script>"""
                eevee.told(card("w1", "widget", JSONObject().put("title", "Split the bill").put("html", html).put("status", "done").toString()))
            }
            "video" -> {
                eevee.type("Show me the newest film of the sea")
                eevee.told(card("v1", "show", """{"title":"","blocks":[{"type":"video","items":[{"id":"aqz-KE-bpKQ","title":"Big Buck Bunny","by":"Blender","picture":"https://i.ytimg.com/vi/aqz-KE-bpKQ/hqdefault.jpg"}]}]}"""))
            }
            "voice", "speaking", "muted" -> {
                eevee.talk()
                if (part == "muted") eevee.mute()
                if (part == "speaking") {
                    eevee.told(event("user_text", "text" to "What’s the weather like?", "final" to true))
                    eevee.told(event("state", "state" to Phase.Speaking.name.lowercase()))
                    eevee.told(event("eevee_text", "text" to "Thirty degrees, with rain in the evening."))
                }
            }
            "failed" -> {
                eevee.type("Hello?")
                delay(300)
                eevee.told(event("error", "failed" to true, "message" to "Claude’s limit is reached. Try again in an hour."))
            }
        }
    }
}
