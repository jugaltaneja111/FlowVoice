package com.jugaltaneja.flowvoice.meeting

import android.net.Uri
import android.provider.OpenableColumns
import com.jugaltaneja.flowvoice.FlowVoice
import com.jugaltaneja.flowvoice.data.Cleanup
import com.jugaltaneja.flowvoice.data.Engine
import com.jugaltaneja.flowvoice.data.Meeting
import com.jugaltaneja.flowvoice.data.MeetingState
import com.jugaltaneja.flowvoice.data.Minutes
import com.jugaltaneja.flowvoice.data.Secrets
import com.jugaltaneja.flowvoice.data.Segment
import com.jugaltaneja.flowvoice.data.Settings
import com.jugaltaneja.flowvoice.speech.ElevenLabs
import com.jugaltaneja.flowvoice.speech.Problem
import com.jugaltaneja.flowvoice.speech.Wav
import com.jugaltaneja.flowvoice.text.Corrector
import com.jugaltaneja.flowvoice.text.EnglishLetters
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.IOException

/** Turns recorded meetings into text and a summary, one after the other. What is done is saved as it goes, so work stopped halfway continues from there. */
class Transcripts(private val app: FlowVoice) {
    data class Work(val id: String?, val title: String, val says: String, val share: Float? = null)

    private val state = MutableStateFlow<Work?>(null)
    val now: StateFlow<Work?> = state
    private var job: Job? = null

    /** After FlowVoice was closed or the phone died in the middle of something. */
    suspend fun recover() {
        if (app.recorder.busy || state.value != null) return
        for (meeting in app.library.meetings.value.filter { it.state == MeetingState.Recording }) {
            val file = meeting.audio?.let(app.library::sound)
            val seconds = withContext(Dispatchers.IO) { if (file == null || file.length() < 2000) 0.0 else try { SoundReader(file).use { it.length } } catch (e: Problem) { 0.0 } }
            if (seconds < 1) app.library.deleteMeeting(meeting.id)
            else app.library.change(meeting.id) { m, minutes -> m.copy(state = MeetingState.Waiting, problem = "The recording was cut off. Everything up to then is here") to minutes.copy(seconds = seconds) }
        }
        app.library.tidySounds()
        go()
    }

    /** Starts on whatever is waiting. */
    fun go() {
        if (job?.isActive == true) return
        state.value = Work(null, "", "Getting ready…")
        job = app.scope.launch {
            try {
                while (true) {
                    val next = app.library.meetings.value.filter { it.state == MeetingState.Waiting }.minByOrNull { it.createdAt } ?: break
                    state.value = Work(next.id, next.title, "Turning the recording into text…")
                    MeetingService.work(app)
                    work(next)
                }
            } finally { state.value = null }
        }
    }

    fun cancel(id: String) {
        if (state.value?.id != id) return
        job?.cancel()
        app.scope.launch { job?.join(); app.library.change(id) { m, minutes -> m.copy(state = MeetingState.Stopped, problem = "Stopped. The recording is kept") to minutes }; go() }
    }

    suspend fun again(id: String) {
        app.library.change(id) { m, minutes -> m.copy(state = MeetingState.Waiting, problem = null, done = 0.0) to minutes.copy(segments = emptyList()) }
        go()
    }

    private suspend fun work(meeting: Meeting) {
        val settings = app.rules()
        try {
            val note = transcribe(meeting, settings)
            val minutes = app.library.minutes(meeting.id) ?: return
            if (minutes.segments.isEmpty()) { stop(meeting.id, "No speech was heard in this recording"); return }
            val said = summarise(meeting.id, minutes, meeting.createdAt)
            app.library.change(meeting.id) { m, all -> m.copy(state = MeetingState.Ready, problem = listOfNotNull(meeting.problem, note, said).joinToString(". ").ifEmpty { null }) to all }
        } catch (e: CancellationException) { throw e } catch (e: Problem) { stop(meeting.id, e.message!!) } catch (e: IOException) { stop(meeting.id, "The phone could not read or save this meeting") }
    }
    private suspend fun stop(id: String, why: String) { app.library.change(id) { m, minutes -> m.copy(state = MeetingState.Stopped, problem = why) to minutes } }

    /** Returns what was different from usual, or null. */
    private suspend fun transcribe(meeting: Meeting, settings: Settings): String? {
        val file = meeting.audio?.let(app.library::sound)?.takeIf { it.exists() } ?: throw Problem("The recording is no longer on this phone")
        if (meeting.done >= meeting.seconds - .5 && meeting.done > 0) return null
        var engine = settings.engine ?: throw Problem("Choose a speech engine in Settings")
        var note: String? = null
        if (engine == Engine.ElevenLabs && meeting.done == 0.0) {
            try {
                val key = app.secrets.get(Secrets.Name.ElevenLabs).ifEmpty { throw Problem("There is no ElevenLabs key") }
                state.update { it?.copy(says = "ElevenLabs is listening to the recording…") }
                val said = ElevenLabs.meeting(file, key, settings, app.library.dictionary.value)
                val names = said.mapNotNull { it.speaker }.distinct()
                val segments = said.map { Segment(speaker = if (it.speaker == null || names.size < 2) "Speaker" else "Speaker ${names.indexOf(it.speaker) + 1}", text = spell(it.text, settings), start = it.start, end = it.end) }
                app.library.change(meeting.id) { m, minutes -> m.copy(done = meeting.seconds) to minutes.copy(segments = segments) }
                return null
            } catch (e: Problem) { note = "${e.message}, so the phone's own speech model was used" ; engine = backup(settings) ?: throw e }
        } else if (engine == Engine.ElevenLabs) engine = backup(settings) ?: throw Problem("Download an offline speech model to finish this meeting")
        if (app.listen(engine, settings) == null) throw Problem(app.lacks(engine, settings))
        offline(meeting, file, engine, settings)
        return note
    }

    private suspend fun offline(meeting: Meeting, file: java.io.File, engine: Engine, settings: Settings) = withContext(Dispatchers.IO) {
        val terms = app.library.dictionary.value.map { it.term }
        val language = app.listen(engine, settings) ?: throw Problem(app.lacks(engine, settings))
        SoundReader(file, meeting.done).use { sound ->
            val whole = maxOf(meeting.seconds, sound.length, 1.0)
            val cuts = Cuts()
            var from = meeting.done
            suspend fun piece(pcm: ByteArray, end: Boolean) {
                val to = from + Wav.seconds(pcm)
                val text = if (Cuts.silent(pcm) || Wav.seconds(pcm) < .3) "" else spell(app.offline.transcribe(pcm, engine, language, terms).trim(), settings)
                val start = from
                app.library.change(meeting.id) { m, minutes -> m.copy(done = if (end) maxOf(to, minutes.seconds) else to) to minutes.copy(seconds = maxOf(minutes.seconds, to), segments = if (text.isEmpty()) minutes.segments else minutes.segments + Segment(speaker = "Speaker", text = text, start = start, end = to)) }
                from = to
                state.update { it?.copy(share = (to / whole).coerceIn(0.0, 1.0).toFloat()) }
            }
            while (true) { val pcm = sound.next() ?: break; for (part in cuts.add(pcm)) piece(part, false) }
            piece(cuts.rest(), true)
        }
    }

    private fun backup(settings: Settings) = listOf(Engine.Nemotron, Engine.Tiny).firstOrNull { app.listen(it, settings) != null }
    private fun spell(text: String, settings: Settings): String { val spelt = Corrector.apply(text, app.library.dictionary.value); return if (settings.englishLetters) EnglishLetters.convert(spelt) else spelt }

    /** Writes the summary again, for example after the transcript was corrected. Returns what went wrong, or null. */
    suspend fun summariseAgain(id: String): String? {
        val meeting = app.library.meeting(id) ?: return null
        if (state.value != null) return "Another meeting is being worked on"
        state.value = Work(id, meeting.title, "Writing the summary…")
        MeetingService.work(app)
        return try { summarise(id, app.library.minutes(id) ?: return null, meeting.createdAt) } finally { state.value = null; go() }
    }

    /** Uses the service the person chose, or rules on this phone. A service that fails never leaves a meeting without a summary. */
    private suspend fun summarise(id: String, minutes: Minutes, day: Long): String? {
        val settings = app.rules()
        var problem: String? = null
        val made = if (settings.summaries == Cleanup.Local) null else try {
            Summary.write(minutes, settings, app.secrets) { says -> state.update { it?.copy(says = says, share = null) } }
        } catch (e: Problem) { problem = "${e.message}, so the phone's own rules wrote the summary"; null }
        val summary = made ?: withContext(Dispatchers.Default) { PhoneSummary.write(minutes) }
        val spell = { text: String -> spell(text, settings) }
        app.library.change(id) { m, all -> m to Summary.apply(all, summary, day, !m.named && all.title.startsWith(Recorder.UNTITLED), spell) }
        return problem
    }

    /** Takes in a recording or a video from elsewhere. Returns what is wrong, or null. */
    suspend fun import(from: Uri): String? {
        val name = withContext(Dispatchers.IO) { app.contentResolver.query(from, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { if (it.moveToFirst()) it.getString(0) else null } } ?: "Recording"
        val meeting = Meeting(title = name.substringBeforeLast('.').ifBlank { "Recording" }.take(80), state = MeetingState.Waiting, named = true)
        val file = app.library.sound(meeting.id + "." + name.substringAfterLast('.', "m4a").filter { it.isLetterOrDigit() }.take(5))
        try {
            val seconds = withContext(Dispatchers.IO) {
                (app.contentResolver.openInputStream(from) ?: throw IOException()).use { input -> file.outputStream().use { input.copyTo(it, 65_536) } }
                SoundReader(file).use { it.length }
            }
            app.library.save(meeting.copy(audio = file.name), Minutes(meeting.title, language = app.settings.value.language.iphone, seconds = seconds))
        } catch (e: Problem) { file.delete(); return e.message } catch (e: IOException) { file.delete(); return "The file could not be copied" } catch (e: SecurityException) { file.delete(); return "FlowVoice may not open this file" }
        go()
        return null
    }
}

/** Cuts a long recording into pieces a speech model can take, in pauses wherever there is one. */
internal class Cuts {
    private var held = ByteArray(0)
    private val levels = ArrayList<Int>()

    fun add(pcm: ByteArray): List<ByteArray> {
        held += pcm
        val done = mutableListOf<ByteArray>()
        while (true) {
            while ((levels.size + 1) * FRAME <= held.size) levels += level(held, levels.size * FRAME)
            val at = place() ?: return done
            done += held.copyOfRange(0, at * FRAME)
            held = held.copyOfRange(at * FRAME, held.size)
            levels.clear()
        }
    }
    fun rest(): ByteArray = held.also { held = ByteArray(0); levels.clear() }

    /** The frame to cut at: half a second of quiet after eight seconds, or the quietest moment once 28 seconds have passed. */
    private fun place(): Int? {
        if (levels.size < 8 * PER_SECOND) return null
        val sorted = levels.sorted()
        val quiet = maxOf(40, minOf(sorted[sorted.size / 10] * 2, sorted[sorted.size * 9 / 10] / 4))
        var run = 0
        for (i in 8 * PER_SECOND - GAP until levels.size) { run = if (levels[i] <= quiet) run + 1 else 0; if (run == GAP) return i - GAP / 2 }
        if (levels.size < 28 * PER_SECOND) return null
        return (12 * PER_SECOND until levels.size - 5).minByOrNull { i -> (i - 5..i + 5).sumOf { levels[it] } }
    }

    companion object {
        private const val PER_SECOND = 50
        private const val FRAME = Wav.BYTES_PER_SECOND / PER_SECOND
        private const val GAP = PER_SECOND / 2
        private fun level(pcm: ByteArray, from: Int): Int {
            var sum = 0.0
            for (i in from until from + FRAME step 2) { val v = (pcm[i].toInt() and 255 or (pcm[i + 1].toInt() shl 8)).toDouble(); sum += v * v }
            return kotlin.math.sqrt(sum / (FRAME / 2)).toInt()
        }
        /** Nothing loud enough to be speech. A speech model makes words up when it is given silence. */
        fun silent(pcm: ByteArray): Boolean = (0..pcm.size - FRAME step FRAME).count { level(pcm, it) > 60 } < 5
    }
}
