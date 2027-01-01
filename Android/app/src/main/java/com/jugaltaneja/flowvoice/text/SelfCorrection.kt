package com.jugaltaneja.flowvoice.text

/**
 * Resolves spoken self-corrections such as "at 5, actually 6pm".
 *
 * The marker words are also ordinary words ("I am sorry for the delay"), so a marker alone is never enough. Text is replaced
 * only when what follows clearly stands in for the words right before the marker, and never beyond the current sentence.
 * When in doubt, the dictation is left as spoken.
 */
internal object SelfCorrection {
    private enum class Slot { Number, Day }

    // Longest first, so "no wait" is read before "wait".
    private val markers = listOf("scratch that", "no wait", "wait no", "make that", "or rather", "i meant", "i mean", "correction", "actually", "rather", "sorry", "wait")
    /** Phrases that announce a correction when a pause precedes them. */
    private val explicit = setOf("no wait", "wait no", "make that", "or rather", "i meant")
    /** Everyday words that need a pause on both sides. */
    private val needsPauses = setOf("wait", "rather", "correction")
    private val takesName = setOf("no wait", "wait no", "make that", "or rather", "i meant", "i mean", "sorry")
    private val days = setOf("monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "today", "tomorrow", "tonight")
    private val numbers = setOf("one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve")
    private val units = setOf("am", "pm", "a.m", "p.m", "percent", "%", "rupees", "lakh", "lakhs", "crore", "crores", "thousand", "hundred", "minutes", "hours", "days")
    /** A replacement may be followed by one of these. Anything else means a new clause started. */
    private val connectors = setOf("and", "to", "for", "in", "at", "on", "by", "with", "from", "or", "so", "but", "because", "please", "instead")
    private val commandLeads = setOf("to", "please", "can", "could", "you", "we", "i", "don't", "just", "should", "let's", "not", "must")
    private val pattern = rx("(?i)(?<![\\p{L}\\p{N}'’])(?:" + markers.joinToString("|").replace(" ", ",?\\s+") + ")(?![\\p{L}\\p{N}'’])")
    private val dots = rx("\\.{2,}")
    private val finished = rx("(?<!\\.)[.!?।]$")
    private val sentence = rx("(?<!\\.)[.!?।]\\s+(?=\\S)|\\n+(?=\\S)")

    fun resolve(text: String): String {
        var working = dots.replace(text.replace("…", "..."), "...")
        for (i in 0 until 8) {
            val next = once(working)
            if (next == null || next == working) break
            working = next
        }
        return Tidy.collapse(working)
    }

    private fun once(text: String): String? {
        for (match in pattern.findAll(text).toList().asReversed()) {
            val marker = match.value.lowercase().replace(",", "").words().joinToString(" ")
            val left = text.substring(0, match.range.first).trim()
            val right = text.substring(match.range.last + 1).trim()
            (if (marker == "scratch that") scratch(left, right) else replace(marker, left, right))?.let { return it }
        }
        return null
    }

    private fun scratch(left: String, right: String): String? {
        if (left.words().lastOrNull()?.let(::bare) in commandLeads) return null
        val kept = split(left).first
        return listOf(kept, right.dropWhile { it.isMark() || it.isWhitespace() }).filter { it.isNotEmpty() }.joinToString(" ")
    }

    private fun replace(marker: String, left: String, right: String): String? {
        val pauseBefore = left.lastOrNull()?.let(::isPause) ?: false
        val pauseAfter = right.firstOrNull()?.let(::isPause) ?: false
        if (marker in needsPauses && !(pauseBefore && pauseAfter)) return null
        // A finished sentence before the marker is not being corrected.
        if (finished.containsMatchIn(left)) return null

        val (kept, current) = split(left)
        val scope = current.words().toMutableList()
        val following = right.dropWhile { isPause(it) || it.isWhitespace() }.words()
        if (scope.isEmpty() || following.isEmpty()) return null
        fun finish(replacement: List<String>, rest: List<String>) = (listOf(kept) + scope + replacement + rest).filter { it.isNotEmpty() }.joinToString(" ")

        // Same kind of value on both sides: "5 pm, actually 6 pm" or "Monday, sorry, Tuesday".
        slot(following[0])?.let { kind ->
            val length = slotLength(following)
            val start = scope.size - if (scope.size > 1 && bare(scope.last()) in units) 2 else 1
            if (slot(scope[start]) != kind || !endsClause(following, length)) return null
            while (scope.size > start) scope.removeAt(scope.size - 1)
            return finish(following.take(length), following.drop(length))
        }

        // One name for another: "John, sorry, Jane". The first word of a sentence is capitalised anyway.
        if (marker in takesName && scope.size > 1 && isName(scope.last()) && isName(following[0]) && endsClause(following, 1)) {
            scope.removeAt(scope.size - 1)
            return finish(following.take(1), following.drop(1))
        }

        if (marker !in explicit || !pauseBefore) return null
        val clause = (following.indexOfFirst { it.last() in ".,!?;:।" }.takeIf { it >= 0 } ?: (following.size - 1)) + 1
        // The speaker starts the sentence again: "send it to John, no wait, send it to Jane".
        if (clause >= 4) {
            val start = scope.indexOfLast { bare(it) == bare(following[0]) }
            if (start >= 0) { while (scope.size > start) scope.removeAt(scope.size - 1); return finish(following, emptyList()) }
        }
        if (clause <= 3 && scope.size > clause) {
            repeat(clause) { scope.removeAt(scope.size - 1) }
            return finish(following.take(clause), following.drop(clause))
        }
        return null
    }

    private fun slot(word: String): Slot? {
        val value = bare(word)
        if (value.firstOrNull()?.isNumber() == true || value in numbers) return Slot.Number
        if (value.length > 1 && value[0] in "₹$€£" && value.any { it.isNumber() }) return Slot.Number
        return if (value in days) Slot.Day else null
    }
    private fun slotLength(tokens: List<String>) = if (slot(tokens[0]) != Slot.Number || isPause(tokens[0].last()) || tokens.size < 2 || bare(tokens[1]) !in units) 1 else 2
    private fun endsClause(tokens: List<String>, length: Int) = length >= tokens.size || isPause(tokens[length - 1].last()) || bare(tokens[length]) in connectors
    private fun isName(word: String): Boolean {
        val value = word.trim { it.isMark() }
        return value.length > 1 && value[0].isUpperCase() && '\'' !in value && '’' !in value
    }
    private fun isPause(c: Char) = c in ".,;:!?—–-।"
    private fun bare(word: String) = word.lowercase().trim { it.isMark() }

    /** Splits off the sentence in progress. An ellipsis is a pause, not an ending. */
    private fun split(text: String): Pair<String, String> {
        val last = sentence.findAll(text).lastOrNull() ?: return "" to text
        return text.substring(0, last.range.last + 1).trim() to text.substring(last.range.last + 1)
    }
}
