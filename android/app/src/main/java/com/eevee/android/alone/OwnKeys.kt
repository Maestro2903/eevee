package com.eevee.android.alone

import com.eevee.android.core.Pairing
import java.io.IOException
import java.net.URI
import okhttp3.OkHttpClient

data class OwnKeys(
    val mind: String, val key: String, val url: String, val model: String,
    val speech: String, val speechKey: String, val voice: String, val language: String, val prompt: String,
    val answers: Boolean, val callsYou: String, val vault: String?, val all: List<Other>,
) {
    data class Other(val id: String, val url: String, val models: List<String>, val key: String?)

    val isWhole get() = (speech == "mac" || speechKey.isNotEmpty()) && (key.isNotEmpty() || mind == "own")
    val thinks get() = NAMES[mind] ?: mind
    val speaks get() = NAMES[speech] ?: speech

    fun filled(box: Map<String, String>): OwnKeys? = copy(key = box[SLOTS[mind] ?: mind].orEmpty(), speechKey = box[speech].orEmpty()).takeIf { it.isWhole }

    fun thinking(company: String, id: String): OwnKeys? {
        if (company == mind && id.isNotEmpty()) return copy(model = id)
        val one = all.firstOrNull { it.id == company } ?: return null
        val model = id.ifEmpty { one.models.firstOrNull() ?: return null }
        return copy(mind = one.id, url = one.url, model = model, key = one.key.orEmpty())
    }

    fun said(): Doc = mapOf(
        "mind" to mind, "key" to key, "url" to url, "model" to model, "speech" to speech, "speech_key" to speechKey, "voice" to voice, "language" to language,
        "prompt" to prompt, "answers" to answers, "calls_you" to callsYou, "vault" to vault.orEmpty(),
        "all" to all.map { mapOf("id" to it.id, "url" to it.url, "models" to it.models, "key" to it.key.orEmpty()) },
    )

    override fun toString() = "OwnKeys($mind, $model, $speech)"

    companion object {
        val PLACES = mapOf(
            "claude" to "https://api.anthropic.com", "openrouter" to "https://openrouter.ai/api/v1", "openai" to "https://api.openai.com/v1", "gemini" to "https://generativelanguage.googleapis.com/v1beta/openai",
            "nvidia" to "https://integrate.api.nvidia.com/v1", "groq" to "https://api.groq.com/openai/v1", "opencode" to "https://opencode.ai/inference/openai/v1",
        )
        val NAMES = mapOf(
            "claude" to "Claude", "openrouter" to "OpenRouter", "openai" to "OpenAI", "gemini" to "Gemini", "nvidia" to "NVIDIA", "groq" to "Groq", "opencode" to "OpenCode", "own" to "your own AI",
            "mac" to "This phone", "deepgram" to "Deepgram", "elevenlabs" to "ElevenLabs",
        )
        val BILLING = mapOf(
            "claude" to "https://platform.claude.com/settings/billing", "openrouter" to "https://openrouter.ai/settings/credits", "chatgpt" to "https://chatgpt.com/settings/usage",
            "openai" to "https://platform.openai.com/settings/organization/billing", "gemini" to "https://aistudio.google.com/billing", "groq" to "https://console.groq.com/settings/billing",
            "opencode" to "https://opencode.ai/console", "deepgram" to "https://console.deepgram.com/project/default/billing", "elevenlabs" to "https://elevenlabs.io/app/subscription",
        )
        private val SLOTS = mapOf("claude" to "anthropic")
        private val VOICE = Regex("[A-Za-z0-9-]{3,60}")
        private val LANGUAGE = Regex("[a-z]{2}-[A-Z]{2}")

        private fun safe(text: String): String? {
            val own = runCatching { URI(text) }.getOrNull() ?: return null
            return text.trimEnd('/').takeIf { own.scheme == "https" && !own.host.isNullOrEmpty() && own.userInfo == null }
        }

        fun of(d: Doc): OwnKeys? {
            val mind = d.text("mind")
            val key = d.text("key")
            val lock = d.text("vault").takeIf(Lock::isLock)
            val url = if (mind == "own") safe(d.text("url")) ?: return null else PLACES[mind]?.takeIf { key.isNotEmpty() || lock != null } ?: return null
            val all = d.docs("all").mapNotNull { one ->
                val id = one.text("id")
                val there = PLACES[id] ?: if (id == "own") safe(one.text("url")) else null
                there?.let { Other(id, it, one.texts("models").filter(String::isNotEmpty), if (lock != null) null else one.text("key").ifEmpty { null }) }
            }.filter { lock != null || it.id == "own" || !it.key.isNullOrEmpty() }.distinctBy { it.id }
            val speech = d.text("speech")
            val speaks = speech == "mac" || speech in setOf("deepgram", "elevenlabs") && (d.text("speech_key").isNotEmpty() || lock != null) && VOICE.matches(d.text("voice"))
            if (d.text("model").isEmpty() || !speaks || !LANGUAGE.matches(d.text("language")) || (key + d.text("speech_key")).any { it !in '!'..'~' }) return null
            return OwnKeys(mind, key, url, d.text("model"), speech, d.text("speech_key"), d.text("voice"), d.text("language"), d.text("prompt"), d.yes("answers"), d.text("calls_you").cut(24), lock, all)
        }
    }
}

class CloudKeys(private val pairing: Pairing, private val lock: String, private val client: OkHttpClient = Straight.client) {
    suspend fun fetch(): Map<String, String> {
        val request = asking(pairing.url + "/keys/ai", headers = pairing.headers()) ?: throw Trouble("The relay’s address is wrong.")
        val said = try { client.within(20.0).ask(request) } catch (_: IOException) { throw Trouble("Your Cloudflare couldn’t be reached for the keys. Check your connection.") }
        val sealed = said.doc.text("sealed")
        if (said.status != 200 || sealed.isEmpty()) throw Trouble(said.doc.text("problem").ifEmpty { "Your Cloudflare couldn’t give the keys. Try again in a moment." })
        return open(sealed, lock) ?: throw Trouble("This phone can’t open the keys any more. Open Eevee on your Mac once, near this phone.")
    }

    companion object {
        fun open(sealed: String, lock: String): Map<String, String>? =
            Lock.of(lock)?.open(sealed, "eevee keys 1")?.let { doc(String(it)) }?.takeIf { d -> d.values.all { it is String } }?.mapValues { it.value as String }
    }
}
