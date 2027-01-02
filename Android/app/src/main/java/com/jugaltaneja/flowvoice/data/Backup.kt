package com.jugaltaneja.flowvoice.data

import android.content.Context
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import com.jugaltaneja.flowvoice.BuildConfig
import com.jugaltaneja.flowvoice.speech.Problem
import com.jugaltaneja.flowvoice.text.DictionaryEntry
import com.jugaltaneja.flowvoice.text.Snippet
import com.jugaltaneja.flowvoice.text.ToneStyle
import com.jugaltaneja.flowvoice.text.WritingMode
import java.io.File
import java.io.InputStream
import java.io.OutputStream
import java.nio.ByteBuffer
import java.security.GeneralSecurityException
import java.security.SecureRandom
import java.util.Date
import java.util.UUID
import javax.crypto.Cipher
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.PBEKeySpec
import javax.crypto.spec.SecretKeySpec

/**
 * An encrypted backup in the iPhone app's own format (DataSafetyView.swift), so a file made on one can be read on the
 * other. Keys to services are never in it.
 */
class Backup internal constructor(private val root: Map<String, Any>) {
    val meetings get() = rows("meetingRows").size
    val notes get() = rows("quickNoteRows").size
    val words get() = rows("dictionaryEntryRows").size
    val snippets get() = rows("voiceSnippetRows").size
    val dictations get() = rows("dictationRecordRows").size
    val total get() = meetings + notes + words + snippets + dictations
    internal val sounds: Map<String, ByteArray> = when (val all = root["recordings"]) {
        // Swift writes a dictionary whose keys are not text as a list of keys and values by turns.
        is List<*> -> all.chunked(2).mapNotNull { (it.getOrNull(0) as? String)?.lowercase()?.let { id -> (it.getOrNull(1) as? ByteArray)?.let { sound -> id to sound } } }.toMap()
        is Map<*, *> -> all.entries.mapNotNull { (it.key as? String)?.lowercase()?.let { id -> (it.value as? ByteArray)?.let { sound -> id to sound } } }.toMap()
        else -> emptyMap()
    }
    val recordings get() = sounds.size

    @Suppress("UNCHECKED_CAST")
    private fun rows(name: String) = (root[name] as? List<*>).orEmpty().filterIsInstance<Map<*, *>>() as List<Map<String, Any>>

    /** Adds what is not here yet. What is here already stays as it is. Returns how many were added. */
    internal fun merge(library: Library): Int {
        var added = 0
        val written = mutableListOf<File>()
        fun <T> add(name: String, known: List<String>, read: Map<String, Any>.(String) -> T, write: (T) -> Unit) {
            val seen = known.map { it.lowercase() }.toHashSet()
            for (row in rows(name)) { val id = row.id(); if (seen.add(id)) { write(row.read(id)); added++ } }
        }
        try {
            library.atomically {
                add("quickNoteRows", library.allNotes().map { it.id }, { QuickNote(it, time("createdAt"), double("durationSeconds"), text("title"), text("rawText"), text("cleanedText")) }, library::write)
                add("dictionaryEntryRows", library.allWords().map { it.id }, { DictionaryEntry(it, text("term"), texts("spokenForms"), time("createdAt")) }, library::write)
                add("voiceSnippetRows", library.allSnippets().map { it.id }, { Snippet(it, text("triggerPhrase"), text("templateText"), time("createdAt")) }, library::write)
                add("dictationRecordRows", library.allHistory().map { it.id }, {
                    Dictation(it, time("createdAt"), double("durationSeconds"), text("rawText"), text("cleanedText"), (this["androidEngine"] as? String) ?: text("engineRaw"), null, text("languageCode"), text("toneRaw"))
                }, library::write)
                add("meetingRows", library.allMeetings().map { it.id }, { id -> meeting(id) }) { (meeting, minutes) ->
                    val sound = sounds[meeting.id]?.let { bytes -> library.sound("${meeting.id}.${kind(bytes)}").also { written += it; it.writeBytes(bytes) } }
                    library.write(meeting.copy(audio = sound?.name), minutes.json())
                }
            }
        } catch (e: Exception) { written.forEach { it.delete() }; throw e }
        return added
    }

    private fun Map<String, Any>.meeting(id: String): Pair<Meeting, Minutes> {
        @Suppress("UNCHECKED_CAST") fun parts(name: String) = (this[name] as? List<*>).orEmpty().filterIsInstance<Map<*, *>>() as List<Map<String, Any>>
        val minutes = Minutes(
            text("title"), text("summary"), texts("takeaways"), text("languageCode"), double("durationSeconds"),
            parts("segments").map { Segment(it.id().uppercase(), it.text("speakerLabel"), it.text("text"), it.double("startTime"), it.double("endTime")) }.sortedBy { it.start },
            parts("actionItems").map { ActionItem(it.id().uppercase(), it.text("title"), it["owner"] as? String, (it["dueDate"] as? Date)?.time, it["isCompleted"] as? Boolean ?: false, it.text("sourceExcerpt")) },
            parts("highlights").map { Highlight(it.id().uppercase(), it.double("timestamp"), it.text("note")) },
        )
        return Meeting(id, time("createdAt"), minutes.title, minutes.seconds, done = minutes.seconds, named = true) to minutes
    }

    /** Takes over the writing and speech choices, and turns Privacy Mode on so that nothing is sent before the person has looked at them. */
    internal fun apply(store: SettingsStore) {
        val s = root["settings"] as? Map<*, *> ?: return
        val before = store.value
        @Suppress("UNCHECKED_CAST") val own = s["android"] as? Map<String, Any>
        if (own != null) store.import(own) else {
            val eleven = s["elevenLabs"] as? Map<*, *> ?: emptyMap<Any, Any>()
            fun model(list: Map<*, *>, name: String) = ((list["custom" + name.replaceFirstChar { it.uppercase() }] as? String)?.trim()?.ifEmpty { null } ?: list[name] as? String)?.trim()?.ifEmpty { null }
            store.change { now ->
                now.copy(
                    mode = mode(s["writingMode"]) ?: now.mode, favourites = (s["favourites"] as? List<*>)?.mapNotNull(::mode)?.toSet() ?: now.favourites,
                    instructions = (s["writingInstructions"] as? String)?.take(400) ?: now.instructions, voiceCommands = s["voiceCommands"] as? Boolean ?: now.voiceCommands,
                    englishLetters = s["englishLetters"] as? Boolean ?: now.englishLetters, // The iPhone's first setting. Here FlowVoice goes on finding out the language by itself.
                    language = (s["languageCode"] as? String)?.takeIf { it != SpokenLanguage.Auto.iphone }?.let(SpokenLanguage::of) ?: now.language,
                    tone = ToneStyle.entries.firstOrNull { raw(it) == s["defaultTone"] } ?: now.tone, quiet = s["quietModeDefault"] as? Boolean ?: now.quiet,
                    region = Region.entries.firstOrNull { raw(it) == eleven["region"] } ?: now.region, scribeModel = model(eleven, "batchModelID") ?: now.scribeModel, liveModel = model(eleven, "realtimeModelID") ?: now.liveModel,
                    fillers = eleven["removeFillerWords"] as? Boolean ?: now.fillers, keyterms = eleven["usePersonalDictionaryAsKeyterms"] as? Boolean ?: now.keyterms, speakers = eleven["speakerDiarizationInNotetaker"] as? Boolean ?: now.speakers,
                    customUrl = ((s["custom"] as? Map<*, *>)?.get("baseURL") as? String) ?: now.customUrl, customModel = ((s["custom"] as? Map<*, *>)?.get("chatModel") as? String) ?: now.customModel,
                )
            }
        }
        // A key that is already here must not go to an address that came with a file.
        store.change { it.copy(privacy = true, customUrl = before.customUrl.ifBlank { it.customUrl }, customModel = if (before.customUrl.isBlank()) it.customModel else before.customModel) }
    }

    companion object {
        private val HEAD = "FLOWVOICE1".toByteArray()
        private const val SALT = 16
        private const val NONCE = 12
        /** The iPhone app opens no larger file. */
        const val LIMIT = 96 * 1024 * 1024
        const val LEAST = 12
        const val ENDING = "fvbackup"

        private fun key(passphrase: String, salt: ByteArray) = SecretKeySpec(SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256").generateSecret(PBEKeySpec(passphrase.toCharArray(), salt, 600_000, 256)).encoded, "AES")

        internal fun seal(plain: ByteArray, passphrase: String, out: OutputStream) {
            if (plain.size + 64 > LIMIT) throw Problem("The backup is larger than 96 MB. Leave the meeting audio out")
            val random = SecureRandom()
            val salt = ByteArray(SALT).also(random::nextBytes)
            val nonce = ByteArray(NONCE).also(random::nextBytes)
            val cipher = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.ENCRYPT_MODE, key(passphrase, salt), GCMParameterSpec(128, nonce)) }
            val sealed = cipher.doFinal(plain)
            out.write(HEAD); out.write(salt); out.write(nonce); out.write(sealed)
        }

        /** Opens a file and reads it. Says plainly when it is not a backup or the passphrase is wrong. */
        internal fun open(from: InputStream, passphrase: String): Backup {
            val all = java.io.ByteArrayOutputStream()
            val piece = ByteArray(65_536)
            while (all.size() <= LIMIT) { val n = from.read(piece); if (n < 0) break; all.write(piece, 0, n) }
            if (all.size() > LIMIT) throw Problem("This file is larger than 96 MB, so it is not a FlowVoice backup")
            val file = all.toByteArray()
            val start = HEAD.size + SALT + NONCE
            if (file.size < start + 16 || !file.copyOf(HEAD.size).contentEquals(HEAD)) throw Problem("This is not a FlowVoice backup")
            val plain = try {
                Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.DECRYPT_MODE, key(passphrase, file.copyOfRange(HEAD.size, HEAD.size + SALT)), GCMParameterSpec(128, file, HEAD.size + SALT, NONCE)) }.doFinal(file, start, file.size - start)
            } catch (e: GeneralSecurityException) { throw Problem("The passphrase is wrong, or the file is damaged") }
            val root = try { Plist.read(plain) } catch (e: Plist.Wrong) { throw Problem("This backup could not be read") }
            @Suppress("UNCHECKED_CAST")
            val said = root as? Map<String, Any> ?: throw Problem("This backup could not be read")
            if ((said["version"] as? Long) != 1L) throw Problem("This backup is from a newer version of FlowVoice. Update the app first")
            return Backup(said)
        }

        /** Everything on this phone, except keys and dictations that still wait to be written. */
        internal fun make(context: Context, library: Library, store: SettingsStore, sound: Boolean): ByteArray {
            val meetings = library.allMeetings().filter { it.state == MeetingState.Ready || it.state == MeetingState.Stopped }
            val sounds = ArrayList<Any>()
            if (sound) {
                var left = LIMIT.toLong() - 64
                for (m in meetings) {
                    val file = m.audio?.let(library::sound)?.takeIf { it.exists() } ?: continue
                    left -= file.length()
                    if (left <= 0) throw Problem("With the meeting audio the backup would be larger than 96 MB. Leave the audio out")
                    sounds += m.id.uppercase(); sounds += forApple(context, file)
                }
            }
            return Plist.write(linkedMapOf(
                "version" to 1, "settings" to settings(store), "recordings" to sounds,
                "meetingRows" to meetings.map { m -> row(m, Minutes.parse(library.minutesText(m.id)!!), sound) },
                "quickNoteRows" to library.allNotes().map { mapOf("id" to it.id.uppercase(), "title" to it.title, "rawText" to it.raw, "cleanedText" to it.text, "createdAt" to Date(it.createdAt), "durationSeconds" to it.seconds) },
                "dictionaryEntryRows" to library.allWords().map { mapOf("id" to it.id.uppercase(), "term" to it.term, "spokenForms" to it.spokenForms, "notes" to "", "createdAt" to Date(it.createdAt)) },
                "voiceSnippetRows" to library.allSnippets().map { mapOf("id" to it.id.uppercase(), "triggerPhrase" to it.trigger, "templateText" to it.text, "createdAt" to Date(it.createdAt)) },
                "dictationRecordRows" to library.allHistory().filter { it.problem == null }.map {
                    mapOf("id" to it.id.uppercase(), "rawText" to it.heard, "cleanedText" to it.text, "languageCode" to it.language.ifEmpty { "en-US" }, "toneRaw" to it.tone.ifEmpty { "casual" },
                        "engineRaw" to if (it.engine == Engine.ElevenLabs.title || it.engine == "cloud") "cloud" else "onDevice", "androidEngine" to it.engine, "durationSeconds" to it.seconds, "wordCount" to it.words, "createdAt" to Date(it.createdAt))
                },
            ))
        }

        private fun row(m: Meeting, all: Minutes, sound: Boolean): Map<String, Any> = buildMap {
            put("id", m.id.uppercase()); put("title", all.title); put("createdAt", Date(m.createdAt)); put("durationSeconds", all.seconds)
            if (sound && m.audio != null) put("audioFileName", m.audio)
            put("summary", all.summary); put("takeaways", all.takeaways); put("processingState", "ready"); put("languageCode", all.language)
            put("segments", all.segments.map { mapOf("id" to apple(it.id), "speakerLabel" to it.speaker, "text" to it.text, "startTime" to it.start, "endTime" to it.end) })
            put("actionItems", all.actions.map { a -> buildMap { put("id", apple(a.id)); put("title", a.title); a.owner?.let { put("owner", it) }; a.due?.let { put("dueDate", Date(it)) }; put("isCompleted", a.done); put("sourceExcerpt", a.source) } })
            put("highlights", all.highlights.map { mapOf("id" to apple(it.id), "timestamp" to it.at, "note" to it.note) })
        }

        private fun settings(store: SettingsStore): Map<String, Any> = store.value.let { s ->
            mapOf(
                "writingMode" to s.mode.title, "favourites" to s.favourites.map { it.title }, "writingInstructions" to s.instructions, "voiceCommands" to s.voiceCommands, "englishLetters" to s.englishLetters,
                "privacyMode" to s.privacy, "languageCode" to s.language.iphone, "defaultTone" to raw(s.tone), "quietModeDefault" to s.quiet,
                "custom" to mapOf("baseURL" to s.customUrl, "transcriptionModel" to "", "chatModel" to s.customModel),
                "elevenLabs" to mapOf("region" to raw(s.region), "keyboardMode" to if (s.liveWords) "realtime" else "batch", "realtimeModelID" to s.liveModel, "batchModelID" to s.scribeModel,
                    "removeFillerWords" to s.fillers, "usePersonalDictionaryAsKeyterms" to s.keyterms, "speakerDiarizationInNotetaker" to s.speakers),
                // The iPhone app passes over what it does not know.
                "android" to store.export(),
            )
        }

        private fun raw(value: Enum<*>) = value.name.replaceFirstChar { it.lowercase() }
        private fun mode(value: Any?) = WritingMode.entries.firstOrNull { it.title == value }
        private fun apple(id: String) = if (runCatching { UUID.fromString(id) }.isSuccess && id.length == 36) id.uppercase() else partId()
        private fun kind(sound: ByteArray) = if (sound.size > 12 && String(sound, 4, 4, Charsets.ISO_8859_1) == "ftyp") "m4a" else "aac"

        /** FlowVoice records AAC that survives a crash. An iPhone wants the same sound inside an MP4 file. */
        private fun forApple(context: Context, file: File): ByteArray {
            if (file.extension != "aac") return file.readBytes()
            val out = File.createTempFile("backup", ".m4a", context.cacheDir)
            val from = MediaExtractor()
            try {
                from.setDataSource(file.path)
                val track = (0 until from.trackCount).first { from.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true }
                from.selectTrack(track)
                val to = MediaMuxer(out.path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
                try {
                    val at = to.addTrack(from.getTrackFormat(track))
                    to.start()
                    val piece = ByteBuffer.allocate(65_536)
                    val info = MediaCodec.BufferInfo()
                    while (true) {
                        val n = from.readSampleData(piece, 0)
                        if (n < 0) break
                        info.set(0, n, from.sampleTime, MediaCodec.BUFFER_FLAG_KEY_FRAME)
                        to.writeSampleData(at, piece, info)
                        from.advance()
                    }
                    to.stop()
                } finally { to.release() }
                return out.readBytes()
            } catch (e: Exception) { return file.readBytes() } finally { from.release(); out.delete() }
        }
    }
}

private fun Map<String, Any>.id(): String = (this["id"] as? String)?.takeIf { runCatching { UUID.fromString(it) }.isSuccess && it.length == 36 }?.lowercase() ?: throw Problem("This backup could not be read")
private fun Map<String, Any>.text(name: String) = this[name] as? String ?: ""
private fun Map<String, Any>.texts(name: String) = (this[name] as? List<*>).orEmpty().filterIsInstance<String>()
private fun Map<String, Any>.double(name: String): Double = ((this[name] as? Number)?.toDouble() ?: 0.0).takeIf { it.isFinite() && it >= 0 } ?: 0.0
private fun Map<String, Any>.time(name: String): Long = (this[name] as? Date)?.time ?: throw Problem("This backup could not be read")
