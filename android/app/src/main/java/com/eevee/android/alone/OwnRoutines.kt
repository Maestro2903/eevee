package com.eevee.android.alone

import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import kotlin.math.abs
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

class OwnRoutines(private val scope: CoroutineScope, read: () -> String? = { null }, private val keep: (String?) -> Unit = {}) {
    sealed interface End {
        data class Told(val line: String, val body: String) : End
        data object Nothing : End
        data object NeedsMac : End
    }

    var all = listOf<Doc>(); private set
    private var gone = mapOf<String, Double>()
    val running = mutableSetOf<String>()
    private var looking = false
    private var resting = 0.0
    private var me = fresh(8)
    private val jobs = HashMap<String, Job>()
    private val later = HashMap<String, Double>()
    private val said = HashMap<String, String>()
    private val seen = HashMap<String, Pair<String, Double>>()

    var logins: () -> CloudLogins? = { null }
    var away: () -> Boolean = { false }
    var does: suspend (String, String, String) -> End = { _, _, _ -> End.Nothing }
    var changed: () -> Unit = {}
    var prepare: suspend () -> Boolean = { true }
    var could: () -> String = { "" }
    var tidies: (String) -> Unit = {}
    var tells: (String, String, Doc) -> Unit = { _, _, _ -> }
    var now: () -> Double = ::nowSecs

    init {
        doc(read())?.let { d ->
            take(d)
            d.text("me").takeIf(String::isNotEmpty)?.let { me = it }
            d.doc("could").orEmpty().forEach { (id, text) -> change(id) { it + ("could" to text) } }
        }
    }

    fun forget() {
        stop()
        all.forEach { tidies(it.text("id")) }
        all = emptyList()
        gone = emptyMap()
        running.clear()
        keep(null)
        changed()
    }

    fun stop() = jobs.values.toList().forEach { it.cancel() }

    private fun one(id: String): Doc? = all.firstOrNull { it["id"] == id }
    private fun change(id: String, how: (Doc) -> Doc) { all = all.map { if (it["id"] == id) how(it) else it } }

    fun take(doc: Doc): Doc {
        val now = now()
        all = all.map { it + mapOf("changed" to minOf(time(it, "changed"), now), "ran" to minOf(time(it, "ran"), now)) }
        val left = gone.toMutableMap()
        doc.doc("gone").orEmpty().forEach { (id, v) -> if (ID.matches(id)) number(v, now).let { if (it > (left[id] ?: 0.0)) left[id] = it } }
        gone = left.entries.filter { now - it.value < 90 * 86_400 }.sortedWith(compareByDescending<Map.Entry<String, Double>> { it.value }.thenBy { it.key }).take(MOST_GONE).associate { it.key to it.value }
        for (v in doc.all("routines").take(MOST * 2)) {
            val d = asDoc(v) ?: continue
            val id = d.text("id").takeIf(ID::matches) ?: continue
            val new = clean(d) ?: continue
            val changed = number(d["changed"], now)
            val ran = number(d["ran"], now)
            if (one(id) == null) {
                if (all.size >= MOST || (gone[id] ?: -1.0) >= changed) continue
                all = all + mapOf<String, Any?>("id" to id, "changed" to -1.0, "ran" to 0.0, "runs" to emptyList<Doc>())
            }
            var r = one(id)!!
            if (changed > time(r, "changed")) {
                r = (r + new + ("changed" to changed)) - DROPPED
                later.remove(id)
                points(d["why"], 200).takeIf(String::isNotEmpty)?.let { r = r + ("why" to it) }
            }
            if (ran > time(r, "ran")) {
                r = (r + ("ran" to ran)) - "tried"
                later.remove(id)
            }
            val had = r.doc("claim").orEmpty()
            val mine = had.text("by") == me && time(had, "due") > maxOf(ran, time(r, "ran"))
            val c = d.doc("claim")
            val due = number(c?.get("due"), now)
            if (c != null && c["by"] is String && c["by"] != me && due > ran && due > time(r, "ran") && (!mine || isTaken(mapOf("id" to id, "claim" to c), due))) {
                r = r + ("claim" to mapOf("due" to due, "by" to points(c["by"], 40), "until" to number(c["until"], now + CLAIMED), "tries" to Math.floor(number(c["tries"], 9.0))))
            } else if (!mine && (changed >= time(r, "changed") || time(had, "due") <= time(r, "ran"))) r = r - "claim"
            val mac = number(d["mac"], now)
            if (r["mac"] == null && mac > 0 && mac == time(r, "changed")) r = r + ("mac" to mac)
            r = r + ("runs" to joined(r.docs("runs"), d.all("runs").take(20).mapNotNull { run(it, now) }))
            if (next(r) == null) r = r + ("on" to false)
            change(id) { r }
        }
        all = all.filter { (gone[it.text("id")] ?: -1.0) < time(it, "changed") }
        return doc()
    }

    private fun doc(): Doc {
        fun one(r: Doc, runs: Int, body: Int): Doc = r.filterKeys { it in SHARED }.filterValues { it != null } + ("runs" to r.docs("runs").take(runs).mapIndexed { i, x ->
            x + mapOf("line" to points(x["line"], if (i == 0) 600 else 200), "body" to if (i == 0) points(x["body"], body) else "")
        })
        var made = emptyList<Doc>()
        for ((runs, body) in listOf(5 to 3000, 5 to 800, 1 to 0)) {
            made = all.map { one(it, runs, body) }.sortedBy { it.text("id") }
            if (made.sumOf(::weight) < ROOM) break
        }
        var room = ROOM
        made = made.filter { weight(it).let { n -> (n <= room).also { fits -> if (fits) room -= n } } }
        return mapOf("v" to 1, "routines" to made, "gone" to gone)
    }

    private fun save() {
        keep(mapOf("v" to 1, "routines" to all, "gone" to gone, "me" to me, "could" to all.mapNotNull { r -> (r["could"] as? String)?.let { r.text("id") to it } }.toMap()).json().toString())
        changed()
    }

    suspend fun sync() {
        val mine = logins() ?: throw Trouble("Turn on Accounts for this phone in Eevee’s Settings on your Mac.")
        try {
            mine.meet("routines") {
                if (logins() !== mine) it else take(it).let { new -> if (alike(light(new), light(it))) it else new }
            }
        } catch (_: CloudLogins.Gone) { throw Trouble("Open Eevee on your Mac once, so that routines come to this phone.") }
        if (logins() !== mine) throw CancellationException()
        save()
    }

    private suspend fun synced() = try { sync(); true } catch (_: Trouble) { false }

    val shown: List<Doc> get() = all.map { r ->
        val mac = needsMac(r)
        r + mapOf("said" to Times.said(r.doc("when").orEmpty()), "next" to if (mac) null else next(r), "running" to (r.text("id") in running)) +
            if (mac && r.text("why").isEmpty()) mapOf("why" to ONLY_MAC) else emptyMap()
    }

    fun needsMac(r: Doc): Boolean = r["mac"] != null && time(r, "mac") == time(r, "changed") && ((r["could"] as? String)?.let { could().isEmpty() || it == could() } ?: true)

    fun put(d: Doc) {
        var new = clean(d) ?: throw Trouble("Say what it should do, and when.")
        val id = d.text("id")
        val now = now()
        val old = one(id)
        if (old == null && all.size >= MOST) throw Trouble("There can be $MOST routines at most. Remove one first.")
        if (old != null && !new.yes("on") && old.doc("when")?.text("kind") == "once" && old.docs("runs").isNotEmpty() && !alike(old.doc("when"), new.doc("when"))) new = new + ("on" to true)
        if (new.yes("on") && Times.next(new.doc("when").orEmpty(), now) == null) throw Trouble("That time has passed. Choose a later one.")
        new = new + ("changed" to now)
        if (old != null) {
            change(id) { (it + new) - DROPPED }
            later.remove(id)
        } else all = all + (new + mapOf("id" to if (ID.matches(id) && id !in gone) id else fresh(6), "ran" to 0.0, "runs" to emptyList<Doc>()))
        save()
    }

    fun turn(id: String, on: Boolean) { one(id)?.let { put(it + ("on" to on)) } }

    fun remove(id: String) {
        all = all.filter { it["id"] != id }
        gone = gone + (id to now())
        jobs[id]?.cancel()
        tidies(id)
        save()
    }

    fun saw(id: String) {
        if (one(id) == null) return
        change(id) { r -> r + ("runs" to r.docs("runs").map { it + ("seen" to true) }) }
        save()
    }

    private fun isTaken(r: Doc, due: Double): Boolean {
        val c = r.doc("claim") ?: return false
        if (c["by"] == me || abs(time(c, "due") - due) >= 1 || time(c, "until") <= now()) return false
        val id = r.text("id")
        val mark = "${time(c, "until")}"
        if (seen[id]?.first != mark) seen[id] = mark to Steady.secs()
        return Steady.secs() - seen.getValue(id).second < CLAIMED
    }

    private fun due(r: Doc): Double? {
        val id = r.text("id")
        val now = now()
        if (id in running || needsMac(r) || (later[id] ?: 0.0) > now) return null
        val first = next(r)?.takeIf { it + LATE <= now } ?: return null
        val at = Times.latest(r.doc("when").orEmpty(), first, now - LATE)
        return if (isTaken(r, at)) null else at
    }

    private fun tried(r: Doc, at: Double): Double = r.all("tried").mapNotNull { (it as? Number)?.toDouble() }.let { if (it.size == 2 && abs(it[0] - at) < 1) it[1] else 0.0 }
    private fun isMine(id: String) = one(id)?.doc("claim")?.get("by") == me
    private val waiting get() = all.any { due(it) != null }

    suspend fun look() {
        if (looking || !away() || resting > now() || logins() == null || !waiting) return
        looking = true
        try {
            if (!synced() || !waiting) return
            for (r in all) {
                val at = due(r) ?: continue
                if (now() - at <= Times.grace(r.doc("when").orEmpty())) continue
                finish(r.text("id"), at, "missed", "Your Mac was asleep, and Eevee wasn’t opened here.", "")
                tidies(r.text("id"))
            }
            if (!waiting) { synced(); return }
            if (!prepare()) { resting = now() + 300; return }
            for (id in all.map { it.text("id") }) {
                currentCoroutineContext().ensureActive()
                if (!away()) continue
                val r = one(id) ?: continue
                val at = due(r) ?: continue
                change(id) { it + ("claim" to mapOf("due" to at, "by" to me, "until" to now() + CLAIMED, "tries" to tried(r, at) + 1)) }
                if (!synced() || !isMine(id) || id in running) {
                    if (isMine(id) && id !in running) change(id) { it - "claim" }
                    continue
                }
                begin(id, at)
            }
            synced()
        } finally { looking = false }
    }

    suspend fun run(id: String): String? {
        if (one(id) == null || id in running) return null
        if (!prepare()) return "Eevee can’t get to your keys just now. Try again in a moment."
        if (id in running) return null
        said.remove(id)
        begin(id, null)
        return said.remove(id)
    }

    private suspend fun begin(id: String, at: Double?) {
        val r = one(id) ?: return
        running += id
        changed()
        val job = scope.launch {
            work(r, id, at)
            if (isActive) synced()
        }
        jobs[id] = job
        val limit = scope.launch {
            delay(((CLAIMED - 15) * 1000).toLong())
            later[id] = -1.0
            job.cancel()
        }
        job.invokeOnCompletion {
            limit.cancel()
            jobs.remove(id)
            if (later[id] == -1.0) later.remove(id)
        }
        job.join()
    }

    private suspend fun work(r: Doc, id: String, at: Double?) {
        val last = r.docs("runs").firstOrNull { it.text("how") == "done" }
        try {
            val end = does(r.text("name"), r.text("what"), last?.let { "${Instant.ofEpochMilli((time(it, "at") * 1000).toLong()).atZone(ZoneId.systemDefault()).format(STAMP)}: ${points(it["line"], 600)}" }.orEmpty())
            currentCoroutineContext().ensureActive()
            when (end) {
                is End.Told -> finish(id, at, "done", end.line, end.body)
                End.Nothing -> {
                    finish(id, at, "quiet", "Nothing new.", "")
                    tidies(id)
                }
                End.NeedsMac -> if (one(id) != null) {
                    change(id) { it + mapOf("mac" to it["changed"], "could" to could()) - "claim" }
                    said[id] = ONLY_MAC
                    tidies(id)
                    save()
                }
            }
        } catch (e: CancellationException) {
            if (later[id] == -1.0) finish(id, at, "failed", "It took too long, so it was stopped.", "") else if (one(id) != null) save()
            throw e
        } catch (e: Trouble) {
            val now = one(id)
            val tried = if (now == null || at == null) 0 else tried(now, at).toInt()
            if (at != null && now != null && e is Refusal && e.status !in setOf(400, 401, 402, 403, 404) && tried < WAITS.size) {
                change(id) { it + ("tried" to listOf(at, tried + 1.0)) - "claim" }
                later[id] = now() + WAITS[tried]
                save()
            } else finish(id, at, "failed", e.words, "")
        } finally {
            running -= id
            changed()
        }
    }

    private fun finish(id: String, at: Double?, how: String, line: String, body: String) {
        if (one(id) == null) return
        val run = mapOf("at" to Math.round(now() * 1000) / 1000.0, "how" to how, "line" to points(line, 600), "body" to points(body, 8000), "cost" to 0.0, "seen" to (how == "quiet" || how == "missed"))
        change(id) { r ->
            var new = r + ("runs" to joined(listOf(run), r.docs("runs")))
            if (at != null) {
                new = (new + ("ran" to maxOf(at, time(r, "ran")))) - setOf("claim", "tried")
                later.remove(id)
                if (next(new) == null) new = new + ("on" to false)
            }
            new
        }
        save()
        if (how == "done" || how == "failed") tells(id, one(id)?.text("name").orEmpty(), run)
    }

    companion object {
        const val MOST = 30
        const val CLAIMED = 300.0
        private const val LATE = 25.0
        private const val MOST_GONE = 300
        private const val ROOM = 100_000
        private const val ONLY_MAC = "It needs something only your Mac can do, so it runs there."
        private val WAITS = listOf(30.0, 120.0, 300.0, 900.0)
        private val DROPPED = setOf("claim", "mac", "why", "could", "tried")
        private val SHARED = setOf("id", "name", "what", "when", "on", "aloud", "changed", "ran", "why", "claim", "mac")
        private val HOWS = setOf("done", "quiet", "missed", "failed")
        private val ID = Regex("[0-9a-f]{12}")
        private val AT = Regex("([01]?[0-9]|2[0-3]):[0-5][0-9]")
        private val STAMP = DateTimeFormatter.ofLocalizedDateTime(FormatStyle.FULL, FormatStyle.SHORT)

        private fun number(v: Any?, most: Double): Double = (v as? Number)?.toDouble()?.takeIf { abs(it) < 1e12 }?.coerceIn(0.0, maxOf(0.0, most)) ?: 0.0
        private fun points(v: Any?, n: Int): String = (v as? String).orEmpty().cut(n)
        private fun time(r: Doc, key: String): Double = (r[key] as? Number)?.toDouble() ?: 0.0
        private fun next(r: Doc): Double? = if (r["on"] == true) Times.next(r.doc("when").orEmpty(), maxOf(time(r, "changed"), time(r, "ran"))) else null

        fun clean(d: Doc): Doc? {
            val what = points(d.text("what").trim(), 2000).trim()
            val w = d.doc("when") ?: return null
            val at = w.text("at")
            if (what.isEmpty() || !AT.matches(at)) return null
            val made = when (w.text("kind")) {
                "days" -> mapOf("kind" to "days", "days" to w.all("days").mapNotNull { (it as? Number)?.toDouble()?.takeIf { n -> n == Math.floor(n) && n in 0.0..6.0 }?.toInt() }.distinct().sorted().ifEmpty { return null })
                "month" -> mapOf("kind" to "month", "day" to (w.int("day")?.takeIf { it in 1..31 } ?: return null))
                "hours" -> mapOf("kind" to "hours", "every" to (w.int("every")?.takeIf { it in 1..12 } ?: return null))
                "once" -> mapOf("kind" to "once", "date" to w.text("date").also { Times.date(it) ?: return null })
                else -> return null
            }
            val name = points(d.text("name").squashed(), 60).trim()
            return mapOf("name" to name.ifEmpty { what.squashed().split(' ').take(5).joinToString(" ") }, "what" to what, "when" to made + ("at" to at.padStart(5, '0')), "on" to (d["on"] != false), "aloud" to (d["aloud"] != false))
        }

        private fun run(v: Any?, now: Double): Doc? {
            val d = asDoc(v) ?: return null
            val at = number(d["at"], 1e12)
            if (d["how"] !in HOWS || at <= 0 || at > now + 86_400) return null
            return mapOf("at" to at, "how" to d["how"], "line" to points(d["line"], 600), "body" to points(d["body"], 8000), "cost" to number(d["cost"], 1000.0), "seen" to (d["seen"] == true))
        }

        private fun joined(mine: List<Doc>, theirs: List<Doc>): List<Doc> {
            val out = mine.toMutableList()
            for (one in theirs) {
                val i = out.indexOfFirst { abs(time(it, "at") - time(one, "at")) < 1 }
                if (i < 0) out += one else out[i] = out[i] + mapOf("seen" to (out[i]["seen"] != false || one["seen"] == true), "body" to out[i].text("body").ifEmpty { one.text("body") })
            }
            return out.sortedByDescending { time(it, "at") }.take(20)
        }

        private fun light(d: Doc): Doc = d + ("routines" to d.all("routines").map { v -> asDoc(v)?.let { r -> r + ("runs" to r.docs("runs").map { it + ("body" to "") }) } ?: v })

        private fun size(text: String): Int {
            var n = text.toByteArray().size
            for (c in text) n += if (c in "\"\\/\n\r\t") 1 else if (c.code < 32) 5 else 0
            return n
        }
        private fun weight(r: Doc): Int = size(r.text("what")) + r.docs("runs").sumOf { size(it.text("line")) + size(it.text("body")) }
    }
}
