package com.jugaltaneja.flowvoice.sync

import com.jugaltaneja.flowvoice.data.Dictation
import com.jugaltaneja.flowvoice.data.Engine
import com.jugaltaneja.flowvoice.data.Library
import com.jugaltaneja.flowvoice.data.Meeting
import com.jugaltaneja.flowvoice.data.MeetingState
import com.jugaltaneja.flowvoice.data.Minutes
import com.jugaltaneja.flowvoice.data.QuickNote
import com.jugaltaneja.flowvoice.data.Region
import com.jugaltaneja.flowvoice.data.Secrets
import com.jugaltaneja.flowvoice.data.Segment
import com.jugaltaneja.flowvoice.data.Settings
import com.jugaltaneja.flowvoice.data.SettingsStore
import com.jugaltaneja.flowvoice.text.DictionaryEntry
import com.jugaltaneja.flowvoice.text.Snippet
import com.jugaltaneja.flowvoice.text.TextService
import com.jugaltaneja.flowvoice.text.WritingMode
import kotlinx.coroutines.delay
import org.json.JSONException
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.util.UUID

/** What this phone shares with the account, and how changes from the account are stored here. Follows AccountSyncSide.swift. */
class PhoneSide(
    private val library: Library, private val settings: SettingsStore, private val secrets: Secrets, private val cipher: SyncCipher, private val stateFile: File,
    /** True while a screen that edits one item is open. */
    private val editing: () -> Boolean = { false },
) : Side {
    var patience = 40_000L
    // Settings and keys are not in the database, so they are written only once the database has saved everything else.
    private val newSettings = mutableListOf<(Settings) -> Settings>()
    private val newKeys = LinkedHashMap<Secrets.Name, String>()
    private var chosen: Settings? = null

    /** The first word changes when new settings are added, so an updated phone reads the account again. */
    override val kinds: String get() = "a1 key set dict snip note meet" + if (settings.value.saveHistory) " hist" else ""
    override fun handles(id: String): Boolean = when (val kind = id.substringBefore('/')) {
        "key" -> id in KEYS
        "set" -> id in SETTINGS
        else -> kind in kinds.split(' ').drop(1)
    }

    override fun save(state: SyncState) = store(state, stateFile, cipher)
    override fun commit(changes: () -> Unit) {
        newSettings.clear(); newKeys.clear(); chosen = settings.value
        try {
            library.atomically(changes)
            if (newSettings.isNotEmpty()) settings.change { now -> newSettings.fold(now) { all, edit -> edit(all) } }
            newKeys.forEach(secrets::put)
        } finally { newSettings.clear(); newKeys.clear(); chosen = null }
    }
    override suspend fun ready() {
        val limit = System.nanoTime() + patience * 1_000_000
        while (editing()) { if (System.nanoTime() > limit) throw SyncProblem.Waiting(); delay(300) }
    }

    private fun setting(id: String, s: Settings): String = when (id) {
        "set/style" -> s.mode.title
        "set/instructions" -> s.instructions
        "set/region" -> s.region.title
        "set/model" -> s.scribeModel
        "set/openaimodel" -> s.openAIModel
        "set/groqmodel" -> s.groqModel
        "set/customurl" -> s.customUrl
        "set/custommodel" -> s.customModel
        "set/englishletters" -> yes(s.englishLetters)
        "set/fillers" -> yes(s.fillers)
        else -> yes(s.voiceCommands)
    }
    private fun yes(on: Boolean) = if (on) "yes" else "no"

    override fun read(agreed: (String) -> Fields?): Map<String, Fields> {
        val items = LinkedHashMap<String, Fields>()
        for ((id, name) in KEYS) (newKeys[name] ?: secrets.read(name)).let { if (it.isNotEmpty()) items[id] = mapOf("value" to it) }
        // A setting never changed anywhere is not an item, so a new device never replaces choices made elsewhere.
        val now = chosen ?: settings.value
        for (id in SETTINGS) { val value = setting(id, now); if (value != setting(id, DEFAULTS) || agreed(id) != null) items[id] = mapOf("value" to value) }
        for (entry in library.allWords()) if (entry.term.isNotBlank()) for (spoken in forms(entry)) items.putIfAbsent(cipher.name("dict", spoken), mapOf("spoken" to spoken, "term" to entry.term.trim()))
        for (snippet in library.allSnippets()) {
            val trigger = snippet.trigger.trim()
            val text = snippet.text.trim()
            if (trigger.isNotEmpty() && text.isNotEmpty()) items.putIfAbsent(cipher.name("snip", trigger), mapOf("trigger" to trigger, "text" to text))
        }
        for (note in library.allNotes()) items["note/" + note.id] = mapOf("text" to note.text, "raw" to note.raw, "title" to note.title, "created" to note.createdAt.toString(), "duration" to note.seconds.toString())
        for (meeting in library.allMeetings()) {
            val id = "meet/" + meeting.id
            val detail = library.minutesText(meeting.id) ?: continue
            val minutes = Minutes.parse(detail)
            if (meeting.state == MeetingState.Recording || meeting.state == MeetingState.Waiting || minutes.segments.isEmpty()) {
                // Still being prepared. Missing here must not read as deleted.
                agreed(id)?.let { items[id] = it }
                continue
            }
            items[id] = mapOf("text" to minutes.plain, "created" to meeting.createdAt.toString(), "detail" to detail)
        }
        if (settings.value.saveHistory) for (item in library.allHistory()) {
            if (item.problem != null) { agreed("hist/" + item.id)?.let { items["hist/" + item.id] = it }; continue }
            items["hist/" + item.id] = buildMap {
                put("text", item.text); put("raw", item.heard); put("created", item.createdAt.toString())
                put("engine", when (item.engine) { Engine.ElevenLabs.title -> "cloud"; Engine.Tiny.title, Engine.Nemotron.title -> "onDevice"; else -> item.engine })
                // Left out when unknown, so they never replace what another device has.
                if (item.language.isNotEmpty()) put("language", item.language)
                if (item.tone.isNotEmpty()) put("tone", item.tone)
                if (item.seconds > 0) put("duration", item.seconds.toString())
            }
        }
        return items
    }

    override fun apply(id: String, fields: Fields?) {
        KEYS[id]?.let { newKeys[it] = fields?.get("value").orEmpty().trim(); return }
        val name = id.substringAfter('/')
        when (id.substringBefore('/')) {
            "set" -> change(id, fields?.get("value") ?: setting(id, DEFAULTS))
            "dict" -> applyWord(id, fields)
            "snip" -> applySnippet(id, fields)
            "note" -> if (isId(name)) applyNote(name, fields)
            "meet" -> if (isId(name)) applyMeeting(name, fields)
            "hist" -> if (isId(name)) applyDictation(name, fields)
        }
    }

    private fun change(id: String, value: String) {
        val edit: (Settings) -> Settings = { s ->
            when (id) {
                "set/style" -> WritingMode.entries.firstOrNull { it.title == value }?.let { s.copy(mode = it) } ?: s
                "set/instructions" -> s.copy(instructions = value)
                "set/region" -> Region.entries.firstOrNull { it.title == value }?.let { s.copy(region = it) } ?: s
                "set/model" -> if (value.isEmpty()) s else s.copy(scribeModel = value)
                "set/openaimodel" -> if (value.isEmpty()) s else s.copy(openAIModel = TextService.current(value))
                "set/groqmodel" -> if (value.isEmpty()) s else s.copy(groqModel = TextService.current(value))
                "set/customurl" -> s.copy(customUrl = value)
                "set/custommodel" -> s.copy(customModel = value)
                "set/englishletters" -> s.copy(englishLetters = value == "yes")
                "set/fillers" -> s.copy(fillers = value == "yes")
                else -> s.copy(voiceCommands = value == "yes")
            }
        }
        newSettings += edit
        chosen = edit(chosen ?: settings.value)
    }

    private fun forms(entry: DictionaryEntry) = entry.spokenForms.map { it.trim() }.filter { it.isNotEmpty() }.ifEmpty { listOf(entry.term.trim()) }

    private fun applyWord(id: String, fields: Fields?) {
        val spoken = fields?.get("spoken").orEmpty().trim()
        val term = fields?.get("term").orEmpty().trim()
        if (fields != null && (spoken.isEmpty() || term.isEmpty() || cipher.name("dict", spoken) != id)) return
        // One entry here can hold several spoken forms. Each form is its own item in the account.
        for (entry in library.allWords()) {
            val forms = forms(entry)
            val left = forms.filter { cipher.name("dict", it) != id }
            if (left.size == forms.size) continue
            if (fields != null && entry.term.trim() == term) return
            if (left.isEmpty()) library.remove(Library.Kind.Words, entry.id) else library.write(entry.copy(spokenForms = left))
        }
        if (fields == null) return
        val same = library.allWords().firstOrNull { it.term.trim() == term }
        library.write(same?.copy(spokenForms = forms(same) + spoken) ?: DictionaryEntry(term = term, spokenForms = listOf(spoken)))
    }

    private fun applySnippet(id: String, fields: Fields?) {
        val matches = library.allSnippets().filter { cipher.name("snip", it.trigger) == id }
        if (fields == null) { matches.forEach { library.remove(Library.Kind.Snippets, it.id) }; return }
        val trigger = fields["trigger"].orEmpty().trim()
        val text = fields["text"].orEmpty().trim()
        if (trigger.isEmpty() || text.isEmpty() || cipher.name("snip", trigger) != id) return
        library.write(matches.firstOrNull()?.copy(text = text) ?: Snippet(trigger = trigger, text = text))
    }

    private fun applyNote(id: String, fields: Fields?) {
        if (fields == null) { library.remove(Library.Kind.Notes, id); return }
        val old = library.allNotes().firstOrNull { it.id == id }
        val text = fields["text"] ?: return
        if (text.isEmpty() && old == null) return
        val raw = fields["raw"].orEmpty()
        library.write(
            old?.copy(text = text, raw = raw.ifEmpty { old.raw }, title = fields["title"] ?: old.title)
                ?: QuickNote(id, created(fields), seconds(fields), fields["title"] ?: title(text), raw.ifEmpty { text }, text)
        )
    }

    private fun applyDictation(id: String, fields: Fields?) {
        if (fields == null) { library.remove(Library.Kind.History, id); return }
        val text = fields["text"].orEmpty()
        if (text.isEmpty()) return
        val old = library.allHistory().firstOrNull { it.id == id }
        val raw = fields["raw"].orEmpty()
        library.write(
            old?.copy(text = text, heard = raw.ifEmpty { old.heard }, seconds = seconds(fields).takeIf { it > 0 } ?: old.seconds)
                ?: Dictation(id, created(fields), seconds(fields), raw.ifEmpty { text }, text, fields["engine"].orEmpty(), null, fields["language"].orEmpty(), fields["tone"].orEmpty())
        )
    }

    private fun applyMeeting(id: String, fields: Fields?) {
        // The recording's file is removed a day later (Library.tidySounds).
        if (fields == null) { library.remove(Library.Kind.Meetings, id); return }
        val old = library.allMeetings().firstOrNull { it.id == id }
        val detail = fields["detail"]
        val minutes = try { detail?.let { Minutes.parse(it) } } catch (e: JSONException) { null }
        if (detail == null || minutes == null) {
            // Notes from an earlier Windows version are plain text.
            val text = fields["text"].orEmpty()
            if (old != null || text.isEmpty()) return
            val plain = Minutes(title(text), segments = listOf(Segment(speaker = "Transcript", text = text, start = 0.0, end = 0.0)))
            library.write(Meeting(id, created(fields), plain.title), plain.json())
            return
        }
        val meeting = old ?: Meeting(id, created(fields), minutes.title)
        val busy = meeting.state == MeetingState.Waiting || meeting.state == MeetingState.Recording
        // The text is stored as it came, so a meeting nobody changed here is never sent back.
        library.write(meeting.copy(title = minutes.title, seconds = minutes.seconds, state = if (busy) meeting.state else MeetingState.Ready, problem = if (busy) meeting.problem else null), detail)
    }

    override fun keepCopy(id: String, fields: Fields) {
        val text = when (id.substringBefore('/')) {
            "dict" -> "Dictionary entry replaced by another device: ${fields["spoken"]} = ${fields["term"]}"
            "snip" -> "Snippet replaced by another device: ${fields["trigger"]} = ${fields["text"]}"
            "note", "meet", "hist" -> fields["text"].orEmpty()
            else -> return
        }
        if (text.isNotEmpty()) library.write(QuickNote(title = "Kept from this phone", raw = text, text = text))
    }

    private fun isId(text: String) = runCatching { UUID.fromString(text).toString() == text }.getOrDefault(false)
    private fun created(fields: Fields): Long = fields["created"]?.toDoubleOrNull()?.takeIf { it >= 0 && it < 4_102_444_800_000 }?.toLong() ?: System.currentTimeMillis()
    private fun seconds(fields: Fields): Double = fields["duration"]?.toDoubleOrNull()?.takeIf { it.isFinite() && it >= 0 } ?: 0.0
    private fun title(text: String): String { val line = text.lineSequence().firstOrNull { it.isNotEmpty() } ?: "Note"; return if (line.length > 48) line.take(48) + "…" else line }

    companion object {
        private val KEYS = mapOf("key/elevenlabs" to Secrets.Name.ElevenLabs, "key/openai" to Secrets.Name.OpenAI, "key/groq" to Secrets.Name.Groq, "key/custom" to Secrets.Name.Custom)
        private val SETTINGS = listOf("style", "instructions", "region", "model", "openaimodel", "groqmodel", "customurl", "custommodel", "fillers", "commands", "englishletters").map { "set/$it" }
        private val DEFAULTS = Settings()

        // The state holds the last agreed values, so it is encrypted like everything else.
        fun store(state: SyncState, file: File, cipher: SyncCipher) {
            val items = JSONObject()
            for ((id, seen) in state.items) items.put(id, JSONObject().put("rev", seen.rev).put("fields", seen.fields?.let { JSONObject(it) } ?: JSONObject.NULL).put("unsupported", seen.unsupported))
            val text = JSONObject().put("cursor", state.cursor).put("vault", state.vault).put("kinds", state.kinds).put("items", items).toString()
            val next = File(file.path + ".new")
            FileOutputStream(next).use { it.write(cipher.seal("vault/state", mapOf("state" to text)).toByteArray()); it.fd.sync() }
            check(next.renameTo(file)) { "Could not save the sync state" }
        }
        fun load(file: File, cipher: SyncCipher): SyncState {
            val all = JSONObject(cipher.open("vault/state", file.readText())["state"]!!)
            val items = all.getJSONObject("items")
            return SyncState(all.getLong("vault"), all.getLong("cursor"), all.getString("kinds"), items.keys().asSequence().associateWithTo(HashMap()) { id ->
                val seen = items.getJSONObject(id)
                Seen(seen.getLong("rev"), if (seen.isNull("fields")) null else seen.getJSONObject("fields").let { f -> f.keys().asSequence().associateWith { f.getString(it) } }, seen.getBoolean("unsupported"))
            })
        }
    }
}
