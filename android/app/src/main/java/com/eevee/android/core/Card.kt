package com.eevee.android.core

import org.json.JSONObject

data class Item(val title: String, val detail: String = "", val picture: String? = null, val play: String? = null, val link: String? = null, val file: String? = null)

data class Card(val id: String, val content: Content) {
    sealed interface Content
    data class Approval(val verb: String, val fields: Map<String, String>, val status: String, val note: String) : Content
    data class Work(val title: String, val status: String, val step: String, val summary: String, val body: String, val helpers: List<String>, val cost: Double) : Content
    data class Web(val goal: String, val site: String, val step: String, val turn: String, val status: String, val steps: List<String>) : Content
    data class Music(val track: Track) : Content
    data class Letters(val all: List<Letter>) : Content
    data class Mail(val letter: Letter) : Content
    data class Results(val kind: Kind, val title: String, val text: String, val busy: Boolean, val items: List<Item>) : Content { enum class Kind { Web, GitHub, Songs, Files } }
    data class Note(val text: String) : Content
    data class Shown(val title: String, val blocks: List<Block>) : Content
    data class Widget(val title: String, val html: String, val busy: Boolean) : Content

    val unfinished: Boolean get() = when (content) {
        is Approval -> content.status in setOf("waiting", "acting")
        is Work -> content.status == "working"
        is Web -> content.status == "working"
        else -> false
    }
    val waits: Boolean get() = (content as? Approval)?.status == "waiting"

    companion object {
        fun of(id: String, kind: String, d: JSONObject): Card? {
            fun links(detail: String) = d.objects("sources").map { Item(it.text("title"), it.text(detail), link = web(it.text("url"))) }
            val content: Content = when (kind) {
                "approval" -> {
                    val fields = d.optJSONObject("fields") ?: return null
                    Approval(d.text("verb"), fields.keys().asSequence().associateWith { fields.text(it) }, d.text("status"), d.text("note"))
                }
                "task" -> Work(d.text("title"), d.text("status"), d.text("step"), d.text("summary"), d.text("body"), d.objects("helpers").map { it.text("name") }, d.optDouble("cost", 0.0))
                "web" -> Web(d.text("goal"), d.text("site"), d.text("step"), d.text("turn"), d.text("status"), d.texts("steps"))
                "music" -> Music(Track.of(d) ?: return null)
                "inbox" -> Letters(d.objects("items").mapNotNull(Letter::of))
                "letter" -> Mail(Letter.of(d) ?: return null)
                "search" -> {
                    val status = d.text("status")
                    Results(Results.Kind.Web, d.text("query"), if (status == "failed") "The search didn’t work. Ask again in a moment." else d.text("answer"), status == "loading" || status.isEmpty(), links("site"))
                }
                "github" -> Results(Results.Kind.GitHub, d.text("title"), d.text("answer"), false, links("about"))
                "songs" -> Results(Results.Kind.Songs, d.text("query"), "", false, d.objects("items").map { Item(it.text("title"), it.text("by").ifEmpty { it.text("artist") }, web(it.text("artwork")), play = it.text("uri").ifEmpty { null }) })
                "files" -> Results(Results.Kind.Files, d.text("query"), "", false, d.objects("items").map { Item(it.text("name"), it.text("text"), file = it.text("path").ifEmpty { null }) })
                "place" -> Results(Results.Kind.Files, "On your Mac", "", false, listOfNotNull(d.optJSONObject("file")?.let { Item(it.text("name"), file = it.text("path").ifEmpty { null }) }))
                "reply" -> Note("${d.text("name")} wrote on ${d.text("app")}: ${d.text("text")}")
                "app" -> Note("${d.text("name")} is open on your Mac.")
                "connect_mail" -> Note("Connect your email in Eevee’s Settings on your Mac first.")
                "connect_spotify" -> Note("Connect Spotify in Eevee’s Settings on your Mac first.")
                "show" -> Shown(d.text("title"), d.objects("blocks").mapNotNull(Block::of).ifEmpty { return null })
                "widget" -> Widget(d.text("title"), d.text("html").takeIf { it.length < 200_000 }.orEmpty(), d.text("status") == "loading")
                else -> return null
            }
            return Card(id, content)
        }
    }
}

sealed interface Block {
    data class Words(val text: String) : Block
    data class Code(val text: String) : Block
    data class Pictures(val all: List<Item>) : Block
    data class Videos(val all: List<Item>) : Block
    data class Chart(val kind: String, val unit: String, val labels: List<String>, val series: List<Series>) : Block
    data class Series(val name: String, val values: List<Double?>)
    data class Table(val columns: List<String>, val rows: List<List<String>>) : Block
    data class Facts(val all: List<Fact>) : Block
    data class Fact(val name: String, val value: String, val note: String)
    data class Steps(val all: List<Item>) : Block
    data class Places(val all: List<Item>) : Block
    data class Choices(val ask: String, val all: List<String>) : Block
    data class Links(val all: List<Item>) : Block

    companion object {
        private val VIDEO = Regex("[\\w-]{11}")

        fun of(b: JSONObject): Block? {
            val items = b.objects("items")
            return when (b.text("type")) {
                "text" -> b.text("text").takeIf { it.isNotEmpty() }?.let(::Words)
                "code" -> b.text("text").takeIf { it.isNotEmpty() }?.let(::Code)
                "pictures" -> items.mapNotNull { i -> (web(i.text("small")) ?: web(i.text("url")))?.let { Item(i.text("title"), i.text("site"), it, link = web(i.text("link")) ?: web(i.text("url"))) } }.ifEmpty { null }?.let(::Pictures)
                "video" -> items.mapNotNull { i -> i.text("id").takeIf(VIDEO::matches)?.let { Item(i.text("title"), i.text("by"), web(i.text("picture")), play = it, link = "https://www.youtube.com/watch?v=$it") } }.ifEmpty { null }?.let(::Videos)
                "chart" -> {
                    val labels = b.texts("labels")
                    val series = b.objects("series").mapNotNull { s ->
                        val values = s.optJSONArray("values") ?: return@mapNotNull null
                        if (values.length() == labels.size) Series(s.text("name"), labels.indices.map { (values.opt(it) as? Number)?.toDouble() }) else null
                    }
                    if (labels.isEmpty() || series.isEmpty() || b.text("kind") !in setOf("line", "bar", "area", "pie")) null else Chart(b.text("kind"), b.text("unit"), labels, series)
                }
                "table" -> {
                    val columns = b.texts("columns")
                    val rows = b.optJSONArray("rows")?.let { a -> (0 until a.length()).map { a.optJSONArray(it).texts() } }.orEmpty().filter { it.size == columns.size }
                    if (columns.isEmpty() || rows.isEmpty()) null else Table(columns, rows)
                }
                "facts" -> Facts(items.map { Fact(it.text("name"), it.text("value"), it.text("note")) }).takeIf { items.isNotEmpty() }
                "steps" -> Steps(items.map { Item(it.text("title"), it.text("text")) }).takeIf { items.isNotEmpty() }
                "places" -> Places(items.map { Item(it.text("title"), it.text("address")) }).takeIf { items.isNotEmpty() }
                "choices" -> Choices(b.text("text"), items.map { it.text("title") }).takeIf { items.isNotEmpty() }
                "links" -> items.mapNotNull { i -> web(i.text("url"))?.let { Item(i.text("title"), link = it) } }.ifEmpty { null }?.let(::Links)
                else -> null
            }
        }
    }
}
