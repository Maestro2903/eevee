package com.eevee.android.core

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Locale
import java.util.UUID
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.json.JSONArray
import org.json.JSONObject

data class Routine(
    val id: String = "", val name: String = "", val what: String = "", val kind: Kind = Kind.Daily, val days: Set<Int> = setOf(0), val every: Int = 3, val date: Int = 1, val day: LocalDate = LocalDate.now(),
    val time: LocalTime = LocalTime.of(8, 0), val on: Boolean = true, val aloud: Boolean = true, val said: String = "", val next: Instant? = null, val running: Boolean = false, val runs: List<Run> = emptyList(), val why: String = "",
) {
    enum class Kind(val title: String) { Daily("Every day"), Weekdays("Weekdays"), Weekends("Weekends"), Chosen("Custom"), Month("Every month"), Hours("Through the day"), Once("Once") }

    data class Run(val at: Double, val how: How, val line: String, val body: String, val cost: Double, val seen: Boolean) { enum class How { Done, Quiet, Failed, Missed } }

    val unread get() = runs.any { !it.seen }
    val finished get() = kind == Kind.Once && !on && runs.isNotEmpty()
    val ready get() = what.isNotBlank() && (kind != Kind.Chosen || days.isNotEmpty())

    val sent: JSONObject get() {
        val at = "%02d:%02d".format(Locale.ROOT, time.hour, time.minute)
        fun days(all: Iterable<Int>) = JSONObject().put("kind", "days").put("days", JSONArray(all.toList()))
        val at_ = when (kind) {
            Kind.Daily -> days(0..6)
            Kind.Weekdays -> days(0..4)
            Kind.Weekends -> days(5..6)
            Kind.Chosen -> days(days.sorted())
            Kind.Month -> JSONObject().put("kind", "month").put("day", date)
            Kind.Hours -> JSONObject().put("kind", "hours").put("every", every)
            Kind.Once -> JSONObject().put("kind", "once").put("date", day.toString())
        }.put("at", at)
        return JSONObject().put("id", id).put("name", name.trim()).put("what", what.trim()).put("when", at_).put("on", on).put("aloud", aloud)
    }

    fun same(other: Routine): Boolean {
        val a = sent
        val b = other.sent
        return a.text("what") == b.text("what") && a.getJSONObject("when").toString() == b.getJSONObject("when").toString() && aloud == other.aloud
    }

    fun coming(now: Instant = Instant.now(), zone: ZoneId = ZoneId.systemDefault()): String {
        if (!on || next == null) return if (finished) "Finished" else "Paused"
        val then = next.atZone(zone)
        val at = then.format(DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT))
        val today = now.atZone(zone).toLocalDate()
        return when (then.toLocalDate()) {
            today -> "Next today at $at"
            today.plusDays(1) -> "Next tomorrow at $at"
            else -> "Next ${then.format(DateTimeFormatter.ofPattern("EEEE d MMMM"))} at $at"
        }
    }

    companion object {
        const val WISH = "Every Friday at 5, sum up my week"
        val letters = listOf("M", "T", "W", "T", "F", "S", "S")
        val words = listOf("Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday")
        private val CLOCK = Regex("(\\d{1,2}):(\\d{1,2})")

        val ideas = listOf(
            "wb" to Routine(name = "Morning briefing", what = "Tell me what’s on my calendar today, who has emailed me since yesterday evening and needs an answer, and today’s weather where I live."),
            "mail" to Routine(name = "Evening email", what = "Look at the email that came today. Tell me who is waiting for an answer from me and what they want, in one line each. Leave out newsletters and offers.", kind = Kind.Weekdays, time = LocalTime.of(18, 0)),
            "chat" to Routine(name = "Unanswered messages", what = "Look at my WhatsApp chats and tell me who I haven’t answered today. Speak up only if there’s someone.", time = LocalTime.of(21, 0)),
            "web" to Routine(name = "News on a topic", what = "Search the web for this week’s most important news about artificial intelligence. Give me the three things that matter, with a link for each.", kind = Kind.Chosen, days = setOf(4), time = LocalTime.of(17, 0)),
            "calendar" to Routine(name = "Week ahead", what = "Look at my calendar for the coming week. Tell me the busiest day, anything that overlaps, and what I should prepare.", kind = Kind.Chosen, days = setOf(6), time = LocalTime.of(19, 0)),
            "music" to Routine(name = "Music to start work", what = "Play calm instrumental music, and set the volume to 35.", kind = Kind.Weekdays, time = LocalTime.of(9, 30)),
        )

        fun of(d: JSONObject): Routine? {
            val at = d.optJSONObject("when") ?: return null
            if (!d.has("name")) return null
            val clock = CLOCK.matchEntire(at.text("at"))?.destructured
            val time = clock?.let { (h, m) -> runCatching { LocalTime.of(h.toInt(), m.toInt()) }.getOrNull() } ?: LocalTime.of(8, 0)
            val base = Routine(
                d.text("id"), d.text("name"), d.text("what"), time = time, on = d.optBoolean("on", true), aloud = d.optBoolean("aloud", true), said = d.text("said"),
                next = d.optDouble("next").takeIf { it.isFinite() && it > 0 && it < 1e11 }?.let { Instant.ofEpochSecond(it.toLong()) }, running = d.optBoolean("running"), why = d.text("why"),
                runs = d.objects("runs").mapNotNull { r ->
                    val how = Run.How.entries.firstOrNull { it.name.equals(r.text("how"), ignoreCase = true) } ?: return@mapNotNull null
                    val then = r.optDouble("at").takeIf { it.isFinite() && it > 0 && it < 1e11 } ?: return@mapNotNull null
                    Run(then, how, r.text("line"), r.text("body"), r.optDouble("cost", 0.0).takeIf { it.isFinite() } ?: 0.0, r.optBoolean("seen", true))
                },
            )
            return when (at.text("kind")) {
                "hours" -> base.copy(kind = Kind.Hours, every = at.whole("every")?.coerceIn(1, 24) ?: 3)
                "month" -> base.copy(kind = Kind.Month, date = at.whole("day")?.coerceIn(1, 31) ?: 1)
                "once" -> base.copy(kind = Kind.Once, day = runCatching { LocalDate.parse(at.text("date")) }.getOrDefault(LocalDate.now()))
                else -> {
                    val days = at.optJSONArray("days")?.let { a -> (0 until a.length()).map { a.optInt(it, -1) } }.orEmpty().filter { it in 0..6 }.toSet()
                    base.copy(days = days, kind = when (days) { (0..6).toSet() -> Kind.Daily; (0..4).toSet() -> Kind.Weekdays; setOf(5, 6) -> Kind.Weekends; else -> Kind.Chosen })
                }
            }
        }

        fun grouped(all: List<Routine>) = listOf("" to all.filter { it.on }, "Paused" to all.filter { !it.on && !it.finished }, "Finished" to all.filter { it.finished }).filter { it.second.isNotEmpty() }
        fun spent(cost: Double): String = if (cost <= 0) "" else if (cost < 0.001) "Less than 0.1¢" else if (cost < 1) "%.1f¢".format(cost * 100) else "$%.2f".format(cost)

        fun ago(at: Double, zone: ZoneId = ZoneId.systemDefault()): String {
            val then = Instant.ofEpochSecond(at.toLong()).atZone(zone)
            return then.format(if (then.toLocalDate() == LocalDate.now(zone)) DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT) else DateTimeFormatter.ofPattern("EEE d MMM, HH:mm"))
        }
    }
}

class Routines(private val scope: CoroutineScope, private val ask: (String, Array<out Pair<String, Any?>>) -> Unit, private val ready: () -> Boolean) {
    val all = mutableStateListOf<Routine>()
    var problem by mutableStateOf<String?>(null)
    var drafting by mutableStateOf(false); private set
    var drafted by mutableStateOf<Routine?>(null)
    var saving by mutableStateOf(false); private set
    var saved by mutableIntStateOf(0); private set
    var loaded by mutableStateOf(false); private set
    private var drafts = 0
    private var waits: Pair<String, Routine>? = null

    fun refresh() { if (ready()) ask("routines", emptyArray()) }

    fun draft(words: String) {
        if (!ready() || drafting || words.isBlank()) return
        drafting = true
        problem = null
        drafts += 1
        val mine = drafts
        ask("routine_draft", arrayOf("text" to words.trim().take(2000), "n" to mine))
        scope.launch {
            delay(60.seconds)
            if (drafting && drafts == mine) { drafting = false; problem = "That took too long. Try again." }
        }
    }

    fun save(routine: Routine) {
        if (!ready() || saving || !routine.ready) return
        val n = UUID.randomUUID().toString()
        waits = n to routine
        saving = true
        problem = null
        ask("routine_save", arrayOf("routine" to routine.sent, "n" to n))
        scope.launch {
            delay(20.seconds)
            if (saving && waits?.first == n) { saving = false; problem = "Your Mac didn’t answer. Try again in a moment." }
        }
    }

    fun turn(routine: Routine, on: Boolean) { if (ready()) ask("routine_turn", arrayOf("id" to routine.id, "on" to on)) }
    fun remove(routine: Routine) { if (ready()) ask("routine_remove", arrayOf("id" to routine.id)) }
    fun run(routine: Routine) { if (ready()) ask("routine_run", arrayOf("id" to routine.id)) }
    fun saw(routine: Routine) { if (ready() && routine.unread) ask("routine_seen", arrayOf("id" to routine.id)) }
    fun talk(routine: Routine, run: Routine.Run) { if (ready()) ask("routine_talk", arrayOf("id" to routine.id, "at" to run.at)) }

    fun came(e: JSONObject) {
        when (e.text("type")) {
            "routine_drafted" -> {
                if (!drafting || (e.whole("n") ?: drafts) != drafts) return
                drafting = false
                val made = e.optJSONObject("routine")?.let(Routine::of)
                if (made != null) drafted = made else problem = e.text("problem").ifEmpty { "Eevee couldn’t make a routine of that. Say it another way." }
            }
            "routines" -> {
                all.clear()
                all += e.objects("items").mapNotNull(Routine::of).distinctBy { it.id }
                loaded = true
                val mine = waits
                if (e.has("unsaved") && e.text("unsaved") != mine?.first) return
                problem = e.text("problem").ifEmpty { null }
                if (!saving || mine == null) return
                if (problem != null) saving = false
                else if (e.text("saved") == mine.first || !e.has("saved") && all.any { it.same(mine.second) }) { saving = false; waits = null; saved += 1 }
            }
        }
    }

    fun lost() { drafting = false; saving = false }

    fun clear() {
        lost()
        all.clear()
        problem = null
        drafted = null
        waits = null
        loaded = false
    }
}
