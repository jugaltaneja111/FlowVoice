package com.jugaltaneja.flowvoice.meeting

import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import com.jugaltaneja.flowvoice.speech.Problem
import com.jugaltaneja.flowvoice.speech.Wav
import java.io.Closeable
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.roundToInt
import kotlin.math.sin

/**
 * Writes a recording to a file as it happens. Every piece in the file stands on its own (AAC in ADTS frames), so whatever
 * was written before a crash or an empty battery can still be played and turned into text. About 22 MB an hour.
 */
internal class SoundWriter(file: File) : Closeable {
    private val out = FileOutputStream(file, true)
    private val codec: MediaCodec = try {
        MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC).apply {
            configure(MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, Wav.RATE, 1).apply {
                setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC)
                setInteger(MediaFormat.KEY_BIT_RATE, 48_000)
                setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 16_384)
            }, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            start()
        }
    } catch (e: Exception) { out.close(); throw Problem("This phone could not start recording") }
    private val info = MediaCodec.BufferInfo()
    private var written = 0L
    private var saved = 0L

    fun write(pcm: ByteArray, size: Int) {
        var from = 0
        while (from < size) {
            val at = codec.dequeueInputBuffer(100_000)
            if (at >= 0) {
                val buffer = codec.getInputBuffer(at)!!
                val n = minOf(size - from, buffer.capacity())
                buffer.clear(); buffer.put(pcm, from, n)
                codec.queueInputBuffer(at, 0, n, written * 1_000_000 / Wav.BYTES_PER_SECOND, 0)
                from += n; written += n
            }
            drain(0)
        }
        // At most ten seconds are lost if the phone dies.
        if (written - saved > 10 * Wav.BYTES_PER_SECOND) { saved = written; out.fd.sync() }
    }

    private fun drain(wait: Long): Boolean {
        while (true) {
            val at = codec.dequeueOutputBuffer(info, wait)
            if (at == MediaCodec.INFO_TRY_AGAIN_LATER) return false
            if (at < 0) continue
            if (info.size > 0 && info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG == 0) {
                val piece = ByteArray(info.size)
                codec.getOutputBuffer(at)!!.apply { position(info.offset) }.get(piece)
                out.write(header(piece.size)); out.write(piece)
            }
            codec.releaseOutputBuffer(at, false)
            if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) return true
        }
    }

    override fun close() {
        try {
            val at = codec.dequeueInputBuffer(500_000)
            if (at >= 0) { codec.queueInputBuffer(at, 0, 0, written * 1_000_000 / Wav.BYTES_PER_SECOND, MediaCodec.BUFFER_FLAG_END_OF_STREAM); repeat(10) { if (drain(100_000)) return } }
        } catch (e: IllegalStateException) { } finally {
            runCatching { codec.stop() }; codec.release()
            try { out.fd.sync() } catch (e: IOException) { }
            out.close()
        }
    }

    private companion object {
        /** AAC-LC, 16 kHz (index 8), one channel. */
        fun header(size: Int): ByteArray { val all = size + 7; return byteArrayOf(-1, 0xF1.toByte(), (1 shl 6 or (8 shl 2)).toByte(), (1 shl 6 or (all shr 11)).toByte(), (all shr 3).toByte(), (all and 7 shl 5 or 31).toByte(), 0xFC.toByte()) }
    }
}

/** Reads any recording or video the phone can play, a little at a time, as 16 kHz mono. */
internal class SoundReader(file: File, from: Double = 0.0) : Closeable {
    private val extractor = MediaExtractor()
    private val codec: MediaCodec
    private val info = MediaCodec.BufferInfo()
    private var resampler: Resampler? = null
    private var floats = false
    private var fed = false
    private var ended = false
    private var skip: Long
    /** In seconds, or 0 when the file does not say. */
    val length: Double

    init {
        try {
            extractor.setDataSource(file.path)
            val track = (0 until extractor.trackCount).firstOrNull { extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true } ?: throw Problem("There is no sound in this file")
            extractor.selectTrack(track)
            val format = extractor.getTrackFormat(track)
            length = if (format.containsKey(MediaFormat.KEY_DURATION)) format.getLong(MediaFormat.KEY_DURATION) / 1e6 else 0.0
            extractor.seekTo((from * 1e6).toLong(), MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
            // The place before the one asked for, in samples to leave out.
            skip = ((from - maxOf(0L, extractor.sampleTime) / 1e6) * Wav.RATE).toLong().coerceAtLeast(0)
            format.setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, maxOf(65_536, if (format.containsKey(MediaFormat.KEY_MAX_INPUT_SIZE)) format.getInteger(MediaFormat.KEY_MAX_INPUT_SIZE) else 0))
            codec = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME)!!)
            codec.configure(format, null, null, 0)
            codec.start()
        } catch (e: Problem) { extractor.release(); throw e } catch (e: Exception) { extractor.release(); throw Problem("This phone cannot open the recording") }
    }

    /** The next piece, or null at the end. */
    fun next(): ByteArray? {
        try {
            while (!ended) {
                if (!fed) {
                    val at = codec.dequeueInputBuffer(10_000)
                    if (at >= 0) {
                        val n = extractor.readSampleData(codec.getInputBuffer(at)!!, 0)
                        if (n < 0) { codec.queueInputBuffer(at, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM); fed = true }
                        else { codec.queueInputBuffer(at, 0, n, extractor.sampleTime, 0); extractor.advance() }
                    }
                }
                val at = codec.dequeueOutputBuffer(info, 10_000)
                if (at == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) { shape(codec.outputFormat); continue }
                if (at < 0) continue
                if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) ended = true
                val buffer = codec.getOutputBuffer(at)!!.order(ByteOrder.nativeOrder())
                buffer.position(info.offset); buffer.limit(info.offset + info.size)
                if (resampler == null) shape(codec.outputFormat)
                val pcm = resampler!!.take(buffer, floats)
                codec.releaseOutputBuffer(at, false)
                val drop = minOf(skip, pcm.size.toLong()).toInt()
                skip -= drop
                if (pcm.size > drop) return ByteBuffer.allocate((pcm.size - drop) * 2).order(ByteOrder.LITTLE_ENDIAN).also { b -> for (i in drop until pcm.size) b.putShort(pcm[i]) }.array()
            }
        } catch (e: IllegalStateException) { throw Problem("The recording could not be read to its end") }
        return null
    }

    private fun shape(format: MediaFormat) {
        floats = format.containsKey(MediaFormat.KEY_PCM_ENCODING) && format.getInteger(MediaFormat.KEY_PCM_ENCODING) == AudioFormat.ENCODING_PCM_FLOAT
        resampler = Resampler(format.getInteger(MediaFormat.KEY_SAMPLE_RATE), format.getInteger(MediaFormat.KEY_CHANNEL_COUNT))
    }

    override fun close() { runCatching { codec.stop() }; codec.release(); extractor.release() }
}

/** Mixes to one channel and changes the rate to 16 kHz, without the hiss that leaving out samples would add. */
internal class Resampler(rate: Int, private val channels: Int) {
    private val step = rate.toDouble() / Wav.RATE
    private val reach = (8 * maxOf(1.0, step)).toInt() + 1
    // The filter, worked out for 64 places between two samples.
    private val table = if (rate == Wav.RATE) null else Array(65) { phase ->
        val share = phase / 64.0
        val cut = minOf(1.0, 1 / step) * .92
        val w = DoubleArray(2 * reach) { i -> val x = i - reach + 1 - share; val window = .5 + .5 * cos(PI * x / reach); if (x <= -reach || x >= reach) 0.0 else window * cut * (if (x == 0.0) 1.0 else sin(PI * x * cut) / (PI * x * cut)) }
        val sum = w.sum()
        FloatArray(w.size) { (w[it] / sum).toFloat() }
    }
    private var held = FloatArray(reach - 1)
    private var at = (reach - 1).toDouble()

    fun take(buffer: ByteBuffer, floats: Boolean): ShortArray {
        val frames = buffer.remaining() / (if (floats) 4 else 2) / channels
        val mono = FloatArray(frames)
        if (floats) { val from = buffer.asFloatBuffer(); for (i in 0 until frames) { var sum = 0f; repeat(channels) { sum += from.get() }; mono[i] = sum / channels * 32768 } }
        else { val from = buffer.asShortBuffer(); for (i in 0 until frames) { var sum = 0; repeat(channels) { sum += from.get() }; mono[i] = sum.toFloat() / channels } }
        if (table == null) return ShortArray(frames) { mono[it].roundToInt().coerceIn(-32768, 32767).toShort() }
        val all = held + mono
        val out = ArrayList<Short>((frames / step).toInt() + 2)
        while (at + reach < all.size) {
            val base = floor(at).toInt()
            val weights = table[((at - base) * 64).roundToInt()]
            var sum = 0f
            for (i in weights.indices) sum += weights[i] * all[base - reach + 1 + i]
            out += sum.roundToInt().coerceIn(-32768, 32767).toShort()
            at += step
        }
        val keep = (floor(at).toInt() - reach + 1).coerceIn(0, all.size)
        held = all.copyOfRange(keep, all.size)
        at -= keep
        return out.toShortArray()
    }
}
