package com.eevee.android.core

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import java.io.File
import java.io.IOException
import java.security.MessageDigest
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.withContext
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONObject

data class Release(val version: String, val apk: String, val sha: String) {
    companion object {
        const val PLACE = "https://github.com/Maestro2903/eevee/releases/download/"
        private val TAG = Regex("v[0-9]{1,5}(\\.[0-9]{1,5}){1,3}")
        private val DIGEST = Regex("sha256:[0-9a-f]{64}")

        fun of(d: JSONObject): Release? {
            val tag = d.text("tag_name")
            if (d.optBoolean("draft") || d.optBoolean("prerelease") || !TAG.matches(tag)) return null
            val version = tag.drop(1)
            val name = "Eevee-$version-Android.apk"
            val file = d.objects("assets").firstOrNull { it.text("name") == name } ?: return null
            val (address, digest) = file.text("browser_download_url") to file.text("digest")
            return if (address == "$PLACE$tag/$name" && DIGEST.matches(digest)) Release(version, address, digest.drop(7)) else null
        }

        fun newer(a: String, b: String): Boolean {
            fun parts(v: String) = v.split('.').map { it.toIntOrNull() ?: 0 } + List(4) { 0 }
            return parts(a).take(4).zip(parts(b)).firstOrNull { (x, y) -> x != y }?.let { (x, y) -> x > y } == true
        }
    }
}

sealed interface Update {
    data object Resting : Update
    data object Checking : Update
    data object Newest : Update
    data class Found(val release: Release) : Update
    data class Getting(val version: String) : Update
    data class Failed(val why: String) : Update
}

class Updates(
    val version: String, private val folder: File, client: OkHttpClient, private val memory: Memory,
    private val clock: () -> Long = System::currentTimeMillis, private val put: suspend (File, Try) -> Unit,
) {
    interface Memory {
        var itself: Boolean
        fun read(name: String): String?
        fun write(name: String, value: String)
    }

    class Try(val version: String, val byUser: Boolean, val turn: Int, val free: () -> Boolean) { var sent = false }
    class Wrong(why: String) : Exception(why)
    enum class End { Done, Asks, Dropped, NoRoom, NotOurs, Broken }

    var state by mutableStateOf<Update>(Update.Resting); private set
    var onAsks: (String) -> Unit = {}
    private val web = client.newBuilder().followRedirects(true).followSslRedirects(false).readTimeout(60, TimeUnit.SECONDS).build()
    private val one = Mutex()
    private var going: Release? = null
    private var open: Release? = null
    private var turn = 0

    private fun since(name: String) = clock() - (memory.read(name)?.toLongOrNull() ?: 0)

    fun welcome(): String? {
        val before = memory.read("lastVersion")
        memory.write("lastVersion", version)
        if (before == version) return null
        folder.deleteRecursively()
        return if (before != null && Release.newer(version, before)) "Eevee was updated to $version." else null
    }

    suspend fun tick(unmetered: Boolean, free: () -> Boolean) {
        if (going != null) return
        if (state !is Update.Found && since("updateAsked") in 0..<HALF_A_DAY) return
        if (since("updateAsked") !in 0..<HALF_A_DAY) check()
        val found = (state as? Update.Found)?.release ?: return
        if (!memory.itself || !unmetered || memory.read("updateTried") == found.version && since("updateTriedAt") in 0..<2 * HALF_A_DAY) return
        install(false, free)
    }

    suspend fun check() {
        if (going != null || !one.tryLock()) return
        try {
            state = Update.Checking
            memory.write("updateAsked", clock().toString())
            state = withContext(Dispatchers.IO) {
                try {
                    web.newCall(Request.Builder().url(LATEST).header("Accept", "application/vnd.github+json").header("User-Agent", "Eevee").build()).execute().use { back ->
                        val said = back.peekBody(2_000_000).string()
                        val d = if (back.code == 200) runCatching { JSONObject(said) }.getOrNull() else null
                        when {
                            d == null -> Update.Failed(AWAY)
                            !Release.newer(d.text("tag_name").removePrefix("v"), version) -> Update.Newest
                            else -> Release.of(d)?.let { Update.Found(it) } ?: Update.Failed("The newest release isn’t complete yet. Eevee tries again later.")
                        }
                    }
                } catch (_: IOException) { Update.Failed(AWAY) }
            }
        } finally {
            if (state == Update.Checking) state = Update.Resting
            if (state is Update.Found) memory.write("updateAsked", (clock() - HALF_A_DAY + AN_HOUR).toString())
            one.unlock()
        }
    }

    suspend fun install(byUser: Boolean, free: () -> Boolean = { true }) {
        val release = (state as? Update.Found)?.release ?: return
        if (!one.tryLock()) return
        state = Update.Getting(release.version)
        going = release
        turn += 1
        val now = Try(release.version, byUser, turn, free)
        try {
            val file = fetch(release)
            if (!free()) return
            if (!byUser) { memory.write("updateTried", release.version); memory.write("updateTriedAt", clock().toString()) }
            put(file, now)
        } catch (e: Wrong) {
            going = null
            state = Update.Failed(e.message!!)
        } catch (_: IOException) {
            going = null
            state = Update.Failed("The update couldn’t be downloaded. Eevee tries again later.")
        } finally {
            if (!now.sent && going != null) { going = null; state = Update.Found(release) }
            one.unlock()
        }
    }

    fun ended(turn: Int, how: End, byUser: Boolean) {
        val release = going ?: open ?: return
        if (turn != this.turn || how == End.Done) return
        going = null
        open = release.takeIf { how == End.Asks && byUser }
        state = when (how) {
            End.NoRoom -> Update.Failed("There isn’t enough free space for the update.")
            End.NotOurs -> Update.Failed("The update isn’t signed by the people who made this copy, so it wasn’t used.")
            End.Broken -> Update.Failed("Android couldn’t install the update. Eevee tries again later.")
            else -> Update.Found(release)
        }
        if (how == End.Asks && !byUser) onAsks(release.version)
    }

    private suspend fun fetch(release: Release): File = withContext(Dispatchers.IO) {
        val file = File(folder, "Eevee-${release.version}.apk")
        if (file.exists() && sum(file) == release.sha) return@withContext file
        folder.deleteRecursively()
        if (!folder.mkdirs()) throw IOException()
        web.newCall(Request.Builder().url(release.apk).header("User-Agent", "Eevee").build()).execute().use { back ->
            if (back.code != 200) throw IOException()
            file.outputStream().use { to ->
                val (from, room) = back.body.byteStream() to ByteArray(1 shl 16)
                var all = 0L
                while (true) {
                    ensureActive()
                    val n = from.read(room)
                    if (n < 0) break
                    all += n
                    if (all > MOST) { file.delete(); throw Wrong("The update is too big, so it wasn’t used.") }
                    to.write(room, 0, n)
                }
            }
        }
        if (sum(file) != release.sha) { file.delete(); throw Wrong("The update was damaged on the way, so it wasn’t used.") }
        file
    }

    private fun sum(file: File): String {
        val digest = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { from ->
            val room = ByteArray(1 shl 16)
            while (true) { val n = from.read(room); if (n < 0) break; digest.update(room, 0, n) }
        }
        return digest.digest().joinToString("") { "%02x".format(it) }
    }

    companion object {
        const val LATEST = "https://api.github.com/repos/Maestro2903/eevee/releases/latest"
        const val HALF_A_DAY = 43_200_000L
        const val AN_HOUR = 3_600_000L
        private const val MOST = 300_000_000L
        private const val AWAY = "GitHub couldn’t be reached. Eevee tries again later."
    }
}
