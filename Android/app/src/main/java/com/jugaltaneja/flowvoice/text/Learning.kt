package com.jugaltaneja.flowvoice.text

import android.content.Context
import com.jugaltaneja.flowvoice.FlowVoice
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.withContext

/** Puts what was learned from corrections into the dictionary, and remembers which entries came from there. */
class Learning(private val app: FlowVoice) {
    private val file = app.getSharedPreferences("learned", Context.MODE_PRIVATE)
    private val state = MutableStateFlow(file.getStringSet("phrases", null)?.toSet() ?: emptySet())
    /** Spoken forms, in small letters. An entry added by hand is never changed by learning. */
    val phrases: StateFlow<Set<String>> = state

    private fun mark(phrase: String, on: Boolean) {
        state.value = if (on) state.value + phrase.lowercase() else state.value - phrase.lowercase()
        file.edit().putStringSet("phrases", state.value).apply()
    }

    suspend fun take(fix: Learner.Fix): Learner.Lesson? {
        val lesson = withContext(Dispatchers.Default) { Learner.lesson(fix, Learner.rules(app.library.dictionary.value)) { it.lowercase() in state.value } } ?: return null
        apply(lesson)
        return lesson
    }
    suspend fun undo(lesson: Learner.Lesson) = apply(lesson.undone)
    private suspend fun apply(lesson: Learner.Lesson) { app.library.changeWords { Learner.apply(lesson, it) }; mark(lesson.phrase, !lesson.forgotten) }
}
