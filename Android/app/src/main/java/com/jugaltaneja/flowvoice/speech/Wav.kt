package com.jugaltaneja.flowvoice.speech

import java.nio.ByteBuffer
import java.nio.ByteOrder

/** All audio in the app is 16 kHz, one channel, 16 bits. */
object Wav {
    const val RATE = 16_000
    const val BYTES_PER_SECOND = RATE * 2

    fun header(size: Int): ByteArray = ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN).apply {
        put("RIFF".toByteArray()); putInt(36 + size); put("WAVEfmt ".toByteArray()); putInt(16)
        putShort(1); putShort(1); putInt(RATE); putInt(BYTES_PER_SECOND); putShort(2); putShort(16)
        put("data".toByteArray()); putInt(size)
    }.array()

    fun seconds(pcm: ByteArray) = pcm.size.toDouble() / BYTES_PER_SECOND

    fun floats(pcm: ByteArray, from: Int = 0, to: Int = pcm.size): FloatArray {
        val shorts = ByteBuffer.wrap(pcm, from, to - from).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer()
        return FloatArray(shorts.remaining()) { shorts.get(it) / 32768f }
    }
}
