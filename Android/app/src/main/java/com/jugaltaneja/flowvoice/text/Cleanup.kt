package com.jugaltaneja.flowvoice.text

/** Removes hesitations and discourse fillers. Phrases such as "you know" also carry meaning, so they go only where a pause or the words around them show they are filler. */
internal object Fillers {
    private val hesitations = listOf(
        rx("""(?i)(?<![\w'’-])(?:um+|uh huh|uh+|erm+|hmm+)(?![\w'’-])""") to " ",
        // "5 mm" is a measurement and capitals are initials.
        rx("""(?<![\w'’-])(?<!\d )(?:[Ee]r|[Aa]h|[Mm]m+)(?![\w'’-])""") to " ",
    )
    private val phrases = listOf(
        rx("""(?i)(^|[,;:.!?]\s*)(?:you know|i mean|kind of|sort of|like)\s*,""") to "$1",
        rx("""(?i)(?<=\bthink|\bwell|\bbut|\band)\s+you know(?=\s+(?:i|we|he|she|they|it|it's|that's|there's)\b)""") to "",
        rx("""(?i)(?<=\bis|\bare|\bwas|\bwere|\bit's|\bthat's|\bi'm|\bfeels|\blooks|\bseems|\bi)\s+(?:kind|sort) of(?=\s+(?!a\b|an\b|the\b)\w)""") to "",
    )
    private val loose = listOf(rx("[ \\t]+,") to ",", rx(",[ \\t]*,+") to ",", rx("^[,\\s]+") to "")

    fun hesitations(text: String) = tidy(text.all(hesitations))
    fun phrases(text: String) = tidy(text.all(phrases))
    private fun tidy(text: String) = Tidy.collapse(text.all(loose))
}
internal fun String.all(rules: List<Pair<Regex, String>>) = rules.fold(this) { text, (pattern, with) -> pattern.replace(text, with) }

/** Removes repeated starts such as "the the" and "b-b-but". Numbers, dates, hyphenated words and deliberate doubling ("very very", "बहुत बहुत") are kept. */
internal object Stutters {
    private const val SMALL = "i|the|a|an|to|of|in|and|we|it|is|for|on|at|my|you|he|she|they|this|but|or|so|if|was|with|be"
    private val rules = listOf(
        // "I I I think", "the the meeting"
        rx("""(?i)(?<![\w'’-])($SMALL)(?:\s+\1(?![\w'’-]))+""") to "$1",
        // Any word three or more times in a row
        rx("""(?i)(?<![\w'’-])(\p{L}[\p{L}\p{M}'’]*)(?:\s+\1(?![\w'’-])){2,}""") to "$1",
        // "b-b-but"
        rx("""(?i)(?<![\w'’-])(\p{L}{1,3})-(?:\1-)+(?=\1)""") to "",
        // "th-the"
        rx("""(?i)(?<![\w'’-])(\p{L}{1,3})-(?=\1)(?=(?:$SMALL)(?![\w'’-]))""") to "",
    )
    fun remove(text: String) = Tidy.collapse(text.all(rules))
}

/** Turns spoken punctuation into symbols. The names are also ordinary nouns ("the notice period"), so a phrase with an article or similar word just before it is left alone. */
internal object SpokenMarks {
    private const val DETERMINERS = "a|an|the|this|that|these|those|each|every|any|no|one|per|my|our|your|his|her|its|their|of|for|in|with|without|by"
    private const val COMPOUNDS = "notice|limitation|transition|grace|trial|time|tax|billing|holding|reporting|accounting|assessment|warranty|cooling|short|long|same|previous|last|next|current"
    private const val FOLLOWING = "of|is|was|are|were|has|had|ends|ended|starts|started|between|after|before|separated|cancer"
    private val rules = listOf(
        "new paragraph" to "\n\n", "new line" to "\n", "next line" to "\n", "question mark" to "? ", "exclamation point" to "! ", "exclamation mark" to "! ",
        "full stop" to ". ", "period" to ". ", "comma" to ", ", "colon" to ": ", "semicolon" to "; ", "open quote" to " \"", "close quote" to "\" ", "dash" to " — ",
    ).map { (spoken, symbol) ->
        val before = """(?<!\b(?:$DETERMINERS)\s)(?<!\b(?:$DETERMINERS)\s\p{L}{1,14}\s)""" + if (spoken == "period") """(?<!\b(?:$COMPOUNDS)\s)""" else ""
        rx("(?i)" + before + """(?<![\w'’-])$spoken(?![\w'’-])(?!\s+(?:$FOLLOWING)\b)[ \t]*""") to symbol
    }
    // Spacing before a symbol only. Adding a space after one would split 45,000 and 10:30.
    private val spacing = rx("""[ \t]+([,.?!:;])(?=\s|$)""")
    fun apply(text: String) = Tidy.collapse(spacing.replace(text.all(rules), "$1"))
}

internal object SpokenLists {
    private val ordinals = listOf("first", "second", "third", "fourth", "fifth", "sixth")
    private val cardinals = listOf("one", "two", "three", "four", "five", "six")
    /** "the first notice", "one of two": the cue describes something instead of starting an item. */
    private val describing = setOf(
        "a", "an", "the", "this", "that", "his", "her", "my", "our", "your", "their", "its", "in", "on", "at", "of", "for", "by", "or", "to", "from",
        "is", "are", "was", "were", "every", "each", "per", "any", "no", "than", "has", "have",
    )
    private val cue = rx("""(?i)(?<![\w-])(number\s+)?(first|second|third|fourth|fifth|sixth|1st|2nd|3rd|4th|5th|6th|one|two|three|four|five|six)(?![\w-])[,:]?\s+""")
    private val bullet = rx("""(?i)\b(?:bullet(?: point)?|next item)[,:]?\s+""")

    fun format(text: String) = numbered(text) ?: bullets(text) ?: text

    private fun numbered(text: String): String? {
        val cues = mutableListOf<IntRange>()
        var cardinal: Boolean? = null
        for (match in cue.findAll(text)) {
            val word = match.groups[2]!!.value.lowercase()
            val counts = word in cardinals
            val position = ordinals.indexOf(word).takeIf { it >= 0 } ?: cardinals.indexOf(word).takeIf { it >= 0 } ?: (word[0].digitToIntOrNull() ?: 0) - 1
            val before = text.substring(0, match.range.first).trim()
            val previous = before.words().lastOrNull()?.lowercase() ?: ""
            val starts = before.isEmpty() || before.last().isMark()
            // Items must count up from the first. Anything else is normal prose.
            if (position != cues.size || (cardinal != null && cardinal != counts) || previous in describing || !(!counts || starts || match.groups[1] != null)) return null
            cardinal = counts
            cues += match.range
        }
        if (cues.size < 2) return null
        val items = cues.mapIndexed { i, at ->
            text.substring(at.last + 1, cues.getOrNull(i + 1)?.first ?: text.length).trim().trim(',', '.', ';', ':').also { if (it.isEmpty()) return null }
        }
        val prefix = text.substring(0, cues[0].first).trim()
        val list = items.withIndex().joinToString("\n") { "${it.index + 1}. ${it.value}" }
        return if (prefix.isEmpty()) list else prefix + "\n" + list
    }

    private fun bullets(text: String): String? {
        val cues = bullet.findAll(text).map { it.range }.toList()
        if (cues.size < 2) return null
        val items = cues.mapIndexed { i, at -> text.substring(at.last + 1, cues.getOrNull(i + 1)?.first ?: text.length).trim() }.filter { it.isNotEmpty() }
        return if (items.size < 2) null else items.joinToString("\n") { "• $it" }
    }
}

internal object Tone {
    private val contractions = listOf(
        "won't" to "will not", "can't" to "cannot", "n't" to " not", "'re" to " are", "'ve" to " have", "'ll" to " will", "'d" to " would", "it's" to "it is", "that's" to "that is",
        "there's" to "there is", "here's" to "here is", "what's" to "what is", "who's" to "who is", "let's" to "let us", "i'm" to "I am",
    ).map { (short, long) -> rx("(?i)\\b${Regex.escape(short)}\\b") to long }
    private val formal = listOf("gonna" to "going to", "wanna" to "want to", "gotta" to "have to", "kinda" to "somewhat", "yeah" to "yes", "hey" to "hello").map { (a, b) -> rx("(?i)\\b$a\\b") to b }
    private val casual = listOf(rx("(?i)\\bgoing to\\b") to "gonna", rx("(?i)\\bwant to\\b") to "wanna")
    private val spaces = rx("  +")
    private val numbered = rx("^\\d+\\.")
    private val soft = rx("""(?m)(?<!^\d)[.,;:]+(?=\s|$)""")

    fun style(text: String, tone: ToneStyle): String = Tidy.collapse(when (tone) {
        ToneStyle.Formal -> spaces.replace(text.all(contractions), " ").replace(" not not", " not").all(formal)
        ToneStyle.Casual -> text
        ToneStyle.VeryCasual -> text.all(casual)
        ToneStyle.Excited -> text.trim().let { if (it.endsWith(".")) it.dropLast(1) + "!" else it }
    })

    fun punctuate(text: String, tone: ToneStyle): String {
        val result = Tidy.collapse(text)
        if (result.isEmpty()) return result
        return when (tone) {
            ToneStyle.VeryCasual -> Tidy.collapse(soft.replace(result, "").replace("!", "")).lowercase()
            ToneStyle.Casual -> Tidy.sentenceCase(result).trimEnd('.').split('\n').joinToString("\n") { it.trimEnd('.') }
            ToneStyle.Formal -> full(result, '.')
            ToneStyle.Excited -> full(result, '!')
        }
    }

    private fun full(text: String, end: Char): String {
        val result = Tidy.sentenceCase(text)
        if ('\n' !in result) return if (result.last() in ".!?") result else result + end
        return result.split('\n').joinToString("\n") { line ->
            val value = Tidy.sentenceCase(line.trim())
            if (value.isEmpty() || value.last() in ".!?:" || value.startsWith("•") || numbered.containsMatchIn(value)) value else value + end
        }
    }
}

internal object Corrector {
    fun apply(text: String, entries: List<DictionaryEntry>): String =
        entries.flatMap { entry -> entry.allForms.map { it to entry.term } }.sortedByDescending { it.first.length }
            .fold(text) { result, (form, term) -> rx("(?i)(?<![\\w])${Regex.escape(form)}(?![\\w])").replace(result, Regex.escapeReplacement(term)) }
}

/** Tidies a dictation with rules on this phone (LocalCleanupEngine.swift). */
internal object LocalCleanup {
    fun clean(raw: String, tone: ToneStyle, words: Vocabulary): String {
        var text = raw.trim()
        if (text.isEmpty()) return ""
        Snippets.whole(text, words.snippets)?.let { return it }
        val kept = KeptSnippets(words.snippets)
        text = SpokenMarks.apply(kept.hideWritten(text))
        text = Fillers.hesitations(text)
        text = SelfCorrection.resolve(text)
        text = Fillers.phrases(text)
        text = Stutters.remove(text)
        text = Corrector.apply(kept.hideTriggers(text), words.dictionary)
        text = SpokenLists.format(text)
        text = Tone.style(text, tone)
        if (!kept.expanded) text = Tone.punctuate(text, tone)
        return kept.restore(Corrector.apply(text, words.dictionary))
    }

    /** A lighter pass over what a text service sent back. */
    fun after(reply: String, words: Vocabulary): String {
        val kept = KeptSnippets(words.snippets)
        var text = Fillers.hesitations(Corrector.apply(kept.hideTriggers(kept.hideWritten(reply)), words.dictionary))
        text = Fillers.phrases(SelfCorrection.resolve(text))
        return kept.restore(Tidy.collapse(Corrector.apply(Stutters.remove(text), words.dictionary)))
    }
}
