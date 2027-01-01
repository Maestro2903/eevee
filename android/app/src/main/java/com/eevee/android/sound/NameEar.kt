package com.eevee.android.sound

import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import androidx.annotation.RequiresApi
import com.eevee.android.Demo
import java.io.IOException
import java.util.Locale
import kotlin.concurrent.thread

@RequiresApi(Build.VERSION_CODES.TIRAMISU)
class NameEar(private val context: Context, private val onCall: (WakeWord.Call, List<ByteArray>) -> Unit) {
    private class Session { @Volatile var on = true; val last = ArrayDeque<ByteArray>() }

    private val main = Handler(Looper.getMainLooper())
    private var now: Session? = null
    private var ear: SpeechRecognizer? = null
    private var pipe: ParcelFileDescriptor? = null
    private var wants = false
    private var failures = 0
    private val again = Runnable { if (wants && now == null) begin() }

    companion object {
        private const val KEEPS = 60
        private const val GIVES_UP = 6
        fun works(context: Context) = PhoneEar.works(context)
    }

    fun listen(yes: Boolean) {
        if (wants == yes) return
        wants = yes
        failures = 0
        main.removeCallbacks(again)
        if (yes) begin() else end()
    }

    @SuppressLint("MissingPermission")
    private fun begin() {
        val least = AudioRecord.getMinBufferSize(Sound.MIC, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
        val mic = runCatching { AudioRecord(MediaRecorder.AudioSource.VOICE_RECOGNITION, Sound.MIC, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT, maxOf(least, Sound.PIECE * 4)) }.getOrNull()
        if (mic?.state != AudioRecord.STATE_INITIALIZED) { mic?.release(); return later() }
        val mine = Session()
        now = mine
        try {
            val (from, to) = ParcelFileDescriptor.createPipe()
            pipe = from
            thread(name = "eevee name") { pour(mic, to, mine) }
            ear = SpeechRecognizer.createOnDeviceSpeechRecognizer(context).also {
                it.setRecognitionListener(Listener(mine))
                it.startListening(
                    Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                        .putExtra(RecognizerIntent.EXTRA_LANGUAGE, Locale.getDefault().takeIf { l -> l.language == "en" }?.toLanguageTag() ?: "en-US").putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
                        .putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 3).putExtra(RecognizerIntent.EXTRA_CALLING_PACKAGE, context.packageName)
                        .putStringArrayListExtra(RecognizerIntent.EXTRA_BIASING_STRINGS, arrayListOf("Eevee", "Hey Eevee", "Evie"))
                        .putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE, from).putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_SAMPLING_RATE, Sound.MIC)
                        .putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_CHANNEL_COUNT, 1).putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_ENCODING, AudioFormat.ENCODING_PCM_16BIT)
                        .putExtra(RecognizerIntent.EXTRA_SEGMENTED_SESSION, RecognizerIntent.EXTRA_AUDIO_SOURCE),
                )
            }
        } catch (_: IOException) { mic.release(); end(); later() } catch (_: RuntimeException) { end(); later() }
    }

    private fun pour(mic: AudioRecord, to: ParcelFileDescriptor, mine: Session) {
        try {
            ParcelFileDescriptor.AutoCloseOutputStream(to).use { out ->
                mic.startRecording()
                val stand = Demo.said(context)
                while (mine.on) {
                    val piece = ByteArray(Sound.PIECE)
                    var at = 0
                    while (at < piece.size && mine.on) {
                        val got = mic.read(piece, at, piece.size - at)
                        if (got < 0) return
                        at += got
                    }
                    stand?.invoke(piece)
                    synchronized(mine.last) { mine.last += piece; if (mine.last.size > KEEPS) mine.last.removeFirst() }
                    out.write(piece)
                }
            }
        } catch (_: IOException) {} catch (_: IllegalStateException) {} finally { mic.release() }
    }

    private fun end() {
        now?.on = false
        now = null
        ear?.let { runCatching { it.cancel() }; runCatching { it.destroy() } }
        ear = null
        runCatching { pipe?.close() }
        pipe = null
    }

    private fun later() {
        if (!wants || failures >= GIVES_UP) return
        main.removeCallbacks(again)
        main.postDelayed(again, 350L shl failures.coerceAtMost(6))
    }

    private fun heard(results: Bundle?, sure: Boolean, mine: Session) {
        if (now !== mine || !wants) return
        val all = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION).orEmpty().filter { it.isNotBlank() }
        if (all.isNotEmpty()) failures = 0
        val call = WakeWord.judge(all)
        if (call == WakeWord.Call.No || call == WakeWord.Call.Maybe && !sure) return
        wants = false
        val last = synchronized(mine.last) { mine.last.toList() }
        end()
        onCall(call, last)
    }

    private inner class Listener(private val mine: Session) : RecognitionListener {
        override fun onPartialResults(partial: Bundle?) = heard(partial, false, mine)
        override fun onSegmentResults(results: Bundle) = heard(results, true, mine)
        override fun onResults(results: Bundle?) { heard(results, true, mine); over(false) }
        override fun onEndOfSegmentedSession() = over(false)
        override fun onError(error: Int) = over(error != SpeechRecognizer.ERROR_NO_MATCH && error != SpeechRecognizer.ERROR_SPEECH_TIMEOUT)

        private fun over(failed: Boolean) {
            if (now !== mine) return
            if (failed) failures += 1
            end()
            later()
        }

        override fun onReadyForSpeech(about: Bundle?) {}
        override fun onBeginningOfSpeech() {}
        override fun onRmsChanged(loud: Float) {}
        override fun onBufferReceived(buffer: ByteArray?) {}
        override fun onEndOfSpeech() {}
        override fun onEvent(type: Int, about: Bundle?) {}
    }
}
