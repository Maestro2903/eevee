package com.eevee.android.alone

import com.eevee.android.core.Pairing
import java.io.File
import java.util.Collections
import kotlin.coroutines.ContinuationInterceptor
import kotlin.coroutines.CoroutineContext
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineExceptionHandler
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import okhttp3.Interceptor
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import okio.Buffer

class Asked(val request: Request, val body: Doc, val text: String) {
    val host get() = request.url.host
    val path get() = request.url.encodedPath
    fun header(name: String) = request.header(name)
}

class Reply(val code: Int = 200, val data: ByteArray = ByteArray(0), val headers: Map<String, String> = emptyMap(), val kind: String = "application/json") {
    constructor(code: Int, d: Any?) : this(code, written(d).toByteArray())
}

class Company(private val answer: (Asked, Int) -> Reply) : Interceptor {
    val asked: MutableList<Asked> = Collections.synchronizedList(mutableListOf())
    val client: OkHttpClient = Straight.client.newBuilder().addInterceptor(this).build()

    override fun intercept(chain: Interceptor.Chain): Response {
        val r = chain.request()
        val text = r.body?.let { Buffer().also(it::writeTo).readUtf8() }.orEmpty()
        val one = Asked(r, doc(text).orEmpty(), text)
        val reply = synchronized(this) { asked += one; answer(one, asked.count { it.path == one.path && it.host == one.host }) }
        return Response.Builder().request(r).protocol(Protocol.HTTP_1_1).code(reply.code).message("-").apply { reply.headers.forEach { (k, v) -> header(k, v) } }
            .body(reply.data.toResponseBody(reply.kind.toMediaType())).build()
    }
}

fun lines(vararg events: Doc): ByteArray = events.joinToString("") { "data: ${it.json()}\n\n" }.toByteArray()

fun given(mind: String, vararg more: Pair<String, Any?>): Doc = mapOf(
    "mind" to mind, "key" to "made-up-key", "url" to "https://elsewhere.example", "model" to "a-model", "speech" to "deepgram", "speech_key" to "made-up-voice-key", "voice" to "aura-2-thalia-en", "language" to "en-IN", "prompt" to "You are Eevee.",
) + more

const val LOCK = "AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8"
val PAIRING = Pairing("https://relay.example", "a".repeat(40), "0011223344556677", ByteArray(32) { 9 }.web64(), "Mac", false)

class Memory : Shelf {
    val all = HashMap<String, String>()
    var full = false
    override fun read(name: String) = all[name]
    override fun write(name: String, text: String?): Boolean { if (full) return false; if (text == null) all.remove(name) else all[name] = text; return true }
    override fun clear() = all.clear()
    override fun has(name: String) = name in all
}

fun shared(name: String): String = generateSequence(File("").absoluteFile) { it.parentFile }.map { File(it, "brain/tests/alike/$name.json") }.first(File::exists).readText()
fun repo(path: String): File = generateSequence(File("").absoluteFile) { it.parentFile }.map { File(it, path) }.first(File::exists)

private class Immediate(private val thread: Thread, private val loop: CoroutineDispatcher) : CoroutineDispatcher() {
    override fun isDispatchNeeded(context: CoroutineContext) = Thread.currentThread() !== thread
    override fun dispatch(context: CoroutineContext, block: Runnable) = loop.dispatch(context, block)
}

fun running(secs: Long = 20, what: suspend CoroutineScope.() -> Unit) = runBlocking<Unit> {
    val at = Immediate(Thread.currentThread(), coroutineContext[ContinuationInterceptor] as CoroutineDispatcher)
    var wrong: Throwable? = null
    var main: Job? = null
    val scope = CoroutineScope(SupervisorJob() + at + CoroutineExceptionHandler { _, e -> wrong = wrong ?: e; main?.cancel() })
    val work = async(SupervisorJob()) { withTimeout(secs * 1000) { withContext(at) { delay(1); scope.what() } } }
    main = work
    try { work.await() } catch (e: Throwable) { throw wrong ?: e } finally { scope.cancel() }
    wrong?.let { throw it }
}

suspend fun until(what: () -> Boolean) { while (!what()) delay(5) }
