package com.eevee.android.core

import java.io.ByteArrayOutputStream
import java.io.OutputStream
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject

data class MacFile(val name: String, val path: String, val kind: Kind, val size: Long, val changed: Long) {
    enum class Kind { Folder, Picture, Film, Sound, File }

    val shows get() = kind == Kind.Picture || kind == Kind.Film
    val plays get() = kind == Kind.Film || kind == Kind.Sound

    companion object {
        fun of(d: JSONObject): MacFile? {
            val name = d.text("name")
            val path = d.text("path")
            if (name.isEmpty() || path.isEmpty()) return null
            val kind = Kind.entries.firstOrNull { it.name.equals(d.text("kind"), ignoreCase = true) } ?: Kind.Folder
            return MacFile(name, path, kind, d.optLong("size").coerceAtLeast(0), d.optDouble("changed", 0.0).toLong())
        }
    }
}

class MacFiles(private val scope: CoroutineScope, private val isOn: () -> Boolean, private val may: () -> Boolean, private val say: (JSONObject) -> Unit) {
    class Problem(message: String, val lost: Boolean = false) : Exception(message)
    class Answer(val data: ByteArray, val words: JSONObject)

    private class Asked(val what: String, val done: CompletableDeferred<Answer>) { val data = ByteArrayOutputStream() }

    private val asked = HashMap<Int, Asked>()
    private var last = 0
    private var got = 0L
    private var receipt = 0L
    private var receipting: Job? = null

    suspend fun ask(what: String, rank: Int = 1, vararg more: Pair<String, Any?>): Answer {
        if (!isOn()) throw Problem("Your Mac is away.", lost = true)
        if (what != "put" && !may()) throw Problem(OFF)
        last += 1
        val n = last
        val one = Asked(what, CompletableDeferred())
        asked[n] = one
        if (got == 0L) say(JSONObject().put("got", 0))
        say(JSONObject().put("file", what).put("n", n).put("rank", rank).also { j -> more.forEach { (k, v) -> j.put(k, v) } })
        try {
            return one.done.await()
        } catch (e: CancellationException) {
            if (asked.remove(n) != null) say(JSONObject().put("file", "stop").put("n", n))
            throw e
        }
    }

    fun came(data: ByteArray) {
        if (data.size <= 4) return
        val n = data.take(4).fold(0) { a, b -> (a shl 8) or (b.toInt() and 255) }
        got += data.size - 4
        if (got - receipt >= 32_768) giveReceipt() else if (receipting == null) receipting = scope.launch {
            delay(60)
            giveReceipt()
        }
        asked[n]?.data?.write(data, 4, data.size - 4)
    }

    private fun giveReceipt() {
        receipting?.cancel()
        receipting = null
        if (got <= receipt) return
        receipt = got
        say(JSONObject().put("got", got))
    }

    fun ended(words: JSONObject) {
        val one = asked.remove(words.whole("file") ?: return) ?: return
        val problem = words.text("problem")
        if (problem.isNotEmpty()) one.done.completeExceptionally(Problem(problem)) else one.done.complete(Answer(one.data.toByteArray(), words))
    }

    fun shut() {
        val all = asked.values.toList()
        asked.clear()
        all.forEach { it.done.completeExceptionally(if (it.what == "put") Problem("The connection to your Mac was lost.", lost = true) else Problem(OFF)) }
    }

    fun lost() {
        receipting?.cancel()
        receipting = null
        got = 0
        receipt = 0
        val all = asked.values.toList()
        asked.clear()
        all.forEach { it.done.completeExceptionally(Problem("The connection to your Mac was lost.", lost = true)) }
    }

    suspend fun items(what: String, vararg more: Pair<String, Any?>): List<MacFile> = ask(what, 1, *more).words.objects("items").mapNotNull(MacFile::of)
    suspend fun places(): List<Pair<String, String>> = ask("places").words.objects("items").map { it.text("name") to it.text("path") }.filter { it.first.isNotEmpty() && it.second.isNotEmpty() }
    suspend fun picture(file: MacFile, size: Int, rank: Int = 1): ByteArray = ask("picture", rank, "path" to file.path, "size" to size).data

    suspend fun part(path: String, from: Long, count: Int, rank: Int = 1): Pair<ByteArray, Long> = ask("part", rank, "path" to path, "start" to from, "count" to count).let { it.data to it.words.optLong("size") }

    suspend fun put(from: java.io.File, name: String, progress: (Float) -> Unit = {}): String {
        val total = withContext(Dispatchers.IO) { from.length() }
        if (total <= 0) throw Problem("“$name” is empty.")
        val token = java.util.UUID.randomUUID().toString().replace("-", "")
        var at = 0L
        var tries = 0
        while (true) {
            val piece = withContext(Dispatchers.IO) { java.io.RandomAccessFile(from, "r").use { it.seek(at); ByteArray(minOf(SENT.toLong(), total - at).toInt()).also(it::readFully) } }
            val words = try {
                ask("put", 1, "to" to token, "name" to name, "at" to at, "total" to total, "data" to java.util.Base64.getEncoder().encodeToString(piece)).words
            } catch (e: Problem) {
                if (!e.lost || tries >= 40) throw e
                tries += 1
                delay(500)
                continue
            }
            val there = (words.opt("at") as? Number)?.toLong() ?: total
            tries = if (there > at) 0 else tries + 1
            if (tries > 40 || there !in 0..total) throw Problem("“$name” couldn’t be sent.")
            at = there
            progress((at.toDouble() / total).toFloat())
            words.text("path").takeIf { it.isNotEmpty() }?.let { return it }
            if (at == total) throw Problem("“$name” couldn’t be kept on your Mac.")
        }
    }

    suspend fun bring(file: MacFile, to: OutputStream, rank: Int = 1, progress: (Float) -> Unit = {}) {
        var at = 0L
        var tries = 0
        while (true) {
            val (data, size) = try {
                part(file.path, at, PIECE, rank)
            } catch (e: Problem) {
                if (!e.lost || tries >= 40) throw e
                tries += 1
                delay(500)
                continue
            }
            tries = 0
            withContext(Dispatchers.IO) { to.write(data) }
            at += data.size
            progress(if (size > 0) (at.toDouble() / size).toFloat() else 1f)
            if (data.isEmpty() && at < size) throw Problem("“${file.name}” couldn’t be read to its end.")
            if (at >= size) return
        }
    }

    companion object { const val PIECE = 1024 * 1024; private const val SENT = 360 * 1024; private const val OFF = "Files was turned off for this phone on your Mac." }
}
