package com.jugaltaneja.flowvoice.data

import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import com.jugaltaneja.flowvoice.text.DictionaryEntry
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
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
) {
    val words: Int get() = text.split(Regex("\\s+")).count { it.isNotEmpty() }
}

/** History and dictionary, kept only on this phone. IDs and dates are the same kind the other apps use, for later sync. */
class Library(private val context: Context) : SQLiteOpenHelper(context, "library.db", null, 1) {
    private val dictations = MutableStateFlow<List<Dictation>>(emptyList())
    private val entries = MutableStateFlow<List<DictionaryEntry>>(emptyList())
    val history: StateFlow<List<Dictation>> = dictations
    val dictionary: StateFlow<List<DictionaryEntry>> = entries
    private val recordings = File(context.noBackupFilesDir, "recordings")

    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL("CREATE TABLE dictation(id TEXT PRIMARY KEY, created INTEGER NOT NULL, seconds REAL NOT NULL, heard TEXT NOT NULL, text TEXT NOT NULL, engine TEXT NOT NULL, problem TEXT)")
        db.execSQL("CREATE INDEX dictation_created ON dictation(created)")
        db.execSQL("CREATE TABLE word(id TEXT PRIMARY KEY, created INTEGER NOT NULL, term TEXT NOT NULL, spoken TEXT NOT NULL)")
    }

    override fun onUpgrade(db: SQLiteDatabase, from: Int, to: Int) = Unit

    suspend fun load() = withContext(Dispatchers.IO) { readHistory(); readDictionary() }

    private fun readHistory() {
        dictations.value = readableDatabase.query("dictation", null, null, null, null, null, "created DESC", "2000").all {
            Dictation(
                id = text("id"), createdAt = getLong(getColumnIndexOrThrow("created")), seconds = getDouble(getColumnIndexOrThrow("seconds")),
                heard = text("heard"), text = text("text"), engine = text("engine"),
                problem = getColumnIndexOrThrow("problem").let { if (isNull(it)) null else getString(it) },
            )
        }
    }

    private fun readDictionary() {
        entries.value = readableDatabase.query("word", null, null, null, null, null, "term COLLATE NOCASE").all {
            DictionaryEntry(id = text("id"), term = text("term"), spokenForms = text("spoken").split('\n').filter { it.isNotBlank() }, createdAt = getLong(getColumnIndexOrThrow("created")))
        }
    }

    suspend fun save(item: Dictation) = withContext(Dispatchers.IO) {
        writableDatabase.insertWithOnConflict("dictation", null, ContentValues().apply {
            put("id", item.id); put("created", item.createdAt); put("seconds", item.seconds); put("heard", item.heard)
            put("text", item.text); put("engine", item.engine); put("problem", item.problem)
        }, SQLiteDatabase.CONFLICT_REPLACE)
        readHistory()
    }

    suspend fun delete(id: String) = withContext(Dispatchers.IO) {
        recording(id).delete()
        writableDatabase.delete("dictation", "id=?", arrayOf(id))
        readHistory()
    }

    suspend fun deleteAll() = withContext(Dispatchers.IO) {
        recordings.deleteRecursively()
        writableDatabase.delete("dictation", null, null)
        readHistory()
    }

    suspend fun save(entry: DictionaryEntry) = withContext(Dispatchers.IO) {
        writableDatabase.insertWithOnConflict("word", null, ContentValues().apply {
            put("id", entry.id); put("created", entry.createdAt); put("term", entry.term); put("spoken", entry.spokenForms.joinToString("\n"))
        }, SQLiteDatabase.CONFLICT_REPLACE)
        readDictionary()
    }

    suspend fun deleteWord(id: String) = withContext(Dispatchers.IO) {
        writableDatabase.delete("word", "id=?", arrayOf(id))
        readDictionary()
    }

    /** A recording is kept only while its text is still missing. It is deleted with the entry or once the text is there. */
    fun recording(id: String): File = File(recordings.apply { mkdirs() }, "$id.pcm")

    private fun Cursor.text(name: String): String = getString(getColumnIndexOrThrow(name)) ?: ""
    private fun <T> Cursor.all(read: Cursor.() -> T): List<T> = use { buildList { while (moveToNext()) add(read()) } }
}
