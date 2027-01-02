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
    @JvmStatic external fun loadParagraphs(model: ByteArray): Long
    @JvmStatic external fun paragraphs(model: Long, words: ByteArray, language: String): ByteArray?
}

/** TinyASR: a small model for every few languages, and a detector that picks between the languages the person speaks. `file` finds a downloaded file, or says what is missing. */
class Tiny(private val file: (Model) -> Map<String, File>) : Recognizer {
    /** The two used last. Each takes about 120 MB of memory. */
    private val models = LinkedHashMap<String, Long>(4, .75f, true)
    private var detector = 0L

    private fun model(code: String): Long {
        val pack = Tongues.of(code)?.pack ?: throw Problem("TinyASR does not know this language")
        models[pack.id]?.let { return it }
        val files = file(ModelStore.model(pack))
        if (models.size > 1) models.entries.first().let { models.remove(it.key); TinyNative.unload(it.value) }
        return TinyNative.load(files.getValue(pack.id + ".tzf").path, files.getValue("silero_vad.onnx").path).also { models[pack.id] = it }
    }

    override fun begin(language: String, terms: List<String>): Recognizer.Take {
        val codes = language.split(',').filter { it.isNotEmpty() }
        if (codes.isEmpty()) throw Problem("Choose your languages in FlowVoice's settings")
        if (detector == 0L) {
            val files = file(ModelStore.model((Tongues.of(codes[0]) ?: throw Problem("TinyASR does not know this language")).pack))
            detector = TinyNative.loadDetector(files.getValue("tinylid.bin").readBytes(), files.getValue("silero_vad.onnx").readBytes())
        }
        return Live(codes, terms)
    }
    override fun close() { models.values.forEach(TinyNative::unload); models.clear(); if (detector != 0L) TinyNative.unloadDetector(detector); detector = 0L }

    /** Reads each phrase at the long pause after it, so the text is nearly ready at the end and the language can change between phrases. */
    private inner class Live(private val codes: List<String>, terms: List<String>) : Recognizer.Take {
        private val words = terms.joinToString(" ").ifBlank { null }?.toByteArray()
        private val phrase = ByteArrayOutputStream()
        private val done = StringBuilder()
        private val pauses = Pauses()
        private val choice = LanguageChoice(codes)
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
            val language = codes.singleOrNull() ?: detect(pcm)?.let { (code, sure) -> choice.pick(code, sure) } ?: return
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

        /** The likeliest language and how sure that is, in thousandths. Null when nobody spoke. */
        private fun detect(pcm: FloatArray): Pair<String, Int>? =
            TinyNative.detect(detector, pcm, codes.joinToString(","))?.let { String(it).split("=") }?.let { (code, sure) -> code to sure.toInt() }
    }
}

/** Which language a phrase is written in. A short phrase can sound like any language, so an unsure answer does not count for much. */
class LanguageChoice(private val codes: List<String>) {
    private var known: String? = null
    /** The Hindi and Marathi models also write English words, and the English one cannot write Hindi, so English has to be clear. */
    private val mixed = codes.firstOrNull { Tongues.base(it) == "hi" } ?: codes.firstOrNull { Tongues.base(it) == "mr" }

    fun pick(code: String, sure: Int): String {
        if (sure >= 700) known = code
        return known ?: if (code == "en" && mixed != null) mixed else code
    }
}
