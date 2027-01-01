package com.eevee.android.sound

import android.content.Context
import android.media.AudioAttributes
import android.speech.tts.TextToSpeech

internal class Reader(private val context: Context, private val about: AudioAttributes) {
    private var engine: TextToSpeech? = null
    private var ready = false
    private val waits = mutableListOf<String>()

    val speaks: Boolean get() = synchronized(this) { waits.isNotEmpty() || ready && engine?.isSpeaking == true }

    fun say(text: String) = synchronized(this) {
        if (text.isBlank()) return@synchronized
        if (ready) speak(text) else {
            waits += text
            if (engine == null) {
                var failed = false
                val made = TextToSpeech(context) { failed = it != TextToSpeech.SUCCESS; began(!failed) }
                if (!failed) engine = made
            }
        }
    }

    fun stop() = synchronized(this) {
        waits.clear()
        if (ready) engine?.stop()
    }

    private fun began(works: Boolean) = synchronized(this) {
        if (!works) {
            engine = null
            waits.clear()
            return@synchronized
        }
        ready = true
        engine?.setAudioAttributes(about)
        val all = waits.toList()
        waits.clear()
        all.forEach(::speak)
    }

    private fun speak(text: String) { engine?.speak(text, TextToSpeech.QUEUE_ADD, null, "eevee") }
}
