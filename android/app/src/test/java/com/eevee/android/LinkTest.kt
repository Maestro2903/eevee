package com.eevee.android

import com.eevee.android.core.Line
import com.eevee.android.core.Link
import com.eevee.android.core.OwnKey
import com.eevee.android.core.Pairing
import com.eevee.android.core.Seal
import java.util.Base64
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.Executors
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString
import okio.ByteString.Companion.toByteString
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

private class PretendMac(var key: ByteArray) : WebSocketListener() {
    enum class Is { Asleep, Awake, Forgot, New }

    @Volatile var now = Is.Awake
    val heard = CopyOnWriteArrayList<String>()
    val sounds = CopyOnWriteArrayList<ByteArray>()
    @Volatile var line: WebSocket? = null
    private var seal: Seal? = null
    private var next: ByteArray? = null

    override fun onOpen(webSocket: WebSocket, response: Response) {
        line = webSocket
        webSocket.send("""{"mac":true}""")
    }

    override fun onMessage(webSocket: WebSocket, text: String) { heard += text }

    fun say(words: JSONObject) { line!!.send(seal!!.seal(byteArrayOf(0) + words.toString().toByteArray()).toByteString()) }

    override fun onMessage(webSocket: WebSocket, bytes: ByteString) {
        val data = bytes.toByteArray()
        if (data[0] == Seal.HELLO) {
            if (now == Is.Asleep) return
            if (now == Is.Forgot) { webSocket.send(byteArrayOf(Seal.UNKNOWN).toByteString()); return }
            val theirs = data.copyOfRange(9, 41)
            assertTrue(Seal.same(data.copyOfRange(41, 73), Seal.prove(key, "phone", data.copyOfRange(1, 9), theirs)))
            val mine = OwnKey()
            seal = Seal(mine, theirs, key, theirs, mine.public, isPhone = false)
            webSocket.send((byteArrayOf(Seal.REPLY) + mine.public + Seal.prove(key, "mac", theirs, mine.public)).toByteString())
            return
        }
        val inside = seal!!.open(data)
        if (inside[0] == Link.SOUND) { sounds += inside.copyOfRange(1, inside.size); return }
        val words = JSONObject(String(inside.copyOfRange(1, inside.size)))
        heard += words.toString()
        if (words.has("hello") && now == Is.New) {
            next = ByteArray(32) { 9 }
            say(JSONObject().put("rekey", Base64.getUrlEncoder().withoutPadding().encodeToString(next)))
        } else if (words.has("hello") || words.optBoolean("rekeyed")) {
            next?.let { key = it; next = null; now = Is.Awake }
            say(JSONObject("""{"ready":true,"mac":"Test Mac","given":["shell"]}"""))
        }
    }
}

class LinkTest {
    private val server = MockWebServer()
    private val thread = Executors.newSingleThreadExecutor().asCoroutineDispatcher()
    private val scope = CoroutineScope(SupervisorJob() + thread)
    private val key = ByteArray(32) { 7 }
    private val mac = PretendMac(key)

    init {
        server.start()
        repeat(12) { server.enqueue(MockResponse.Builder().webSocketUpgrade(mac).build()) }
    }

    @After fun end() {
        scope.cancel()
        thread.close()
        runCatching { server.close() }
    }

    private fun pairing() = Pairing("http://127.0.0.1:${server.port}", "a".repeat(40), "0011223344556677", Base64.getUrlEncoder().withoutPadding().encodeToString(key), "Mac")
    private fun link(patience: Double = 0.2) = Link(scope, thread, "Pixel", patience = patience, first = 0.05)
    private fun wait(what: suspend () -> Unit) = runBlocking { withTimeout(15.seconds) { what() } }
    private suspend fun until(check: () -> Boolean) { while (!check()) delay(10) }

    @Test fun pairsForTheFirstTimeAndKeepsTheNewKey() = wait {
        mac.now = PretendMac.Is.New
        val kept = CopyOnWriteArrayList<Pairing>()
        val given = CopyOnWriteArrayList<Set<String>>()
        val link = link().apply { onPairing = { kept.add(it) }; onGiven = given::add }
        link.open(pairing())
        link.status.first { it == Line.Status.On }
        until { kept.any { !it.fresh } && given.isNotEmpty() }
        assertTrue(kept.last().secret.contentEquals(ByteArray(32) { 9 }))
        assertEquals("Test Mac", kept.last().mac)
        assertEquals(setOf("shell"), given.last())
        link.close()
        link.status.first { it == Line.Status.Off }
        link.open(kept.last())
        link.status.first { it == Line.Status.On }
        assertTrue(mac.heard.any { "\"hello\":\"Pixel\"" in it })
    }

    @Test fun aSleepingMacIsNotARemoval() = wait {
        mac.now = PretendMac.Is.Asleep
        val link = link()
        link.open(pairing())
        link.status.first { it == Line.Status.WaitingForMac }
        delay(500)
        assertEquals(Line.Status.WaitingForMac, link.status.value)
        mac.now = PretendMac.Is.Awake
        link.status.first { it == Line.Status.On }
        link.close()
        mac.now = PretendMac.Is.Forgot
        link.open(pairing())
        link.status.first { it == Line.Status.Refused }
    }

    @Test fun wordsAndSoundGoBothWaysInOrder() = wait {
        val came = CopyOnWriteArrayList<JSONObject>()
        val link = link().apply { onWords = came::add }
        link.open(pairing())
        link.status.first { it == Line.Status.On }
        repeat(200) { link.hear(byteArrayOf(it.toByte())) }
        link.ask("text", "text" to "Hallo ü 🌊", "n" to "1")
        until { mac.sounds.size == 200 && mac.heard.any { "🌊" in it } }
        assertEquals((0 until 200).map { it.toByte() }, mac.sounds.map { it[0] })
        mac.say(JSONObject("""{"event":{"type":"state","state":"thinking"}}"""))
        until { came.isNotEmpty() }
        assertEquals("thinking", came[0].getJSONObject("event").getString("state"))
    }

    @Test fun aLostLineComesBackByItself() = wait {
        val link = link()
        link.open(pairing())
        link.status.first { it == Line.Status.On }
        mac.line!!.close(1011, null)
        link.status.first { it != Line.Status.On }
        link.status.first { it == Line.Status.On }
    }

    @Test fun aKeyThatCantBeSavedIsNeverConfirmed() = wait {
        mac.now = PretendMac.Is.New
        var saves = false
        val link = link().apply { onPairing = { saves } }
        link.open(pairing())
        until { mac.heard.count { "hello" in it } >= 2 }
        assertTrue(mac.heard.none { "rekeyed" in it } && mac.key.contentEquals(key))
        saves = true
        link.status.first { it == Line.Status.On }
    }

    @Test fun aDeadLineIsNoticedWhenTheNetworkChanges() = wait {
        val link = Link(scope, thread, "Pixel", first = 0.05, answer = 0.3)
        link.open(pairing())
        link.status.first { it == Line.Status.On }
        link.moved(7)
        link.status.first { it != Line.Status.On }
        link.status.first { it == Line.Status.On }
        link.moved(null)
        link.status.first { it == Line.Status.Offline }
        link.moved(8)
        link.status.first { it == Line.Status.On }
    }

    @Test fun openedTwiceItConnectsOnce() = wait {
        val link = link()
        link.open(pairing())
        link.open(pairing())
        link.status.first { it == Line.Status.On }
        link.open(pairing())
        delay(200)
        assertEquals(1, server.requestCount)
    }

    @Test fun nonsenseFromOutsideChangesNothing() = wait {
        val link = link()
        link.open(pairing())
        link.status.first { it == Line.Status.On }
        for (odd in listOf("", "{", "[]", "\"x\"", "{\"mac\":5}")) mac.line!!.send(odd)
        mac.line!!.send(ByteArray(0).toByteString())
        mac.line!!.send(ByteArray(70) { 4 }.toByteString())
        delay(200)
        link.status.first { it == Line.Status.On }
    }
}
