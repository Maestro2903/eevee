package com.eevee.android.alone

import java.io.IOException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import okhttp3.OkHttpClient

class Mouth(private val keys: OwnKeys, private val client: OkHttpClient) {
    suspend fun sound(text: String, piece: suspend (ByteArray) -> Unit) {
        val request = (if (keys.speech == "elevenlabs") asking(
            "https://api.elevenlabs.io/v1/text-to-speech/${keys.voice}/stream?output_format=pcm_24000", "POST",
            mapOf("text" to text, "model_id" to "eleven_flash_v2_5").body(), mapOf("xi-api-key" to keys.speechKey),
        ) else asking(
            "https://api.deepgram.com/v1/speak?model=${keys.voice}&encoding=linear16&container=none&sample_rate=24000&mip_opt_out=true", "POST",
            mapOf("text" to text).body(), mapOf("Authorization" to "Token ${keys.speechKey}"),
        )) ?: throw Refusal(1, keys.speaks)
        try {
            client.open(request) { reply ->
                if (reply.code != 200) throw Refusal(reply.code, keys.speaks)
                val from = reply.body.source()
                var any = false
                while (true) {
                    val next = withContext(Dispatchers.IO) { from.request(PIECE); from.buffer.readByteArray(minOf(from.buffer.size, PIECE)) }
                    if (next.isEmpty()) break
                    any = true
                    piece(next)
                }
                if (!any) throw Refusal(502, keys.speaks)
            }
        } catch (_: IOException) {
            currentCoroutineContext().ensureActive()
            throw Refusal(0, keys.speaks)
        }
    }

    companion object {
        private const val PIECE = 4800L
        private val END = Regex("[.?!।\\n][\"”’)]?(\\s+|\\n)")
        private val BREAK = Regex("[,;:]\\s")

        fun sentences(text: StringBuilder, end: Boolean = false): List<String> {
            val out = mutableListOf<String>()
            while (true) {
                val cut = END.find(text) ?: (if (text.length > 220) BREAK.find(text) else null) ?: break
                text.substring(0, cut.range.last + 1).trim().takeIf(String::isNotEmpty)?.let { out += it }
                text.delete(0, cut.range.last + 1)
            }
            if (end) {
                text.toString().trim().takeIf(String::isNotEmpty)?.let { out += it }
                text.clear()
            }
            return out
        }
    }
}
