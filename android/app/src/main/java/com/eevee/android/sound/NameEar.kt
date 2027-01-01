package com.eevee.android.sound

import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.AudioRecordingConfiguration
import android.media.MediaRecorder
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import androidx.annotation.RequiresApi
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.eevee.android.Demo
import java.io.IOException
import java.util.Locale
import kotlin.concurrent.thread
import kotlin.math.abs

@RequiresApi(Build.VERSION_CODES.TIRAMISU)
class NameEar(private val context: Context, private val onCall: (WakeWord.Call, List<ByteArray>) -> Boolean) {
    class Hush {
        private var level = 200.0
        private var lasted = 0.0
        fun heard(peak: Int, secs: Double): Boolean {
            level += (peak - level) * minOf(1.0, secs * if (peak < level) 6.0 else 0.12)
            lasted = if (peak > minOf(1400.0, maxOf(260.0, level * 2))) lasted + secs else 0.0
            return lasted >= 0.03
        }
    }

    private class Session(val mic: AudioRecord) {
        @Volatile var on = true
        @Volatile var broke = false
        val began = SystemClock.elapsedRealtime()
        val last = ArrayDeque<ByteArray>()
    }

    private val main = Handler(Looper.getMainLooper())
    private var now: Session? = null
    private var ear: SpeechRecognizer? = null
    private var pipe: ParcelFileDescriptor? = null
    private var wants = false
    private var failures = 0
    private var others = false
    private val again = Runnable { if (wants && now == null && !others) begin() }
    private val audio = context.getSystemService(AudioManager::class.java)
    private val settle = Runnable { shared(audio.activeRecordingConfigurations) }
    private val recordings = object : AudioManager.AudioRecordingCallback() {
        override fun onRecordingConfigChanged(all: List<AudioRecordingConfiguration>) {
            main.removeCallbacks(settle)
            main.postDelayed(settle, 400)
        }
    }

    companion object {
        private const val KEEPS = 60
        private const val GIVES_UP = 6
        private const val HOTWORD = 1999
        private const val LASTS = Sound.PIECE / 2.0 / Sound.MIC
        private const val HOLDS = 12

        fun peak(sound: ByteArray): Int {
            var top = 0
            for (i in 0 until sound.size - 1 step 2) top = maxOf(top, abs((sound[i].toInt() and 0xff) or (sound[i + 1].toInt() shl 8)))
            return top
        }
        var lacks by mutableStateOf(false); private set
    }

    fun listen(yes: Boolean) {
        if (wants == yes) return
        wants = yes
        failures = 0
        main.removeCallbacks(again)
        main.removeCallbacks(settle)
        if (yes) {
            audio.registerAudioRecordingCallback(recordings, main)
            others = audio.activeRecordingConfigurations.any(::isTheirs)
            if (!others) begin()
        } else {
            audio.unregisterAudioRecordingCallback(recordings)
            end()
        }
    }

    private fun isTheirs(one: AudioRecordingConfiguration) = one.clientAudioSessionId != now?.mic?.audioSessionId && one.clientAudioSource != HOTWORD

    private fun shared(all: List<AudioRecordingConfiguration>) {
        if (!wants) return
        val theirs = all.any(::isTheirs)
        if (theirs == others) return
        others = theirs
        if (theirs) end() else { failures = 0; later() }
    }

    @SuppressLint("MissingPermission")
    private fun begin() {
        val least = AudioRecord.getMinBufferSize(Sound.MIC, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
        val mic = runCatching { AudioRecord(MediaRecorder.AudioSource.VOICE_RECOGNITION, Sound.MIC, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT, maxOf(least, Sound.PIECE * 4)) }.getOrNull()
        if (mic?.state != AudioRecord.STATE_INITIALIZED) { mic?.release(); failures += 1; return later() }
        val mine = Session(mic)
        now = mine
        try {
            val (from, to) = ParcelFileDescriptor.createPipe()
            pipe = from
            thread(name = "eevee name") { pour(mic, to, mine) }
            ear = SpeechRecognizer.createOnDeviceSpeechRecognizer(context).also {
                it.setRecognitionListener(Listener(mine))
                it.startListening(
                    speaks().putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
                        .putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 3).putExtra(RecognizerIntent.EXTRA_CALLING_PACKAGE, context.packageName)
                        .putStringArrayListExtra(RecognizerIntent.EXTRA_BIASING_STRINGS, arrayListOf("Eevee", "Hey Eevee", "Evie"))
                        .putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE, from).putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_SAMPLING_RATE, Sound.MIC)
                        .putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_CHANNEL_COUNT, 1).putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_ENCODING, AudioFormat.ENCODING_PCM_16BIT)
                        .putExtra(RecognizerIntent.EXTRA_SEGMENTED_SESSION, RecognizerIntent.EXTRA_AUDIO_SOURCE),
                )
            }
        } catch (_: IOException) { mic.release(); failures += 1; end(); later() } catch (_: RuntimeException) { failures += 1; end(); later() }
    }

    private fun fetch() = runCatching {
        val asks = SpeechRecognizer.createOnDeviceSpeechRecognizer(context)
        asks.triggerModelDownload(speaks())
        main.postDelayed({ asks.destroy() }, 60_000)
    }

    private fun speaks() = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
        .putExtra(RecognizerIntent.EXTRA_LANGUAGE, Locale.getDefault().takeIf { it.language == "en" }?.toLanguageTag() ?: "en-US")

    private fun pour(mic: AudioRecord, to: ParcelFileDescriptor, mine: Session) {
        try {
            ParcelFileDescriptor.AutoCloseOutputStream(to).use { out ->
                mic.startRecording()
                val stand = Demo.said(context)
                val hush = Hush()
                val held = ArrayDeque<ByteArray>()
                var quiet = 0.0
                while (mine.on) {
                    val piece = ByteArray(Sound.PIECE)
                    var at = 0
                    while (at < piece.size && mine.on) {
                        val got = mic.read(piece, at, piece.size - at)
                        if (got < 0) { mine.broke = true; return }
                        at += got
                    }
                    stand?.invoke(piece)
                    synchronized(mine.last) { mine.last += piece; if (mine.last.size > KEEPS) mine.last.removeFirst() }
                    if (hush.heard(peak(piece), LASTS)) quiet = 0.0 else quiet += LASTS
                    if (quiet >= 1.5) { held += piece; if (held.size > HOLDS) held.removeFirst() } else {
                        held.forEach(out::write)
                        held.clear()
                        out.write(piece)
                    }
                }
            }
        } catch (_: IOException) {} catch (_: IllegalStateException) { mine.broke = true } finally { mic.release() }
    }

    private fun end() {
        now?.let { it.on = false; runCatching { it.mic.stop() } }
        now = null
        ear?.let { runCatching { it.cancel() }; runCatching { it.destroy() } }
        ear = null
        runCatching { pipe?.close() }
        pipe = null
    }

    private fun later(after: Long = 350L shl failures.coerceAtMost(6)) {
        if (!wants || failures >= GIVES_UP) return
        main.removeCallbacks(again)
        main.postDelayed(again, after)
    }

    private fun heard(results: Bundle?, sure: Boolean, mine: Session) {
        if (now !== mine || !wants) return
        val all = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION).orEmpty().filter { it.isNotBlank() }
        if (all.isNotEmpty()) { failures = 0; lacks = false }
        val call = WakeWord.judge(all)
        if (call == WakeWord.Call.No || call == WakeWord.Call.Maybe && !sure) return
        val last = synchronized(mine.last) { mine.last.toList() }
        end()
        if (onCall(call, last)) later(3_000) else { failures += 1; later(3_000) }
    }

    private inner class Listener(private val mine: Session) : RecognitionListener {
        override fun onPartialResults(partial: Bundle?) = heard(partial, false, mine)
        override fun onSegmentResults(results: Bundle) = heard(results, true, mine)
        override fun onResults(results: Bundle?) { heard(results, true, mine); over(false) }
        override fun onEndOfSegmentedSession() = over(false)
        override fun onError(error: Int) {
            if (now !== mine) return
            if (error == SpeechRecognizer.ERROR_LANGUAGE_UNAVAILABLE || error == SpeechRecognizer.ERROR_LANGUAGE_NOT_SUPPORTED) {
                if (!lacks && error == SpeechRecognizer.ERROR_LANGUAGE_UNAVAILABLE) fetch()
                lacks = true
                if (error == SpeechRecognizer.ERROR_LANGUAGE_NOT_SUPPORTED) failures = GIVES_UP
                end()
                return later(60_000)
            }
            over(error != SpeechRecognizer.ERROR_NO_MATCH && error != SpeechRecognizer.ERROR_SPEECH_TIMEOUT)
        }

        private fun over(failed: Boolean) {
            if (now !== mine) return
            if (failed || mine.broke || SystemClock.elapsedRealtime() - mine.began < 1_000) failures += 1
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
