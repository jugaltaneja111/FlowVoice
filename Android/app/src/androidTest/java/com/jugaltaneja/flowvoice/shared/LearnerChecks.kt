package com.jugaltaneja.flowvoice

import com.jugaltaneja.flowvoice.text.Correction
import com.jugaltaneja.flowvoice.text.DictionaryEntry
import com.jugaltaneja.flowvoice.text.Learner

/** The cases of SpellingTests.swift and Learner.Check in the Windows app, and every answer of the Swift code to pairs of words (Android/Cases). */
internal object LearnerChecks {
    private fun same(got: Any?, want: Any?, what: String) = check(got == want) { "$what\n  got  $got\n  want $want" }
    private fun entries(text: String) = text.lines().filter { it.isNotEmpty() }.map { line -> line.split('=').let { DictionaryEntry(term = it[1], spokenForms = listOf(it[0])) } }
    private fun written(entries: List<DictionaryEntry>) = Learner.rules(entries).joinToString("\n") { it.spoken + "=" + it.term }
    private fun learn(text: String, fix: Learner.Fix, learned: Boolean = true): Pair<String, Learner.Lesson?> {
        val list = entries(text)
        val lesson = Learner.lesson(fix, Learner.rules(list)) { learned } ?: return text to null
        return written(Learner.apply(lesson, list)) to lesson
    }

    fun all() {
        for ((said, edited, expected) in listOf(
            Triple("Send it to nemotrun today.", "Send it to Nemotron today.", "nemotrun=Nemotron"), Triple("Open flow voice now", "Open FlowVoice now", "flow voice=FlowVoice"),
            Triple("Ask juggle tomorrow", "Ask Jugal tomorrow", "Jugal=Jugal"), Triple("Ask cloud to check", "Ask Claude to check", "Claude=Claude"), Triple("File the udin today", "File the UDIN today", "udin=UDIN"),
            Triple("नेचर अच्छा है", "nature अच्छा है", "नेचर=nature"), Triple("Tell me why now", "Tell me what now", ""), Triple("Open super base now", "Open Supabase now", "super base=Supabase"),
            Triple("We reconcile it", "We reconciled it", ""), Triple("Give it to us", "Give it to US", ""), Triple("Pay 1500 by 15 May", "Pay 1800 by 16 May", ""), Triple("Mujhe karna hai", "Mujhe karni hai", ""),
            Triple("The invoice is ready", "The invoices is ready", ""), Triple("Meet me at noon", "Meet me at noon sharp please", ""), Triple("Meet me at noon", "Totally different words here", ""), Triple("Call Ramesh", "Call Suresh", ""),
        )) same(Learner.fixes(said, "Hi. $said Bye", "Hi. $edited Bye").orEmpty().fold("") { dictionary, fix -> learn(dictionary, fix).first }, expected, said)
        same(Learner.fixes("ask nemotrun", "Dear all ask nemotrun", "Dear everyone ask nemotrun"), emptyList<Learner.Fix>(), "a change outside the dictation")

        val swap = Learner.Fix("nemotrun", "Nemotron")
        same(learn("nemotrun=Mine", swap, learned = false).first, "nemotrun=Mine", "an entry added by hand")
        val (changed, lesson) = learn("a=b\nnemotrun=Nemo", swap)
        same(changed, "a=b\nnemotrun=Nemotron", "a learned entry changes")
        same(written(Learner.apply(lesson!!.undone, entries(changed))), "a=b\nnemotrun=Nemo", "and back")
        val (forgot, back) = learn("a=b\nnemotrun=Nemotron", Learner.Fix("Nemotron", "nemotrun"))
        same(forgot, "a=b", "changing it back forgets it")
        same(written(Learner.apply(back!!.undone, entries(forgot))), "a=b\nnemotrun=Nemotron", "and undo brings it back")
        same(learn("Jugal=Jugal", Learner.Fix("juggle", "Jugal")).first, "Jugal=Jugal\njuggle=Jugal", "a second form")
        same(learn("Claude=Claude", Learner.Fix("cloud", "Claude")).first, "Claude=Claude", "an everyday word")

        fun play(dictated: String, vararg looks: Pair<Double, String>): List<Learner.Fix> { val s = Learner.Session(dictated); return looks.flatMap { s.look(it.second, it.first) } + s.end() }
        val said = "ask nemotrun today"
        val done = "ask Nemotron today"
        val half = "ask Nemo today"
        val none = emptyList<Learner.Fix>()
        same(play(said, 0.0 to said, 1.0 to half, 1.2 to done, 1.7 to done, 1.9 to ""), listOf(swap), "sent after the correction")
        same(play(said, 0.0 to said, 1.0 to half, 1.5 to half, 1.7 to done), none, "still typing at the end")
        same(play(said, 0.0 to said, 1.0 to done, 3.0 to done, 5.1 to done, 9.0 to done, 10.0 to ""), listOf(swap), "told once")
        same(play(said, 0.0 to "something else", 4.0 to "something else", 5.0 to said, 6.0 to done, 7.0 to done), none, "the text never appeared")
        val long = "Send the file to nemotrun today"
        val cut = "nd the file to nemotrun today"
        same(play(long, 0.0 to long, 1.0 to cut, 2.0 to cut, 9.0 to "to nemotrun"), none, "only the visible part moved")
        same(play(long, 0.0 to long, 1.0 to "Send the file to Nemotron today", 1.5 to "Send the file to Nemotron today", 2.0 to "nd the file to Nemotron"), listOf(swap), "moved after the correction")
        same(play(long, 0.0 to long, 1.0 to "file to nemotrun", 2.0 to "file to Nemotron", 2.6 to "file to Nemotron", 3.0 to ""), listOf(swap), "corrected while partly visible")
        same(Learner.visible("One. Two three", "wo three"), "three", "the visible end")
        same(Learner.visible("One. Two three", "Hi One. Two three "), "One. Two three", "all of it visible")

        same(Correction.of("Please call jugaal now.", "Please call Jugal now."), Correction("jugaal", "Jugal"), "a correction by hand")
        same(Correction.of("Call him", "Call him"), null, "no change")
        same(Correction.of("one two three four five six", "a b c d e f"), null, "a rewrite is not a correction")
    }

    /** Lines of `from, to, answer`. */
    fun differences(lines: Sequence<String>): Pair<Int, List<String>> {
        val rules = Learner.rules(listOf(DictionaryEntry(term = "FlowVoice", spokenForms = listOf("flow voice")), DictionaryEntry(term = "Jugal", spokenForms = listOf("jugaal", "juggle"))))
        var count = 0
        val wrong = lines.mapNotNull { line ->
            val (from, to, want) = line.split('\t')
            count++
            val got = Learner.lesson(Learner.Fix(from, to), rules) { it == "juggle" }?.let { it.message + "|" + it.phrase } ?: "-"
            if (got == want) null else "$from → $to\n  got  $got\n  want $want"
        }.toList()
        return count to wrong
    }
}
