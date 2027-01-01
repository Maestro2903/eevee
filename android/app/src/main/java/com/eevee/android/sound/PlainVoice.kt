package com.eevee.android.sound

import android.content.Context
import android.os.Bundle
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.Locale
import java.util.UUID
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

class PlainVoice(private val context: Context) {
    private var engine: CompletableDeferred<TextToSpeech?>? = null
    private val going = HashMap<String, CompletableDeferred<Boolean>>()

    private suspend fun made(): TextToSpeech? {
        engine?.let { return it.await() }
        val ready = CompletableDeferred<Boolean>()
        val end = CompletableDeferred<TextToSpeech?>()
        engine = end
        val new = TextToSpeech(context) { ready.complete(it == TextToSpeech.SUCCESS) }
        new.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
            override fun onStart(id: String?) {}
            override fun onDone(id: String?) { over(id, true) }
            @Deprecated("Deprecated in Java") override fun onError(id: String?) { over(id, false) }
            override fun onError(id: String?, code: Int) { over(id, false) }
            override fun onStop(id: String?, interrupted: Boolean) { over(id, false) }
        })
        val works = withTimeoutOrNull(8_000) { ready.await() } == true
        if (!works) {
            new.shutdown()
            engine = null
        }
        end.complete(new.takeIf { works })
        return new.takeIf { works }
    }

    private fun over(id: String?, well: Boolean) { synchronized(going) { going.remove(id) }?.complete(well) }

    @OptIn(ExperimentalCoroutinesApi::class)
    fun stop() { if (synchronized(going) { going.isNotEmpty() }) engine?.takeIf { it.isCompleted }?.getCompleted()?.stop() }

    fun sound(text: String, language: String): Flow<ByteArray> = flow {
        val engine = made() ?: return@flow
        runCatching { engine.setLanguage(Locale.forLanguageTag(language)) }
        val id = UUID.randomUUID().toString()
        val file = File(context.cacheDir, "said-$id.wav")
        val end = CompletableDeferred<Boolean>()
        synchronized(going) { going[id] = end }
        try {
            if (engine.synthesizeToFile(text.take(TextToSpeech.getMaxSpeechInputLength() - 1), Bundle(), file, id) != TextToSpeech.SUCCESS) return@flow
            if (withTimeoutOrNull(20_000) { end.await() } != true) return@flow
            val all = withContext(Dispatchers.IO) { unpacked(file.readBytes()) }
            for (at in all.indices step PIECE) emit(all.copyOfRange(at, minOf(at + PIECE, all.size)))
        } finally {
            synchronized(going) { going.remove(id) }
            file.delete()
        }
    }

    companion object {
        private const val PIECE = 4800

        fun unpacked(wav: ByteArray): ByteArray {
            if (wav.size < 44) return ByteArray(0)
            val data = ByteBuffer.wrap(wav).order(ByteOrder.LITTLE_ENDIAN)
            var at = 12
            var channels = 1
            var rate = Playback.RATE
            while (at + 8 <= wav.size) {
                val name = String(wav, at, 4, Charsets.US_ASCII)
                val size = data.getInt(at + 4)
                val from = at + 8
                if (name == "fmt " && from + 16 <= wav.size) {
                    channels = data.getShort(from + 2).toInt().coerceIn(1, 2)
                    rate = data.getInt(from + 4)
                    if (data.getShort(from + 14).toInt() != 16) return ByteArray(0)
                } else if (name == "data") return atRate(data, from, minOf(wav.size - from, if (size <= 0) Int.MAX_VALUE else size), channels, rate)
                if (size < 0) break
                at = from + size + (size and 1)
            }
            return ByteArray(0)
        }

        private fun atRate(data: ByteBuffer, from: Int, size: Int, channels: Int, rate: Int): ByteArray {
            val frames = size / 2 / channels
            if (frames < 2 || rate !in 4_000..192_000) return ByteArray(0)
            fun sample(i: Int) = (0 until channels).sumOf { data.getShort(from + (i * channels + it) * 2).toInt() } / channels
            val count = (frames.toLong() * Playback.RATE / rate).toInt()
            val out = ByteBuffer.allocate(count * 2).order(ByteOrder.LITTLE_ENDIAN)
            for (n in 0 until count) {
                val x = n.toDouble() * rate / Playback.RATE
                val i = x.toInt().coerceAtMost(frames - 2)
                val part = (x - i).coerceIn(0.0, 1.0)
                out.putShort((sample(i) * (1 - part) + sample(i + 1) * part).toInt().coerceIn(-32768, 32767).toShort())
            }
            return out.array()
        }
    }
}
