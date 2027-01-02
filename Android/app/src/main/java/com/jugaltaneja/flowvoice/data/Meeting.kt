package com.jugaltaneja.flowvoice.data

import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID

/** Upper case, as the iPhone writes the parts of a meeting. */
internal fun partId(): String = UUID.randomUUID().toString().uppercase()

data class Segment(val id: String = partId(), val speaker: String, val text: String, val start: Double, val end: Double)
data class ActionItem(val id: String = partId(), val title: String, val owner: String? = null, val due: Long? = null, val done: Boolean = false, val source: String = "")
data class Highlight(val id: String = partId(), val at: Double, val note: String)

/** What a meeting says. `json` is the form that the iPhone app shares between devices (SyncedMeeting in AccountSyncSide.swift). */
data class Minutes(
    val title: String,
    val summary: String = "",
    val takeaways: List<String> = emptyList(),
    val language: String = "en-US",
    val seconds: Double = 0.0,
    val segments: List<Segment> = emptyList(),
    val actions: List<ActionItem> = emptyList(),
    val highlights: List<Highlight> = emptyList(),
) {
    val transcript: String get() = segments.joinToString("\n") { it.speaker + ": " + it.text }

    /** The meeting as plain text, for devices that cannot read the parts. */
    val plain: String get() {
        if (summary.isEmpty() && actions.isEmpty() && segments.size == 1) return segments[0].text
        return buildList {
            add(title)
            if (summary.isNotEmpty()) add(summary)
            if (takeaways.isNotEmpty()) add(takeaways.joinToString("\n") { "• $it" })
            if (actions.isNotEmpty()) add("Actions\n" + actions.joinToString("\n") { "• " + it.title })
            add(transcript)
        }.joinToString("\n\n")
    }

    fun json(): String = JSONObject()
        .put("title", title).put("summary", summary).put("takeaways", JSONArray(takeaways)).put("language", language).put("duration", seconds)
        .put("segments", segments.sortedWith(compareBy({ it.start }, { it.id })).array { put("id", it.id).put("speakerLabel", it.speaker).put("text", it.text).put("startTime", it.start).put("endTime", it.end) })
        .put("actions", actions.sortedBy { it.id }.array {
            put("id", it.id).put("title", it.title).put("isCompleted", it.done).put("sourceExcerpt", it.source)
            if (it.owner != null) put("owner", it.owner)
            if (it.due != null) put("dueDate", it.due / 1000.0 - APPLE)
        })
        .put("highlights", highlights.sortedWith(compareBy({ it.at }, { it.id })).array { put("id", it.id).put("timestamp", it.at).put("note", it.note) })
        .toString()

    companion object {
        /** Apple counts seconds from 2001. */
        private const val APPLE = 978_307_200.0
        private fun <T> List<T>.array(write: JSONObject.(T) -> Unit) = JSONArray().also { all -> forEach { item -> all.put(JSONObject().apply { write(item) }) } }
        private fun <T> JSONObject.list(name: String, read: JSONObject.() -> T): List<T> = getJSONArray(name).let { all -> List(all.length()) { all.getJSONObject(it).read() } }

        /** Throws JSONException when it is not a meeting. */
        fun parse(text: String): Minutes = with(JSONObject(text)) {
            Minutes(
                title = getString("title"), summary = getString("summary"), takeaways = getJSONArray("takeaways").let { all -> List(all.length(), all::getString) },
                language = getString("language"), seconds = getDouble("duration"),
                segments = list("segments") { Segment(getString("id"), getString("speakerLabel"), getString("text"), getDouble("startTime"), getDouble("endTime")) },
                actions = list("actions") {
                    ActionItem(getString("id"), getString("title"), if (isNull("owner")) null else getString("owner"),
                        if (isNull("dueDate")) null else Math.round((getDouble("dueDate") + APPLE) * 1000), getBoolean("isCompleted"), getString("sourceExcerpt"))
                }.sortedWith(compareBy({ it.done }, { it.due ?: Long.MAX_VALUE })),
                highlights = list("highlights") { Highlight(getString("id"), getDouble("timestamp"), getString("note")) },
            )
        }
    }
}

enum class MeetingState {
    Recording,
    /** Recorded, and waiting to be turned into text or being worked on. */
    Waiting,
    Ready,
    /** The recording is kept. `problem` says what went wrong. */
    Stopped,
}

/** A meeting as the list shows it. Its text is read only when it is opened. */
data class Meeting(
    val id: String = UUID.randomUUID().toString(),
    val createdAt: Long = System.currentTimeMillis(),
    val title: String,
    val seconds: Double = 0.0,
    val state: MeetingState = MeetingState.Ready,
    val problem: String? = null,
    /** The recording's file name in Library.audio, or null. */
    val audio: String? = null,
    /** How much of the recording is already text, in seconds, so that work can go on after an interruption. */
    val done: Double = 0.0,
    /** The person typed the title, so a summary does not replace it. */
    val named: Boolean = false,
)

data class QuickNote(
    val id: String = UUID.randomUUID().toString(), val createdAt: Long = System.currentTimeMillis(), val seconds: Double = 0.0,
    val title: String, val raw: String, val text: String,
) {
    companion object {
        /** The first eight words (TextUtilities.autoTitle). */
        fun title(text: String): String {
            val line = text.trim().lineSequence().firstOrNull()?.trim().orEmpty()
            val short = line.split(' ', '\t').filter { it.isNotEmpty() }.take(8).joinToString(" ")
            return when { short.isEmpty() -> "Voice note"; short.length > 48 -> short.take(45).trim() + "…"; else -> short }
        }
    }
}
