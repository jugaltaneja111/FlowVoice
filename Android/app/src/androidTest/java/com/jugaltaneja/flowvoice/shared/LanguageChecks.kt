package com.jugaltaneja.flowvoice

import com.jugaltaneja.flowvoice.data.SpokenLanguage
import com.jugaltaneja.flowvoice.speech.LanguageChoice
import com.jugaltaneja.flowvoice.speech.Tongues
import com.jugaltaneja.flowvoice.speech.listed
import com.jugaltaneja.flowvoice.text.Scratch

internal object LanguageChecks {
    private fun same(got: Any?, want: Any?, what: String) = check(got == want) { "$what\n  got  $got\n  want $want" }

    /** Three subjects, so three paragraphs. */
    const val LONG = "Good morning everyone. I wanted to share a quick update on the office move. We signed the lease on Monday and the keys will be handed over next week. The painters start on Wednesday and they need about four days to finish. " +
        "Please pack your desks by Friday evening and label every box with your name. On a different note, the audit season begins in February. We have twelve new files this year and two people are on leave. I would like each of you to send me your availability by Thursday. " +
        "Finally, the annual dinner is on the twentieth. Bring your family and let me know how many people will come so that I can book the tables."

    fun all() {
        same(listOf(Tongues.packs.size, Tongues.all.size, Tongues.all.map { it.code }.distinct().size, Tongues.packs.map { it.hash }.distinct().size), listOf(37, 73, 73, 37), "the language list")
        for (tongue in Tongues.all) check(Tongues.of(tongue.usual) === tongue && tongue.forms.all { Tongues.base(it.code) == tongue.code } && tongue.pack.size > 25_000_000 && tongue.pack.hash.length == 64) { "A language is not right: ${tongue.code}" }
        same(Tongues.of("mr")!!.pack.id, "hi-mr-ur", "Marathi comes with Hindi")
        same(Tongues.of("hi-Deva")?.title, "Hindi", "a way of writing belongs to its language")
        same(listOf("en-IN", "hi-IN", "zh-TW", "nn-NO", "zh-HK", "fil-PH", "sr-RS").map { Tongues.code(SpokenLanguage.of(it), emptyList()) }, listOf("en", "hi", "zh-Hant", "no-Nynorsk", "yue", null, "sr"), "names from the long list")
        same(Tongues.code(SpokenLanguage.of("hi-IN"), listOf("en", "hi-Deva")), "hi-Deva", "the chosen way of writing is used")
        same(listOf(listOf("A"), listOf("A", "B"), listOf("A", "B", "C")).map { it.listed() }, listOf("A", "A and B", "A, B and C"), "a list in words")

        fun heard(codes: String, vararg said: Pair<String, Int>) = LanguageChoice(codes.split(',')).let { choice -> said.map { (code, sure) -> choice.pick(code, sure) } }
        // Hindi and English behave as they did when they were the only two.
        same(heard("hi,en", "en" to 690, "en" to 700, "hi" to 300, "hi" to 900, "en" to 500), listOf("hi", "en", "en", "hi", "hi"), "English has to be clear beside Hindi")
        same(heard("en,mr", "en" to 400), listOf("mr"), "and beside Marathi")
        same(heard("en,fr,de", "de" to 400, "fr" to 800, "en" to 450), listOf("de", "fr", "fr"), "other languages")

        for (said in listOf("Scratch that.", "scratch that", "Scratch that...", "Um, scratch that!", "Scratch, that", "स्क्रैच दैट।")) check(Scratch.isAlone(said)) { "Not understood: $said" }
        for (said in listOf("", "Scratch", "Scratch that, see you on Friday", "Don't scratch that", "See you at five, scratch that", "Scratch that itch")) check(!Scratch.isAlone(said)) { "Taken for a command: $said" }
    }
}
