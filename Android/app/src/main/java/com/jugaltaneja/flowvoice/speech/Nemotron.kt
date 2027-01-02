package com.jugaltaneja.flowvoice.speech

import com.k2fsa.sherpa.onnx.FeatureConfig
import com.k2fsa.sherpa.onnx.OnlineModelConfig
import com.k2fsa.sherpa.onnx.OnlineRecognizer
import com.k2fsa.sherpa.onnx.OnlineRecognizerConfig
import com.k2fsa.sherpa.onnx.OnlineStream
import com.k2fsa.sherpa.onnx.OnlineTransducerModelConfig
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.sqrt

/** Nemotron 3.5 on sherpa-onnx, with the settings of the Windows app (Windows/Inference.cs). */
class Nemotron(files: Map<String, File>) : Recognizer {
    private val engine = OnlineRecognizer(
        config = OnlineRecognizerConfig(
            featConfig = FeatureConfig(sampleRate = Wav.RATE, featureDim = 80),
            modelConfig = OnlineModelConfig(
                transducer = OnlineTransducerModelConfig(
                    encoder = files.getValue("encoder.int8.onnx").path,
                    decoder = files.getValue("decoder.int8.onnx").path,
                    joiner = files.getValue("joiner.int8.onnx").path,
                ),
                tokens = files.getValue("tokens.txt").path,
                numThreads = Cores.fast().coerceIn(2, 4),
            ),
            enableEndpoint = false,
        )
    )

    override fun begin(language: String, terms: List<String>): Recognizer.Take = Live(language)
    override fun close() = engine.release()

    /**
     * Listens while the person speaks. The model settles on one language as it listens and can lose words after a switch,
     * so it starts afresh at each long pause (Conversation.Phrases in the Windows app).
     */
    private inner class Live(private val language: String) : Recognizer.Take {
        private var stream: OnlineStream? = null
        private val phrase = ByteArrayOutputStream()
        private val done = StringBuilder()
        private val pauses = Pauses()

        override fun feed(pcm: ByteArray) {
            val s = stream ?: open(language).also { stream = it }
            phrase.write(pcm)
            s.acceptWaveform(Wav.floats(pcm), Wav.RATE)
            while (engine.isReady(s)) engine.decode(s)
            if (pauses.ended(pcm)) next()
        }

        override fun finish(): String { next(); return done.toString().trim() }

        private fun next() {
            val s = stream ?: return
            var text = close(s)
            stream = null
            // The model sometimes starts Hindi in Arabic script.
            if (text.any { it in '\u0600'..'\u06FF' }) {
                val again = open("hi-IN")
                again.acceptWaveform(Wav.floats(phrase.toByteArray()), Wav.RATE)
                close(again).let { if (it.isNotEmpty()) text = it }
            }
            phrase.reset()
            if (text.isNotEmpty()) done.append(text).append(' ')
        }

        // Silence around the sound lets the model settle on the first word and finish the last.
        private fun open(language: String) = engine.createStream().apply {
            setOption("language", language.ifEmpty { "auto" })
            acceptWaveform(FloatArray(Wav.RATE / 2), Wav.RATE)
        }

        private fun close(s: OnlineStream): String {
            s.acceptWaveform(FloatArray(2 * Wav.RATE), Wav.RATE)
            s.inputFinished()
            while (engine.isReady(s)) engine.decode(s)
            return engine.getResult(s).text.trim().also { s.release() }
        }

        override fun close() { stream?.release(); stream = null }
    }
}

/**
 * Finds long pauses while the sound arrives. Silence is judged against the nearby floor, so a quiet speaker is not
 * mistaken for a pause. Short dictations are split only at long gaps, because a break inside one thought costs more than it gains.
 */
internal class Pauses {
    private val recent = ArrayDeque<Double>()
    private val rest = ByteArrayOutputStream()
    private var total = 0
    private var phrase = 0
    private var quiet = 0

    /** True once, in the middle of a pause that is long enough. */
    fun ended(pcm: ByteArray): Boolean {
        rest.write(pcm)
        val bytes = rest.toByteArray()
        rest.reset()
        var ended = false
        var at = 0
        while (at + FRAME <= bytes.size) { if (frame(level(bytes, at))) ended = true; at += FRAME }
        rest.write(bytes, at, bytes.size - at)
        return ended
    }

    private fun frame(level: Double): Boolean {
        recent.addLast(level)
        if (recent.size > 5 * PER_SECOND) recent.removeFirst()
        total++; phrase++
        val near = recent.sorted()
        // Without a pause nearby the floor is speech itself, so also stay well below the loud moments.
        val floor = minOf(near[near.size / 20] * 3, near[near.size * 19 / 20] * .3)
        quiet = if (level < maxOf(7.0, floor)) quiet + 1 else 0
        val needed = (if (total > 30 * PER_SECOND) .6 else 1.5) * PER_SECOND
        if (quiet < needed || phrase - quiet < PER_SECOND) return false
        phrase = 0; quiet = 0
        return true
    }

    private fun level(pcm: ByteArray, from: Int): Double {
        val samples = ByteBuffer.wrap(pcm, from, FRAME).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer()
        var sum = 0.0
        for (i in 0 until FRAME / 2) { val v = samples.get(i).toDouble(); sum += v * v }
        return sqrt(sum / (FRAME / 2))
    }

    private companion object { const val FRAME = 960; const val PER_SECOND = 33 }
}

internal object Cores {
    /** How many cores are close to the fastest one. Mixing in slow ones makes speech slower. */
    fun fast(): Int {
        val speeds = (0 until Runtime.getRuntime().availableProcessors()).map { cpu ->
            runCatching { File("/sys/devices/system/cpu/cpu$cpu/cpu_capacity").readText().trim().toInt() }.getOrDefault(0)
        }
        val best = speeds.maxOrNull() ?: 0
        return if (best == 0) Runtime.getRuntime().availableProcessors() / 2 else speeds.count { it * 10 >= best * 7 }
    }
}
