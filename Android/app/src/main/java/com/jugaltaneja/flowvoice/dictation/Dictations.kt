package com.jugaltaneja.flowvoice.dictation

import android.Manifest
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.SystemClock
import com.jugaltaneja.flowvoice.FlowVoice
import com.jugaltaneja.flowvoice.data.Dictation
import com.jugaltaneja.flowvoice.data.Engine
import com.jugaltaneja.flowvoice.data.Secrets
import com.jugaltaneja.flowvoice.data.Settings
import com.jugaltaneja.flowvoice.speech.ElevenLabs
import com.jugaltaneja.flowvoice.speech.OfflineSpeech
import com.jugaltaneja.flowvoice.speech.Problem
import com.jugaltaneja.flowvoice.speech.Wav
import com.jugaltaneja.flowvoice.text.Writing
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.IOException

sealed interface DictationState {
    data object Idle : DictationState
    data class Listening(val since: Long, val silence: Microphone.Silence = Microphone.Silence.None) : DictationState
    data object Working : DictationState
}

sealed interface Outcome {
    /** `note` says what was different from usual, such as another speech engine. */
    data class Text(val text: String, val note: String?, val dictation: Dictation) : Outcome
    data class Failed(val message: String) : Outcome
    data object Cancelled : Outcome
}

/** Runs one dictation at a time: microphone, speech, cleanup, history. Shared by the floating button and the app. */
class Dictations(private val app: FlowVoice) {
    private val now = MutableStateFlow<DictationState>(DictationState.Idle)
    private val loud = MutableStateFlow(0f)
    val state: StateFlow<DictationState> = now
    val level: StateFlow<Float> = loud

    private var microphone: Microphone? = null
    private var live: OfflineSpeech.Live? = null
    private var work: Job? = null
    private var onEnd: (Outcome) -> Unit = {}
    private var history = true
    private val sounds by lazy { app.getSystemService(AudioManager::class.java) }
    // Pauses music and podcasts, which carry on afterwards.
    private val focus = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_EXCLUSIVE)
        .setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ASSISTANT).setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build())
        .build()

    /** What stops a dictation from starting, or null. */
    fun missing(): String? {
        val settings = app.settings.value
        return when {
            app.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED -> "Open FlowVoice and allow the microphone"
            settings.engine == null -> "Open FlowVoice and choose a speech engine"
            settings.engine == Engine.ElevenLabs && app.secrets.get(Secrets.Name.ElevenLabs).isEmpty() && backup(settings) == null -> "Open FlowVoice and enter your ElevenLabs key"
            settings.engine != Engine.ElevenLabs && !app.models.isReady(settings.engine) -> "${settings.engine.title} is not downloaded yet. Open FlowVoice"
            else -> null
        }
    }

    /** With `keeps`, the dictation joins the history when the person keeps one. A quick note is saved as a note instead. */
    fun start(keeps: Boolean = true, end: (Outcome) -> Unit) {
        if (now.value != DictationState.Idle) return
        if (app.recorder.busy) { end(Outcome.Failed("A meeting is being recorded. Stop it first")); return }
        missing()?.let { end(Outcome.Failed(it)); return }
        val settings = app.settings.value
        val mine: Microphone
        try {
            if (settings.engine != null && settings.engine != Engine.ElevenLabs) live = app.offline.start(settings.engine, settings.language, terms())
            val listener = live
            mine = Microphone(
                onSound = { listener?.feed(it) },
                onLevel = { loud.value = it },
                onSilence = { kind -> app.scope.launch { (now.value as? DictationState.Listening)?.let { now.value = it.copy(silence = kind) } } },
                onLimit = { app.scope.launch { finish() } },
            )
            mine.start()
        } catch (e: Problem) { drop(); end(Outcome.Failed(e.message!!)); return }
        sounds.requestAudioFocus(focus)
        microphone = mine
        onEnd = end
        history = keeps
        now.value = DictationState.Listening(SystemClock.elapsedRealtime())
    }

    fun cancel() {
        when (now.value) {
            is DictationState.Listening -> { microphone?.stop(); live?.cancel(); drop(); end(Outcome.Cancelled) }
            DictationState.Working -> work?.cancel()
            DictationState.Idle -> Unit
        }
    }

    fun finish() {
        val listening = now.value as? DictationState.Listening ?: return
        now.value = DictationState.Working
        loud.value = 0f
        val recorder = microphone
        val listener = live
        microphone = null
        live = null
        work = app.scope.launch {
            val outcome = try {
                val pcm = withContext(Dispatchers.IO) { recorder?.stop() ?: ByteArray(0) }
                sounds.abandonAudioFocusRequest(focus)
                when {
                    listening.silence == Microphone.Silence.Blocked -> { listener?.cancel(); Outcome.Failed("Android gave the microphone to another app. Try again") }
                    listening.silence == Microphone.Silence.NoSound -> { listener?.cancel(); Outcome.Failed("The microphone sent no sound") }
                    Wav.seconds(pcm) < .4 -> { listener?.cancel(); Outcome.Failed("That was too short") }
                    else -> transcribe(pcm, listener)
                }
            } catch (e: CancellationException) { Outcome.Cancelled }
            end(outcome)
        }
    }

    private suspend fun transcribe(pcm: ByteArray, listener: OfflineSpeech.Live?): Outcome {
        val item = Dictation(seconds = Wav.seconds(pcm), heard = "", text = "", engine = "")
        return try {
            val (done, note) = process(item, pcm, listener)
            if (done.text.isBlank() && !Writing.isFormatting(done.text)) return Outcome.Failed("No speech heard")
            if (history && app.settings.value.saveHistory && !Writing.isFormatting(done.text)) app.library.save(done)
            Outcome.Text(done.text, note, done)
        } catch (e: Problem) {
            keep(item, pcm, e.message!!)
            Outcome.Failed("${e.message}. The recording is kept in FlowVoice")
        }
    }

    /** A dictation is never lost because a service failed. */
    private suspend fun keep(item: Dictation, pcm: ByteArray, problem: String) {
        try { withContext(Dispatchers.IO) { app.library.recording(item.id).writeBytes(pcm) } } catch (e: IOException) { return }
        app.library.save(item.copy(problem = problem))
    }

    /** Tries a kept recording again. Returns what went wrong, or null. */
    suspend fun retry(item: Dictation): String? {
        if (now.value != DictationState.Idle) return "Finish the current dictation first"
        now.value = DictationState.Working
        return try {
            val file = app.library.recording(item.id)
            val pcm = withContext(Dispatchers.IO) { if (file.exists()) file.readBytes() else null } ?: return "The recording is no longer there"
            val (done, _) = process(item, pcm, null)
            if (done.text.isBlank()) return "No speech heard"
            app.library.save(done.copy(problem = null))
            withContext(Dispatchers.IO) { file.delete() }
            null
        } catch (e: Problem) { e.message } finally { now.value = DictationState.Idle }
    }

    private suspend fun process(item: Dictation, pcm: ByteArray, listener: OfflineSpeech.Live?): Pair<Dictation, String?> {
        val settings = app.settings.value
        var engine = settings.engine ?: throw Problem("Choose a speech engine in Settings")
        var note: String? = null
        val heard = if (engine == Engine.ElevenLabs) {
            try {
                val key = app.secrets.get(Secrets.Name.ElevenLabs)
                if (key.isEmpty()) throw Problem("There is no ElevenLabs key")
                ElevenLabs.transcribe(pcm, key, settings, app.library.dictionary.value)
            } catch (e: Problem) {
                engine = backup(settings) ?: throw e
                note = "${e.message}, so ${engine.title} was used"
                app.offline.transcribe(pcm, engine, settings.language, terms())
            }
        } else listener?.finish(pcm) ?: app.offline.transcribe(pcm, engine, settings.language, terms())
        if (heard.isBlank()) return item to note
        val clean = withContext(Dispatchers.Default) { Writing.clean(heard, settings, app.words(), app.secrets) }
        return item.copy(heard = heard, text = clean.text, engine = engine.title, language = settings.language.iphone, tone = settings.tone.name.replaceFirstChar { it.lowercase() }) to (note ?: clean.note)
    }

    private fun backup(settings: Settings) = listOf(Engine.Nemotron, Engine.Tiny).firstOrNull { it != settings.engine && app.models.isReady(it) }
    private fun terms() = app.library.dictionary.value.map { it.term }

    private fun drop() { microphone = null; live = null; loud.value = 0f; sounds.abandonAudioFocusRequest(focus) }
    private fun end(outcome: Outcome) {
        now.value = DictationState.Idle
        loud.value = 0f
        val tell = onEnd
        onEnd = {}
        tell(outcome)
    }
}
