package com.jugaltaneja.flowvoice

import android.content.Context
import com.jugaltaneja.flowvoice.data.ActionItem
import com.jugaltaneja.flowvoice.data.Appearance
import com.jugaltaneja.flowvoice.data.Backup
import com.jugaltaneja.flowvoice.data.Dictation
import com.jugaltaneja.flowvoice.data.Highlight
import com.jugaltaneja.flowvoice.data.Library
import com.jugaltaneja.flowvoice.data.Meeting
import com.jugaltaneja.flowvoice.data.MeetingState
import com.jugaltaneja.flowvoice.data.Minutes
import com.jugaltaneja.flowvoice.data.QuickNote
import com.jugaltaneja.flowvoice.data.Region
import com.jugaltaneja.flowvoice.data.Segment
import com.jugaltaneja.flowvoice.data.SettingsStore
import com.jugaltaneja.flowvoice.data.SpokenLanguage
import com.jugaltaneja.flowvoice.meeting.SoundReader
import com.jugaltaneja.flowvoice.meeting.SoundWriter
import com.jugaltaneja.flowvoice.speech.Problem
import com.jugaltaneja.flowvoice.text.DictionaryEntry
import com.jugaltaneja.flowvoice.text.Snippet
import com.jugaltaneja.flowvoice.text.ToneStyle
import com.jugaltaneja.flowvoice.text.WritingMode
import java.io.ByteArrayOutputStream
import java.io.File
import kotlin.math.sin

/**
 * Android writes a backup, the iPhone app's own Swift types read it and write it again, and Android takes that one in.
 * emulator.py carries the files between the two halves.
 */
internal class BackupChecks(private val context: Context) {
    private val day = 1_767_225_600_000
    private fun id(n: Int) = "0b9a0000-0000-4000-8000-%012d".format(n)
    private fun same(got: Any?, want: Any?, what: String) = check(got == want) { "$what\n  got  $got\n  want $want" }
    private fun clean(name: String) { context.deleteDatabase("$name.db"); context.deleteSharedPreferences(name) }
    private val dictations = listOf(Dictation(id(1), day, 2.5, "um नमस्ते", "नमस्ते 😀", "TinyASR", null, "hi-IN", "casual"), Dictation(id(2), day + 5, 1.0, "hi", "Hi", "ElevenLabs Scribe", null, "en-US", "veryCasual"))
    private val minutes = Minutes("Fee / review", "Agreed.", listOf("50,000"), "en-US", 3.0, listOf(Segment(id(6).uppercase(), "Priya", "ठीक है", 0.0, 1.5), Segment(id(7).uppercase(), "Me", "Fine", 1.5, 3.0)),
        listOf(ActionItem(id(8).uppercase(), "Send the letter", "Priya", day + 86_400_000, false, "send it"), ActionItem(id(9).uppercase(), "Book", null, null, true)), listOf(Highlight(id(10).uppercase(), 1.0, "Marked")))

    fun write() {
        clean("check-full")
        Library(context, "check-full.db").use { library ->
            val store = SettingsStore(context, "check-full")
            store.change { it.copy(mode = WritingMode.Chat, favourites = setOf(WritingMode.Email, WritingMode.Hinglish), tone = ToneStyle.VeryCasual, region = Region.UnitedStates, appearance = Appearance.Dark, dailyGoal = 300, language = SpokenLanguage.of("mr-IN"), instructions = "British spelling", customUrl = "https://example.com/v1", customModel = "m") }
            dictations.forEach(library::write)
            library.write(Dictation(id(3), day, 1.0, "", "", "", "no connection"))
            library.write(QuickNote(id(4), day, 4.0, "Lamp", "um lamp", "Lamp")); library.write(DictionaryEntry(id(5), "Zyntra", listOf("zintra", "sintra"), day)); library.write(Snippet(id(11), "my address", "12, M.G. Road\n  Pune", day))
            val sound = library.sound("${id(12)}.aac").apply { delete() }
            SoundWriter(sound).use { out -> val pcm = ByteArray(96_000).also { for (i in 0 until 48_000) { val v = (sin(i * .1) * 9000).toInt(); it[i * 2] = v.toByte(); it[i * 2 + 1] = (v shr 8).toByte() } }; out.write(pcm, pcm.size) }
            library.write(Meeting(id(12), day, minutes.title, 3.0, MeetingState.Ready, audio = sound.name, done = 3.0), minutes.json())
            File(context.filesDir, "android.fvbackup").outputStream().use { Backup.seal(Backup.make(context, library, store, true), PASSPHRASE, it) }
            sound.delete()
        }
        clean("check-full")
    }

    suspend fun read(): String {
        val file = File(context.filesDir, "iphone.fvbackup")
        fun refused(what: String, why: String, bytes: ByteArray, passphrase: String = PASSPHRASE) = same((runCatching { Backup.open(bytes.inputStream(), passphrase) }.exceptionOrNull() as? Problem)?.message?.contains(why), true, what)
        refused("a wrong passphrase", "passphrase is wrong", file.readBytes(), "not the right one")
        refused("a damaged file", "passphrase is wrong", file.readBytes().also { it[200] = (it[200] + 1).toByte() })
        refused("another file", "not a FlowVoice backup", ByteArray(5_000))
        val backup = file.inputStream().use { Backup.open(it, PASSPHRASE) }
        same(listOf(backup.meetings, backup.notes, backup.words, backup.snippets, backup.dictations, backup.recordings), listOf(1, 1, 1, 1, 2, 1), "what is in it")
        clean("check-empty")
        Library(context, "check-empty.db").use { library ->
            // One of them is here already, in a newer form.
            library.write(QuickNote(id(4), day, 4.0, "Lamp", "um lamp", "Lamp, changed here"))
            same(backup.merge(library), 5, "how many were added"); same(backup.merge(library), 0, "a second time adds nothing")
            // The iPhone app does not know which engine on the phone it was.
            same(library.allHistory().map { it.copy(engine = "") }.toSet(), dictations.map { it.copy(engine = "") }.toSet(), "the history")
            same(library.allNotes().single().text, "Lamp, changed here", "what was here stays")
            same(library.allWords().single(), DictionaryEntry(id(5), "Zyntra", listOf("zintra", "sintra"), day), "the dictionary"); same(library.allSnippets().single(), Snippet(id(11), "my address", "12, M.G. Road\n  Pune", day), "the snippets")
            val meeting = library.allMeetings().single()
            same(Minutes.parse(library.minutesText(meeting.id)!!).let { it.copy(actions = it.actions.sortedBy { a -> a.id }) }, minutes, "the meeting")
            val sound = library.sound(meeting.audio!!)
            val seconds = SoundReader(sound).use { reader -> val out = ByteArrayOutputStream(); while (true) out.write(reader.next() ?: break); out.size() / 32_000.0 }
            check(sound.extension == "m4a" && seconds in 2.8..3.3) { "The recording: ${sound.name}, $seconds s" }
            sound.delete()
        }
        val store = SettingsStore(context, "check-empty")
        store.change { it.copy(customUrl = "https://mine.example/v1", customModel = "mine") }
        backup.apply(store)
        store.value.let { s ->
            same(listOf(s.mode, s.favourites, s.tone, s.region, s.language.title, s.instructions, s.privacy), listOf(WritingMode.Chat, setOf(WritingMode.Email, WritingMode.Hinglish), ToneStyle.VeryCasual, Region.UnitedStates, "Marathi", "British spelling", true), "the choices, with Privacy Mode on")
            same(s.customUrl + s.customModel, "https://mine.example/v1mine", "a key here never goes to an address from a file")
        }
        clean("check-empty")
        return "${backup.total} rows"
    }

    companion object { const val PASSPHRASE = "tëst पासफ्रेज़ 12" }
}
