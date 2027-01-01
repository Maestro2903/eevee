package com.eevee.android.core

import java.util.Base64
import java.util.concurrent.TimeUnit
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds
import kotlin.time.TimeMark
import kotlin.time.TimeSource
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString
import okio.ByteString.Companion.toByteString
import org.json.JSONObject

interface Line {
    enum class Status { Off, Connecting, WaitingForMac, Offline, Unreachable, Refused, On }

    val status: StateFlow<Status>
    var onWords: (JSONObject) -> Unit
    var onSound: (ByteArray) -> Unit
    var onShell: (ByteArray) -> Unit
    var onFile: (ByteArray) -> Unit
    var onGiven: (Set<String>) -> Unit
    var onPairing: (Pairing) -> Boolean
    var onStatus: (Status) -> Unit

    fun open(pairing: Pairing)
    fun close()
    fun hurry()
    fun again()
    fun moved(network: Long?)
    fun say(words: JSONObject)
    fun hear(sound: ByteArray)
    fun type(keys: ByteArray)

    fun ask(type: String, vararg more: Pair<String, Any?>) {
        val ask = JSONObject().put("type", type)
        more.forEach { (k, v) -> ask.put(k, v) }
        say(JSONObject().put("ask", ask))
    }
}

class Link(
    private val scope: CoroutineScope,
    private val on: CoroutineDispatcher,
    private val name: String,
    private val beat: Double = 15.0,
    private val patience: Double = 6.0,
    private val doubt: Double = 10.0,
    private val first: Double = 0.5,
    private val answer: Double = 4.0,
) : Line {
    private val _status = MutableStateFlow(Line.Status.Off)
    override val status: StateFlow<Line.Status> = _status

    override var onWords: (JSONObject) -> Unit = {}
    override var onSound: (ByteArray) -> Unit = {}
    override var onGiven: (Set<String>) -> Unit = {}
    override var onPairing: (Pairing) -> Boolean = { true }
    override var onStatus: (Line.Status) -> Unit = {}
    override var onShell: (ByteArray) -> Unit = {}
    override var onFile: (ByteArray) -> Unit = {}

    private sealed interface Came {
        class Text(val text: String) : Came
        class Data(val data: ByteArray) : Came
        class Over(val code: Int) : Came
    }

    private val client = OkHttpClient.Builder().connectTimeout(20, TimeUnit.SECONDS).followRedirects(false).followSslRedirects(false).build()
    private var pairing: Pairing? = null
    private var socket: WebSocket? = null
    private var seal: Seal? = null
    private var running: Job? = null
    private var reachedAt: TimeMark = TimeSource.Monotonic.markNow()
    private var network: Long? = 0
    private var heardAt = TimeSource.Monotonic.markNow()
    private val sooner = Channel<Unit>(Channel.CONFLATED)

    override fun open(pairing: Pairing) = act {
        if (running?.isActive == true && this.pairing?.id == pairing.id && _status.value != Line.Status.Refused) {
            if (_status.value != Line.Status.On) sooner.trySend(Unit)
            return@act
        }
        shut()
        this.pairing = pairing
        reachedAt = TimeSource.Monotonic.markNow()
        running = scope.launch(on) {
            var wait = first
            while (isActive) {
                val began = TimeSource.Monotonic.markNow()
                if (_status.value == Line.Status.Off) turn(Line.Status.Connecting)
                connect()
                seal = null
                if (_status.value == Line.Status.On) {
                    turn(Line.Status.Connecting)
                    reachedAt = TimeSource.Monotonic.markNow()
                }
                judge()
                if (began.elapsedNow() > 10.seconds) wait = first
                withTimeoutOrNull((if (_status.value == Line.Status.Refused) 30.0 else wait).seconds) { sooner.receive() }
                wait = minOf(wait * 2, 15.0)
            }
        }
    }

    override fun close() = act(::shut)

    override fun moved(network: Long?) = act {
        val before = this.network
        if (network == before) return@act
        this.network = network
        if (network == null) {
            socket?.cancel()
            judge()
        } else {
            reachedAt = TimeSource.Monotonic.markNow()
            if (_status.value == Line.Status.Offline) turn(Line.Status.Connecting)
            if (_status.value == Line.Status.On) ask()
        }
        sooner.trySend(Unit)
    }

    override fun hurry() = act { if (_status.value == Line.Status.On) ask() else sooner.trySend(Unit) }

    override fun again() = act {
        socket?.cancel()
        sooner.trySend(Unit)
    }

    private fun ask() {
        val line = socket ?: return
        val asked = TimeSource.Monotonic.markNow()
        line.send("ping")
        scope.launch(on) {
            delay(answer.seconds)
            if (socket === line && heardAt < asked) line.cancel()
        }
    }

    private fun turn(now: Line.Status) {
        if (_status.value == now) return
        _status.value = now
        onStatus(now)
    }

    override fun say(words: JSONObject) = act { send(WORDS, words.toString().toByteArray()) }
    override fun hear(sound: ByteArray) = act { if ((socket?.queueSize() ?: 0) < MOST_WAITING) send(SOUND, sound) }
    override fun type(keys: ByteArray) = act { send(SHELL, keys) }

    private fun act(what: () -> Unit) { scope.launch(on) { what() } }

    private fun shut() {
        running?.cancel()
        running = null
        socket?.close(1001, null)
        socket = null
        seal = null
        turn(Line.Status.Off)
    }

    private fun judge() {
        if (_status.value in setOf(Line.Status.Off, Line.Status.On, Line.Status.Refused)) return
        if (network == null) turn(Line.Status.Offline) else if (reachedAt.elapsedNow() > doubt.seconds) turn(Line.Status.Unreachable)
    }

    private fun send(kind: Byte, data: ByteArray) {
        val line = socket ?: return
        val sealed = seal?.seal(byteArrayOf(kind) + data) ?: return
        line.send(sealed.toByteString())
    }

    private suspend fun connect() {
        val now = pairing ?: return
        val came = Channel<Came>(Channel.UNLIMITED)
        val request = runCatching { Request.Builder().url(now.url.replaceFirst("http", "ws") + "/link?role=phone").header("Authorization", "Bearer ${now.access}").build() }.getOrNull()
        if (request == null) {
            turn(Line.Status.Refused)
            return
        }
        val line = client.newWebSocket(request, object : WebSocketListener() {
            override fun onMessage(webSocket: WebSocket, text: String) { came.trySend(Came.Text(text)) }
            override fun onMessage(webSocket: WebSocket, bytes: ByteString) { came.trySend(Came.Data(bytes.toByteArray())) }
            override fun onClosing(webSocket: WebSocket, code: Int, reason: String) { webSocket.close(1000, null); came.trySend(Came.Over(0)) }
            override fun onClosed(webSocket: WebSocket, code: Int, reason: String) { came.trySend(Came.Over(0)) }
            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) { came.trySend(Came.Over(response?.code ?: 0)) }
        })
        socket = line
        heardAt = TimeSource.Monotonic.markNow()
        val alive = scope.launch(on) {
            while (isActive) {
                delay(beat.seconds)
                if (heardAt.elapsedNow() > (beat * 2.5).seconds) line.cancel() else line.send("ping")
            }
        }
        val doubting = scope.launch(on) {
            delay(doubt.seconds - reachedAt.elapsedNow() + 50.milliseconds)
            judge()
        }
        var asking: Job? = null
        var mine: OwnKey? = null

        fun hello() {
            val fresh = OwnKey()
            mine = fresh
            seal = null
            line.send((byteArrayOf(Seal.HELLO) + now.name + fresh.public + Seal.prove(now.secret, "phone", now.name, fresh.public)).toByteString())
        }

        try {
            for (one in came) {
                heardAt = TimeSource.Monotonic.markNow()
                if (one !is Came.Over) {
                    reachedAt = heardAt
                    doubting.cancel()
                }
                when (one) {
                    is Came.Over -> {
                        if (one.code == 401) turn(Line.Status.Refused)
                        return
                    }
                    is Came.Text -> {
                        val said = runCatching { JSONObject(one.text) }.getOrNull() ?: continue
                        val awake = said.opt("mac") as? Boolean ?: continue
                        asking?.cancel()
                        if (awake) {
                            if (_status.value in setOf(Line.Status.On, Line.Status.Offline, Line.Status.Unreachable)) turn(Line.Status.Connecting)
                            hello()
                            asking = scope.launch(on) {
                                while (isActive) {
                                    delay(patience.seconds)
                                    if (socket !== line || seal != null) return@launch
                                    turn(Line.Status.WaitingForMac)
                                    hello()
                                }
                            }
                        } else {
                            seal = null
                            turn(Line.Status.WaitingForMac)
                        }
                    }
                    is Came.Data -> if (!take(one.data, mine, now)) return
                }
            }
        } catch (_: Broken) {
        } finally {
            alive.cancel()
            doubting.cancel()
            asking?.cancel()
            line.cancel()
            if (socket === line) socket = null
        }
    }

    private fun take(data: ByteArray, mine: OwnKey?, now: Pairing): Boolean {
        val open = seal
        when {
            data.isEmpty() -> {}
            data[0] == Seal.REPLY && data.size == 65 && mine != null && open == null -> {
                val theirs = data.copyOfRange(1, 33)
                if (!Seal.same(data.copyOfRange(33, 65), Seal.prove(now.secret, "mac", mine.public, theirs))) return true
                seal = Seal(mine, theirs, now.secret, mine.public, theirs)
                send(WORDS, JSONObject().put("hello", name).put("kind", "android").toString().toByteArray())
            }
            data[0] == Seal.UNKNOWN && open == null -> {
                turn(Line.Status.Refused)
                return false
            }
            data[0] == Seal.SEALED && open != null -> {
                val inside = open.open(data)
                if (inside.isEmpty()) return true
                val rest = inside.copyOfRange(1, inside.size)
                when (inside[0]) {
                    SOUND -> onSound(rest)
                    SHELL -> onShell(rest)
                    FILE -> onFile(rest)
                    else -> runCatching { JSONObject(String(rest)) }.getOrNull()?.let(::heard)
                }
            }
        }
        return true
    }

    private fun heard(words: JSONObject) {
        words.optJSONArray("given")?.let { all -> onGiven((0 until all.length()).map(all::optString).toSet()) }
        val fresh = words.optString("rekey")
        if (fresh.isNotEmpty() && runCatching { Base64.getUrlDecoder().decode(fresh).size }.getOrNull() == 32) {
            val after = pairing?.copy(key = fresh) ?: return
            if (!onPairing(after)) {
                socket?.cancel()
                return
            }
            pairing = after
            send(WORDS, JSONObject().put("rekeyed", true).toString().toByteArray())
        } else if (words.optBoolean("ready")) {
            val before = pairing
            val after = before?.copy(mac = words.optString("mac").take(60).ifBlank { before.mac }, fresh = false)
            pairing = after
            if (after != null && after != before) onPairing(after)
            turn(Line.Status.On)
        } else onWords(words)
    }

    companion object {
        const val WORDS: Byte = 0
        const val SOUND: Byte = 1
        const val SHELL: Byte = 2
        const val FILE: Byte = 3
        private const val MOST_WAITING = 400_000L
    }
}
