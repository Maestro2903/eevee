package com.eevee.android.alone

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ChatsTest {
    private class Relay {
        class Held(val seq: Long, val sealed: String, val gone: Boolean)
        var seq = 0L
        val held = LinkedHashMap<String, Held>()
        var down = false
        var born = "b1"
        val company = Company { r, _ ->
            val id = r.path.substringAfterLast('/')
            val now = held[id]
            val sealed = r.body["sealed"] as? String
            val gone = r.body.yes("gone")
            if (down) Reply(503, emptyMap<String, Any?>()) else if (r.path == "/chats") {
                val after = r.request.url.queryParameter("after")!!.toLong()
                val all = held.entries.filter { it.value.seq > after }.sortedBy { it.value.seq }
                Reply(200, mapOf("items" to all.take(2).map { mapOf("id" to it.key, "seq" to it.value.seq, "sealed" to it.value.sealed) }, "more" to (all.size > 2), "born" to born))
            } else if (sealed == null) Reply(404, emptyMap<String, Any?>()) else if (now?.gone == true) (if (gone) Reply(200, mapOf("seq" to now.seq)) else Reply(410, mapOf("sealed" to now.sealed)))
            else if (!gone && (now?.seq ?: 0) != r.body.long("was")) Reply(409, emptyMap<String, Any?>()) else {
                seq += 1
                held[id] = Held(seq, sealed, gone)
                Reply(200, mapOf("seq" to seq))
            }
        }
    }

    private fun talk(vararg turns: Pair<String, String>, id: String? = null) = AloneTalk(turns = turns.map { AloneTalk.Turn(it.first, it.second) }).let { if (id == null) it else it.copy(id = id) }

    @Test fun chatsGoBothWaysAndNothingIsLost() = running {
        val relay = Relay()
        val a = CloudChats(this, Memory(), relay.company.client) { PAIRING to LOCK }
        val b = CloudChats(this, Memory(), relay.company.client) { PAIRING to LOCK }
        var talk = talk("User" to "Remember the lighthouse", "Eevee" to "I will.")
        a.take(talk)
        assertTrue(a.sync() && b.sync())
        val id = b.chats.keys.single()
        assertEquals(listOf("Remember the lighthouse", "I will."), b.chat(id)!!.turns.map { it.text })
        assertTrue(a.holds(talk) && relay.held.values.none { "lighthouse" in it.sealed })
        val before = relay.seq
        a.sync(); b.sync()
        assertEquals(before, relay.seq)

        talk = talk.copy(turns = talk.turns + AloneTalk.Turn("User", "from one"))
        a.take(talk)
        b.take(talk("User" to "from the other", id = id))
        for (one in listOf(a, b, a, b)) assertTrue(one.sync())
        assertTrue(a.chat(id)!!.turns.map { it.text }.toSet() == b.chat(id)!!.turns.map { it.text }.toSet() && a.chat(id)!!.turns.size == 4)

        relay.down = true
        a.change(id) { it.copy(title = "The sea") }
        assertTrue(!a.sync() && a.chats[id]!!.waits)
        relay.down = false
        a.sync(); b.sync()
        assertEquals("The sea", b.chats[id]!!.title)

        a.delete(listOf(id))
        b.change(id) { it.copy(pinned = true) }
        for (one in listOf(a, b, a, b)) one.sync()
        assertTrue(a.chats.isEmpty() && b.chats.isEmpty() && relay.held[id]!!.gone)
        a.take(talk)
        a.sync()
        assertTrue(relay.held[id]!!.gone)

        for (n in 0 until 5) a.take(talk("User" to "Chat $n"))
        a.sync(); b.sync()
        assertEquals(5, b.chats.size)
        relay.held.clear(); relay.seq = 0; relay.born = "b2"
        a.sync()
        assertTrue(relay.held.values.count { !it.gone } == 5 && relay.held[id]!!.gone)
        a.forget()
        assertTrue(a.chats.isEmpty() && a.chat(id) == null)
    }

    @Test fun theRelayCanNeitherDeleteNorStopAnything() = running {
        val relay = Relay()
        val a = CloudChats(this, Memory(), relay.company.client) { PAIRING to LOCK }
        val lock = Lock.of(LOCK)!!
        val talk = talk("User" to "Stay")
        a.take(talk)
        assertTrue(a.sync())
        relay.seq += 1
        relay.held[talk.key] = Relay.Held(relay.seq, "A" + "B".repeat(80), true)
        repeat(3) { a.sync() }
        assertEquals(listOf("Stay"), a.chat(talk.key)?.turns?.map { it.text })
        fun uid(n: Int) = "%032x".format(n)
        fun plant(n: Int, vararg more: Pair<String, Any?>) {
            val d = mapOf("v" to 1, "id" to uid(n), "n" to 1, "title" to "T$n", "started" to 1.0, "touched" to 2.0, "turns" to listOf(mapOf("u" to "0000000000000001", "who" to "User", "text" to "Hi", "at" to 1.0))) + more
            relay.seq += 1
            relay.held[uid(n)] = Relay.Held(relay.seq, lock.seal(d.json().toString().toByteArray(), "eevee chat 1 ${uid(n)}"), false)
        }
        plant(1, "cards" to listOf(mapOf("id" to "shown-1", "after" to "0000000000000001", "kind" to "show", "data" to "a string"), 7)); plant(2, "n" to Long.MAX_VALUE); plant(3, "touched" to 9e15); plant(4, "turns" to 5); plant(5, "title" to 7); plant(6)
        assertTrue("${a.problem}", a.sync())
        assertNotNull(a.chats[uid(6)])
        assertTrue(a.chats.values.all { it.touched <= nowSecs() })
        a.change(uid(2)) { it.copy(title = "Still fine") }
        assertTrue(a.sync())
    }

    @Test fun aLongChatIsCutToFitButKeptHere() {
        val lock = Lock.of(LOCK)!!
        val turns = (0 until 90).map { KeptChat.Turn("%016x".format(it), "User", "$it" + "\"\n\\".repeat(5000), it.toDouble()) }
        val chat = KeptChat("ab".repeat(16), title = "Code", started = 1.0, touched = 2.0, turns = turns)
        val sealed = chat.sealed(lock)!!
        val back = KeptChat.open(sealed, chat.id, lock)!!
        assertTrue(sealed.length <= 1_000_000 && back.turns.size > 5 && back.turns.last() == turns.last() && back.cut)
        assertEquals(turns.map { it.u }, back.joined(chat).turns.map { it.u })
        assertFalse(chat.isMore(back))
    }
}
