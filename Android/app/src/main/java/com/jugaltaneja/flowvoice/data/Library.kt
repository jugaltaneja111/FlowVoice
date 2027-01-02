package com.jugaltaneja.flowvoice.data

import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import com.jugaltaneja.flowvoice.text.DictionaryEntry
import com.jugaltaneja.flowvoice.text.Snippet
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.withContext
import java.io.File
import java.util.UUID

/** One dictation. `problem` is set while its recording is still waiting to be turned into text. */
data class Dictation(
    val id: String = UUID.randomUUID().toString(),
    val createdAt: Long = System.currentTimeMillis(),
    val seconds: Double,
    val heard: String,
    val text: String,
    val engine: String,
    val problem: String? = null,
    val language: String = "",
    val tone: String = "",
) {
    val words: Int get() = text.split(Regex("\\s+")).count { it.isNotEmpty() }
}

/** Everything the person made, kept on this phone. Sync (sync/PhoneSide.kt) reads and writes the same tables when it is on. */
class Library(private val context: Context, name: String = "library.db") : SQLiteOpenHelper(context, name, null, 2) {
    private val dictations = MutableStateFlow<List<Dictation>>(emptyList())
    private val entries = MutableStateFlow<List<DictionaryEntry>>(emptyList())
    private val phrases = MutableStateFlow<List<Snippet>>(emptyList())
    private val written = MutableStateFlow<List<QuickNote>>(emptyList())
    private val held = MutableStateFlow<List<Meeting>>(emptyList())
    private val count = MutableStateFlow(0)
    val history: StateFlow<List<Dictation>> = dictations
    val dictionary: StateFlow<List<DictionaryEntry>> = entries
    val snippets: StateFlow<List<Snippet>> = phrases
    val notes: StateFlow<List<QuickNote>> = written
    val meetings: StateFlow<List<Meeting>> = held
    /** Goes up after every change made here, so that open pages and sync can follow. */
    val changes: StateFlow<Int> = count
    private val recordings = File(context.noBackupFilesDir, "recordings")
    private val sounds = File(context.noBackupFilesDir, "meetings")

    init { setWriteAheadLoggingEnabled(true) }

    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL("CREATE TABLE dictation(id TEXT PRIMARY KEY, created INTEGER NOT NULL, seconds REAL NOT NULL, heard TEXT NOT NULL, text TEXT NOT NULL, engine TEXT NOT NULL, problem TEXT)")
        db.execSQL("CREATE INDEX dictation_created ON dictation(created)")
        db.execSQL("CREATE TABLE word(id TEXT PRIMARY KEY, created INTEGER NOT NULL, term TEXT NOT NULL, spoken TEXT NOT NULL)")
        onUpgrade(db, 1, 2)
    }

    override fun onUpgrade(db: SQLiteDatabase, from: Int, to: Int) {
        if (from < 2) {
            db.execSQL("ALTER TABLE dictation ADD COLUMN language TEXT NOT NULL DEFAULT ''")
            db.execSQL("ALTER TABLE dictation ADD COLUMN tone TEXT NOT NULL DEFAULT ''")
            db.execSQL("CREATE TABLE snippet(id TEXT PRIMARY KEY, created INTEGER NOT NULL, trigger_text TEXT NOT NULL, text TEXT NOT NULL)")
            db.execSQL("CREATE TABLE note(id TEXT PRIMARY KEY, created INTEGER NOT NULL, seconds REAL NOT NULL, title TEXT NOT NULL, raw TEXT NOT NULL, text TEXT NOT NULL)")
            db.execSQL("CREATE TABLE meeting(id TEXT PRIMARY KEY, created INTEGER NOT NULL, title TEXT NOT NULL, seconds REAL NOT NULL, state TEXT NOT NULL, problem TEXT, audio TEXT, done REAL NOT NULL, named INTEGER NOT NULL, minutes TEXT NOT NULL)")
        }
    }

    suspend fun load() = withContext(Dispatchers.IO) { Kind.entries.forEach(::show) }

    enum class Kind(internal val table: String) { History("dictation"), Words("word"), Snippets("snippet"), Notes("note"), Meetings("meeting") }

    private fun show(kind: Kind) = when (kind) {
        Kind.History -> dictations.value = allHistory(2000)
        Kind.Words -> entries.value = allWords().sortedBy { it.term.lowercase() }
        Kind.Snippets -> phrases.value = allSnippets().sortedBy { it.trigger.lowercase() }
        Kind.Notes -> written.value = allNotes()
        Kind.Meetings -> held.value = allMeetings()
    }

    /** Runs `work` as one change: all of it is saved, or nothing. Waits for other changes to finish. */
    internal fun <T> atomically(work: () -> T): T {
        val db = writableDatabase
        db.beginTransaction()
        try { return work().also { db.setTransactionSuccessful() } } finally { db.endTransaction() }
    }
    private suspend fun edit(kind: Kind, work: () -> Unit) = withContext(Dispatchers.IO) { atomically(work); show(kind); count.update { it + 1 } }
    /** After sync changed several kinds at once. */
    internal fun showAll() { Kind.entries.forEach(::show); count.update { it + 1 } }

    // Plain reads and writes, for use on a background thread.

    internal fun allHistory(limit: Int? = null) = readableDatabase.query("dictation", null, null, null, null, null, "created DESC", limit?.toString()).all {
        Dictation(text("id"), long("created"), double("seconds"), text("heard"), text("text"), text("engine"), maybe("problem"), text("language"), text("tone"))
    }
    internal fun allWords() = readableDatabase.query("word", null, null, null, null, null, "created, id").all {
        DictionaryEntry(text("id"), text("term"), text("spoken").split('\n').filter { it.isNotBlank() }, long("created"))
    }
    internal fun allSnippets() = readableDatabase.query("snippet", null, null, null, null, null, "created, id").all { Snippet(text("id"), text("trigger_text"), text("text"), long("created")) }
    internal fun allNotes() = readableDatabase.query("note", null, null, null, null, null, "created DESC").all { QuickNote(text("id"), long("created"), double("seconds"), text("title"), text("raw"), text("text")) }
    internal fun allMeetings() = readableDatabase.query("meeting", MEETING, null, null, null, null, "created DESC").all { meeting() }
    private fun Cursor.meeting() = Meeting(text("id"), long("created"), text("title"), double("seconds"), MeetingState.entries.firstOrNull { it.name == text("state") } ?: MeetingState.Ready,
        maybe("problem"), maybe("audio"), double("done"), long("named") == 1L)
    internal fun minutesText(id: String): String? = readableDatabase.query("meeting", arrayOf("minutes"), "id=?", arrayOf(id), null, null, null).all { text("minutes") }.firstOrNull()

    internal fun write(item: Dictation) = put(Kind.History, "id" to item.id, "created" to item.createdAt, "seconds" to item.seconds, "heard" to item.heard, "text" to item.text,
        "engine" to item.engine, "problem" to item.problem, "language" to item.language, "tone" to item.tone)
    internal fun write(entry: DictionaryEntry) = put(Kind.Words, "id" to entry.id, "created" to entry.createdAt, "term" to entry.term, "spoken" to entry.spokenForms.joinToString("\n"))
    internal fun write(snippet: Snippet) = put(Kind.Snippets, "id" to snippet.id, "created" to snippet.createdAt, "trigger_text" to snippet.trigger, "text" to snippet.text)
    internal fun write(note: QuickNote) = put(Kind.Notes, "id" to note.id, "created" to note.createdAt, "seconds" to note.seconds, "title" to note.title, "raw" to note.raw, "text" to note.text)
    internal fun write(m: Meeting, minutes: String) = put(Kind.Meetings, "id" to m.id, "created" to m.createdAt, "title" to m.title, "seconds" to m.seconds, "state" to m.state.name,
        "problem" to m.problem, "audio" to m.audio, "done" to m.done, "named" to if (m.named) 1 else 0, "minutes" to minutes)
    internal fun remove(kind: Kind, id: String) { writableDatabase.delete(kind.table, "id=?", arrayOf(id)) }

    private fun put(kind: Kind, vararg values: Pair<String, Any?>) {
        val row = ContentValues()
        for ((name, value) in values) when (value) {
            null -> row.putNull(name); is String -> row.put(name, value); is Long -> row.put(name, value); is Int -> row.put(name, value); is Double -> row.put(name, value)
            else -> error(name)
        }
        writableDatabase.insertWithOnConflict(kind.table, null, row, SQLiteDatabase.CONFLICT_REPLACE).also { check(it >= 0) { "Could not save" } }
    }

    // What the screens use.

    suspend fun save(item: Dictation) = edit(Kind.History) { write(item) }
    suspend fun delete(id: String) = edit(Kind.History) { recording(id).delete(); remove(Kind.History, id) }
    suspend fun deleteOlder(than: Long) = edit(Kind.History) { writableDatabase.delete("dictation", "created<? AND problem IS NULL", arrayOf(than.toString())) }
    /** How many that would be. A dictation that still waits to be written is never among them. */
    suspend fun older(than: Long): Int = withContext(Dispatchers.IO) { readableDatabase.query("dictation", arrayOf("id"), "created<? AND problem IS NULL", arrayOf(than.toString()), null, null, null).use { it.count } }
    suspend fun deleteAll() = edit(Kind.History) { recordings.deleteRecursively(); writableDatabase.delete("dictation", null, null) }
    suspend fun save(entry: DictionaryEntry) = edit(Kind.Words) { write(entry) }
    suspend fun changeWords(work: (List<DictionaryEntry>) -> List<DictionaryEntry>) = edit(Kind.Words) {
        val old = allWords()
        val new = work(old)
        new.filter { it !in old }.forEach(::write)
        val kept = new.map { it.id }.toSet()
        old.filter { it.id !in kept }.forEach { remove(Kind.Words, it.id) }
    }
    suspend fun deleteWord(id: String) = edit(Kind.Words) { remove(Kind.Words, id) }
    suspend fun save(snippet: Snippet) = edit(Kind.Snippets) { write(snippet) }
    suspend fun deleteSnippet(id: String) = edit(Kind.Snippets) { remove(Kind.Snippets, id) }
    suspend fun save(note: QuickNote) = edit(Kind.Notes) { write(note) }
    suspend fun deleteNote(id: String) = edit(Kind.Notes) { remove(Kind.Notes, id) }

    suspend fun save(meeting: Meeting, minutes: Minutes) = edit(Kind.Meetings) { write(meeting.copy(title = minutes.title, seconds = minutes.seconds), minutes.json()) }
    suspend fun minutes(id: String): Minutes? = withContext(Dispatchers.IO) { minutesText(id)?.let { Minutes.parse(it) } }
    fun meeting(id: String): Meeting? = held.value.firstOrNull { it.id == id }
    /** Changes one meeting from its newest saved form, so that work in the background and edits on screen never undo each other. Returns false when it was deleted. */
    suspend fun change(id: String, work: (Meeting, Minutes) -> Pair<Meeting, Minutes>): Boolean {
        var found = false
        edit(Kind.Meetings) {
            val old = readableDatabase.query("meeting", MEETING, "id=?", arrayOf(id), null, null, null).all { meeting() }.firstOrNull() ?: return@edit
            val (meeting, minutes) = work(old, Minutes.parse(minutesText(id)!!))
            write(meeting.copy(title = minutes.title, seconds = minutes.seconds), minutes.json())
            found = true
        }
        return found
    }
    suspend fun deleteMeeting(id: String) = edit(Kind.Meetings) { meeting(id)?.audio?.let { sound(it).delete() }; remove(Kind.Meetings, id) }

    /** Meetings whose title or words hold `words`. */
    suspend fun find(words: String): Set<String> = withContext(Dispatchers.IO) {
        held.value.filter { item -> words.lowercase() in item.title.lowercase() || minutesText(item.id)?.let { text -> runCatching { words.lowercase() in Minutes.parse(text).plain.lowercase() }.getOrDefault(false) } == true }.map { it.id }.toSet()
    }

    /** A recording is kept only while its text is still missing. It is deleted with the entry or once the text is there. */
    fun recording(id: String): File = File(recordings.apply { mkdirs() }, "$id.pcm")
    /** The recording of a meeting. It stays until the person deletes it. */
    fun sound(name: String): File = File(sounds.apply { mkdirs() }, name)
    /** Recordings no meeting uses any more, for example after the meeting was deleted on another device. */
    suspend fun tidySounds() = withContext(Dispatchers.IO) {
        val used = allMeetings().mapNotNull { it.audio }.toSet()
        sounds.listFiles()?.filter { it.name !in used && it.lastModified() < System.currentTimeMillis() - 86_400_000 }?.forEach { it.delete() }
    }

    /** What recordings take up, and those that belong to nothing any more, for example after the app was stopped in the middle. */
    class Storage(val meetings: Long, val dictations: Long, val loose: List<File>)
    suspend fun storage(): Storage = withContext(Dispatchers.IO) {
        val meetings = sounds.listFiles().orEmpty().toList()
        val waiting = recordings.listFiles().orEmpty().toList()
        val used = allMeetings().mapNotNull { it.audio }.toSet()
        val kept = allHistory().filter { it.problem != null }.map { "${it.id}.pcm" }.toSet()
        val old = System.currentTimeMillis() - 60_000
        Storage(meetings.sumOf { it.length() }, waiting.sumOf { it.length() }, (meetings.filter { it.name !in used } + waiting.filter { it.name !in kept }).filter { it.lastModified() < old }.sortedByDescending { it.lastModified() })
    }

    private companion object { val MEETING = arrayOf("id", "created", "title", "seconds", "state", "problem", "audio", "done", "named") }
}

private fun Cursor.text(name: String): String = getString(getColumnIndexOrThrow(name)) ?: ""
private fun Cursor.maybe(name: String): String? = getColumnIndexOrThrow(name).let { if (isNull(it)) null else getString(it) }
private fun Cursor.long(name: String): Long = getLong(getColumnIndexOrThrow(name))
private fun Cursor.double(name: String): Double = getDouble(getColumnIndexOrThrow(name))
private fun <T> Cursor.all(read: Cursor.() -> T): List<T> = use { buildList { while (moveToNext()) add(read()) } }
