package com.eevee.android.alone

import com.eevee.android.core.Pairing
import java.io.IOException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import okhttp3.OkHttpClient

class CloudLogins private constructor(
    private val scope: CoroutineScope, val pairing: Pairing, private val lock: Lock, private val client: OkHttpClient,
    read: () -> String?, private val remember: (String?) -> Unit,
) {
    data class Row(val name: String, val turn: Long, val spec: Doc, val kept: Map<String, String>, val n: Long = 0)
    private class Changed : Exception()
    class Gone : Trouble("That account isn’t connected any more.")
    private data class Unsaved(val slot: String, val held: String, val new: String, val at: Double = nowSecs())
    data class Pass(val access: String?, val until: Double?, val refresh: String?, val busyUntil: Double?)
    class Way(val slot: String, val read: (String) -> Pass?, val hold: (String) -> String?, val free: (String) -> String?, val renew: suspend (String) -> String, val missing: String)

    private val rows = LinkedHashMap<String, Row>()
    private var at = Double.NEGATIVE_INFINITY
    private val renewing = HashMap<String, CompletableDeferred<String>>()
    private val seen = HashMap<String, Long>()
    private val unsaved = LinkedHashMap<String, Unsaved>()
    private val holds = HashMap<String, Pair<String, Double>>()
    private var over = false
    private var delivering = false
    private var again = false
    private var nap: Job? = null
    var pause = 700L
    var waits = listOf(0.0, 0.4, 1.0, 2.0, 4.0)
    var longest = LONGEST

    init {
        val memory = doc(read()).orEmpty()
        if (memory.text("tag") == lock.tag("login")) memory.doc("seen")?.forEach { (name, _) -> memory.doc("seen")?.long(name)?.let { seen[name] = it } }
        memory.doc("unsaved")?.forEach { (name, v) ->
            val u = asDoc(v) ?: return@forEach
            unsaved[name] = Unsaved(u.text("slot"), u.text("held"), u.text("new"), u.number("at") ?: 0.0)
        }
    }

    val had: Map<String, Row> get() = rows.toMap()
    val owes get() = unsaved.isNotEmpty()

    private fun note() {
        if (!over) remember(mapOf("tag" to lock.tag("login"), "seen" to seen, "unsaved" to unsaved.mapValues { (_, u) -> mapOf("slot" to u.slot, "held" to u.held, "new" to u.new, "at" to u.at) }).json().toString())
    }

    private fun isHeld(name: String, text: String?, until: Double?): Boolean {
        if (text == null || until == null || until <= nowSecs()) return false
        if (holds[name]?.first != text) holds[name] = text to Steady.secs()
        return Steady.secs() - holds.getValue(name).second < longest
    }

    private fun missing(name: String) {
        val one = unsaved[name] ?: return
        if (nowSecs() - one.at <= 86_400) return
        unsaved.remove(name)
        note()
    }

    suspend fun send() { for (name in unsaved.keys.toList()) if (name !in renewing) try { fresh(name) } catch (_: Trouble) {} catch (_: Changed) {} }

    fun end() {
        over = true
        rows.clear()
        at = Double.NEGATIVE_INFINITY
    }

    suspend fun deliver(gaps: List<Double> = GAPS) {
        if (delivering) {
            again = true
            nap?.cancel()
            return
        }
        if (!owes) return
        delivering = true
        try {
            var i = 0
            while (i < gaps.size) {
                val one = scope.launch { delay((gaps[i] * 1000).toLong()) }
                nap = one
                one.join()
                if (over) return
                if (again) {
                    again = false
                    i = 0
                }
                send()
                if (!owes) return
                i += 1
            }
        } finally {
            delivering = false
            again = false
        }
    }

    private suspend fun ask(method: String, path: String, body: Doc? = null): Doc {
        if (over) throw Trouble("This phone may not use your accounts any more.")
        val request = asking(pairing.url + "/logins" + path, method, body?.body(), pairing.headers("X-Eevee-Lock" to lock.tag("login"))) ?: throw Trouble("The relay’s address is wrong.")
        val back = try { client.within(8.0).ask(request) } catch (_: IOException) {
            currentCoroutineContext().ensureActive()
            throw Trouble("Your Cloudflare couldn’t be reached for your accounts. Check your connection.")
        }
        when (back.status) {
            200 -> return back.doc
            404 -> throw Gone()
            409 -> throw Changed()
            423 -> throw Trouble("This phone can’t open your accounts any more. Open Eevee on your Mac once, near this phone.")
            403 -> throw Trouble("This phone may not use your accounts. Turn them on in Eevee’s Settings on your Mac, under Phone.")
            else -> throw Trouble("Your Cloudflare couldn’t give your accounts. Try again in a moment.")
        }
    }

    private fun row(item: Doc): Row? {
        val name = item["name"] as? String ?: return null
        val turn = item.long("turn") ?: return null
        val inside = open(item.text("sealed"), name, lock) ?: return null
        val before = seen[name] ?: 0
        if (inside.n < before) return null
        if (inside.n > before) {
            seen[name] = inside.n
            note()
        }
        return inside.copy(turn = turn)
    }

    suspend fun all(within: Double = 300.0): Map<String, Row> {
        if (nowSecs() - at < within) return rows.toMap()
        val items = ask("GET", "")["items"] as? List<Any?> ?: throw Trouble("Your Cloudflare couldn’t give your accounts. Try again in a moment.")
        val names = items.mapNotNull { asDoc(it)?.get("name") as? String }.toSet()
        val new = items.mapNotNull { asDoc(it)?.let(::row) }
        rows.keys.retainAll(names)
        new.forEach { rows[it.name] = it }
        at = if (new.size == items.size) nowSecs() else Double.NEGATIVE_INFINITY
        for (name in unsaved.keys.toList()) if (name !in names) missing(name) else new.firstOrNull { it.name == name }?.let { if (name !in renewing) settled(it) }
        return rows.toMap()
    }

    private suspend fun settled(row: Row): Row {
        val mine = unsaved[row.name] ?: return row
        val theirs = row.kept[mine.slot]
        if (theirs != mine.held) {
            val (refresh, busy) = inside(theirs)
            if (theirs == null || refresh.isNotEmpty() && refresh != inside(mine.held).first) {
                unsaved.remove(row.name)
                note()
                return row
            }
            if (isHeld(row.name, theirs, busy)) return row
        }
        val new = row.copy(kept = row.kept + (mine.slot to mine.new))
        rows[row.name] = new
        val saved = try { put(new) } catch (_: Trouble) { return new } catch (_: Changed) { return new }
        if (unsaved[row.name] == mine) {
            unsaved.remove(row.name)
            note()
        }
        return saved
    }

    suspend fun fresh(name: String): Row {
        val got = try { ask("GET", "/$name") } catch (e: Gone) {
            rows.remove(name)
            missing(name)
            throw e
        }
        val new = row(got)?.takeIf { it.name == name } ?: throw Trouble("This phone can’t open that account. Open Eevee on your Mac once, near this phone.")
        rows[name] = new
        return settled(new)
    }

    suspend fun meet(name: String, with: (Doc) -> Doc) {
        repeat(4) {
            val one = row(ask("GET", "/$name"))?.takeIf { it.name == name } ?: throw Trouble("This phone can’t open that. Open Eevee on your Mac once, near this phone.")
            val new = with(one.spec)
            if (alike(new, one.spec)) return
            try {
                put(one.copy(spec = new))
                return
            } catch (_: Changed) {}
        }
        throw Trouble("Your Mac is changing the same thing. Try again in a moment.")
    }

    private suspend fun put(row: Row): Row {
        val new = row.copy(n = maxOf((seen[row.name] ?: 0) + 1, System.currentTimeMillis()))
        val turn = ask("PUT", "/" + row.name, mapOf("sealed" to seal(new, lock), "was" to row.turn)).long("turn") ?: 0
        return new.copy(turn = turn).also {
            rows[row.name] = it
            seen[row.name] = it.n
            note()
        }
    }

    suspend fun pass(name: String, way: Way, refused: String? = null): String {
        if (refused == null) rows[name]?.kept?.get(way.slot)?.let(way.read)?.let { had -> if (had.access != null && (had.until == null || had.until > nowSecs() + 60)) return had.access }
        renewing[name]?.let { return it.await() }
        val end = CompletableDeferred<String>()
        renewing[name] = end
        scope.launch {
            val done = runCatching { renewed(name, way, refused) }
            renewing.remove(name)
            done.fold(end::complete) { end.completeExceptionally(if (it is Trouble) it else Trouble("That sign-in couldn’t be renewed. Try again in a moment.")) }
        }
        return end.await()
    }

    private suspend fun renewed(name: String, way: Way, refused: String?): String {
        repeat(120) {
            var row = fresh(name)
            val text = row.kept[way.slot] ?: throw Trouble(way.missing)
            val had = way.read(text) ?: throw Trouble(way.missing)
            if (had.access != null && had.access != refused && (had.until == null || had.until > nowSecs() + 60)) return had.access
            if (isHeld(name, text, had.busyUntil)) {
                delay(pause)
                return@repeat
            }
            val held = if (had.refresh.isNullOrEmpty()) null else way.hold(text)
            if (held == null) throw Trouble(way.missing)
            row = try { put(row.copy(kept = row.kept + (way.slot to held))) } catch (_: Changed) { return@repeat }
            if ((way.read(held)?.busyUntil ?: Double.POSITIVE_INFINITY) < nowSecs() + 22) return@repeat
            val new = try { way.renew(held) } catch (e: Trouble) {
                way.free(held)?.let { free -> try { put(row.copy(kept = row.kept + (way.slot to free))) } catch (_: Trouble) {} catch (_: Changed) {} }
                throw e
            }
            rows[name] = row.copy(kept = row.kept + (way.slot to new))
            unsaved[name] = Unsaved(way.slot, held, new)
            note()
            for (wait in waits) {
                delay((wait * 1000).toLong())
                val reached = try { fresh(name); true } catch (_: Trouble) { false } catch (_: Changed) { false }
                if (reached && name !in unsaved) break
            }
            return way.read(new)?.access ?: throw Trouble(way.missing)
        }
        throw Trouble("That sign-in is being renewed on your Mac. Try again in a moment.")
    }

    companion object {
        const val LONGEST = 120.0
        val GAPS = listOf(0.0, 3.0, 10.0, 30.0, 60.0, 300.0)

        fun of(scope: CoroutineScope, pairing: Pairing, lock: String, client: OkHttpClient = Straight.client, read: () -> String? = { null }, write: (String?) -> Unit = {}): CloudLogins? =
            Lock.of(lock)?.let { CloudLogins(scope, pairing, it, client, read, write) }

        private fun inside(text: String?): Pair<String, Double> {
            val d = doc(text).orEmpty()
            return (d["refresh"] as? String ?: d.doc("tokens")?.text("refresh_token").orEmpty()) to (d.doc("lock")?.number("expires_at") ?: d.number("busy") ?: 0.0)
        }

        fun open(sealed: String, name: String, lock: Lock): Row? {
            val d = lock.open(sealed, "eevee login 1 $name")?.let { doc(String(it)) } ?: return null
            val n = d.long("n") ?: return null
            val spec = d.doc("spec") ?: return null
            val kept = d.doc("kept") ?: return null
            return Row(name, 0, spec, kept.filterValues { it is String }.mapValues { it.value as String }, n)
        }

        fun seal(row: Row, lock: Lock): String = lock.seal(mapOf("n" to row.n, "spec" to row.spec, "kept" to row.kept).json().toString().toByteArray(), "eevee login 1 ${row.name}")
    }
}

object Secret {
    const val GONE = "(a key, left out by Eevee)"
    private val KEYS = Regex("""-----BEGIN[ A-Z0-9_-]{0,100}PRIVATE KEY(?: BLOCK)?-----[\s\S]*?(?:-----END[ A-Z0-9_-]{0,100}KEY(?: BLOCK)?-----|\z)|\bsk-(?:ant|proj|svcacct|admin)-[\w-]{16,}|\bsk-[A-Za-z0-9]{32,}\b|\b(?:A3T[A-Z0-9]|AKIA|ASIA|ABIA|ACCA)[A-Z2-7]{16}\b|\bgh[pousr]_[0-9A-Za-z]{36,}|\bgithub_pat_\w{40,}|\bglpat-[\w-]{20,}|\bAIza[\w-]{35}|\bya29\.[\w-]{20,}|\bxox[abeprs]-[\w-]{20,}|\bxapp-[\w-]{20,}|\b(?:sk|rk|whsec)_(?:(?:test|live|prod)_)?[A-Za-z0-9]{20,}|\bcf(?:k|ut|at|oat)_[\w-]{30,}|\bnpm_[A-Za-z0-9]{36}|\bhf_[A-Za-z]{34}|\bSG\.[\w.-]{40,}|\bdop_v1_[a-f0-9]{64}|\bhvs\.[\w-]{60,}|\bey[A-Za-z0-9]{17,}\.ey[\w/-]{17,}\.[\w/-]{10,}={0,2}""")
    private val NAMED = Regex("""([\w.-]{0,50}?(?:access|auth|api|credential|creds|key|passw(?:or)?d|passphrase|secret|token)[\w.-]{0,20}["']?\s{0,3}(?:=>|:=|=|:)\s{0,3}(?:bearer\s+)?["'`]?)([\w.=+/~!@#$%^&*-]{10,200})""", RegexOption.IGNORE_CASE)
    private val IN_ADDRESS = Regex("""(\b[a-z][a-z0-9+.-]{1,20}://[^\s:/@]{0,80}:)([^\s/@]{3,200})(?=@)""", RegexOption.IGNORE_CASE)
    private val PAGES = setOf("nextpagetoken", "pagetoken", "prevpagetoken", "previouspagetoken", "nexttoken", "synctoken", "nextsynctoken", "continuationtoken", "cursortoken")
    private val IDS = setOf("key", "issuekey", "projectkey", "parentkey", "epickey")
    private val ISSUE = Regex("[A-Z][A-Z0-9_]{1,12}-\\d{1,8}")

    private fun random(text: String): Boolean {
        if (text.none { it in '0'..'9' } || text.none { it in 'a'..'z' || it in 'A'..'Z' }) return false
        val n = text.length.toDouble()
        return -text.groupingBy { it }.eachCount().values.sumOf { (it / n).let { p -> p * (Math.log(p) / Math.log(2.0)) } } >= 3.2
    }

    fun hide(text: String): String {
        val two = IN_ADDRESS.replace(KEYS.replace(text) { GONE }) { it.groupValues[1] + GONE }
        return NAMED.replace(two) { m ->
            val (name, value) = m.destructured
            val bare = name.split('"', '\'', ' ', ':', '=', '\n', '\t').firstOrNull { it.isNotEmpty() }.orEmpty()
            val loud = bare == bare.uppercase() && bare.any(Char::isLetter)
            val plain = if (loud || value.startsWith("EAA")) "" else bare.lowercase().filter { it in 'a'..'z' }
            if (!random(value) || plain in PAGES || plain in IDS && ISSUE.matches(value)) m.value else name + GONE
        }
    }
}
