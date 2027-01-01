package com.eevee.android.alone

import java.util.Base64
import kotlin.random.Random
import org.json.JSONArray
import org.json.JSONObject

typealias Doc = Map<String, Any?>

internal fun plain(value: Any?): Any? = when (value) {
    null, JSONObject.NULL -> null
    is JSONObject -> value.keys().asSequence().associateWith { plain(value.opt(it)) }
    is JSONArray -> (0 until value.length()).map { plain(value.opt(it)) }
    is Int -> value.toLong()
    is Long, is Boolean, is String -> value
    is Number -> value.toDouble()
    else -> value.toString()
}

private fun boxed(value: Any?): Any = when (value) {
    null -> JSONObject.NULL
    is Map<*, *> -> JSONObject().also { o -> value.forEach { (k, v) -> o.put(k.toString(), boxed(v)) } }
    is Iterable<*> -> JSONArray().also { a -> value.forEach { a.put(boxed(it)) } }
    is Double -> if (value.isFinite()) value else 0
    else -> value
}

fun Doc.json(): JSONObject = boxed(this) as JSONObject
fun JSONObject.doc(): Doc = plain(this) as Doc
fun written(value: Any?): String = when (value) {
    is String -> JSONObject.quote(value)
    null -> "null"
    else -> boxed(value).toString()
}

fun doc(text: String?): Doc? = text?.let { runCatching { JSONObject(it).doc() }.getOrNull() }
fun list(text: String?): List<Any?>? = text?.let { runCatching { plain(JSONArray(it)) as List<Any?> }.getOrNull() }

fun Doc.text(key: String): String = this[key] as? String ?: ""
fun Doc.number(key: String): Double? = (this[key] as? Number)?.toDouble()?.takeIf { it.isFinite() }
fun Doc.long(key: String): Long? = number(key)?.takeIf { it == Math.floor(it) && Math.abs(it) < 9e15 }?.toLong()
fun Doc.int(key: String): Int? = long(key)?.takeIf { it in Int.MIN_VALUE..Int.MAX_VALUE }?.toInt()
fun Doc.yes(key: String): Boolean = this[key] == true
@Suppress("UNCHECKED_CAST")
fun asDoc(value: Any?): Doc? = value as? Map<String, Any?>
fun Doc.doc(key: String): Doc? = asDoc(this[key])
fun Doc.all(key: String): List<Any?> = this[key] as? List<Any?> ?: emptyList()
fun Doc.docs(key: String): List<Doc> = all(key).mapNotNull(::asDoc)
fun Doc.texts(key: String): List<String> = all(key).filterIsInstance<String>()

fun alike(a: Any?, b: Any?): Boolean = when {
    a is Number && b is Number -> a.toDouble() == b.toDouble()
    a is Map<*, *> && b is Map<*, *> -> a.keys == b.keys && a.all { (k, v) -> alike(v, b[k]) }
    a is List<*> && b is List<*> -> a.size == b.size && a.indices.all { alike(a[it], b[it]) }
    else -> a == b
}

fun fresh(bytes: Int): String = Random.Default.nextBytes(bytes).hex()
fun ByteArray.hex(): String = joinToString("") { "%02x".format(it) }
fun ByteArray.web64(): String = Base64.getUrlEncoder().withoutPadding().encodeToString(this)
fun unweb64(text: String): ByteArray? = runCatching { Base64.getUrlDecoder().decode(text.trimEnd('=').replace('+', '-').replace('/', '_')) }.getOrNull()
fun nowSecs(): Double = System.currentTimeMillis() / 1000.0
fun String.cut(most: Int): String = if (codePointCount(0, length) <= most) this else substring(0, offsetByCodePoints(0, most))
fun String.squashed(): String = trim().split(SPACES).filter { it.isNotEmpty() }.joinToString(" ")
private val SPACES = Regex("\\s+")

object Steady { @Volatile var nanos: () -> Long = System::nanoTime; fun secs() = nanos() / 1e9 }
