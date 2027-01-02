package com.jugaltaneja.flowvoice.text

import java.util.UUID
import java.util.regex.Pattern

/*
 * This folder is the cleanup from Packages/FlowVoiceCore, rule for rule. Android's regular expressions and the iPhone's
 * are the same engine (ICU), so the patterns are copied as they are. Android/shared-cases holds what the Swift code
 * answers, and the checks compare this code with it, so a change on one side shows up on the other.
 */

enum class ToneStyle(val title: String, val note: String, val instruction: String) {
    Formal("Formal.", "Caps + Punctuation", "Style Formal.: Use sentence capitalization and full punctuation, including a trailing period. Expand contractions. Keep a professional, complete-sentence tone."),
    Casual("Casual", "Caps + Less punctuation", "Style Casual: Use sentence capitalization and light punctuation. Keep a conversational tone. Do not add a trailing period unless the speaker asked a question or used an exclamation."),
    VeryCasual("very casual", "no caps, no punctuation", "Style very casual: Use no capitalization and almost no punctuation. Keep question marks when the speaker asked a question. Write like a casual chat message."),
    Excited("Excited!", "Caps + Punctuation", "Style Excited!: Use sentence capitalization and full punctuation. Prefer exclamation marks when the speaker sounds enthusiastic. Keep the energy without adding new facts."),
}

enum class WritingMode(val title: String, val instruction: String) {
    Natural("Natural", "Follow the selected tone and context."),
    Professional("Professional", "Use clear, professional sentences and expand contractions."),
    Chat("WhatsApp", "Write a friendly, natural chat message. Avoid a formal greeting."),
    Email("Email", "Write a short email with a greeting and short paragraphs. Never invent a name or signature."),
    Concise("Concise", "Remove wordy introductions and redundancy. Retain every fact, date, amount and request."),
    Hinglish("Hinglish", "Keep mixed Hindi and English in Latin script. Preserve names and technical terms."),
    Verbatim("Verbatim", "Keep the speech recognizer’s text without cleanup."),
}

data class DictionaryEntry(
    val id: String = UUID.randomUUID().toString(), val term: String, val spokenForms: List<String> = emptyList(), val createdAt: Long = System.currentTimeMillis(),
) {
    val allForms: List<String> get() = (spokenForms + term).map { it.trim() }.filter { it.isNotEmpty() }
}

/** The person's own words: how names are spelt and the texts that stand behind short phrases. */
class Vocabulary(val dictionary: List<DictionaryEntry>, val snippets: List<Snippet> = emptyList())

// On a computer, where some of the checks run, Java needs to be told that letters are not only English ones.
private val everyScript = try { Pattern.compile("a", Pattern.UNICODE_CHARACTER_CLASS); Pattern.UNICODE_CHARACTER_CLASS } catch (e: IllegalArgumentException) { 0 }
internal fun rx(pattern: String): Regex = Pattern.compile(pattern, everyScript).toRegex()

internal fun Char.isMark() = when (Character.getType(this).toByte()) {
    Character.CONNECTOR_PUNCTUATION, Character.DASH_PUNCTUATION, Character.START_PUNCTUATION, Character.END_PUNCTUATION,
    Character.INITIAL_QUOTE_PUNCTUATION, Character.FINAL_QUOTE_PUNCTUATION, Character.OTHER_PUNCTUATION -> true
    else -> false
}
internal fun Char.isNumber() = when (Character.getType(this).toByte()) { Character.DECIMAL_DIGIT_NUMBER, Character.LETTER_NUMBER, Character.OTHER_NUMBER -> true; else -> false }
internal fun String.words() = split { it.isWhitespace() }
private inline fun String.split(at: (Char) -> Boolean): List<String> {
    val out = mutableListOf<String>()
    var start = -1
    for (i in indices) if (at(this[i])) { if (start >= 0) out += substring(start, i); start = -1 } else if (start < 0) start = i
    if (start >= 0) out += substring(start)
    return out
}

internal object Tidy {
    private val spaces = rx("[ \\t]+")
    private val lines = rx("\\n{3,}")

    fun collapse(text: String): String =
        spaces.replace(text, " ").replace("\r\n", "\n").replace('\r', '\n').split('\n').joinToString("\n") { it.trim() }.let { lines.replace(it, "\n\n") }.trim()

    fun sentenceCase(text: String): String {
        val result = StringBuilder(text.length)
        var capital = true
        var ended = false
        for (c in text) {
            if (c.isWhitespace()) {
                // Only a break after the mark ends a sentence, so 4.5 and example.com stay as they are.
                if (ended || c == '\n') capital = true
                ended = false
            } else if (c in ".!?") ended = true
            else if (c !in "\"'”’)") ended = false
            // A saved snippet held aside (KeptSnippets) starts the sentence as it was written.
            if (c in '\uE000'..'\uF8FF') capital = false
            if (capital && c.isLetter()) { result.append(c.toString().uppercase()); capital = false } else result.append(c)
        }
        return result.toString()
    }
}
