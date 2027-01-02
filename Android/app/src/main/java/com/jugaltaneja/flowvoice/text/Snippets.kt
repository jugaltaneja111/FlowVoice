package com.jugaltaneja.flowvoice.text

import java.util.UUID

/** A short phrase that is written out as a longer text. */
data class Snippet(val id: String = UUID.randomUUID().toString(), val trigger: String, val text: String, val createdAt: Long = System.currentTimeMillis())

internal object Snippets {
    private val other = rx("[^a-z0-9\\s]")
    private val spaces = rx("\\s+")
    fun phrase(text: String) = spaces.replace(other.replace(text.lowercase(), " "), " ").trim()

    /** The saved text when the whole dictation is one trigger, or null. */
    fun whole(said: String, snippets: List<Snippet>): String? {
        val phrase = phrase(said)
        return longest(snippets).firstOrNull { val trigger = phrase(it.trigger); trigger.isNotEmpty() && (phrase == trigger || phrase == "insert $trigger" || phrase == "snippet $trigger") }?.text
    }
    fun longest(snippets: List<Snippet>) = snippets.sortedByDescending { it.trigger.length }
}

/**
 * Holds saved text aside while the words around it are tidied, so a snippet arrives exactly as it was saved. Each piece is
 * replaced by one private character, which no cleanup rule treats as a word (SnippetExpander.swift).
 */
internal class KeptSnippets(private val snippets: List<Snippet>) {
    private val pieces = mutableListOf<String>()
    var expanded = false
        private set

    /** Snippets that are already written out. Text no longer than its trigger is left alone: it may be part of a trigger. */
    fun hideWritten(text: String): String = snippets.sortedByDescending { it.text.length }.fold(text) { result, snippet ->
        val written = snippet.text.trim()
        if (written.length > snippet.trigger.length && written in result) hide(Regex.escape(written), written, result) ?: result else result
    }

    fun hideTriggers(text: String): String = Snippets.longest(snippets).fold(text) { result, snippet ->
        val trigger = snippet.trigger.trim()
        val next = if (trigger.isEmpty()) null else hide("(?i)(?:insert\\s+|snippet\\s+)?" + Regex.escape(trigger), snippet.text, result)
        if (next != null) expanded = true
        next ?: result
    }

    fun restore(text: String): String = if (pieces.isEmpty()) text else buildString { for (c in text) { val piece = pieces.getOrNull(c.code - FIRST); if (piece != null) append(piece) else append(c) } }

    private fun hide(pattern: String, piece: String, text: String): String? {
        if (pieces.size >= LIMIT) return null
        val changed = rx("(?<![\\w])(?:$pattern)(?![\\w])").replace(text, (FIRST + pieces.size).toChar().toString())
        if (changed == text) return null
        pieces += piece
        return changed
    }

    private companion object { const val FIRST = 0xE000; const val LIMIT = 6_000 }
}
