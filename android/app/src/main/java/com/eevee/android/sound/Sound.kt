package com.eevee.android.sound

import android.annotation.SuppressLint
import android.content.Context
import android.media.AudioAttributes
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioFocusRequest
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.AudioTrack
import android.media.MediaRecorder
import android.media.audiofx.AcousticEchoCanceler
import android.os.Handler
import android.os.Looper
import android.os.Process
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.concurrent.thread
import kotlin.math.min
import kotlin.math.sqrt

interface Voice {
    val heard: Float
    val said: Float
    val speaksFor: Double
    var onMic: (ByteArray) -> Unit
    var onLost: () -> Unit
    fun start(hears: Boolean = true): Boolean
    fun stop()
    fun deafen(deaf: Boolean)
    fun play(sound: ByteArray)
    fun say(text: String)
    fun hush()
}

class Sound(context: Context) : Voice {
    private val manager = context.getSystemService(AudioManager::class.java)
    private val speech = Playback()
    private val reader = Reader(context, ABOUT)
    private val main = Handler(Looper.getMainLooper())
    private val devices = object : AudioDeviceCallback() {
        override fun onAudioDevicesAdded(added: Array<out AudioDeviceInfo>) = route()
        override fun onAudioDevicesRemoved(removed: Array<out AudioDeviceInfo>) = route()
    }
    private val focus = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
        .setAudioAttributes(ABOUT)
        .setOnAudioFocusChangeListener { if (it == AudioManager.AUDIOFOCUS_LOSS || it == AudioManager.AUDIOFOCUS_LOSS_TRANSIENT) onLost() }
        .build()

    private class Going { @Volatile var on = true; @Volatile var deaf = false }

    @Volatile private var going: Going? = null
    private var listens = false
    @Volatile override var heard = 0f
        private set
    override val said get() = speech.level
    override val speaksFor get() = if (going == null) 0.0 else maxOf(speech.left, if (reader.speaks) 0.5 else 0.0)
    override var onMic: (ByteArray) -> Unit = {}
    override var onLost: () -> Unit = {}

    @SuppressLint("MissingPermission")
    override fun start(hears: Boolean): Boolean {
        if (going != null) { if (listens || !hears) return true; stop() }
        if (manager.requestAudioFocus(focus) != AudioManager.AUDIOFOCUS_REQUEST_GRANTED) return false
        listens = hears
        if (!hears) {
            val now = Going()
            going = now
            thread(name = "eevee speaks") { speak(now) }
            return true
        }
        manager.mode = AudioManager.MODE_IN_COMMUNICATION
        val least = AudioRecord.getMinBufferSize(MIC, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
        val mic = runCatching { AudioRecord(MediaRecorder.AudioSource.VOICE_COMMUNICATION, MIC, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT, maxOf(least, PIECE * 4)) }.getOrNull()
        if (mic?.state != AudioRecord.STATE_INITIALIZED) {
            mic?.release()
            rest()
            return false
        }
        val now = Going()
        going = now
        route()
        manager.registerAudioDeviceCallback(devices, main)
        thread(name = "eevee hears") { hear(mic, now) }
        thread(name = "eevee speaks") { speak(now) }
        return true
    }

    private fun route() {
        if (going == null) return
        val all = manager.availableCommunicationDevices
        val best = WORN.firstNotNullOfOrNull { kind -> all.firstOrNull { it.type == kind } } ?: all.firstOrNull { it.type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER }
        if (best != null && best.id != manager.communicationDevice?.id) runCatching { manager.setCommunicationDevice(best) }
    }

    private fun hear(mic: AudioRecord, now: Going) {
        Process.setThreadPriority(Process.THREAD_PRIORITY_URGENT_AUDIO)
        val echo = runCatching { if (AcousticEchoCanceler.isAvailable()) AcousticEchoCanceler.create(mic.audioSessionId)?.apply { enabled = true } else null }.getOrNull()
        val piece = ByteArray(PIECE)
        try {
            mic.startRecording()
            while (now.on) {
                var at = 0
                while (at < PIECE && now.on) {
                    val got = mic.read(piece, at, PIECE - at)
                    if (got < 0) { if (now.on) onLost(); return }
                    at += got
                }
                if (!now.on) return
                if (now.deaf) {
                    heard = 0f
                    mic.stop()
                    while (now.on && now.deaf) Thread.sleep(40)
                    if (!now.on) return
                    mic.startRecording()
                    continue
                }
                heard += (loudness(piece) * 9 - heard).coerceIn(-1f, 1f) * 0.5f
                onMic(piece.copyOf())
            }
        } catch (_: IllegalStateException) {
            if (now.on) onLost()
        } finally {
            heard = 0f
            echo?.release()
            mic.release()
        }
    }

    private fun speak(now: Going) {
        Process.setThreadPriority(Process.THREAD_PRIORITY_URGENT_AUDIO)
        var out: AudioTrack? = null
        try {
            val least = AudioTrack.getMinBufferSize(Playback.RATE, AudioFormat.CHANNEL_OUT_MONO, AudioFormat.ENCODING_PCM_16BIT)
            out = AudioTrack.Builder().setAudioAttributes(if (listens) ABOUT else READS)
                .setAudioFormat(AudioFormat.Builder().setSampleRate(Playback.RATE).setChannelMask(AudioFormat.CHANNEL_OUT_MONO).setEncoding(AudioFormat.ENCODING_PCM_16BIT).build())
                .setBufferSizeInBytes(maxOf(least, Playback.FRAME * 2 * 6)).setTransferMode(AudioTrack.MODE_STREAM).build()
            val frame = ShortArray(Playback.FRAME)
            out.play()
            while (now.on) {
                speech.fill(frame)
                if (out.write(frame, 0, frame.size) < 0) {
                    if (now.on) onLost()
                    break
                }
            }
            out.pause()
            out.flush()
        } catch (_: RuntimeException) {
            if (now.on) onLost()
        } finally {
            out?.release()
        }
    }

    override fun play(sound: ByteArray) { if (going != null) speech.add(sound) }
    override fun say(text: String) { if (going != null) reader.say(text) }
    override fun hush() {
        speech.hush()
        reader.stop()
    }

    override fun deafen(deaf: Boolean) { going?.deaf = deaf }

    override fun stop() {
        going?.on = false
        going = null
        speech.clear()
        reader.stop()
        manager.unregisterAudioDeviceCallback(devices)
        rest()
    }

    private fun rest() {
        manager.clearCommunicationDevice()
        manager.mode = AudioManager.MODE_NORMAL
        manager.abandonAudioFocusRequest(focus)
    }

    companion object {
        const val MIC = 16_000
        const val PIECE = 1280
        private val ABOUT = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION).setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build()
        private val READS = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ASSISTANT).setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build()
        private val WORN = listOf(AudioDeviceInfo.TYPE_BLE_HEADSET, AudioDeviceInfo.TYPE_BLUETOOTH_SCO, AudioDeviceInfo.TYPE_HEARING_AID, AudioDeviceInfo.TYPE_WIRED_HEADSET, AudioDeviceInfo.TYPE_USB_HEADSET, AudioDeviceInfo.TYPE_WIRED_HEADPHONES, AudioDeviceInfo.TYPE_USB_DEVICE, AudioDeviceInfo.TYPE_BLE_SPEAKER)

        fun loudness(piece: ByteArray): Float {
            val all = ByteBuffer.wrap(piece).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer()
            var sum = 0.0
            val n = all.remaining()
            repeat(n) { val s = all.get() / 32768.0; sum += s * s }
            return if (n == 0) 0f else sqrt(sum / n).toFloat()
        }
    }
}

class Playback(cushion: Double = 0.18) {
    private val lock = Any()
    private val waits = ArrayDeque<ShortArray>()
    private var at = 0
    private var count = 0
    private var going = false
    private var ending = false
    private var gain = 0f
    private var last = 0f
    private var since = 0L
    private val enough = (cushion * RATE).toInt()

    @Volatile var level = 0f
        private set
    val left: Double get() = synchronized(lock) { count.toDouble() / RATE }

    fun add(sound: ByteArray) {
        if (sound.size < 2) return
        val piece = ShortArray(sound.size / 2)
        ByteBuffer.wrap(sound).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer().get(piece)
        synchronized(lock) {
            if (ending) drop()
            if (count == 0) since = System.nanoTime()
            waits += piece
            count += piece.size
        }
    }

    fun hush() = synchronized(lock) { if (!going) drop() else if (count > 0) ending = true }

    fun clear() = synchronized(lock) {
        drop()
        going = false
        gain = 0f
        last = 0f
        level = 0f
    }

    private fun drop() {
        waits.clear()
        at = 0
        count = 0
        ending = false
    }

    private fun next(): Float {
        val first = waits.first()
        val sample = first[at] / 32768f
        at += 1
        count -= 1
        if (at == first.size) {
            waits.removeFirst()
            at = 0
        }
        return sample
    }

    fun fill(frame: ShortArray) = synchronized(lock) {
        if (!going && count > 0 && !ending && (count >= enough || System.nanoTime() - since > 250_000_000)) going = true
        var sum = 0f
        for (i in frame.indices) {
            val out = if (going && count > 0) {
                val goal = if (ending || count <= EASE) 0f else 1f
                gain = if (goal > gain) min(1f, gain + 1f / EASE) else if (ending) maxOf(0f, gain - 1f / EASE) else min(gain, count / EASE.toFloat())
                last = next() * gain
                if (ending && gain == 0f || count == 0) {
                    drop()
                    going = false
                    gain = 0f
                }
                last
            } else {
                last *= 0.98f
                if (last < 0.0002f && last > -0.0002f) last = 0f
                last
            }
            sum += out * out
            frame[i] = (out * 32767f).toInt().coerceIn(-32768, 32767).toShort()
        }
        level += (min(1f, sqrt(sum / frame.size) * 6) - level) * 0.4f
    }

    companion object {
        const val RATE = 24_000
        const val FRAME = 240
        const val EASE = 120
    }
}
