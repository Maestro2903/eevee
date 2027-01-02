package com.eevee.android.alone

import com.eevee.android.core.Block

object Show {
    private val LINK = Regex("!?\\[([^\\[\\]]*+)\\]\\([^)]*+\\)")
    private val ANGLE = Regex("<https?://([^/<>\\s]++)[^<>\\s]*+>")
    private val NOTE = Regex("(?m)^[ \\t]*+\\[[^\\]\\n]++\\]:\\s*+<?(?:[A-Za-z][A-Za-z0-9+.-]{0,30}+://|//|www\\.|mailto:)\\S*+.*+$")
    private val BARE = Regex("\\b[A-Za-z][A-Za-z0-9+.-]{0,30}://([^\\s/<>()\\[\\]\"'`]*+)[^\\s<>()\\[\\]\"'`]*+")

    fun unlinked(value: Any?): String {
        val text = when (value) { null -> ""; is String -> value; is Double -> if (value == Math.floor(value) && Math.abs(value) < 1e15) value.toLong().toString() else value.toString(); else -> value.toString() }
        val end = text.lastIndexOf(')') + 1
        return (text.take(end).replace(LINK) { it.groupValues[1] } + text.drop(end)).replace(ANGLE) { it.groupValues[1] }.replace(NOTE, "").replace(BARE) { it.groupValues[1] }
    }

    fun asked(input: Doc): Pair<Doc, List<String>> {
        val good = mutableListOf<Doc>()
        val wrong = mutableListOf<String>()
        input.docs("blocks").take(14).forEachIndexed { n, block ->
            val items = block.docs("items")
            val b: Doc? = when (block.text("type")) {
                "text" -> block + ("text" to unlinked(block["text"]))
                "chart" -> {
                    val labels = block.all("labels").map(::unlinked)
                    val series = block.docs("series")
                    if (series.isEmpty() || series.any { it.all("values").size != labels.size }) { wrong += "Block ${n + 1} was left out: every series needs a value for each label."; return@forEachIndexed }
                    block + mapOf("labels" to labels, "series" to series.take(5), "kind" to block.text("kind").ifEmpty { "bar" })
                }
                "table" -> {
                    val columns = block.all("columns").map(::unlinked)
                    block + mapOf("columns" to columns, "rows" to block.all("rows").take(100).map { row -> ((row as? List<*>).orEmpty().map(::unlinked) + List(columns.size) { "" }).take(columns.size) })
                }
                "facts" -> block + ("items" to items.map { mapOf("name" to unlinked(it["title"]), "value" to unlinked(it["value"]), "note" to unlinked(it["text"])) })
                "places" -> block + ("items" to items.map { mapOf("title" to unlinked(it["title"]), "address" to unlinked(it["text"])) })
                "steps" -> block + ("items" to items.map { mapOf("title" to unlinked(it["title"]), "text" to unlinked(it["text"])) })
                "choices" -> block
                "code" -> block + ("language" to block.text("unit"))
                else -> null
            }
            if (b == null) wrong += "Block ${n + 1} was left out: that type isn’t possible here." else if (Block.of(b.json()) == null) wrong += "Block ${n + 1} was left out: it was empty or not complete." else good += b
        }
        return mapOf("title" to input.text("title").cut(80), "blocks" to good) to wrong
    }

    private val TEXT = mapOf("type" to "string")
    private val TEXTS = mapOf("type" to "array", "items" to TEXT)
    val TOOL = Tool(
        "show_in_chat",
        "Put something to look at in the chat, whenever seeing is easier than hearing: a comparison, numbers over time, more than three things, steps, places, code. Then say only the point of it. Give one to four blocks, each with its type and only the fields it uses. " +
            "text: text. table: columns, and rows with a cell for each column. chart: kind, labels, series with a value for each label, and unit. facts: items with title, value and text for a note. steps: items with title and text. " +
            "places: items with title, and text for the address. choices: items with title, buttons that send their words as the user's message. code: text, and unit for the language. Never invent numbers.",
        mapOf("title" to TEXT, "blocks" to mapOf("type" to "array", "items" to mapOf("type" to "object", "properties" to mapOf(
            "type" to mapOf("type" to "string", "enum" to listOf("text", "table", "chart", "facts", "steps", "places", "choices", "code")), "text" to TEXT, "kind" to mapOf("type" to "string", "enum" to listOf("line", "bar", "area", "pie")), "unit" to TEXT,
            "labels" to TEXTS, "columns" to TEXTS, "rows" to mapOf("type" to "array", "items" to TEXTS),
            "series" to mapOf("type" to "array", "items" to mapOf("type" to "object", "properties" to mapOf("name" to TEXT, "values" to mapOf("type" to "array", "items" to mapOf("type" to "number"))), "required" to listOf("name", "values"))),
            "items" to mapOf("type" to "array", "items" to mapOf("type" to "object", "properties" to mapOf("title" to TEXT, "text" to TEXT, "value" to TEXT))),
        ), "required" to listOf("type")))),
        listOf("title", "blocks"),
    )
}
