package com.eevee.android.alone

import androidx.compose.runtime.mutableStateMapOf
import com.eevee.android.core.Pairing
import java.io.IOException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import okhttp3.OkHttpClient

data class KeptChat(
    val id: String, val n: Long = 0, val title: String, val started: Double, val touched: Double, val pinned: Boolean = false,
    val turns: List<Turn> = emptyList(), val cards: List<Card> = emptyList(), val cut: Boolean = false,
) {
    data class Turn(val u: String, val who: String, val text: String, val at: Double)
    data class Card(val id: String, val after: String, val kind: String, val data: Doc)

    fun said(turns: List<Turn> = this.turns, cards: List<Card> = this.cards, cut: Boolean = this.cut): Doc = mapOf(
        "v" to 1, "id" to id, "n" to n, "title" to title, "started" to started, "touched" to touched, "pinned" to pinned, "cut" to cut,
        "turns" to turns.map { mapOf("u" to it.u, "who" to it.who, "text" to it.text, "at" to it.at) },
        "cards" to cards.map { mapOf("id" to it.id, "after" to it.after, "kind" to it.kind, "data" to it.data) },
    )

    fun plain(): ByteArray? {
        var turns = turns
        var cards = cards
        while (true) {
            val data = said(turns, cards, turns.size < this.turns.size).json().toString().toByteArray()
            if (data.size <= MOST_BYTES) return data
            if (cards.isNotEmpty()) cards = cards.drop(cards.size / 4 + 1) else if (turns.size > 1) turns = turns.drop(turns.size / 8 + 1) else return null
        }
    }

    fun isMore(than: KeptChat): Boolean {
        val since = if (than.cut) than.turns.minOfOrNull { it.at } ?: 0.0 else -1.0
        val theirs = than.turns.mapTo(HashSet()) { it.u }
        return turns.any { it.at > since && it.u !in theirs } || !than.cut && !than.cards.mapTo(HashSet()) { it.id }.containsAll(cards.map { it.id })
    }

    fun joined(mine: KeptChat): KeptChat {
        val known = turns.mapTo(HashSet()) { it.u }
        val shown = cards.mapTo(HashSet()) { it.id }
        val first = turns.firstOrNull()?.at ?: 0.0
        val more = mine.turns.filter { it.u !in known }
        return copy(turns = more.filter { it.at < first } + turns + more.filter { it.at >= first }, cards = cards + mine.cards.filter { it.id !in shown }, touched = maxOf(touched, mine.touched), cut = false)
    }

    fun sealed(lock: Lock): String? = plain()?.let { lock.seal(it, "eevee chat 1 $id") }

    companion object {
        const val MOST_COUNT = 1L shl 40
        private const val MOST_TEXT = 20_000
        private const val MOST_BYTES = 730_000

        fun isID(id: String, letters: Int = 32) = id.length == letters && id.all { it in '0'..'9' || it in 'a'..'f' }

        fun of(d: Doc, id: String, now: Double = nowSecs()): KeptChat? {
            if (d.text("id") != id) return null
            fun time(v: Doc, key: String) = v.number(key)?.coerceIn(0.0, now) ?: 0.0
            val late = time(d, "touched")
            val turns = d.all("turns").takeLast(5000).mapNotNull { v ->
                val t = asDoc(v) ?: return@mapNotNull null
                val at = time(t, "at")
                if (!isID(t.text("u"), 16) || t.text("who") !in setOf("User", "Eevee") || t.text("text").isEmpty()) null else Turn(t.text("u"), t.text("who"), t.text("text").cut(MOST_TEXT), if (at > 0) at else late)
            }
            if (turns.isEmpty()) return null
            val cards = d.all("cards").take(200).mapNotNull { v ->
                val c = asDoc(v) ?: return@mapNotNull null
                val name = c["id"] as? String
                if (name == null || name.length >= 80 || c["after"] !is String || c["kind"] !is String) null else c.doc("data")?.let { Card(name, c.text("after"), c.text("kind"), it) }
            }
            return KeptChat(id, (d.long("n") ?: 0).coerceIn(0, MOST_COUNT), d.text("title").cut(80).ifEmpty { turns[0].text.cut(60) }, time(d, "started"), late, d.yes("pinned"), turns, cards, d.yes("cut"))
        }

        private fun inside(sealed: Any?, id: String, lock: Lock): Doc? = (sealed as? String)?.let { lock.open(it, "eevee chat 1 $id") }?.let { doc(String(it)) }?.takeIf { it.text("id") == id }
        fun open(sealed: Any?, id: String, lock: Lock): KeptChat? = inside(sealed, id, lock)?.let { of(it, id) }
        fun isEnd(sealed: Any?, id: String, lock: Lock) = inside(sealed, id, lock)?.yes("gone") == true
        fun end(id: String, lock: Lock): String = lock.seal(mapOf("id" to id, "gone" to true).json().toString().toByteArray(), "eevee chat 1 $id")
    }
}

class CloudChats(private val scope: CoroutineScope, private val shelf: Shelf, private val client: OkHttpClient = Straight.client, private val place: () -> Pair<Pairing, String>?) {
    data class Entry(val title: String, val last: String, val touched: Double, val pinned: Boolean, val n: Long, val seq: Long, val waits: Boolean = false)

    val chats = mutableStateMapOf<String, Entry>()
    var problem: String? = null; private set
    private var after = 0L
    private val gone = LinkedHashSet<String>()
    private val told = HashSet<String>()
    private var born = ""
    private var going: CompletableDeferred<Boolean>? = null
    private var work: Job? = null
    private var again = false
    private var later: Job? = null
    private var shut = false
    private val refused = HashMap<String, Int>()

    init { wake() }

    fun wake() {
        if (chats.isNotEmpty() || gone.isNotEmpty() || !shelf.has(INDEX)) return
        val kept = shelf.read(INDEX)
        if (kept == null) { shut = true; return }
        shut = false
        val d = doc(kept) ?: return
        after = d.long("after") ?: 0
        gone += d.texts("gone")
        told += d.texts("told")
        born = d.text("born")
        d.doc("chats").orEmpty().forEach { (id, v) ->
            val e = asDoc(v) ?: return@forEach
            chats[id] = Entry(e.text("title"), e.text("last"), e.number("touched") ?: 0.0, e.yes("pinned"), e.long("n") ?: 0, e.long("seq") ?: 0, e.yes("waits"))
        }
    }

    private fun settle() {
        if (shut) return
        shelf.write(INDEX, mapOf(
            "after" to after, "gone" to gone, "told" to told, "born" to born,
            "chats" to chats.mapValues { (_, e) -> mapOf("title" to e.title, "last" to e.last, "touched" to e.touched, "pinned" to e.pinned, "n" to e.n, "seq" to e.seq, "waits" to e.waits) },
        ).json().toString())
    }

    fun chat(id: String): KeptChat? = if (KeptChat.isID(id) && id in chats) doc(shelf.read("$id.json"))?.let { KeptChat.of(it, id) } else null

    private fun keep(chat: KeptChat, seq: Long, waits: Boolean): Boolean {
        if (!shelf.write("${chat.id}.json", chat.said().json().toString())) return false
        chats[chat.id] = Entry(chat.title, chat.turns.lastOrNull { it.who == "Eevee" }?.text.orEmpty().cut(160), chat.touched, chat.pinned, chat.n, seq, waits)
        return true
    }

    private fun mark(id: String, seq: Long, waits: Boolean) { chats[id]?.let { chats[id] = it.copy(seq = seq, waits = waits) } }

    fun forget() {
        later?.cancel()
        work?.cancel()
        going?.complete(false)
        going = null
        again = false
        chats.clear()
        after = 0
        gone.clear()
        told.clear()
        born = ""
        problem = null
        shut = false
        refused.clear()
        shelf.clear()
    }

    fun take(talk: AloneTalk) {
        if (place() == null || shut) return
        val id = talk.key
        val now = nowSecs()
        val first = talk.turns.firstOrNull { it.who == "User" }
        if (!KeptChat.isID(id) || id in gone || first == null) return
        var chat = chat(id) ?: KeptChat(id, title = first.text.squashed().cut(60), started = now, touched = now)
        val known = chat.turns.mapTo(HashSet()) { it.u }
        val shown = chat.cards.mapTo(HashSet()) { it.id }
        var new = false
        for (t in talk.turns) {
            if (t.old) continue
            if (t.card != null) {
                val last = chat.turns.lastOrNull()
                if (t.card !in shown && t.data != null && last != null) { chat = chat.copy(cards = chat.cards + KeptChat.Card(t.card, last.u, "show", t.data)); new = true }
            } else if (t.u != null && t.u !in known && t.text.isNotEmpty()) { chat = chat.copy(turns = chat.turns + KeptChat.Turn(t.u, t.who, t.text, now)); new = true }
        }
        if (!new || !keep(chat.copy(touched = now), chats[id]?.seq ?: 0, true)) return
        settle()
        soon()
    }

    fun holds(talk: AloneTalk): Boolean {
        val known = chat(talk.key)?.turns?.mapTo(HashSet()) { it.u }.orEmpty()
        return talk.turns.all { it.card != null || it.old || it.u in known }
    }

    fun change(id: String, how: (KeptChat) -> KeptChat) {
        val chat = chat(id) ?: return
        keep(how(chat), chats[id]?.seq ?: 0, true)
        settle()
        soon()
    }

    fun delete(ids: Collection<String>) {
        for (id in ids.toList()) if (id in chats) {
            gone += id
            chats.remove(id)
            shelf.write("$id.json", null)
        }
        settle()
        soon()
    }

    fun soon(secs: Double = 1.5) {
        if (place() == null) return
        later?.cancel()
        later = scope.launch {
            delay((secs * 1000).toLong())
            sync()
        }
    }

    suspend fun sync(): Boolean {
        going?.let { again = true; return it.await() }
        val end = CompletableDeferred<Boolean>()
        going = end
        work = scope.launch {
            var fine = false
            try {
                do {
                    again = false
                    fine = once()
                } while (again && fine)
            } finally {
                if (going === end) going = null
                end.complete(fine)
            }
        }
        return end.await()
    }

    private suspend fun once(): Boolean {
        val (pairing, text) = place() ?: return false
        val lock = Lock.of(text)
        if (shut || lock == null) return false
        return try {
            pull(pairing, lock)
            if (push(pairing, lock)) {
                pull(pairing, lock)
                push(pairing, lock)
            }
            problem = null
            true
        } catch (e: Trouble) {
            problem = e.words
            false
        }
    }

    private suspend fun ask(pairing: Pairing, lock: Lock, method: String, path: String, body: Doc? = null): Back {
        val request = asking(pairing.url + "/chats" + path, method, body?.body(), pairing.headers("X-Eevee-Lock" to lock.tag("chat"))) ?: throw Trouble("The relay’s address is wrong.")
        val back = try { client.within(30.0).ask(request) } catch (_: IOException) {
            currentCoroutineContext().ensureActive()
            throw Trouble("Your Cloudflare can’t be reached.")
        }
        currentCoroutineContext().ensureActive()
        if (place()?.first?.let { it.id == pairing.id && it.url == pairing.url && it.key == pairing.key } != true) throw CancellationException()
        return back
    }

    private fun drop(id: String) {
        chats.remove(id)
        gone += id
        told += id
        shelf.write("$id.json", null)
    }

    private suspend fun pull(pairing: Pairing, lock: Lock) {
        val odd = Trouble("Your Cloudflare gave an answer that makes no sense.")
        var again = false
        while (true) {
            val back = ask(pairing, lock, "GET", "?after=$after")
            val items = back.doc["items"] as? List<Any?>
            val from = back.doc["born"] as? String
            if (back.status != 200 || items == null || from == null) throw Trouble(back.doc.text("problem").ifEmpty { "Your chats couldn’t be fetched." })
            if (from != born) {
                if (again) throw odd
                again = true
                val whole = after == 0L
                after = 0
                told.clear()
                born = from.take(64)
                refused.clear()
                chats.keys.toList().forEach { mark(it, 0, true) }
                if (!whole) continue
            }
            for (v in items) {
                val item = asDoc(v) ?: throw odd
                val id = item["id"] as? String
                val seq = item.long("seq")
                if (id == null || seq == null || seq <= after || seq >= KeptChat.MOST_COUNT) throw odd
                if (!KeptChat.isID(id)) { after = seq; continue }
                val old = chats[id]
                if (KeptChat.isEnd(item["sealed"], id, lock)) drop(id) else if (id in gone) told -= id else if (old?.seq != seq) {
                    var theirs = KeptChat.open(item["sealed"], id, lock)
                    if (theirs != null) {
                        var waits = old?.waits == true
                        chat(id)?.let { mine ->
                            val t = theirs!!
                            waits = waits || mine.isMore(t) || t.n <= mine.n && (t.title != mine.title || t.pinned != mine.pinned)
                            val named = if (waits || t.n <= mine.n) t.copy(title = mine.title, pinned = mine.pinned) else t
                            theirs = named.joined(mine).copy(n = maxOf(t.n, mine.n))
                        }
                        if (!keep(theirs!!, seq, waits)) { settle(); throw Trouble("This phone couldn’t keep your chats.") }
                    } else if (old != null) mark(id, seq, true)
                }
                after = seq
            }
            settle()
            if (!back.doc.yes("more")) return
            if (items.isEmpty()) throw odd
        }
    }

    private suspend fun push(pairing: Pairing, lock: Lock): Boolean {
        var clash = false
        for (id in chats.keys.sorted()) {
            val entry = chats[id]?.takeIf { it.waits } ?: continue
            var chat = chat(id) ?: continue
            if (refused[id] == chat.turns.size) continue
            chat = chat.copy(n = minOf(chat.n + 1, KeptChat.MOST_COUNT))
            val sealed = chat.sealed(lock)
            if (sealed == null) { refused[id] = chat.turns.size; continue }
            val back = ask(pairing, lock, "PUT", "/$id", mapOf("sealed" to sealed, "was" to entry.seq))
            when (back.status) {
                200 -> {
                    val seq = back.doc.long("seq")
                    val now = this.chat(id)
                    if (seq == null || id !in chats || now == null) continue
                    val more = now.isMore(chat) || now.title != chat.title || now.pinned != chat.pinned
                    keep(now.copy(n = chat.n), seq, more)
                    if (more) again = true
                    if (seq == after + 1) after = seq
                }
                409 -> clash = true
                410 -> if (KeptChat.isEnd(back.doc["sealed"], id, lock)) drop(id) else refused[id] = chat.turns.size
                400, 413, 507 -> refused[id] = chat.turns.size
                else -> throw Trouble(back.doc.text("problem").ifEmpty { "Your chats couldn’t be kept on your Cloudflare." })
            }
        }
        for (id in gone.toList()) {
            if (id in told) continue
            val back = ask(pairing, lock, "PUT", "/$id", mapOf("sealed" to KeptChat.end(id, lock), "was" to 0, "gone" to true))
            if (back.status != 200) throw Trouble(back.doc.text("problem").ifEmpty { "A chat couldn’t be deleted on your Cloudflare." })
            told += id
            back.doc.long("seq")?.let { if (it == after + 1) after = it }
        }
        settle()
        return clash
    }

    private companion object { const val INDEX = "index.json" }
}
