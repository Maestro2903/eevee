package com.eevee.android.core

import android.content.Context
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import org.json.JSONArray
import org.json.JSONObject

data class Glance(val events: List<Event> = emptyList(), val knowsCalendar: Boolean = false, val unread: Int? = null, val mailAt: Long = 0, val song: String = "", val songAt: Long = 0) {
    data class Event(val title: String, val start: Long, val end: Long, val place: String = "", val allDay: Boolean = false)

    fun next(now: Long, zone: ZoneId = ZoneId.systemDefault()): Pair<String, String>? {
        val today = Instant.ofEpochMilli(now).atZone(zone).toLocalDate()
        val one = events.filter { it.end > now && Instant.ofEpochMilli(it.start).atZone(zone).toLocalDate() <= today }.sortedWith(compareBy({ it.allDay }, { it.start })).firstOrNull() ?: return null
        val time = if (one.allDay) "All day" else if (one.start <= now) "Now" else Instant.ofEpochMilli(one.start).atZone(zone).format(DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT))
        return one.title to listOf(time, one.place).filter { it.isNotEmpty() }.joinToString("  ")
    }

    fun mail(now: Long) = when (val n = unread?.takeIf { now - mailAt in 0..12 * HOUR }) { null -> "Mail"; 0 -> "No new email"; 1 -> "1 new email"; else -> if (n >= 40) "40+ new emails" else "$n new emails" }
    fun playing(now: Long) = song.ifEmpty { null }?.takeIf { now - songAt in 0..HOUR / 2 }

    val json: JSONObject get() = JSONObject().put("knows", knowsCalendar).put("unread", unread).put("mailAt", mailAt).put("song", song).put("songAt", songAt)
        .put("events", JSONArray(events.map { JSONObject().put("title", it.title).put("start", it.start).put("end", it.end).put("place", it.place).put("allDay", it.allDay) }))

    companion object {
        private const val HOUR = 3_600_000L

        fun of(d: JSONObject) = Glance(
            d.objects("events").map { Event(it.text("title"), it.optLong("start"), it.optLong("end"), it.text("place"), it.optBoolean("allDay")) }.take(20),
            d.optBoolean("knows"), d.whole("unread"), d.optLong("mailAt"), d.text("song"), d.optLong("songAt"),
        )

        private fun place(context: Context) = context.getSharedPreferences("glance", Context.MODE_PRIVATE)
        fun read(context: Context) = runCatching { of(JSONObject(place(context).getString("now", "{}")!!)) }.getOrDefault(Glance())

        fun change(context: Context, how: (Glance) -> Glance): Boolean {
            val before = read(context)
            val after = how(before)
            if (after == before) return false
            place(context).edit().putString("now", after.json.toString()).apply()
            return true
        }
    }
}
