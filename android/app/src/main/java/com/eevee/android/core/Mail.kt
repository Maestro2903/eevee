package com.eevee.android.core

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import org.json.JSONObject

class Mail(private val ask: (String, Array<out Pair<String, Any?>>) -> Unit, private val ready: () -> Boolean) {
    val letters = mutableStateListOf<Letter>()
    val opened = mutableStateMapOf<String, Letter>()
    val failed = mutableStateMapOf<String, String>()
    var loading by mutableStateOf(false); private set
    var problem by mutableStateOf<String?>(null); private set
    private var query = ""

    fun find(text: String) {
        query = text.trim()
        if (!ready()) return
        loading = true
        ask("mail_list", arrayOf("query" to query))
    }

    fun open(id: String) {
        if (id in opened || !ready()) return
        failed.remove(id)
        ask("mail_open", arrayOf("id" to id))
    }

    fun came(e: JSONObject) {
        when (e.text("type")) {
            "mail_list" -> {
                if (e.has("query") && e.text("query") != query) return
                loading = false
                problem = e.text("problem").ifEmpty { null }
                letters.clear()
                letters += e.objects("items").mapNotNull(Letter::of).distinctBy { it.id }
            }
            "mail_letter" -> {
                val full = e.optJSONObject("letter")?.let(Letter::of)
                if (full != null) { failed.remove(full.id); opened[full.id] = full } else e.text("id").takeIf { it.isNotEmpty() }?.let { failed[it] = e.text("problem").ifEmpty { "That email couldn’t be opened." } }
            }
        }
    }

    fun lost() { loading = false }

    fun clear() {
        lost()
        letters.clear(); opened.clear(); failed.clear()
        problem = null
        query = ""
    }
}
