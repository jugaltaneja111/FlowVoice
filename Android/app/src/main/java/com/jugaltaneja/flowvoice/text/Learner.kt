package com.jugaltaneja.flowvoice.text

/** Learns spellings from the small fixes made to dictated text. Nothing here stores the text. Kept the same as SpellingLearner.swift and Learner.cs. */
object Learner {
    data class Fix(val from: String, val to: String)
    /** One spoken form and how it is written. */
    data class Rule(val spoken: String, val term: String)
    /** A change to the dictionary. `before` is the entry it replaces, for undo. */
    data class Lesson(val phrase: String, val to: String, val forgotten: Boolean, val before: String?) {
        val message: String get() = if (forgotten) "Forgot $phrase → $to" else "Learned $to"
        /** The change that takes this one back. */
        val undone: Lesson get() = if (before != null) Lesson(phrase, before, false, if (forgotten) null else to) else Lesson(phrase, to, true, null)
    }

    // Words

    private fun common(word: String) = WordTable.value('e', word.lowercase()) == "1"
    private fun hindi(word: String) = EnglishLetters.hasHindiScript(word) || WordTable.value('r', word.lowercase()) != null
    private fun known(word: String) = WordTable.value('e', word.lowercase()) != null || hindi(word)
    private fun digit(c: Int) = Character.getType(c) == Character.DECIMAL_DIGIT_NUMBER.toInt()
    private fun number(c: Int) = digit(c) || Character.getType(c).let { it == Character.LETTER_NUMBER.toInt() || it == Character.OTHER_NUMBER.toInt() }
    private fun mark(c: Int) = Character.getType(c).let { it == Character.NON_SPACING_MARK.toInt() || it == Character.COMBINING_SPACING_MARK.toInt() || it == Character.ENCLOSING_MARK.toInt() }

    internal fun tokens(text: String): List<String> = buildString {
        for (c in text) when (c) { '\u200B', '\u2060', '\uFEFF', '\uFFFC' -> Unit; '\u00A0' -> append(' '); '\u2019' -> append('\''); else -> append(c) }
    }.words()
    private fun bare(token: String): String {
        val s = token.codePoints().toArray()
        var start = 0
        var end = s.size
        while (start < end && !Character.isLetter(s[start]) && !number(s[start])) start++
        while (end > start && s[end - 1].let { !Character.isLetter(it) && !number(it) && !mark(it) }) end--
        return String(s, start, end - start)
    }
    private fun find(text: List<String>, field: List<String>): Int? =
        if (text.isEmpty() || field.size < text.size) null else (field.size - text.size downTo 0).firstOrNull { field.subList(it, it + text.size) == text }

    // Comparing the field

    /** Words swapped inside the dictated part of the field. Null means the text was sent, cleared or rewritten. */
    internal fun fixes(dictated: String, before: String, after: String): List<Fix>? {
        val text = tokens(dictated)
        val old = tokens(before)
        val start = find(text, old) ?: return null
        val (kept, new) = window(old, tokens(after))
        // Only the part of the dictation that is visible both times can be compared.
        val first = maxOf(start, kept.first)
        val last = minOf(start + text.size, kept.last + 1)
        if (first >= last) return null
        return fixes(old.subList(kept.first, kept.last + 1), new, first - kept.first, last - kept.first)
    }

    /**
     * An app may show only part of a long text, and that part moves with the cursor. Finds the words that both looks have
     * in common, leaving out words cut off at an edge.
     */
    private fun window(old: List<String>, new: List<String>): Pair<IntRange, List<String>> {
        fun edge(old: List<String>, new: List<String>, cut: (String, String) -> Boolean): Pair<Int, Int> {
            val a = old.firstOrNull() ?: return 0 to 0
            val b = new.firstOrNull() ?: return 0 to 0
            if (a == b) return 0 to 0
            // The first word of one look inside the other. The word after it must match too, where there is one.
            fun place(list: List<String>, from: List<String>) = list.indices.firstOrNull { it > 0 && list[it] == from[0] && (it + 1 >= list.size || from.size < 2 || list[it + 1] == from[1]) }
            place(old, new)?.let { return it to 0 }
            place(new, old)?.let { return 0 to it }
            if (new.size > 1) {
                old.indices.firstOrNull { cut(old[it], b) && it + 1 < old.size && old[it + 1] == new[1] }?.let { return it + 1 to 1 }
                // The corrected word itself is at the edge.
                place(old, new.drop(1))?.let { return it - 1 to 0 }
            }
            return 0 to 0
        }
        val head = edge(old, new) { x, y -> x != y && x.endsWith(y) }
        val tail = edge(old.reversed(), new.reversed()) { x, y -> x != y && x.startsWith(y) }
        if (head.first + tail.first >= old.size || head.second + tail.second >= new.size) return old.indices to new
        return (head.first until old.size - tail.first) to new.subList(head.second, new.size - tail.second)
    }

    private fun fixes(a: List<String>, b: List<String>, start: Int, end: Int): List<Fix>? {
        var head = 0
        var tail = 0
        while (head < a.size && head < b.size && a[head] == b[head]) head++
        while (tail < a.size - head && tail < b.size - head && a[a.size - 1 - tail] == b[b.size - 1 - tail]) tail++
        val x = a.subList(head, a.size - tail).map(::bare)
        val y = b.subList(head, b.size - tail).map(::bare)
        val n = x.size
        val m = y.size
        if (n * m > 200_000) return null
        val shared = Array(n + 1) { IntArray(m + 1) }
        for (i in n - 1 downTo 0) for (j in m - 1 downTo 0) shared[i][j] = if (x[i] == y[j]) shared[i + 1][j + 1] + 1 else maxOf(shared[i + 1][j], shared[i][j + 1])
        val found = mutableListOf<Fix>()
        var changed = 0
        var i = 0
        var j = 0
        while (i < n || j < m) {
            if (i < n && j < m && x[i] == y[j]) { i++; j++; continue }
            val left = i
            val right = j
            while ((i < n || j < m) && !(i < n && j < m && x[i] == y[j])) if (j == m || i < n && shared[i + 1][j] >= shared[i][j + 1]) i++ else j++
            val first = head + left
            val last = head + i
            changed += maxOf(0, minOf(last, end) - maxOf(first, start))
            val from = x.subList(left, i).filter { it.isNotEmpty() }
            val to = y.subList(right, j).filter { it.isNotEmpty() }
            if (first < start || last > end || from.size !in 1..3 || to.size !in 1..3) continue
            if (from.size == to.size) from.zip(to).forEach { (f, t) -> if (f != t) found += Fix(f, t) } else found += Fix(from.joinToString(" "), to.joinToString(" "))
        }
        return if (changed > maxOf(2, (end - start) / 2)) null else found
    }

    // Deciding

    private enum class Kind { None, Term, Rule }
    private fun sound(s: String): List<Int> = s.split(' ').filter { it.isNotEmpty() }.joinToString("") { if (EnglishLetters.hasHindiScript(it)) EnglishLetters.word(it) else it }
        .lowercase().codePoints().toArray().filter { Character.isLetter(it) || digit(it) }
    private fun alike(a: List<Int>, b: List<Int>): Boolean {
        if (a.isEmpty() || b.isEmpty()) return false
        val row = IntArray(b.size + 1) { it }
        for (i in 1..a.size) {
            var diagonal = row[0]
            row[0] = i
            for (j in 1..b.size) {
                val next = minOf(minOf(row[j], row[j - 1]) + 1, diagonal + if (a[i - 1] == b[j - 1]) 0 else 1)
                diagonal = row[j]
                row[j] = next
            }
        }
        return row[b.size] <= .6 * maxOf(a.size, b.size)
    }

    private fun judge(fix: Fix): Kind {
        val (from, to) = fix
        val both = from + to
        if (both.any { it in "=\n\r␤@" } || "://" in both) return Kind.None
        if (from.length !in 2..50 || to.length !in 2..50) return Kind.None
        fun points(s: String) = s.codePoints().toArray()
        // A changed number is a changed fact.
        if (points(from).filter(::digit) != points(to).filter(::digit)) return Kind.None
        if (points(to).none(Character::isLetter) || points(from).none(Character::isLetter)) return Kind.None
        val heard = sound(from)
        val wanted = sound(to)
        val said = from.split(' ').filter { it.isNotEmpty() }
        val words = to.split(' ').filter { it.isNotEmpty() }
        if (from.lowercase() == to.lowercase()) {
            val capitals = to.drop(1).any { it.isUpperCase() }
            return if (!said.all(::known) || capitals && said.none(::common)) Kind.Rule else Kind.None
        }
        val s = 's'.code
        if (heard + s == wanted || wanted + s == heard || !alike(heard, wanted)) return Kind.None
        // The same word in English letters.
        if (!EnglishLetters.hasHindiScript(to) && EnglishLetters.hasHindiScript(from)) return Kind.Rule
        // Everyday words swapped for each other are edits, not misheard terms. So are two Hindi forms, like karna and karni.
        if (words.all(::common) && said.all(::known)) return Kind.None
        if (said.all(::hindi) && words.all(::hindi)) return Kind.None
        if (said.all(::known) && words.all(::known) && to.none { it.isUpperCase() }) return Kind.None
        // "flow voice" for FlowVoice is safe to replace. A single real word, like "juggle" for Jugal, may be meant next time.
        if (said.size > 1) return if (heard == wanted || !said.all(::common) || words.size < said.size && words.none(::known)) Kind.Rule else Kind.Term
        return if (known(from)) Kind.Term else Kind.Rule
    }

    private fun same(a: String, b: String) = a.equals(b, ignoreCase = true)

    /** The dictionary as spoken and written pairs. A word without spoken forms stands for itself. */
    fun rules(entries: List<DictionaryEntry>): List<Rule> = entries.flatMap { entry ->
        val term = entry.term.trim()
        val forms = entry.spokenForms.map { it.trim() }.filter { it.isNotEmpty() }
        if (term.isEmpty()) emptyList() else forms.ifEmpty { listOf(term) }.map { Rule(it, term) }
    }

    /** What to change in the dictionary, or null when there is nothing to learn. Entries added by hand are never changed. */
    fun lesson(fix: Fix, rules: List<Rule>, learned: (String) -> Boolean): Lesson? {
        // Changing a learned word back means it was learned wrongly.
        rules.firstOrNull { it.term == fix.from && same(it.spoken, fix.to) && it.spoken != it.term && learned(it.spoken) }?.let { return Lesson(it.spoken, it.term, true, it.term) }
        val kind = judge(fix)
        if (kind == Kind.None) return null
        if (kind == Kind.Term) {
            if (rules.none { it.term == fix.to }) return if (rules.any { same(it.spoken, fix.to) }) null else Lesson(fix.to, fix.to, false, null)
            // The same term corrected again: replace the word, unless it is an everyday one.
            if (fix.from.split(' ').filter { it.isNotEmpty() }.all(::common)) return null
        }
        val old = rules.firstOrNull { same(it.spoken, fix.from) }
        if (old != null && (!learned(fix.from) || old == Rule(fix.from, fix.to))) return null
        return Lesson(fix.from, fix.to, false, old?.term)
    }

    fun apply(lesson: Lesson, entries: List<DictionaryEntry>): List<DictionaryEntry> {
        val result = mutableListOf<DictionaryEntry>()
        for (entry in entries) {
            val forms = rules(listOf(entry)).map { it.spoken }
            val left = forms.filter { !same(it, lesson.phrase) }
            if (left.size == forms.size) result += entry else if (left.isNotEmpty()) result += entry.copy(spokenForms = left)
        }
        if (lesson.forgotten) return result
        val at = result.indexOfFirst { it.term == lesson.to }
        // A word with no spoken forms stands for itself. Keep it that way next to the new form.
        if (at >= 0) result[at] = result[at].copy(spokenForms = rules(listOf(result[at])).map { it.spoken } + lesson.phrase)
        else result += DictionaryEntry(term = lesson.to, spokenForms = listOf(lesson.phrase))
        return result
    }

    // Watching

    /** Decides when an edit is finished, from repeated looks at the text around the cursor. */
    class Session(private val dictated: String) {
        private var before: String? = null
        private var settled = ""
        private var current = ""
        private var since = 0.0
        private val told = HashSet<Fix>()
        var isOver = false
            private set

        fun look(field: String, seconds: Double): List<Fix> {
            if (isOver) return emptyList()
            val first = before
            if (first == null) {
                if (find(tokens(dictated), tokens(field)) != null) { before = field; current = field; settled = field; since = seconds } else if (seconds > 3) isOver = true
                return emptyList()
            }
            // The text was sent or cleared.
            if (tokens(field).isEmpty()) return end()
            val found = fixes(dictated, first, field) ?: return emptyList()
            if (field != current) { current = field; since = seconds; return emptyList() }
            if (seconds - since >= .4) settled = field
            return if (seconds - since >= 4) tell(found) else emptyList()
        }

        /** A word counts at the end only if it had stopped changing, so half-typed words are not learned. */
        fun end(): List<Fix> {
            if (isOver) return emptyList()
            isOver = true
            val first = before ?: return emptyList()
            val steady = fixes(dictated, first, settled) ?: return emptyList()
            val latest = fixes(dictated, first, current) ?: return emptyList()
            return tell(steady.filter { it in latest })
        }
        private fun tell(fixes: List<Fix>) = fixes.filter(told::add)
    }

    /** The end of a dictation that is still visible in the text before the cursor. */
    fun visible(dictated: String, before: String): String {
        val text = tokens(dictated)
        val seen = tokens(before)
        var count = 0
        while (count < text.size && count < seen.size && text[text.size - 1 - count] == seen[seen.size - 1 - count]) count++
        return text.takeLast(count).joinToString(" ")
    }
}

/** One short change the person made by hand, offered for the dictionary (CorrectionPair in FlowVoiceSettings.swift). */
data class Correction(val spoken: String, val preferred: String) {
    companion object {
        fun of(before: String, after: String): Correction? {
            val a = before.words().toMutableList()
            val b = after.words().toMutableList()
            while (a.isNotEmpty() && a.firstOrNull() == b.firstOrNull()) { a.removeAt(0); b.removeAt(0) }
            while (a.isNotEmpty() && a.lastOrNull() == b.lastOrNull()) { a.removeAt(a.size - 1); b.removeAt(b.size - 1) }
            if (a.size !in 1..4 || b.size !in 1..4) return null
            val source = a.joinToString(" ").trim { it.isMark() }
            val target = b.joinToString(" ").trim { it.isMark() }
            if (source.isEmpty() || target.isEmpty() || source == target || source.length > 64 || target.length > 64 || source.none { it.isLetter() } || target.none { it.isLetter() }) return null
            return Correction(source, target)
        }
    }
}
