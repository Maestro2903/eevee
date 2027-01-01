package com.eevee.android

import android.content.Context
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
import org.json.JSONArray
import org.json.JSONObject

object Demo {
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
        override fun start() = true
        override fun stop() {}
        override fun play(sound: ByteArray) {}
        override fun say(text: String) {}
        override fun hush() {}
    }

    class Recorded(private val real: Voice, private val file: File) : Voice by real {
        private var going = false
        override var onMic: (ByteArray) -> Unit = {}

        override fun start(): Boolean {
            if (going || !real.start()) return going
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

    fun voice(app: Context): Voice = File(app.filesDir, "said.wav").let { if (it.exists()) Recorded(Sound(app), it) else Sound(app) }

    fun event(type: String, vararg more: Pair<String, Any?>) = JSONObject().put("event", JSONObject().put("type", type).also { e -> more.forEach { (k, v) -> e.put(k, v) } })
    private fun card(id: String, kind: String, data: String) = event("card", "id" to id, "kind" to kind, "data" to JSONObject(data))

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
