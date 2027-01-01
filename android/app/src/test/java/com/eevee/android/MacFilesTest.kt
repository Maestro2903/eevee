package com.eevee.android

import com.eevee.android.core.Kept
import com.eevee.android.core.MacFile
import com.eevee.android.core.MacFiles
import java.io.ByteArrayOutputStream
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runTest
import org.json.JSONObject
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class MacFilesTest {
    private val said = mutableListOf<JSONObject>()
    private var on = true
    private var may = true
    private fun piece(n: Int, data: ByteArray) = byteArrayOf((n shr 24).toByte(), (n shr 16).toByte(), (n shr 8).toByte(), n.toByte()) + data
    private fun file(name: String = "a.txt", size: Long = 0) = MacFile(name, "/Users/me/$name", MacFile.Kind.File, size, 5)
    private fun asks() = said.filter { it.has("file") }

    @Test fun piecesOfSeveralFilesAreKeptApart() = runTest(UnconfinedTestDispatcher()) {
        val files = MacFiles(backgroundScope, { on }, { may }, said::add)
        val one = async { files.picture(file("a"), 100) }
        val two = async { files.picture(file("b"), 100) }
        val (a, b) = asks().map { it.getInt("n") }
        files.came(piece(a, byteArrayOf(1, 2)))
        files.came(piece(b, byteArrayOf(9)))
        files.came(piece(a, byteArrayOf(3)))
        files.came(piece(77, byteArrayOf(5)))
        files.came(byteArrayOf(1))
        files.ended(JSONObject("""{"file":$b}"""))
        files.ended(JSONObject("""{"file":$a}"""))
        assertArrayEquals(byteArrayOf(1, 2, 3), one.await())
        assertArrayEquals(byteArrayOf(9), two.await())
    }

    @Test fun theMacHearsHowMuchArrivedSoItKeepsSending() = runTest(UnconfinedTestDispatcher()) {
        val files = MacFiles(backgroundScope, { on }, { may }, said::add)
        launch { runCatching { files.picture(file(), 100) } }
        assertEquals(0, said.first().getInt("got"))
        files.came(piece(1, ByteArray(40_000)))
        assertEquals(40_000, said.last().getInt("got"))
        files.came(piece(1, ByteArray(100)))
        assertEquals(40_000, said.last().getInt("got"))
        advanceTimeBy(100)
        assertEquals(40_100, said.last().getInt("got"))
        files.lost()
        launch { runCatching { files.picture(file(), 100) } }
        assertTrue("it counts from nothing on a new line", said.any { it.optInt("got", -1) == 0 && said.indexOf(it) > 3 })
        files.lost()
    }

    @Test fun whatIsNoLongerWantedIsStopped() = runTest(UnconfinedTestDispatcher()) {
        val files = MacFiles(backgroundScope, { on }, { may }, said::add)
        launch { files.picture(file(), 100) }.cancel()
        assertEquals("stop", asks().last().getString("file"))
        on = false
        assertTrue(runCatching { files.places() }.exceptionOrNull() is MacFiles.Problem)
    }

    @Test fun aFileGoesOnWhereTheLineDropped() = runTest(UnconfinedTestDispatcher()) {
        val whole = ByteArray(2_500_000) { (it % 251).toByte() }
        lateinit var files: MacFiles
        var drops = 1
        files = MacFiles(backgroundScope, { on }, { may }) { words ->
            said += words
            if (words.optString("file") == "part") backgroundScope.launch {
                kotlinx.coroutines.delay(1)
                val from = words.getLong("start").toInt()
                if (from > 0 && drops-- > 0) { files.lost(); return@launch }
                files.came(piece(words.getInt("n"), whole.copyOfRange(from, minOf(whole.size, from + words.getInt("count")))))
                files.ended(JSONObject().put("file", words.getInt("n")).put("size", whole.size))
            }
        }
        val out = ByteArrayOutputStream()
        files.bring(file(size = whole.size.toLong()), out)
        assertArrayEquals(whole, out.toByteArray())
    }

    @Test fun aProblemOnTheMacIsSaid() = runTest(UnconfinedTestDispatcher()) {
        val files = MacFiles(backgroundScope, { on }, { may }, said::add)
        val asked = async { runCatching { files.items("folder", "path" to "/x") } }
        files.ended(JSONObject("""{"file":1,"problem":"That place stays on your Mac."}"""))
        assertEquals("That place stays on your Mac.", asked.await().exceptionOrNull()!!.message)
        assertEquals(null, MacFile.of(JSONObject("""{"name":"x"}""")))
        assertEquals(MacFile.Kind.Film, MacFile.of(JSONObject("""{"name":"x","path":"/x","kind":"film","size":-5}"""))!!.kind)
    }

    @Test fun turningFilesOffEndsWhatWasAskedButNotWhatIsGiven() = runTest(UnconfinedTestDispatcher()) {
        val files = MacFiles(backgroundScope, { on }, { may }, said::add)
        val asked = async { runCatching { files.places() }.exceptionOrNull() as MacFiles.Problem }
        val given = async { runCatching { files.ask("put") }.exceptionOrNull() as MacFiles.Problem }
        may = false
        files.shut()
        assertFalse(asked.await().lost)
        assertTrue("it's sent again", given.await().lost)
        assertFalse((runCatching { files.places() }.exceptionOrNull() as MacFiles.Problem).lost)
    }

    @Test fun aLongNameInAnyScriptFitsAndKeepsItsEnding() {
        for (letter in listOf("ಕ", "中", "😀", "a", "é")) {
            val name = Kept.named(file(letter.repeat(200) + ".pdf"))
            assertTrue(name, name.toByteArray().size <= 180 && name.endsWith("$letter.pdf"))
        }
    }

    @Test fun aNameCanNeverLeaveItsFolder() {
        for ((name, safe) in listOf("../../evil" to "-..-evil", "a/b\\c" to "a-b-c", ".hidden" to "hidden", "\u0000" to "-", "..." to "From your Mac", "Über 1.pdf" to "Über 1.pdf")) assertEquals(safe, Kept.named(file(name)))
    }
}
