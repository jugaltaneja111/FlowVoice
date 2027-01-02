package com.jugaltaneja.flowvoice.speech

import android.content.Context
import java.io.IOException

/** Starts new paragraphs in a long text, with TinyASR's small model for that. It changes only the space between two sentences, whichever engine wrote them. */
object Paragraphs {
    /** The model itself leaves shorter texts alone. */
    private const val LONG = 300
    private var model = 0L
    private val space = Regex("\\s+")
    /** Chinese and Japanese put no space after a sentence. */
    private val next = Regex("(?<=[。！？])(?![。！？”’」』）)])")

    @Synchronized
    fun split(context: Context, text: String, language: String): String {
        if (text.length < LONG || '\n' in text) return text
        // Each word, and whether it follows the one before it without a space.
        val words = text.trim().split(space).flatMap { word -> word.split(next).filter { it.isNotEmpty() }.mapIndexed { i, part -> part to (i > 0) } }
        return try {
            if (model == 0L) model = TinyNative.loadParagraphs(context.assets.open("tinypar.tpar").use { it.readBytes() })
            val breaks = TinyNative.paragraphs(model, words.joinToString("\n") { (word, joined) -> if (joined) "\t$word" else word }.toByteArray(), language)
            if (breaks?.size != words.size) return text
            buildString { words.forEachIndexed { i, (word, joined) -> append(if (i == 0 || joined && breaks[i] == 0.toByte()) "" else when (breaks[i].toInt()) { 2 -> "\n\n"; 1 -> "\n"; else -> " " }).append(word) } }
        } catch (e: IllegalStateException) { text } catch (e: IOException) { text }
    }
}
