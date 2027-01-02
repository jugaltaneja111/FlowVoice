package com.jugaltaneja.flowvoice.text

/** "Scratch that" as a dictation of its own takes back the last one. Within a dictation it works on the words before it (SelfCorrection). */
object Scratch {
    const val WORDS = "scratch that"
    /** How long after a dictation it counts, as in the Windows app. */
    const val TIME = 60_000L
    private val other = rx("[^\\p{L}\\p{N}]+")

    fun isAlone(heard: String) = heard.length < 40 && other.replace(EnglishLetters.convert(Fillers.hesitations(heard)), " ").trim().lowercase() == WORDS
}
