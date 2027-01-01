package com.eevee.android.alone

import java.io.File
import java.util.UUID

data class AloneTalk(val id: String = UUID.randomUUID().toString(), val turns: List<Turn> = emptyList(), val notes: String? = null, val noted: Int = 0) {
    data class Turn(val who: String, val text: String, val card: String? = null, val data: Doc? = null, val u: String? = fresh(8), val old: Boolean = false, val tapped: Boolean = false, val own: String? = null)

    val key get() = key(id)
    val title get() = turns.firstOrNull { it.who == "User" }?.text.orEmpty()

    fun said(): Doc = mapOf(
        "id" to id, "notes" to notes, "noted" to noted,
        "turns" to turns.map { mapOf("who" to it.who, "text" to it.text, "card" to it.card, "data" to it.data, "u" to it.u, "old" to it.old, "tapped" to it.tapped, "own" to it.own) },
    )

    companion object {
        fun key(id: String) = id.replace("-", "").lowercase()

        fun of(d: Doc): AloneTalk? = d.text("id").takeIf(String::isNotEmpty)?.let { id ->
            AloneTalk(id, d.docs("turns").map { t -> Turn(t.text("who"), t.text("text"), t["card"] as? String, t.doc("data"), t["u"] as? String ?: fresh(8), t.yes("old"), t.yes("tapped"), t["own"] as? String) }, d["notes"] as? String, d.int("noted") ?: 0)
        }
    }
}

interface Shelf {
    fun read(name: String): String?
    fun write(name: String, text: String?): Boolean
    fun clear()
    fun has(name: String): Boolean
}

class Folder(private val at: File) : Shelf {
    override fun read(name: String): String? = runCatching { File(at, name).readText() }.getOrNull()
    override fun has(name: String) = File(at, name).exists()

    override fun write(name: String, text: String?): Boolean = runCatching {
        val file = File(at, name)
        if (text == null) return@runCatching file.delete() || !file.exists()
        at.mkdirs()
        val new = File(at, "$name.new")
        new.writeText(text)
        new.renameTo(file)
    }.getOrDefault(false)

    override fun clear() { at.deleteRecursively() }
}

class Talks(private val shelf: Shelf) {
    fun read(): List<AloneTalk> = list(shelf.read(NAME)).orEmpty().mapNotNull(::asDoc).mapNotNull(AloneTalk::of)
    fun write(all: List<AloneTalk>) {
        val kept = all.filter { it.turns.isNotEmpty() }.takeLast(30)
        shelf.write(NAME, if (kept.isEmpty()) null else written(kept.map(AloneTalk::said)))
    }

    private companion object { const val NAME = "alone.json" }
}
