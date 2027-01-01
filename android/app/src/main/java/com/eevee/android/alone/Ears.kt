package com.eevee.android.alone

import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.Base64
import kotlin.math.sqrt
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString.Companion.toByteString

interface NearEar {
    fun start(language: String, words: (String) -> Unit, failed: () -> Unit)
    fun hear(sound: ByteArray)
    suspend fun finish(within: Double): String
    fun cancel()
}

internal class Silence {
    private var floor = 100.0
    private var top = 100.0
    private var lasted = 0.0

    fun hears(sound: ByteArray, secs: Double): Boolean {
        val all = ByteBuffer.wrap(sound).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer()
        var sum = 0.0
        val n = all.remaining()
        repeat(n) { val s = all.get().toDouble(); sum += s * s }
        val loud = sqrt(sum / maxOf(1, n))
        floor += (loud - floor) * minOf(1.0, secs * if (loud < floor) 8.0 else 0.15)
        top = if (loud > top) loud else top + (floor - top) * minOf(1.0, secs * 0.12)
        lasted = if (loud > maxOf(60.0, floor * 1.8, floor + 0.12 * (top - floor))) lasted + secs else 0.0
        return lasted >= 0.05
    }
}

private class Held(private val most: Int) {
    private var all = ByteArray(0)
    val size get() = all.size
    fun add(sound: ByteArray) { all = (all + sound).let { if (it.size > most) it.copyOfRange(it.size - most, it.size) else it } }
    fun drop(n: Int) { all = all.copyOfRange(n.coerceIn(0, all.size), all.size) }
    fun take(): ByteArray = all.also { all = ByteArray(0) }
    fun clear() { all = ByteArray(0) }
}

class Ears(private val scope: CoroutineScope, private val keys: OwnKeys, private val client: OkHttpClient, private val near: (() -> NearEar)? = null) {
    var onPart: (String) -> Unit = {}
    var onTurn: (String) -> Unit = {}
    var onKept: (String) -> String = { it }
    var onLost: () -> Unit = {}

    private sealed interface Came {
        class Text(val text: String) : Came
        class Over(val code: Int) : Came
    }

    private val eleven = keys.speech == "elevenlabs"
    private val here = keys.speech == "mac"
    private val request: Request = (if (eleven) "https://api.elevenlabs.io/v1/speech-to-text/realtime" else "https://api.deepgram.com/v1/listen").toHttpUrl().newBuilder().apply {
        (if (eleven) listOf("model_id" to "scribe_v3_live", "audio_format" to "pcm_16000", "language_code" to keys.language.take(2), "commit_strategy" to "vad", "vad_silence_threshold_secs" to "0.5", "keyterms" to "Eevee")
        else listOf("model" to "nova-3", "language" to keys.language, "encoding" to "linear16", "sample_rate" to "16000", "channels" to "1", "interim_results" to "true", "smart_format" to "true", "endpointing" to "300", "utterance_end_ms" to "1000", "mip_opt_out" to "true", "keyterm" to "Eevee"))
            .forEach { (k, v) -> addQueryParameter(k, v) }
    }.build().let { Request.Builder().url(it).header(if (eleven) "xi-api-key" else "Authorization", if (eleven) keys.speechKey else "Token ${keys.speechKey}").build() }

    private var socket: WebSocket? = null
    private var ear: NearEar? = null
    private var round = 0
    private var words = ""
    private var still: Job? = null
    private var ending: Job? = null
    private val silence = Silence()
    private var talking = false
    private var quiet = 0.0
    private var said = ""
    private var waiting: Job? = null
    private var reading: Job? = null
    private var alive: Job? = null
    private var over = false
    private var settling = false
    private val held = Held(MOST)
    private val unsure = Held(MOST)
    private var sent = 0L
    private var sentAt = System.nanoTime()

    private fun begin() {
        round += 1
        words = ""
        val mine = round
        val new = near?.invoke() ?: return lose(mine)
        ear = new
        new.start(keys.language, { said -> scope.launch { heardNear(said, mine) } }, { scope.launch { lose(mine) } })
    }

    private fun lose(mine: Int) {
        if (over || mine != round) return
        over = true
        onLost()
    }

    private fun heardNear(now: String, mine: Int) {
        if (over || mine != round || now.isEmpty() || now == words) return
        words = now
        talking = true
        part(now)
        still?.cancel()
        still = scope.launch {
            delay((NOISY * 1000).toLong())
            finish()
        }
    }

    private fun listen(sound: ByteArray) {
        val lasts = sound.size / 32_000.0
        if (silence.hears(sound, lasts)) {
            quiet = 0.0
            talking = true
            settling = false
            waiting?.cancel()
        } else quiet += lasts
        ear?.hear(sound)
        if (talking && quiet >= REST) finish()
    }

    private fun finish() {
        val old = ear
        if (over || old == null) return
        still?.cancel()
        talking = false
        val before = ending
        begin()
        ending = scope.launch {
            before?.join()
            val all = old.finish(2.0)
            if (over) return@launch
            if (all.isNotEmpty()) keep(all)
            if (!talking && said.isNotEmpty()) settle()
        }
    }

    fun open() {
        if (here) {
            scope.launch { begin() }
            return
        }
        reading = scope.launch {
            val left = ArrayDeque(tries)
            while (isActive && !over) {
                val came = Channel<Came>(Channel.UNLIMITED)
                val line = client.newWebSocket(request, object : WebSocketListener() {
                    override fun onMessage(webSocket: WebSocket, text: String) { came.trySend(Came.Text(text)) }
                    override fun onClosing(webSocket: WebSocket, code: Int, reason: String) { webSocket.close(1000, null); came.trySend(Came.Over(0)) }
                    override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) { came.trySend(Came.Over(response?.code ?: 0)) }
                })
                socket = line
                sent = 0
                held.take().let { all -> for (at in all.indices step 6400) send(all.copyOfRange(at, minOf(at + 6400, all.size))) }
                var code = 0
                for (one in came) {
                    if (over) return@launch
                    when (one) {
                        is Came.Text -> {
                            left.clear()
                            left += tries
                            came(one.text)
                        }
                        is Came.Over -> { code = one.code; break }
                    }
                }
                line.cancel()
                if (over) return@launch
                socket = null
                held.clear()
                held.add(unsure.take())
                val wait = if (code in setOf(400, 401, 402, 403)) null else left.removeFirstOrNull()
                if (wait == null) {
                    over = true
                    onLost()
                    return@launch
                }
                if (said.isNotEmpty() && !settling) settle()
                delay((wait * 1000).toLong())
            }
        }
        alive = scope.launch {
            while (isActive) {
                delay(5_000)
                if (!eleven) socket?.send("""{"type":"KeepAlive"}""") else if (System.nanoTime() - sentAt > 4_000_000_000L && socket != null) send(ByteArray(3200))
            }
        }
    }

    private fun send(sound: ByteArray) {
        sentAt = System.nanoTime()
        unsure.add(sound)
        sent += sound.size
        if (eleven) socket?.send(mapOf("message_type" to "input_audio_chunk", "audio_base_64" to Base64.getEncoder().encodeToString(sound), "commit" to false, "sample_rate" to 16_000).json().toString()) else socket?.send(sound.toByteString())
    }

    fun hear(sound: ByteArray) {
        if (over) return
        if (here) listen(sound) else if (socket == null) held.add(sound) else send(sound)
    }

    fun close() {
        over = true
        listOf(waiting, reading, alive, still, ending).forEach { it?.cancel() }
        ear?.cancel()
        ear = null
        socket?.close(1000, null)
        socket = null
    }

    private fun came(text: String) {
        val e = doc(text) ?: return
        if (eleven) {
            val words = e.text("text").trim()
            when (e.text("message_type")) {
                "partial_transcript" -> if (words.isNotEmpty()) part(words)
                "committed_transcript" -> {
                    unsure.clear()
                    if (words.isNotEmpty()) {
                        keep(words)
                        if (said.isNotEmpty()) settle()
                    }
                }
            }
            return
        }
        if (e.text("type") == "UtteranceEnd") {
            if (said.isNotEmpty() && !settling) settle()
            return
        }
        if (e.text("type") != "Results") return
        val words = (e.doc("channel")?.docs("alternatives")?.firstOrNull() ?: return).text("transcript").trim()
        val final = e.yes("is_final")
        if (final) understood((e.number("start") ?: 0.0) + (e.number("duration") ?: 0.0))
        if (words.isNotEmpty()) if (final) keep(words) else part(words)
        if (e.yes("speech_final") && said.isNotEmpty()) settle()
    }

    private fun understood(until: Double) = unsure.drop(((until * 16_000).toLong() * 2 - sent + unsure.size).coerceIn(0, unsure.size.toLong()).toInt())

    private fun part(words: String) {
        waiting?.cancel()
        settling = false
        onPart(if (said.isEmpty()) words else "$said $words")
    }

    private fun keep(heard: String) {
        waiting?.cancel()
        settling = false
        val words = onKept(heard)
        if (words.isEmpty()) return
        said += (if (said.isEmpty()) "" else " ") + words
        onPart(said)
    }

    private fun settle() {
        waiting?.cancel()
        settling = true
        val done = said.lastOrNull()?.let { it in ".?!।" } == true
        waiting = scope.launch {
            delay(((if (done) pause / 3 else pause) * 1000).toLong())
            if (over || said.isEmpty()) return@launch
            val all = said
            said = ""
            settling = false
            onTurn(all)
        }
    }

    companion object {
        private const val MOST = 320_000
        private const val REST = 0.7
        private const val NOISY = 6.0
        var pause = 0.9
        var tries = listOf(0.1, 1.0, 2.0)
    }
}
