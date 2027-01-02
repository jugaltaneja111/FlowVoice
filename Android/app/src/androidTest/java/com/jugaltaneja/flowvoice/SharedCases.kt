package com.jugaltaneja.flowvoice

import com.jugaltaneja.flowvoice.text.CleanReply
import com.jugaltaneja.flowvoice.text.DictionaryEntry
import com.jugaltaneja.flowvoice.text.EnglishLetters
import com.jugaltaneja.flowvoice.text.LocalCleanup
import com.jugaltaneja.flowvoice.text.Snippet
import com.jugaltaneja.flowvoice.text.ToneStyle
import com.jugaltaneja.flowvoice.text.Vocabulary
import com.jugaltaneja.flowvoice.text.Writing
import com.jugaltaneja.flowvoice.text.WritingMode
import org.json.JSONArray
import org.json.JSONObject

/** Compares this app's cleanup with the answers of the iPhone app's code (Android/Cases). Returns every difference. */
internal object SharedCases {
    private val dictionary = listOf(DictionaryEntry(term = "FlowVoice", spokenForms = listOf("flow voice")), DictionaryEntry(term = "Jugal", spokenForms = listOf("jugaal", "juggle")))
    private val snippets = listOf(Snippet(trigger = "my email", text = "hello.me@example.com"), Snippet(trigger = "my office address", text = "12, M.G. Road,\n  Pune um 411001"), Snippet(trigger = "office", text = "the office"), Snippet(trigger = "मेरा पता", text = "फ्लैट 4, पुणे।"))
    private val openings = listOf("Flow email ", "flow, WhatsApp, ", "flow professional: ", "Flow concise. ", "flow hinglish ", "flow verbatim ", "flow new line", "Flow, new paragraph. ", "flow bullet ")
    private val plain = Vocabulary(dictionary)
    private val rich = Vocabulary(dictionary, snippets)
    private val replies = listOf("", "I'm sorry, but I can't help with that.", "Please provide the text you'd like me to edit.", "Sure, here is a long list of things that you could do about it today and tomorrow and next week if you like that idea at all.", "OK")

    fun differences(answers: Sequence<String>): Pair<Int, List<String>> {
        val wrong = mutableListOf<String>()
        var count = 0
        for (line in answers) {
            if (line.isBlank()) continue
            val want = JSONObject(line)
            val said = want.getString("said")
            fun style(mode: WritingMode, tone: ToneStyle = ToneStyle.Casual, letters: Boolean = false) = Writing.local(said, mode, tone, letters, plain)
            val styles = ToneStyle.entries.map { style(WritingMode.Natural, it) } + style(WritingMode.Natural, letters = true) +
                listOf(WritingMode.Professional, WritingMode.Chat, WritingMode.Email, WritingMode.Concise, WritingMode.Hinglish, WritingMode.Verbatim).map { style(it) }
            val after = LocalCleanup.after(said, plain)
            fun check(what: String, got: Any, expected: Any) { count++; if (got != expected) wrong += "$what of \"$said\"\n  iPhone:  ${show(expected)}\n  Android: ${show(got)}" }
            val expected = want.getJSONArray("styles")
            styles.forEachIndexed { i, got -> check("style $i", got, expected.getString(i)) }
            check("after", after, want.getString("after"))
            check("letters", EnglishLetters.convert(said), want.getString("letters"))
            val short = want.getJSONArray("snippets")
            listOf(ToneStyle.Formal, ToneStyle.Casual, ToneStyle.VeryCasual).forEachIndexed { i, tone -> check("snippet $i", Writing.local(said, WritingMode.Natural, tone, false, rich), short.getString(i)) }
            check("snippet after", LocalCleanup.after(said, rich), short.getString(3))
            val commands = want.getJSONArray("commands")
            openings.forEachIndexed { i, opening -> check("command $opening", Writing.local(opening + said, WritingMode.Natural, ToneStyle.Casual, false, plain, commands = true), commands.getString(i)) }
            val edits: JSONArray = want.getJSONArray("edits")
            (replies + said + want.getString("after")).forEachIndexed { i, reply -> check("edit $i", CleanReply.isEdit(said, reply), edits.getBoolean(i)) }
        }
        return count to wrong
    }
    private fun show(value: Any) = value.toString().replace("\n", "⏎")
}
