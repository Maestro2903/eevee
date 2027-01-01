package com.eevee.android.core

import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.temporal.ChronoUnit
import java.util.UUID
import org.json.JSONArray
import org.json.JSONObject

fun JSONObject.text(key: String): String = (opt(key) as? String).orEmpty()
fun JSONObject.whole(key: String): Int? = (opt(key) as? Number)?.toInt()
fun JSONObject.objects(key: String): List<JSONObject> = optJSONArray(key).objects()
fun JSONObject.texts(key: String): List<String> = optJSONArray(key).texts()
fun JSONArray?.objects(): List<JSONObject> = this?.let { a -> (0 until a.length()).mapNotNull(a::optJSONObject) }.orEmpty()
fun JSONArray?.texts(): List<String> = this?.let { a -> (0 until a.length()).map { i -> a.opt(i).let { if (it == null || it == JSONObject.NULL) "" else it.toString() } } }.orEmpty()
fun web(address: String): String? = address.takeIf { Regex("https://[^\\s/@]+(/\\S*)?(\\?\\S*)?").matches(it) }

enum class Phase { Asleep, Listening, Thinking, Working, Speaking;
    companion object { fun of(name: String) = entries.firstOrNull { it.name.equals(name, ignoreCase = true) } }
}

data class Row(val what: What, val id: String = UUID.randomUUID().toString(), val sent: Sent = Sent.Yes, val old: Boolean = false) {
    enum class Sent { Yes, Going, Failed }
    sealed interface What
    data class Mine(val text: String, val given: List<Given> = emptyList()) : What
    data class Eevee(val text: String) : What
    data class Shows(val card: String) : What
    data class Failed(val text: String) : What
}

data class Given(val name: String, val path: String, val picture: Boolean) {
    val json: JSONObject get() = JSONObject().put("name", name).put("path", path).put("picture", picture)
    companion object {
        const val MOST = 8
        fun of(d: JSONObject) = Given(d.text("name"), d.text("path"), d.optBoolean("picture"))
        fun asks(text: String, given: List<Given>) = text.ifEmpty { if (given.isEmpty()) "" else if (given.all { it.picture }) "Look at this." else "Look at this file." }
    }
}

data class Talk(val id: Int, val title: String, val last: String, val started: Long, val pinned: Boolean, val uid: String? = null, val kept: Boolean = false) {
    companion object {
        fun of(d: JSONObject): Talk? {
            val id = d.whole("id") ?: return null
            return Talk(id, d.text("title").ifBlank { "Chat" }, d.text("last"), d.optDouble("started", 0.0).toLong(), d.optBoolean("pinned"), d.text("uid").ifEmpty { null })
        }

        fun joined(old: List<Talk>, newest: List<Talk>, more: Boolean): List<Talk> {
            val have = newest.map { it.id }.toSet()
            val at = old.indexOfFirst { it.id == newest.lastOrNull()?.id }
            if (!more || at < 0 || !old.take(at).all { it.id in have }) return newest
            return newest + old.drop(at + 1).filter { it.id !in have }
        }

        private val names = listOf("Pinned", "Today", "Yesterday", "Last 7 days", "Last 30 days", "Older")

        fun grouped(talks: List<Talk>, today: LocalDate = LocalDate.now(), zone: ZoneId = ZoneId.systemDefault()): List<Pair<String, List<Talk>>> {
            val groups = talks.groupBy { t ->
                val days = ChronoUnit.DAYS.between(Instant.ofEpochSecond(t.started).atZone(zone).toLocalDate(), today)
                when { t.pinned -> names[0]; days <= 0 -> names[1]; days == 1L -> names[2]; days < 7 -> names[3]; days < 30 -> names[4]; else -> names[5] }
            }
            return names.mapNotNull { n -> groups[n]?.let { n to it } }
        }
    }
}

data class Track(val title: String, val artist: String, val artwork: String?, val playing: Boolean, val position: Double, val duration: Double, val at: Long = System.currentTimeMillis()) {
    companion object {
        fun of(d: JSONObject?): Track? {
            val title = d?.text("title").orEmpty()
            if (title.isEmpty()) return null
            return Track(title, d!!.text("artist"), web(d.text("artwork")), d.optBoolean("playing"), d.optDouble("position", 0.0), d.optDouble("duration", 0.0))
        }
    }
}

data class Letter(val id: String, val from: String, val address: String, val subject: String, val text: String, val unread: Boolean) {
    companion object {
        fun of(d: JSONObject): Letter? = d.text("id").takeIf { it.isNotEmpty() }?.let { Letter(it, d.text("from"), d.text("address"), d.text("subject"), d.text("text"), d.optBoolean("unread")) }
    }
}

data class Model(val id: String, val name: String, val about: String, val room: Int? = null, val weighs: Boolean = weighs(id)) {
    companion object {
        val efforts = listOf("low" to "Low", "medium" to "Medium", "high" to "High")
        private val dated = Regex("claude-(?:[a-z]{1,20}-)?(\\d{1,2})(?:[-.](\\d{1,2}))?(?!\\d)")
        private val thinks = Regex("(?:^|/)(?:gpt-(?:[5-9]|\\d\\d)|o\\d|gpt-oss|gemini-(?:2\\.5|[3-9]|\\d\\d))")

        fun isOlder(id: String): Boolean {
            val (big, small) = dated.find(id)?.destructured ?: return false
            return big.toInt() < 4 || big.toInt() == 4 && (small.toIntOrNull() ?: 0) < 6
        }

        fun weighs(id: String) = if ("claude-" in id) !isOlder(id) else thinks.containsMatchIn(id)

        fun of(d: JSONObject): Model? = d.text("id").takeIf { it.isNotEmpty() }?.let { id ->
            Model(id, d.text("name").ifBlank { id }, d.text("about"), d.whole("room")?.takeIf { it > 0 }, if (d.has("weighs")) d.optBoolean("weighs") else weighs(id))
        }

        fun size(n: Int): String = if (n >= 950_000) "%.1f".format(java.util.Locale.ROOT, n / 1e6).removeSuffix(".0") + "M" else if (n >= 1000) "${Math.round(n / 1000.0)}K" else "$n"

        fun short(id: String): String {
            val parts = id.substringAfterLast('/').substringBefore(':').split('-', '_', ' ').filter { it.isNotEmpty() }.toMutableList()
            if (parts.size > 1 && parts[0].equals("claude", ignoreCase = true)) parts.removeAt(0)
            if (parts.lastOrNull()?.let { it.length == 8 && it.all(Char::isDigit) } == true) parts.removeAt(parts.lastIndex)
            val out = mutableListOf<String>()
            fun few(p: String) = p.length <= 2 && p.all(Char::isDigit)
            for (p in parts) {
                if (few(p) && out.lastOrNull()?.let(::few) == true) { out[out.lastIndex] = out.last() + "." + p; continue }
                out += if (p.lowercase() in setOf("gpt", "oss", "vl", "ai", "glm") || p.length > 1 && p.last() == 'b' && p.dropLast(1).all(Char::isDigit)) p.uppercase() else p.replaceFirstChar(Char::uppercase)
            }
            if (out.size > 1 && out[0] == "GPT" && out[1].first().isDigit()) out[0] = "GPT-" + out.removeAt(1)
            return out.joinToString(" ")
        }
    }
}

data class Company(val id: String, val name: String, val models: List<Model>, val failed: Boolean = false) {
    companion object {
        fun of(d: JSONObject): Company? = d.text("id").takeIf { it.isNotEmpty() }?.let { id -> Company(id, d.text("name").ifBlank { id }, d.objects("models").mapNotNull(Model::of).distinctBy { it.id }, d.optBoolean("failed")) }
    }
}

data class Chosen(
    val company: String = "", val model: String = "", val auto: Boolean = true, val effort: String = "low",
    val firstCompany: String = "", val firstModel: String = "", val firstRuns: String = "", val talk: Int? = null,
) {
    val isFirst get() = firstCompany.isEmpty() || company == firstCompany && (if (auto) firstModel.isEmpty() else model == firstModel)
    val label get() = Model.short(model) + if (effort != "low" && Model.weighs(model)) " " + Model.efforts.firstOrNull { it.first == effort }?.second.orEmpty() else ""
    val onNewPage get() = if (talk == null || firstCompany.isEmpty() || firstRuns.isEmpty()) this else copy(company = firstCompany, model = firstRuns, auto = firstModel.isEmpty(), talk = null)

    companion object {
        fun of(d: JSONObject): Chosen {
            val first = d.optJSONObject("default")
            val model = first?.text("model").orEmpty()
            return Chosen(d.text("service"), d.text("model"), d.optBoolean("auto"), d.text("effort").ifEmpty { "low" }, first?.text("service").orEmpty(), model, first?.text("runs").orEmpty().ifEmpty { model }, d.whole("talk"))
        }
    }
}
