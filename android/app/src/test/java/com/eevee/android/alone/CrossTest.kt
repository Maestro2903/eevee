package com.eevee.android.alone

import java.io.File
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test

class CrossTest {
    @Test fun whatPythonSealedOpensHereAndTheOtherWayRound() = running {
        val at = System.getenv("EEVEE_CROSS")?.let(::File)
        assumeTrue(at != null)
        val given = doc(File(at, "in.json").readText())!!
        val lock = Lock.of(given.text("lock"))!!
        val out = mutableMapOf<String, Any?>()
        val chat = KeptChat.open(given["chat"], given.text("uid"), lock)!!
        assertTrue(chat.turns.size == 2)
        out["chat"] = chat.copy(title = chat.title + "!", n = chat.n + 1).sealed(lock)
        out["chat_tag"] = lock.tag("chat")
        out["login_tag"] = lock.tag("login")
        for (name in listOf("plug-n", "routines")) out[name] = CloudLogins.seal(CloudLogins.open(given.text(name), name, lock)!!, lock)
        val one = OwnRoutines(this)
        one.now = { given.number("now")!! }
        out["taken"] = given.docs("docs").map { one.take(it) }
        File(at, "kotlin.json").writeText(out.json().toString())
    }
}
