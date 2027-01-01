package com.eevee.android.core

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import org.json.JSONObject

data class Track(
    val title: String, val artist: String, val artwork: String?, val playing: Boolean, val position: Double, val duration: Double,
    val album: String = "", val onPhone: Boolean = false, val shuffling: Boolean = false, val repeating: Boolean = false, val volume: Double = 50.0, val at: Long = System.currentTimeMillis(),
) {
    fun elapsed(now: Long = System.currentTimeMillis()) = (position + if (playing) (now - at) / 1000.0 else 0.0).coerceIn(0.0, maxOf(0.0, duration))

    companion object {
        fun of(d: JSONObject?): Track? {
            val title = d?.text("title").orEmpty()
            if (title.isEmpty()) return null
            fun number(key: String, usual: Double = 0.0) = d!!.optDouble(key, usual).takeIf { it.isFinite() } ?: usual
            return Track(
                title, d!!.text("artist"), web(d.text("artwork")), d.optBoolean("playing"), number("position"), number("duration"),
                d.text("album"), d.text("where").isNotEmpty(), d.optBoolean("shuffling"), d.optBoolean("repeating"), number("volume", 50.0),
            )
        }

        fun clock(seconds: Double): String = seconds.toLong().coerceAtLeast(0).let { s -> if (s >= 3600) "%d:%02d:%02d".format(java.util.Locale.ROOT, s / 3600, s / 60 % 60, s % 60) else "%d:%02d".format(java.util.Locale.ROOT, s / 60, s % 60) }
    }
}

data class Song(val uri: String, val title: String, val by: String, val artwork: String?) {
    companion object {
        fun of(d: JSONObject): Song? = d.text("uri").takeIf { it.isNotEmpty() }?.let { Song(it, d.text("title"), d.text("by").ifEmpty { d.text("artist") }, web(d.text("artwork"))) }
    }
}

class Music(private val ask: (String, Array<out Pair<String, Any?>>) -> Unit, private val ready: () -> Boolean) {
    val playlists = mutableStateListOf<Song>()
    val songs = mutableStateListOf<Song>()
    var track by mutableStateOf<Track?>(null); private set
    var loading by mutableStateOf(false); private set
    var problem by mutableStateOf<String?>(null); private set
    private var query = ""

    fun find(text: String) {
        query = text.trim()
        if (!ready()) return
        loading = true
        ask("music_find", arrayOf("query" to query, "kind" to if (query.isEmpty()) "playlist" else "track"))
    }

    fun does(action: String, value: Double = 0.0) { if (ready()) ask("music", arrayOf("action" to action, "value" to value)) }

    fun came(track: Track?) { this.track = track }

    fun found(e: JSONObject) {
        val asked = e.text("query")
        if (asked != query) return
        loading = false
        problem = e.text("problem").ifEmpty { null }
        val all = e.objects("items").mapNotNull(Song::of).distinctBy { it.uri }
        (if (asked.isEmpty()) playlists else songs).let { it.clear(); it += all }
    }

    fun lost() { loading = false }

    fun clear() {
        lost()
        playlists.clear(); songs.clear()
        track = null
        problem = null
        query = ""
    }
}
