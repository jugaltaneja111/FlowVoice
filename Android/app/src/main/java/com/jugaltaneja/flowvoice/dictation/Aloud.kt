package com.jugaltaneja.flowvoice.dictation

import android.content.Context
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import com.jugaltaneja.flowvoice.text.EnglishLetters
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import java.util.Locale

/** Reads a dictation aloud with the phone's own voice. */
class Aloud(private val context: Context) {
    private val now = MutableStateFlow<String?>(null)
    /** What is being read, by its id. */
    val reading: StateFlow<String?> = now
    private var voice: TextToSpeech? = null

    /** `failed` is called when the phone has no voice for it. */
    fun read(id: String, text: String, failed: (String) -> Unit) {
        stop()
        now.value = id
        lateinit var mine: TextToSpeech
        mine = TextToSpeech(context) { result -> context.mainExecutor.execute {
            if (voice !== mine) return@execute
            if (result != TextToSpeech.SUCCESS) { stop(); failed("This phone has no voice to read with."); return@execute }
            val wanted = if (EnglishLetters.hasHindiScript(text)) Locale.forLanguageTag("hi-IN") else Locale.getDefault()
            if (mine.setLanguage(wanted) < TextToSpeech.LANG_AVAILABLE) {
                if (wanted.language == "hi") { stop(); failed("This phone has no Hindi voice. You can add one in Android's text-to-speech settings."); return@execute }
                mine.setLanguage(Locale.ENGLISH)
            }
            mine.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                override fun onStart(part: String?) = Unit
                override fun onDone(part: String?) { if (part == "last") context.mainExecutor.execute { if (voice === mine) stop() } }
                @Deprecated("Android still calls it") override fun onError(part: String?) = onDone("last")
            })
            // Android reads only so much at a time.
            val parts = pieces(text, minOf(3_500, TextToSpeech.getMaxSpeechInputLength() - 1))
            parts.forEachIndexed { i, part -> mine.speak(part, TextToSpeech.QUEUE_ADD, null, if (i == parts.lastIndex) "last" else "$i") }
        } }
        voice = mine
    }

    fun stop() { voice?.run { stop(); shutdown() }; voice = null; now.value = null }

    internal fun pieces(text: String, most: Int): List<String> = buildList {
        var left = text.trim()
        while (left.length > most) {
            val at = (most downTo most / 2).firstOrNull { left[it - 1] in ".?!।\n" } ?: (most downTo most / 2).firstOrNull { left[it - 1] == ' ' } ?: most
            add(left.substring(0, at)); left = left.substring(at).trimStart()
        }
        add(left)
    }
}
