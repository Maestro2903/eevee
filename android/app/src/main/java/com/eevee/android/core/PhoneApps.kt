package com.eevee.android.core

import android.Manifest
import android.app.SearchManager
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.net.Uri
import android.os.BatteryManager
import android.provider.AlarmClock
import android.provider.ContactsContract.CommonDataKinds.Phone
import android.provider.MediaStore
import com.eevee.android.alone.Tool
import kotlin.math.roundToInt
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONObject

class PhoneApps(private val context: Context, private val front: () -> Context?, private val allowed: suspend (String) -> Boolean) {
    class Problem(message: String) : Exception(message)
    data class Person(val name: String, val number: String)

    suspend fun does(e: JSONObject): JSONObject = try {
        val what = e.text("what").trim()
        val words = e.text("words").trim()
        when (e.text("action")) {
            "battery" -> battery()
            "flashlight" -> torch(!what.equals("off", ignoreCase = true))
            "timer" -> timer(e.optDouble("minutes", 0.0), what)
            "open_app" -> app(what)
            "music" -> music(what)
            "directions" -> {
                if (what.isEmpty()) throw Problem("Say where to.")
                start(Intent(Intent.ACTION_VIEW, Uri.parse("https://www.google.com/maps/dir/").buildUpon().appendQueryParameter("api", "1").appendQueryParameter("destination", what).build()), "No maps app opens that.")
                said("showing_directions_to" to what)
            }
            "call" -> person(what).let { start(Intent(Intent.ACTION_DIAL, Uri.fromParts("tel", it.number, null)), "This phone can’t call."); said("ready_for_them_to_press" to it.name) }
            "text" -> person(what).let { start(Intent(Intent.ACTION_SENDTO, Uri.fromParts("smsto", it.number, null)).putExtra("sms_body", words), "This phone has no app for texts."); said("ready_for_them_to_press" to it.name) }
            "whatsapp" -> person(what).let {
                val link = Uri.parse("https://wa.me/${it.number.filter(Char::isDigit)}").buildUpon().appendQueryParameter("text", words).build()
                start(Intent(Intent.ACTION_VIEW, link).setPackage("com.whatsapp"), "WhatsApp isn’t on this phone.")
                said("ready_for_them_to_press" to it.name)
            }
            else -> throw Problem("An Android phone can’t do that.")
        }
    } catch (e: Problem) { said("problem" to e.message) }

    private fun said(vararg all: Pair<String, Any?>) = JSONObject().also { d -> all.forEach { (k, v) -> d.put(k, v) } }

    private fun start(intent: Intent, failed: String) {
        val from = front() ?: throw Problem("Eevee isn’t in front on the phone, and only the app in front may open another. Ask them to open Eevee first.")
        try { from.startActivity(intent) } catch (_: ActivityNotFoundException) { throw Problem(failed) } catch (_: SecurityException) { throw Problem(failed) }
    }

    private fun battery(): JSONObject {
        val all = context.getSystemService(BatteryManager::class.java)
        val part = all.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY)
        if (part !in 0..100) throw Problem("The phone doesn’t say.")
        return said("percent" to part, "charging" to all.isCharging)
    }

    private fun torch(on: Boolean): JSONObject {
        val cameras = context.getSystemService(CameraManager::class.java)
        val lit = runCatching {
            val id = cameras.cameraIdList.firstOrNull { cameras.getCameraCharacteristics(it).get(CameraCharacteristics.FLASH_INFO_AVAILABLE) == true } ?: throw Problem("This phone has no flashlight.")
            cameras.setTorchMode(id, on)
        }
        if (lit.isFailure) throw lit.exceptionOrNull() as? Problem ?: Problem("The flashlight can’t be used now.")
        return said("flashlight" to if (on) "on" else "off")
    }

    private fun timer(minutes: Double, what: String): JSONObject {
        val seconds = (minutes * 60).takeIf { it.isFinite() }?.roundToInt() ?: 0
        if (seconds !in 1..86_400) throw Problem("Say how long, up to a day.")
        start(Intent(AlarmClock.ACTION_SET_TIMER).putExtra(AlarmClock.EXTRA_LENGTH, seconds).putExtra(AlarmClock.EXTRA_MESSAGE, what.take(80)).putExtra(AlarmClock.EXTRA_SKIP_UI, true), "This phone has no clock app that sets timers.")
        return said("timer_set_on_phone_for_minutes" to minutes)
    }

    private suspend fun app(what: String): JSONObject {
        val all = withContext(Dispatchers.IO) {
            val packages = context.packageManager
            packages.queryIntentActivities(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER), 0).map { it.loadLabel(packages).toString() to it.activityInfo.packageName }.filter { it.second != context.packageName }
        }
        val (name, place) = named(what, all)
        start(context.packageManager.getLaunchIntentForPackage(place) ?: throw Problem("$name can’t be opened."), "$name can’t be opened.")
        return said("opened" to name)
    }

    private fun music(what: String): JSONObject {
        if (what.isEmpty()) throw Problem("Say what to play.")
        if (SONG.matches(what)) start(Intent(Intent.ACTION_VIEW, Uri.parse(what)).setPackage(SPOTIFY), "Spotify isn’t on this phone.")
        else {
            val asks = Intent(MediaStore.INTENT_ACTION_MEDIA_PLAY_FROM_SEARCH).putExtra(MediaStore.EXTRA_MEDIA_FOCUS, "vnd.android.cursor.item/*").putExtra(SearchManager.QUERY, what)
            runCatching { start(Intent(asks).setPackage(SPOTIFY), "") }.recoverCatching { if (front() == null) throw it; start(asks, "This phone has no music app that Eevee can ask.") }.getOrThrow()
        }
        return said("asked_the_music_app_on_phone_for" to what)
    }

    private suspend fun person(who: String): Person {
        val digits = who.filter { it.isDigit() || it == '+' }
        if (digits.length >= 3 && who.none(Char::isLetter)) return Person(who, digits)
        if (who.isBlank()) throw Problem("Say who.")
        if (!allowed(Manifest.permission.READ_CONTACTS)) throw Problem("Eevee can’t see the contacts on the phone. It’s allowed in the phone’s Settings, under Apps, then Eevee. Or say the number.")
        val found = withContext(Dispatchers.IO) {
            val best = LinkedHashMap<Long, Triple<String, String, Int>>()
            val columns = arrayOf(Phone.CONTACT_ID, Phone.DISPLAY_NAME, Phone.NUMBER, Phone.TYPE, Phone.IS_SUPER_PRIMARY)
            runCatching {
                context.contentResolver.query(Uri.withAppendedPath(Phone.CONTENT_FILTER_URI, Uri.encode(who)), columns, null, null, null)?.use { c ->
                    while (c.moveToNext() && best.size < 50) {
                        val number = c.getString(2).orEmpty().filter { it.isDigit() || it == '+' }
                        if (number.isEmpty()) continue
                        val worth = if (c.getInt(4) != 0) 3 else when (c.getInt(3)) { Phone.TYPE_MOBILE -> 2; Phone.TYPE_MAIN -> 1; else -> 0 }
                        if (worth > (best[c.getLong(0)]?.third ?: -1)) best[c.getLong(0)] = Triple(c.getString(1).orEmpty(), number, worth)
                    }
                }
            }
            best.values.filter { named(who, it.first) }.map { Person(it.first, it.second) }
        }
        return choose(found, who)
    }

    companion object {
        val TOOL = Tool(
            "use_phone", "Do something with the apps on the Android phone in their hand. Calls and messages are only got ready, and they press the last button themselves. music asks the phone's music app to play it, which opens that app, so ask first if they didn't name an app.",
            mapOf(
                "action" to mapOf("type" to "string", "enum" to listOf("open_app", "music", "directions", "call", "text", "whatsapp", "timer", "battery", "flashlight")),
                "what" to mapOf("type" to "string", "description" to "The app, song, artist, place, person or name of the timer. For the flashlight, on or off."),
                "words" to mapOf("type" to "string", "description" to "The exact message, for text and whatsapp."), "minutes" to mapOf("type" to "number", "description" to "For a timer."),
            ), listOf("action"),
        )

        private const val SPOTIFY = "com.spotify.music"
        private val SONG = Regex("spotify:(track|album|playlist|artist):[A-Za-z0-9]{10,40}")
        private val APART = Regex("[^\\p{L}\\p{N}]+")

        private fun parts(text: String) = text.lowercase().split(APART).filter { it.isNotEmpty() }

        fun named(who: String, name: String) = parts(who).let { all -> all.isNotEmpty() && all.all { w -> parts(name).any { it.startsWith(w) } } }

        fun choose(found: List<Person>, who: String): Person {
            val exact = found.filter { it.name.equals(who.trim(), ignoreCase = true) }
            exact.singleOrNull()?.let { return it }
            if (exact.isEmpty()) found.singleOrNull()?.let { return it }
            throw Problem(if (found.isEmpty()) "Nobody called $who with a number is in the contacts." else "Several fit: ${(exact.ifEmpty { found }).take(5).joinToString { it.name }}. Ask which, or for the number.")
        }

        fun named(what: String, all: List<Pair<String, String>>): Pair<String, String> {
            val said = parts(what)
            if (said.isEmpty()) throw Problem("Say which app.")
            val names = all.map { parts(it.first) to it }
            val ways = listOf(said, if (said.size > 1 && said.last() == "app") said.dropLast(1) else said).distinct()
            val fits = ways.firstNotNullOfOrNull { w -> names.filter { it.first.joinToString("") == w.joinToString("") }.ifEmpty { null } } ?: ways.firstNotNullOfOrNull { w -> names.filter { " ${w.joinToString(" ")} " in " ${it.first.joinToString(" ")} " }.ifEmpty { null } }.orEmpty()
            if (fits.isEmpty()) throw Problem("$what isn’t on this phone.")
            return fits.map { it.second }.distinctBy { it.second }.singleOrNull() ?: throw Problem("Several fit: ${fits.take(5).joinToString { it.second.first }}. Ask which.")
        }
    }
}
