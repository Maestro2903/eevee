package com.eevee.android.alone

import java.time.DateTimeException
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.YearMonth
import java.time.ZoneId
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter
import java.util.Locale

object Times {
    private val DAY = Regex("20[0-9]{2}-[0-9]{2}-[0-9]{2}")
    private val DAYS = listOf("Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday")
    private val FULL = DateTimeFormatter.ofPattern("EEEE d MMMM", Locale.ENGLISH)

    fun date(text: String): LocalDate? = if (DAY.matches(text)) try { LocalDate.parse(text) } catch (_: DateTimeException) { null } else null

    private fun clock(w: Doc): Pair<Int, Int> {
        val p = w.text("at").split(':').mapNotNull { it.toIntOrNull() }
        return if (p.size == 2 && p[0] in 0..23 && p[1] in 0..59) p[0] to p[1] else 8 to 0
    }

    private fun LocalDate.at(hour: Int, minute: Int, zone: ZoneId): Double = ZonedDateTime.of(this, LocalTime.of(hour, minute), zone).toEpochSecond().toDouble()

    fun next(w: Doc, after: Double, zone: ZoneId = ZoneId.systemDefault()): Double? {
        val (hour, minute) = clock(w)
        val kind = w.text("kind")
        if (kind == "once") return date(w.text("date"))?.at(hour, minute, zone)?.takeIf { it > after }
        val today = Instant.ofEpochMilli((after * 1000).toLong()).atZone(zone).toLocalDate()
        for (ahead in 0 until if (kind == "month") 63 else 9) {
            val day = today.plusDays(ahead.toLong())
            if (kind == "month" && day.dayOfMonth != minOf(w.int("day") ?: 1, YearMonth.from(day).lengthOfMonth())) continue
            if (kind == "days" && w.all("days").none { (it as? Number)?.toInt() == day.dayOfWeek.value - 1 }) continue
            val hours = if (kind == "hours") (hour until 24 step maxOf(1, w.int("every") ?: 1)).toList() else listOf(hour)
            hours.map { day.at(it, minute, zone) }.firstOrNull { it > after }?.let { return it }
        }
        return null
    }

    fun latest(w: Doc, first: Double, now: Double, zone: ZoneId = ZoneId.systemDefault()): Double {
        var at = first
        if (now - at > 63 * 86_400) at = next(w, now - 63 * 86_400, zone) ?: at
        while (true) at = next(w, at, zone)?.takeIf { it <= now } ?: return at
    }

    fun grace(w: Doc): Double = when (w.text("kind")) { "once", "month" -> 86_400.0; "hours" -> (w.int("every") ?: 1) * 1800.0; else -> 21_600.0 }

    fun said(w: Doc): String {
        val (hour, minute) = clock(w)
        val at = "${(hour + 11) % 12 + 1}:${"%02d".format(Locale.ROOT, minute)} ${if (hour < 12) "AM" else "PM"}"
        return when (w.text("kind")) {
            "once" -> date(w.text("date"))?.let { "Once, on ${it.format(FULL)} at $at" } ?: "Once, at $at"
            "month" -> {
                val d = w.int("day") ?: 1
                "Every month on the $d${if (d in 11..19) "th" else when (d % 10) { 1 -> "st"; 2 -> "nd"; 3 -> "rd"; else -> "th" }} at $at"
            }
            "hours" -> (w.int("every") ?: 1).let { if (it > 1) "Every $it hours from $at" else "Every hour from $at" }
            else -> {
                val days = w.all("days").mapNotNull { (it as? Number)?.toInt() }
                val names = days.mapNotNull { DAYS.getOrNull(it)?.plus("s") }
                val named = if (days.size == 7) "Every day" else if (days == listOf(0, 1, 2, 3, 4)) "Weekdays" else if (days == listOf(5, 6)) "Weekends" else if (names.size > 1) names.dropLast(1).joinToString(", ") + " and " + names.last() else names.firstOrNull() ?: "Never"
                "$named at $at"
            }
        }
    }
}
