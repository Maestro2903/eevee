package com.eevee.android.alone

import com.eevee.android.core.Pairing
import java.io.IOException
import java.util.concurrent.TimeUnit
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec
import java.security.MessageDigest
import java.security.SecureRandom
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import okhttp3.Call
import okhttp3.Callback
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody
import okhttp3.Response
import okio.BufferedSink

open class Trouble(val words: String) : Exception(words)

object Straight {
    val client: OkHttpClient by lazy {
        OkHttpClient.Builder().followRedirects(false).followSslRedirects(false)
            .connectTimeout(20, TimeUnit.SECONDS).readTimeout(60, TimeUnit.SECONDS).writeTimeout(60, TimeUnit.SECONDS).build()
    }
}

internal class Once(private val data: ByteArray, private val kind: MediaType) : RequestBody() {
    override fun contentType() = kind
    override fun contentLength() = data.size.toLong()
    override fun isOneShot() = true
    override fun writeTo(sink: BufferedSink) { sink.write(data) }
}

internal val JSON = "application/json".toMediaType()
internal fun Doc.body(): RequestBody = Once(json().toString().toByteArray(), JSON)

internal fun asking(url: String, method: String = "GET", body: RequestBody? = null, headers: Map<String, String> = emptyMap()): Request? {
    val there = url.toHttpUrlOrNull() ?: return null
    return runCatching {
        Request.Builder().url(there).method(method, body ?: if (method in setOf("POST", "PUT")) Once(ByteArray(0), JSON) else null)
            .apply { headers.forEach { (k, v) -> header(k, v) } }.build()
    }.getOrNull()
}

internal fun OkHttpClient.within(secs: Double): OkHttpClient = newBuilder().callTimeout((secs * 1000).toLong(), TimeUnit.MILLISECONDS).readTimeout((secs * 1000).toLong(), TimeUnit.MILLISECONDS).build()

internal suspend fun Call.await(): Response = suspendCancellableCoroutine { c ->
    c.invokeOnCancellation { cancel() }
    enqueue(object : Callback {
        override fun onFailure(call: Call, e: IOException) { c.resumeWithException(e) }
        override fun onResponse(call: Call, response: Response) { c.resume(response) { _, late, _ -> late.close() } }
    })
}

internal suspend fun <T> OkHttpClient.open(request: Request, use: suspend (Response) -> T): T = coroutineScope {
    val call = newCall(request)
    val guard = launch(start = CoroutineStart.UNDISPATCHED) { try { awaitCancellation() } finally { call.cancel() } }
    try { call.await().use { use(it) } } finally { guard.cancel() }
}

internal suspend fun Response.lines(each: suspend (String) -> Boolean) {
    val from = body.source()
    while (true) {
        val line = withContext(Dispatchers.IO) { from.readUtf8Line() } ?: return
        if (!each(line)) return
    }
}

internal suspend fun Response.text(most: Long = 8_000_000): String = withContext(Dispatchers.IO) {
    val from = body.source()
    from.request(most)
    from.buffer.readUtf8(minOf(from.buffer.size, most))
}

internal class Back(val status: Int, val doc: Doc)

internal suspend fun OkHttpClient.ask(request: Request): Back = open(request) { Back(it.code, doc(it.text()).orEmpty()) }

fun Pairing.pass(): String = hmac(secret, "eevee jobs 1").hex()
internal fun Pairing.headers(vararg more: Pair<String, String>): Map<String, String> = mapOf("Authorization" to "Bearer $access", "X-Eevee-Phone" to "$id.${pass()}") + more

internal fun hmac(key: ByteArray, text: String): ByteArray = Mac.getInstance("HmacSHA256").run { init(SecretKeySpec(key, "HmacSHA256")); doFinal(text.toByteArray()) }

class Lock private constructor(private val key: ByteArray) {
    private val spec = SecretKeySpec(key, "AES")

    fun tag(what: String): String = MessageDigest.getInstance("SHA-256").digest("eevee $what lock 1 ".toByteArray() + key).copyOf(16).hex()

    fun open(sealed: String, about: String): ByteArray? = runCatching {
        val all = unweb64(sealed)!!
        require(all.size > 28)
        Cipher.getInstance(WAY).run {
            init(Cipher.DECRYPT_MODE, spec, GCMParameterSpec(128, all, 0, 12))
            updateAAD(about.toByteArray())
            doFinal(all, 12, all.size - 12)
        }
    }.getOrNull()

    fun seal(plain: ByteArray, about: String): String {
        val nonce = ByteArray(12).also(SecureRandom()::nextBytes)
        return Cipher.getInstance(WAY).run {
            init(Cipher.ENCRYPT_MODE, spec, GCMParameterSpec(128, nonce))
            updateAAD(about.toByteArray())
            nonce + doFinal(plain)
        }.web64()
    }

    companion object {
        private const val WAY = "AES/GCM/NoPadding"
        private val LOCK = Regex("[A-Za-z0-9_-]{43}")
        fun isLock(text: String) = LOCK.matches(text)
        fun of(text: String): Lock? = if (isLock(text)) unweb64(text)?.takeIf { it.size == 32 }?.let(::Lock) else null
    }
}
