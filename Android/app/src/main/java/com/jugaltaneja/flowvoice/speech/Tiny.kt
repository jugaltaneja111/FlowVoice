package com.jugaltaneja.flowvoice.speech

import org.json.JSONArray
import java.io.ByteArrayOutputStream
import java.io.File

/** TinyASR's C API (src/main/cpp/tiny.c). A handle is used from one thread only. */
internal object TinyNative {
    init { System.loadLibrary("flowvoice") }
    @JvmStatic external fun load(asr: String, vad: String): Long
    @JvmStatic external fun unload(model: Long)
    @JvmStatic external fun open(model: Long, language: String, terms: ByteArray?): Long
    @JvmStatic external fun push(file: Long, pcm: FloatArray)
    @JvmStatic external fun end(file: Long)
    @JvmStatic external fun next(file: Long): ByteArray?
    @JvmStatic external fun close(file: Long)
    @JvmStatic external fun loadDetector(model: ByteArray, vad: ByteArray): Long
    @JvmStatic external fun unloadDetector(model: Long)
    @JvmStatic external fun detect(model: Long, pcm: FloatArray, candidates: String): ByteArray?
}

/** TinyASR: two small models, one for Hindi with English words in it and one for English, and a detector that picks between them. */
class Tiny(private val files: Map<String, File>) : Recognizer {
    private val models = HashMap<String, Long>()
    private val detector = TinyNative.loadDetector(files.getValue("tinylid.bin").readBytes(), files.getValue("silero_vad.onnx").readBytes())

    private fun model(language: String) = models.getOrPut(language) {
        TinyNative.load(files.getValue(if (language == "en") "en-ru-uk.tzf" else "hi-mr-ur.tzf").path, files.getValue("silero_vad.onnx").path)
    }

    override fun begin(language: String, terms: List<String>): Recognizer.Take = Live(language.take(2), terms)
    override fun close() { models.values.forEach(TinyNative::unload); models.clear(); TinyNative.unloadDetector(detector) }

    /** Reads each phrase at the long pause after it, so the text is nearly ready at the end and the language can change between phrases. */
    private inner class Live(private val fixed: String, terms: List<String>) : Recognizer.Take {
        private val words = terms.joinToString(" ").ifBlank { null }?.toByteArray()
        private val phrase = ByteArrayOutputStream()
        private val done = StringBuilder()
        private val pauses = Pauses()
        private var last = "hi"
        private var missed = false

        override fun feed(pcm: ByteArray) { phrase.write(pcm); if (pauses.ended(pcm)) next() }
        override fun finish(): String {
            next()
            if (done.isEmpty() && missed) throw Problem("TinyASR heard you but could not write it")
            return done.toString().trim()
        }
        override fun close() = Unit

        private fun next() {
            val pcm = Wav.floats(phrase.toByteArray())
            phrase.reset()
            if (pcm.isEmpty()) return
            val language = fixed.ifEmpty { detect(pcm) ?: return }
            last = language
            if (write(pcm, language)) return
            // Now and then it skips a phrase that has speech in it. Quiet on both sides usually brings the words back.
            val quiet = FloatArray(Wav.RATE / 2)
            if (pcm.size > 2 * Wav.RATE && !write(quiet + pcm + quiet, language) && detect(pcm) != null) missed = true
        }

        /** False when there were no words. */
        private fun write(pcm: FloatArray, language: String): Boolean {
            val before = done.length
            val file = TinyNative.open(model(language), language, words)
            try {
                TinyNative.push(file, pcm)
                TinyNative.end(file)
                while (true) {
                    val piece = JSONArray(String(TinyNative.next(file) ?: break))
                    for (i in 0 until piece.length()) {
                        val word = piece.getJSONObject(i)
                        if (done.isNotEmpty() && !word.optBoolean("join")) done.append(' ')
                        done.append(word.getString("text"))
                    }
                }
            } finally { TinyNative.close(file) }
            return done.length > before
        }

        /** Null when nobody spoke. The Hindi model also writes English, and the English one cannot write Hindi, so English has to be clear. */
        private fun detect(pcm: FloatArray): String? {
            val (language, sure) = String(TinyNative.detect(detector, pcm, "en,hi") ?: return null).split("=")
            return if (sure.toInt() >= 700) language else last
        }
    }
}
