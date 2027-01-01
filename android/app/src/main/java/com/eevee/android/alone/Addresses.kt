package com.eevee.android.alone

import com.eevee.android.core.Card
import com.eevee.android.core.Pairing
import java.io.IOException
import okhttp3.OkHttpClient

object Addresses {
    private val ADDRESS = Regex("""(?<![\d.])\d{1,3}(?:\.\d{1,3}){3}(?::\d+)?[/?#][^\s<>]*|(?:https?://|www\.)[^\s<>]+|(?<![a-z0-9-])(?:[a-z0-9-]{1,63}\.){1,126}[a-z]{2,24}(?::\d{1,5})?[/?#][^\s<>]+""", RegexOption.IGNORE_CASE)
    private val HOST = Regex("""(?<![a-z0-9_@-])(?<![a-z0-9_]/)(?<![a-z0-9_]\.)(?:[a-z0-9_-]{1,63}\.){1,126}[a-z]{2,24}(?![a-z0-9_@-])""", RegexOption.IGNORE_CASE)
    private val FILES = setOf("js", "ts", "tsx", "jsx", "pdf", "txt", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "csv", "json", "html", "css", "swift", "png", "jpg", "jpeg", "gif", "svg", "kt", "cpp", "yml", "yaml", "toml", "exe", "dmg", "db")
    private val SCRIPTS = setOf("py", "md", "rs", "sh", "pl", "java", "go", "rb", "php", "cs", "ipynb", "tf")
    private val WORDS = setOf("asp.net", "ado.net", "ml.net", "vb.net", "socket.io", "draw.io")
    private const val QUOTES = "\"'“”‘’`)]}…。，、；：！？）」』»—"
    private const val ENDS = ".,;:!?/*`\"'“”‘’]}…。，、；：！？）」』»—"
    private val FRONT = Regex("^https?://(www\\.)?|^www\\.", RegexOption.IGNORE_CASE)
    private val LINK = Regex("\\]\\((https?://)", RegexOption.IGNORE_CASE)
    private val DOT = Regex("\\s{1,5}dot\\s{1,5}(?=\\w)", RegexOption.IGNORE_CASE)
    private val SLASH = Regex("\\s{1,5}slash\\s{1,5}(?=\\w)", RegexOption.IGNORE_CASE)

    private fun tidy(given: String): String {
        var a = given.replace(FRONT, "")
        var left = 2000
        while (a.isNotEmpty() && left-- > 0) {
            val last = a.last()
            if (last in ENDS || last == ')' && a.count { it == ')' } > a.count { it == '(' }) a = a.dropLast(1) else break
        }
        val end = a.indexOfFirst { it in "/?#" }.let { if (it < 0) a.length else it }
        return a.take(end).lowercase() + a.drop(end)
    }

    private fun place(address: String) = address.takeWhile { it !in "/?#:" }.lowercase()

    fun addresses(text: String): Set<String> = ADDRESS.findAll(LINK.replace(text) { " " + it.groupValues[1] }).map { it.value }
        .filter { "://" in it || place(tidy(it)).substringAfterLast('.') !in FILES }.map(::tidy).filter(String::isNotEmpty).toSet()

    fun hosts(text: String): Set<String> = HOST.findAll(text).map { it.value.lowercase().removePrefix("www.") }.filter { name ->
        val parts = name.split('.')
        !(name in WORDS || parts.last() in FILES || parts.last() in SCRIPTS && parts.size == 2)
    }.toSet()

    fun pages(text: String): List<String> {
        val found = addresses(text)
        return (found + (hosts(text) - found.map(::place).toSet())).map { "https://$it" }.sorted().take(20)
    }

    fun strays(task: String, words: String): Boolean {
        val said = words.replace(DOT, ".").replace(SLASH, "/")
        val given = addresses(said)
        val known = given + given.map { tidy(it.takeWhile { c -> c !in QUOTES }) } + hosts(said) + hosts(task).filter { Rules.names(it, said) }
        val places = known.map(::place).toSet()
        return !known.containsAll(addresses(task)) || !places.containsAll(hosts(task))
    }
}

class CloudJobs(private val pairing: Pairing, private val client: OkHttpClient = Straight.client) {
    suspend fun list(): Pair<Boolean, List<Card>> = ask("GET").let { d -> d.yes("on") to d.docs("jobs").mapNotNull(::card) }
    suspend fun start(task: String) { ask("POST", body = mapOf("task" to task, "pages" to Addresses.pages(task))) }
    suspend fun stop(card: String) { ask("DELETE", "/" + card.removePrefix("cloud-")) }

    private suspend fun ask(method: String, path: String = "", body: Doc? = null): Doc {
        val request = asking(pairing.url + "/jobs" + path, method, body?.body(), pairing.headers()) ?: throw Trouble("The relay’s address is wrong.")
        val back = try { client.within(20.0).ask(request) } catch (_: IOException) { throw Trouble("Cloudflare couldn’t be reached.") }
        if (back.status !in 200..299) throw Trouble(back.doc.text("problem").ifEmpty { "Cloudflare couldn’t be reached." })
        return back.doc
    }

    companion object {
        fun card(job: Doc): Card? = job.text("id").takeIf(String::isNotEmpty)?.let { Card.of("cloud-$it", "task", job.json()) }
    }
}
