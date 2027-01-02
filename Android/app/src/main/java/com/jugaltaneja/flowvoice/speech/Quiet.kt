package com.jugaltaneja.flowvoice.speech

import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.abs
import kotlin.math.sqrt
import kotlin.math.tanh

/**
 * Raises a whispered recording to the level of normal speech before it is recognised (QuietSpeech.swift). The whole
 * recording gets one gain, so pauses stay quieter than words.
 */
object Quiet {
    /** The loud moments of normal speech close to a phone. */
    private const val TARGET = .12f * 32_768
    private const val MOST = 60f
    /** Below this there is only the noise of the microphone. */
    private const val SILENCE = 8f
    private const val FRAME = 480

    internal fun gain(samples: ShortArray): Float {
        if (samples.size < FRAME) return 1f
        val levels = FloatArray(samples.size / FRAME) { f ->
            var energy = 0f
            for (i in f * FRAME until (f + 1) * FRAME) { val v = samples[i].toFloat(); energy += v * v }
            sqrt(energy / FRAME)
        }.apply { sort() }
        val level = levels[levels.size * 19 / 20]
        if (level <= SILENCE) return 1f
        val gain = minOf(MOST, TARGET / level)
        return if (gain > 1.4f) gain else 1f
    }

    /** The same recording when it is loud enough already. */
    fun louder(pcm: ByteArray): ByteArray {
        val samples = ShortArray(pcm.size / 2).also { ByteBuffer.wrap(pcm).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer().get(it) }
        val gain = gain(samples)
        if (gain <= 1f) return pcm
        val out = ByteBuffer.allocate(samples.size * 2).order(ByteOrder.LITTLE_ENDIAN)
        for (sample in samples) {
            val value = sample / 32_768f * gain
            // A cough or a tap is rounded off instead of cut off.
            val size = abs(value)
            val soft = if (size <= .7f) size else .7f + .29f * tanh((size - .7f) / .29f)
            out.putShort(((if (value < 0) -soft else soft) * 32_768).toInt().coerceIn(-32_767, 32_767).toShort())
        }
        return out.array()
    }
}
