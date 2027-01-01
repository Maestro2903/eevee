package com.eevee.android.sound

import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.withTimeoutOrNull

class Dictation(private val context: Context) : RecognitionListener {
    var on by mutableStateOf(false); private set
    var words by mutableStateOf(""); private set
    @Volatile var level = 0f; private set
    var onProblem: (String) -> Unit = {}

    private var ear: SpeechRecognizer? = null
    private var sure = ""
    private var silences = 0
    private var here = true
    private var retried = false
    private var ending: CompletableDeferred<Unit>? = null

    companion object {
        fun works(context: Context) = SpeechRecognizer.isRecognitionAvailable(context) || SpeechRecognizer.isOnDeviceRecognitionAvailable(context)

        fun join(a: String, b: String) = if (a.isEmpty() || b.isEmpty()) a + b else if (a.last().isWhitespace() || b.first() in ",.!?;:") a + b else "$a $b"
    }

    fun start() {
        if (on) return
        words = ""
        sure = ""
        silences = 0
        retried = false
        here = SpeechRecognizer.isOnDeviceRecognitionAvailable(context)
        on = true
        listen()
    }

    private fun listen() {
        level = 0f
        if (ear == null) ear = (if (here) SpeechRecognizer.createOnDeviceSpeechRecognizer(context) else SpeechRecognizer.createSpeechRecognizer(context)).also { it.setRecognitionListener(this) }
        ear?.startListening(
            Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                .putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true).putExtra(RecognizerIntent.EXTRA_CALLING_PACKAGE, context.packageName)
                .putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_COMPLETE_SILENCE_LENGTH_MILLIS, 4_000L),
        )
    }

    suspend fun end(): String {
        if (!on) return words
        val last = CompletableDeferred<Unit>()
        ending = last
        ear?.stopListening()
        withTimeoutOrNull(1_500) { last.await() }
        stop()
        return words
    }

    fun stop() {
        on = false
        ending = null
        level = 0f
        ear?.destroy()
        ear = null
    }

    private fun heard(results: Bundle?) = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull()?.trim().orEmpty()

    override fun onPartialResults(partial: Bundle?) {
        val now = heard(partial)
        if (on && now.isNotEmpty()) words = join(sure, now)
    }

    override fun onResults(results: Bundle?) {
        if (!on) return
        val now = heard(results)
        sure = if (now.isEmpty()) words else join(sure, now)
        words = sure
        silences = if (now.isEmpty()) silences + 1 else 0
        next()
    }

    override fun onError(error: Int) {
        if (!on) return
        sure = words
        val quiet = error == SpeechRecognizer.ERROR_NO_MATCH || error == SpeechRecognizer.ERROR_SPEECH_TIMEOUT
        if (ending != null) { ending?.complete(Unit); return }
        if (quiet) { silences += 1; next(); return }
        if (error == SpeechRecognizer.ERROR_RECOGNIZER_BUSY && !retried) {
            retried = true
            ear?.destroy()
            ear = null
            Handler(Looper.getMainLooper()).postDelayed({ if (on && ear == null) listen() }, 500)
            return
        }
        if (here && SpeechRecognizer.isRecognitionAvailable(context)) {
            here = false
            ear?.destroy()
            ear = null
            listen()
            return
        }
        stop()
        onProblem(
            when (error) {
                SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> "Eevee can’t hear you. Allow the microphone for Eevee in your phone’s Settings."
                SpeechRecognizer.ERROR_NETWORK, SpeechRecognizer.ERROR_NETWORK_TIMEOUT -> "This phone needs the internet to write down what you say."
                else -> "This phone couldn’t write down what you said."
            },
        )
    }

    private fun next() { if (ending != null) ending?.complete(Unit) else if (silences >= 3) stop() else listen() }

    override fun onRmsChanged(loud: Float) { level = ((loud + 2f) / 12f).coerceIn(0f, 1f) }
    override fun onReadyForSpeech(about: Bundle?) {}
    override fun onBeginningOfSpeech() {}
    override fun onBufferReceived(buffer: ByteArray?) {}
    override fun onEndOfSpeech() { level = 0f }
    override fun onEvent(type: Int, about: Bundle?) {}
}
