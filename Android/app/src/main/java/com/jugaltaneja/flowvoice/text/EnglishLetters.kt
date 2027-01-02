package com.jugaltaneja.flowvoice.text

import java.io.InputStream
import java.text.Normalizer

/**
 * Writes Hindi script in English letters. Common words use spellings people type, English words heard in Hindi script get
 * their English spelling back, and anything else is spelled by sound. Kept the same as EnglishLetters.swift and Roman.cs.
 */
object EnglishLetters {
    private fun table(letters: String, sounds: List<String>) = letters.toList().zip(sounds).toMap()
    private val consonants = table("कखगघङचछजझञटठडढणतथदधनपफबभमयरलवशषसहळ",
        listOf("k", "kh", "g", "gh", "n", "ch", "chh", "j", "jh", "n", "t", "th", "d", "dh", "n", "t", "th", "d", "dh", "n", "p", "f", "b", "bh", "m", "y", "r", "l", "v", "sh", "sh", "s", "h", "l"))
    private val marks = table("ािीुूृेैोौॉॅ", listOf("a", "i", "i", "u", "u", "ri", "e", "ai", "o", "au", "o", "e"))
    private val vowels = table("अआइईउऊएऐओऔऋऑऍ", listOf("a", "aa", "i", "i", "u", "u", "e", "ai", "o", "au", "ri", "o", "a"))
    // Rough sound of a word, used only to look up English words.
    private val keys = table("कखगघङचछजझञटठडढणतथदधनपफबभमयरलवशषसहळािीुूेैोौॉॅआइईउऊएऐओऔऑऍंँृ", "kKgGncCjJnTTDDnttddnpfbBmyrlvSSshlaiiuueeoooeaiiuueeoooenn".map { it.toString() } + "ri")
    private val afterI = setOf("think", "am", "have", "don't", "like", "want", "will", "know", "love", "was", "can", "would", "could", "did", "feel", "mean", "guess", "just", "really", "hope", "need", "agree", "should", "had", "said")

    private fun inWord(c: Char) = c in '\u0900'..'\u0963' || c in '\u0970'..'\u097F' || c == '\u200C' || c == '\u200D'
    fun hasHindiScript(text: String) = text.any { it in '\u0900'..'\u097F' }

    fun convert(input: String): String {
        if (!hasHindiScript(input)) return input
        // Alternating pieces of Hindi words and everything between them.
        val pieces = mutableListOf<Pair<Boolean, StringBuilder>>()
        for (c in input) { if (pieces.lastOrNull()?.first == inWord(c)) pieces.last().second.append(c) else pieces += inWord(c) to StringBuilder().append(c) }
        val result = StringBuilder()
        var i = 0
        while (i < pieces.size) {
            val (isWord, text) = pieces[i]
            if (!isWord) { result.append(text); i++; continue }
            var latin = word(text.toString())
            // The same spelling is Hindi for "came" and English "I".
            if (text.toString() == "आई" && i + 2 < pieces.size && pieces[i + 1].second.all { it.isWhitespace() }) {
                val following = pieces[i + 2].second.toString()
                val next = if (following == "एम") "am" else word(following)
                if (next in afterI) { latin = "I"; if (next == "am") { latin = "I am"; i += 2 } }
            }
            result.append(latin)
            i++
        }
        return tidy(result.toString())
    }

    /** Hindi digits and full stops, single spaces after a sentence, and capital letters at the start of one. */
    private fun tidy(text: String): String {
        val out = StringBuilder()
        var spaces = 0
        // True where a sentence can start: at the beginning, on a new line, or after an end mark and a space.
        var start = true
        var ended = false
        fun flush() { if (spaces > 0) repeat(if (spaces >= 2 && ended) 1 else spaces) { out.append(' ') }; spaces = 0 }
        for (original in text) {
            var c = original
            if (c in '\u0966'..'\u096F') c = '0' + (c - '\u0966') else if (c == '\u0964' || c == '\u0965') c = '.'
            if (c == ' ') { spaces++; if (ended) start = true; continue }
            flush()
            if (c == '\n') { start = true; ended = false; out.append(c); continue }
            if (c.isWhitespace()) { if (ended) start = true; out.append(c); continue }
            if (start && c in 'a'..'z') c = c.uppercaseChar()
            start = false
            ended = c == '.' || c == '?' || c == '!'
            out.append(c)
        }
        flush()
        return out.toString()
    }

    internal fun word(value: String): String {
        val w = Normalizer.normalize(value.filter { it != '\u200C' && it != '\u200D' }, Normalizer.Form.NFC)
        WordTable.value('h', w)?.let { return it }
        val loose = w.filter { it != '\u093C' }.replace('\u0901', '\u0902')
        return WordTable.value('l', loose) ?: WordTable.value('h', loose) ?: WordTable.value('s', key(w)) ?: spell(w)
    }
    private fun key(w: String) = Normalizer.normalize(w, Normalizer.Form.NFD).mapNotNull { keys[it] }.joinToString("").replace("mp", "np").replace("mb", "nb")

    // Hindi leaves out many short "a" sounds in speech: करना is karna, not karana.
    private class Unit(val sound: String, var vowel: String?) { var tail = "" }
    private fun spell(w: String): String {
        val s = Normalizer.normalize(w, Normalizer.Form.NFD)
        val units = mutableListOf<Unit>()
        var i = 0
        while (i < s.length) {
            val c = s[i]
            val consonant = consonants[c]
            if (consonant != null) {
                var sound: String = consonant
                var vowel: String? = null
                if (s.getOrNull(i + 1) == '\u093C') { i++; sound = if (c == 'ज') "z" else if (c == 'क') "q" else sound }
                val next = s.getOrNull(i + 1)
                if (next == '\u094D') { vowel = ""; i++ } else if (next != null && marks[next] != null) { vowel = marks[next]; i++ }
                units += Unit(sound, vowel)
            } else if (vowels[c] != null) units += Unit("", vowels[c])
            else if ((c == '\u0902' || c == '\u0901') && units.isNotEmpty()) units.last().tail = "n"
            else if (c == '\u0903' && units.isNotEmpty()) units.last().tail = "h"
            i++
        }
        val n = units.size
        for (j in n - 1 downTo 0) {
            if (units[j].vowel != null) continue
            val silent = if (units[j].tail != "") false else if (j == n - 1) n > 1
                else j > 0 && units[j - 1].vowel != "" && units[j - 1].tail == "" && !units[j + 1].vowel.isNullOrEmpty() && units[j + 1].sound != ""
            units[j].vowel = if (silent) "" else "a"
        }
        return units.withIndex().joinToString("") { (j, u) ->
            val tail = if (u.tail == "n" && units.getOrNull(j + 1)?.sound?.firstOrNull() in listOf('p', 'b', 'm')) "m" else u.tail
            u.sound + (u.vowel ?: "") + tail
        }
    }
}

/** Looks words up in the sorted word file that the iPhone app uses (Words.tsv). */
object WordTable {
    /** Where the file is. Set when the app starts, and read when a word is first looked up. */
    @Volatile var source: (() -> InputStream)? = null
    private val file: ByteArray by lazy { source?.invoke()?.use { it.readBytes() } ?: ByteArray(0) }

    fun value(table: Char, word: String): String? {
        if (word.isEmpty()) return null
        val key = "$table$word\t".toByteArray()
        var low = 0
        var high = file.size
        while (low < high) {
            // Move back to the start of the line in the middle.
            var start = (low + high) / 2
            while (start > low && file[start - 1] != NEXT) start--
            var order = 0
            var i = 0
            while (i < key.size && order == 0) {
                order = (if (start + i < file.size) file[start + i].toInt() and 255 else 0) - (key[i].toInt() and 255)
                if (order == 0) i++
            }
            var end = start
            while (end < file.size && file[end] != NEXT) end++
            if (order == 0) return String(file, start + key.size, end - start - key.size)
            if (order < 0) low = end + 1 else high = start
        }
        return null
    }
    private const val NEXT: Byte = 10
}
