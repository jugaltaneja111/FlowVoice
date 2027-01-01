package com.jugaltaneja.flowvoice.dictation

import android.annotation.SuppressLint
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import com.jugaltaneja.flowvoice.speech.Problem
import com.jugaltaneja.flowvoice.speech.Wav
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.abs
import kotlin.math.log10
import kotlin.math.sqrt

/**
 * Records until it is stopped. The sound stays in memory.
 *
 * Android lets an accessibility service use the microphone while another app is open, because the system itself keeps the
 * service running in the foreground (AccessibilityServiceConnection binds it with BIND_INCLUDE_CAPABILITIES since Android 11).
 * A separate foreground service could not be started from the button: Android forbids that for the microphone.
 */
class Microphone(
    private val onSound: (ByteArray) -> Unit,
    private val onLevel: (Float) -> Unit,
    private val onSilence: (Silence) -> Unit,
    private val onLimit: () -> Unit,
) {
    enum class Silence { None, Blocked, NoSound }

    private val sound = ByteArrayOutputStream()
    @Volatile private var running = true
    private lateinit var thread: Thread
    private lateinit var record: AudioRecord

    @SuppressLint("MissingPermission") // Checked by the caller, and reported below if it is taken away.
    fun start() {
        val least = AudioRecord.getMinBufferSize(Wav.RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
        record = try {
            AudioRecord(MediaRecorder.AudioSource.VOICE_RECOGNITION, Wav.RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT, maxOf(least, Wav.BYTES_PER_SECOND))
        } catch (e: SecurityException) { throw Problem("FlowVoice may not use the microphone. Allow it in the FlowVoice app") }
        if (record.state != AudioRecord.STATE_INITIALIZED) { record.release(); throw Problem("The microphone could not be started") }
        record.startRecording()
        if (record.recordingState != AudioRecord.RECORDSTATE_RECORDING) { record.release(); throw Problem("Another app is using the microphone") }
        thread = Thread(::listen, "FlowVoice microphone").apply { start() }
    }

    /** Everything recorded so far. Waits for the last piece. */
    fun stop(): ByteArray {
        running = false
        if (::thread.isInitialized) thread.join(1000)
        return synchronized(sound) { sound.toByteArray() }
    }

    private fun listen() {
        val piece = ByteArray(Wav.BYTES_PER_SECOND / 10)
        var loudest = 0
        var heard = 0
        var shown = Silence.None
        try {
            while (running) {
                val n = record.read(piece, 0, piece.size)
                if (n <= 0) break
                val copy = piece.copyOf(n - n % 2)
                val full = synchronized(sound) { sound.write(copy); sound.size() >= LIMIT }
                onSound(copy)
                val (peak, level) = measure(copy)
                onLevel(level)
                loudest = maxOf(loudest, peak)
                heard += n
                val now = when {
                    record.activeRecordingConfiguration?.isClientSilenced == true -> Silence.Blocked
                    // A working microphone is never perfectly silent, even in a quiet room.
                    loudest < 4 && heard > 3 * Wav.BYTES_PER_SECOND -> Silence.NoSound
                    else -> Silence.None
                }
                if (now != shown) { shown = now; onSilence(now) }
                if (full) { onLimit(); break }
            }
        } finally {
            runCatching { record.stop() }
            record.release()
        }
    }

    private fun measure(pcm: ByteArray): Pair<Int, Float> {
        val samples = ByteBuffer.wrap(pcm).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer()
        var peak = 0
        var sum = 0.0
        val count = samples.remaining()
        for (i in 0 until count) { val v = samples.get(i).toInt(); peak = maxOf(peak, abs(v)); sum += v.toDouble() * v }
        val loud = 20 * log10(sqrt(sum / maxOf(1, count)) / 32768 + 1e-6)
        return peak to ((loud + 55) / 45).coerceIn(0.0, 1.0).toFloat()
    }

    companion object {
        /** Ten minutes. */
        const val LIMIT = 600 * Wav.BYTES_PER_SECOND
    }
}
