package com.eevee.android.sound

import android.content.Context
import android.content.Intent
import android.media.AudioFormat
import android.os.Build
import android.os.Bundle
import android.os.ParcelFileDescriptor
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import androidx.annotation.ChecksSdkIntAtLeast
import androidx.annotation.RequiresApi
import com.eevee.android.alone.NearEar
import java.io.IOException
import java.io.OutputStream
import java.util.concurrent.LinkedBlockingQueue
import kotlin.concurrent.thread
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.withTimeoutOrNull

@ChecksSdkIntAtLeast(api = Build.VERSION_CODES.TIRAMISU)
fun hearsItself(context: Context) = Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU && SpeechRecognizer.isOnDeviceRecognitionAvailable(context)

@RequiresApi(Build.VERSION_CODES.TIRAMISU)
class PhoneEar(private val context: Context) : NearEar, RecognitionListener {
    private var ear: SpeechRecognizer? = null
    private var pipe: ParcelFileDescriptor? = null
    private val sounds = LinkedBlockingQueue<ByteArray>(2_000)
    private var words = ""
    private var told: (String) -> Unit = {}
    private var failed: () -> Unit = {}
    private val end = CompletableDeferred<Unit>()
    private var ending = false

    companion object {
        private val OVER = ByteArray(0)
    }

    override fun start(language: String, words: (String) -> Unit, failed: () -> Unit) {
        told = words
        this.failed = failed
        try {
            val (from, to) = ParcelFileDescriptor.createPipe()
            pipe = from
            thread(name = "eevee ear") { pour(ParcelFileDescriptor.AutoCloseOutputStream(to)) }
            ear = SpeechRecognizer.createOnDeviceSpeechRecognizer(context).also {
                it.setRecognitionListener(this)
                it.startListening(
                    Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                        .putExtra(RecognizerIntent.EXTRA_LANGUAGE, language).putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true).putExtra(RecognizerIntent.EXTRA_CALLING_PACKAGE, context.packageName)
                        .putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE, from).putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_SAMPLING_RATE, Sound.MIC)
                        .putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_CHANNEL_COUNT, 1).putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_ENCODING, AudioFormat.ENCODING_PCM_16BIT),
                )
            }
        } catch (_: IOException) { failed() } catch (_: RuntimeException) { failed() }
    }

    private fun pour(to: OutputStream) {
        try { to.use { while (true) { val one = sounds.take(); if (one === OVER) return; it.write(one) } } } catch (_: IOException) {}
    }

    override fun hear(sound: ByteArray) { sounds.offer(sound) }

    override suspend fun finish(within: Double): String {
        ending = true
        sounds.offer(OVER)
        try { withTimeoutOrNull((within * 1000).toLong()) { end.await() } } finally { cancel() }
        return words
    }

    override fun cancel() {
        ending = true
        sounds.clear()
        sounds.offer(OVER)
        ear?.destroy()
        ear = null
        runCatching { pipe?.close() }
        pipe = null
    }

    private fun heard(results: Bundle?) { results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull()?.trim()?.takeIf { it.isNotEmpty() }?.let { words = it } }

    override fun onPartialResults(partial: Bundle?) {
        heard(partial)
        if (!ending && words.isNotEmpty()) told(words)
    }

    override fun onResults(results: Bundle?) {
        heard(results)
        end.complete(Unit)
    }

    override fun onError(error: Int) {
        val quiet = error == SpeechRecognizer.ERROR_NO_MATCH || error == SpeechRecognizer.ERROR_SPEECH_TIMEOUT
        end.complete(Unit)
        if (!ending && !quiet) failed()
    }

    override fun onReadyForSpeech(about: Bundle?) {}
    override fun onBeginningOfSpeech() {}
    override fun onRmsChanged(loud: Float) {}
    override fun onBufferReceived(buffer: ByteArray?) {}
    override fun onEndOfSpeech() {}
    override fun onEvent(type: Int, about: Bundle?) {}
}
