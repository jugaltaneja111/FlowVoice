package com.jugaltaneja.flowvoice

import android.content.Context
import android.database.sqlite.SQLiteDatabase
import com.jugaltaneja.flowvoice.data.ActionItem
import com.jugaltaneja.flowvoice.data.Cleanup
import com.jugaltaneja.flowvoice.data.Dictation
import com.jugaltaneja.flowvoice.data.Library
import com.jugaltaneja.flowvoice.data.Meeting
import com.jugaltaneja.flowvoice.data.MeetingState
import com.jugaltaneja.flowvoice.data.Minutes
import com.jugaltaneja.flowvoice.data.QuickNote
import com.jugaltaneja.flowvoice.data.Region
import com.jugaltaneja.flowvoice.data.Secrets
import com.jugaltaneja.flowvoice.data.Segment
import com.jugaltaneja.flowvoice.data.SettingsStore
import com.jugaltaneja.flowvoice.sync.CloudChange
import com.jugaltaneja.flowvoice.sync.PhoneSide
import com.jugaltaneja.flowvoice.sync.SyncCipher
import com.jugaltaneja.flowvoice.sync.SyncEngine
import com.jugaltaneja.flowvoice.sync.SyncState
import com.jugaltaneja.flowvoice.text.DictionaryEntry
import com.jugaltaneja.flowvoice.text.Snippet
import com.jugaltaneja.flowvoice.text.WritingMode
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.Base64
import kotlin.random.Random

/** Two phones with real databases, settings and keys, kept the same through an account in memory. */
internal class PhoneChecks(private val context: Context) {
    private val cipher = SyncCipher.of(EngineChecks.CODE, EngineChecks.ACCOUNT)!!

    private inner class Phone(val name: String, val cloud: TestCloud) {
        val library = Library(context, "$name.db")
        val settings = SettingsStore(context, "$name-settings")
        val secrets = Secrets(context, "$name-secrets")
        private val file = File(context.noBackupFilesDir, "$name.dat")
        val side = PhoneSide(library, settings, secrets, cipher, file)
        init { side.save(SyncState(1)) }
        /** As after every start: the state comes from the file. */
        suspend fun sync(many: Boolean = false) = SyncEngine(cloud, side, cipher, PhoneSide.load(file, cipher)).run(many)
        val view: String get() = side.read { null }.toSortedMap().entries.joinToString("\n") { it.key + " " + it.value.toSortedMap() }
    }
    private fun clean(vararg names: String) { for (name in names) { context.deleteDatabase("$name.db"); context.deleteSharedPreferences("$name-settings"); context.deleteSharedPreferences("$name-secrets"); File(context.noBackupFilesDir, "$name.dat").delete() } }
    private fun same(got: Any?, want: Any?, what: String) = check(got == want) { "$what\n  got  $got\n  want $want" }

    suspend fun all() {
        val cloud = TestCloud()
        cloud.push(listOf(CloudChange(SyncEngine.VAULT, cipher.seal(SyncEngine.VAULT, mapOf("check" to "flowvoice")), false, 0)))
        clean("check-a", "check-b", "check-c")
        val a = Phone("check-a", cloud)
        val b = Phone("check-b", cloud)

        a.secrets.put(Secrets.Name.Groq, "gsk-made-up")
        a.settings.change { it.copy(mode = WritingMode.Email, region = Region.India, instructions = "British spelling", voiceCommands = true, cleanup = Cleanup.Groq) }
        a.library.save(DictionaryEntry(term = "Jugal", spokenForms = listOf("jugaal", "juggle")))
        a.library.save(Snippet(trigger = "My address", text = "12, M.G. Road\n  Pune"))
        a.library.save(QuickNote(title = "Milk", raw = "um milk", text = "Milk"))
        a.library.save(Dictation(seconds = 2.5, heard = "नमस्ते", text = "नमस्ते", engine = "TinyASR", language = "hi-IN", tone = "casual"))
        a.library.save(Dictation(seconds = 2.5, heard = "", text = "", engine = "", problem = "no connection"))
        val meeting = Meeting(title = "Fee review", createdAt = 1_767_225_600_000)
        val minutes = Minutes("Fee review", summary = "Agreed.", takeaways = listOf("50,000"), seconds = 61.5, segments = listOf(Segment(speaker = "Speaker 1", text = "ठीक है", start = 0.0, end = 3.0)), actions = listOf(ActionItem(title = "Send the letter", owner = "Priya", due = 1_767_571_200_000)))
        a.library.save(meeting, minutes)
        val half = Meeting(title = "Still going", state = MeetingState.Waiting)
        a.library.save(half, Minutes("Still going", segments = listOf(Segment(speaker = "S", text = "x", start = 0.0, end = 1.0))))
        a.sync(); b.sync()
        same(b.view, a.view, "the second phone holds the same")
        same(b.secrets.get(Secrets.Name.Groq), "gsk-made-up", "the key arrives")
        b.settings.value.let { same(listOf(it.mode, it.region, it.instructions, it.voiceCommands, it.cleanup), listOf(WritingMode.Email, Region.India, "British spelling", true, Cleanup.Local), "settings arrive, and who tidies stays each phone's own") }
        same(b.library.allWords().single().spokenForms.toSet(), setOf("jugaal", "juggle"), "one word with both forms")
        check(b.library.allHistory().size == 1 && b.library.allMeetings().size == 1) { "Unfinished things were sent" }
        same(Minutes.parse(b.library.minutesText(meeting.id)!!), Minutes.parse(minutes.json()), "the meeting")
        check(cloud.rows.values.none { row -> String(Base64.getDecoder().decode(row.body)).let { "नमस्ते" in it || "gsk-made-up" in it || "Jugal" in it } }) { "Something was readable in the account" }
        val pushes = cloud.pushes
        check(!a.sync() && !b.sync())
        same(cloud.pushes, pushes, "nothing is sent twice")

        // Edits on both sides, and a conflict. The account's version wins and the other is kept as a note.
        val note = a.library.allNotes().single()
        a.library.save(note.copy(text = "Milk and bread")); b.library.save(b.library.allNotes().single().copy(text = "Milk and eggs"))
        b.library.load(); b.library.change(meeting.id) { m, all -> m to all.copy(actions = all.actions.map { it.copy(done = true) }) }
        a.sync(); b.sync(); a.sync(); b.sync()
        check(Minutes.parse(a.library.minutesText(meeting.id)!!).actions.single().done) { "A ticked action point did not arrive" }
        same(a.library.allNotes().map { it.text }.toSet(), setOf("Milk and bread", "Milk and eggs"), "both texts are kept")
        a.library.deleteMeeting(meeting.id); a.secrets.put(Secrets.Name.Groq, ""); a.settings.change { it.copy(mode = WritingMode.Natural) }
        a.sync(); b.sync()
        check(b.library.allMeetings().isEmpty() && b.secrets.get(Secrets.Name.Groq).isEmpty() && b.settings.value.mode == WritingMode.Natural) { "Deletions and a setting back to normal did not arrive" }

        // What iPhone and Windows write, with fields this phone does not know.
        val id = "meet/0b9a0000-0000-4000-8000-00000000000a"
        cloud.push(listOf(
            CloudChange(id, cipher.seal(id, mapOf("text" to "Me: hello\nOthers: hi", "created" to "1766400000123", "odd" to "kept")), false, 0),
            CloudChange("note/0b9a0000-0000-4000-8000-00000000000b", cipher.seal("note/0b9a0000-0000-4000-8000-00000000000b", mapOf("text" to "From Windows", "created" to "1766400000123")), false, 0)))
        a.sync()
        val plain = a.library.allMeetings().single { it.id == id.substringAfter('/') }
        same(Minutes.parse(a.library.minutesText(plain.id)!!).segments.single().speaker, "Transcript", "plain notes from Windows")
        val before = cloud.pushes
        a.sync(); same(cloud.pushes, before, "reading it does not send it back")
        a.library.load(); a.library.change(plain.id) { m, all -> m to all.copy(title = "Hello") }; a.sync()
        same(cipher.open(id, cloud.rows.getValue(id).body)["odd"], "kept", "unknown fields stay")

        // A new phone starts empty and takes everything. Random edits on all three end the same.
        val c = Phone("check-c", cloud)
        c.sync()
        val random = Random(5)
        val phones = listOf(a, b, c)
        repeat(60) { n ->
            val phone = phones.random(random)
            val l = phone.library
            when (random.nextInt(7)) {
                0 -> l.save(DictionaryEntry(term = "T${random.nextInt(4)}", spokenForms = listOf("s${random.nextInt(4)}", "r${random.nextInt(4)}")))
                1 -> l.allWords().randomOrNull(random)?.let { l.deleteWord(it.id) }
                2 -> l.save(Snippet(trigger = "phrase ${random.nextInt(4)}", text = "text $n"))
                3 -> l.allSnippets().randomOrNull(random)?.let { l.deleteSnippet(it.id) }
                4 -> l.save(QuickNote(title = "n$n", raw = "n$n", text = "n$n"))
                5 -> l.allNotes().randomOrNull(random)?.let { l.save(it.copy(text = "edit $n")) }
                else -> phone.settings.change { it.copy(mode = WritingMode.entries.random(random), englishLetters = random.nextBoolean()) }
            }
            if (random.nextInt(3) == 0) phone.sync(true)
        }
        repeat(3) { phones.forEach { it.sync(true) } }
        same(b.view, a.view, "after many edits"); same(c.view, b.view, "after many edits")
        clean("check-a", "check-b", "check-c")
    }

    /** The phone writes a meeting, the iPhone app's code reads it and writes it again (Android/Cases), and the phone reads that. */
    fun meetingForm(ours: String, theirs: String) {
        val first = Minutes.parse(ours)
        same(Minutes.parse(theirs), first, "the iPhone app's copy of a meeting")
        fun sorted(text: String) = walk(JSONObject(text)).toString()
        same(sorted(first.json()), sorted(ours), "what Android writes")
        check(first.actions.any { it.owner == "Me" && it.due == 1_798_848_000_000 }) { "The deadline moved: ${first.actions}" }
    }

    private fun walk(x: Any?): Any? = when (x) {
        is JSONObject -> x.keys().asSequence().associateWith { walk(x.get(it)) }.toSortedMap()
        is JSONArray -> List(x.length()) { walk(x.get(it)) }
        is Number -> x.toDouble()
        else -> x
    }

    /** A phone that had 0.1 keeps its history and words. */
    suspend fun upgrade() {
        context.deleteDatabase("check-old.db")
        context.openOrCreateDatabase("check-old.db", Context.MODE_PRIVATE, null).use { db: SQLiteDatabase ->
            db.execSQL("CREATE TABLE dictation(id TEXT PRIMARY KEY, created INTEGER NOT NULL, seconds REAL NOT NULL, heard TEXT NOT NULL, text TEXT NOT NULL, engine TEXT NOT NULL, problem TEXT)")
            db.execSQL("CREATE INDEX dictation_created ON dictation(created)")
            db.execSQL("CREATE TABLE word(id TEXT PRIMARY KEY, created INTEGER NOT NULL, term TEXT NOT NULL, spoken TEXT NOT NULL)")
            db.execSQL("INSERT INTO dictation VALUES('a', 5, 1.5, 'um hi', 'Hi', 'TinyASR', NULL)"); db.execSQL("INSERT INTO word VALUES('b', 6, 'Jugal', 'jugaal\njuggle')")
            db.version = 1
        }
        Library(context, "check-old.db").use { library ->
            library.load()
            same(library.history.value.single(), Dictation("a", 5, 1.5, "um hi", "Hi", "TinyASR"), "old history")
            same(library.dictionary.value.single().spokenForms, listOf("jugaal", "juggle"), "old words")
            library.save(QuickNote(title = "t", raw = "r", text = "x"))
            same(library.notes.value.size, 1, "a note in an upgraded library")
        }
        context.deleteDatabase("check-old.db")
    }
}
