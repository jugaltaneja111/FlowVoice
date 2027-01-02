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
import com.jugaltaneja.flowvoice.data.SpokenLanguage
import com.jugaltaneja.flowvoice.speech.ElevenLabs
import com.jugaltaneja.flowvoice.speech.LiveWords
import com.jugaltaneja.flowvoice.speech.OfflineSpeech
import com.jugaltaneja.flowvoice.speech.Paragraphs
import com.jugaltaneja.flowvoice.speech.Problem
import com.jugaltaneja.flowvoice.speech.Quiet
import com.jugaltaneja.flowvoice.speech.Wav
import com.jugaltaneja.flowvoice.text.EnglishLetters
import com.jugaltaneja.flowvoice.text.Scratch
import com.jugaltaneja.flowvoice.text.Writing
import com.jugaltaneja.flowvoice.text.WritingMode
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
    /** The person said only "scratch that". Nothing was written or saved. */
    data object Scratch : Outcome
    data object Cancelled : Outcome
}

/** Runs one dictation at a time: microphone, speech, cleanup, history. Shared by the floating button and the app. */
class Dictations(private val app: FlowVoice) {
    private val now = MutableStateFlow<DictationState>(DictationState.Idle)
    private val loud = MutableStateFlow(0f)
    val state: StateFlow<DictationState> = now
    val level: StateFlow<Float> = loud
    /** What ElevenLabs has understood so far, while the person is still speaking. */
    private val coming = MutableStateFlow("")
    val words: StateFlow<String> = coming

    private var microphone: Microphone? = null
    private var live: OfflineSpeech.Live? = null
    private var online: LiveWords? = null
    private var work: Job? = null
    private var onEnd: (Outcome) -> Unit = {}
    private var history = true
    private var raw = false
    private var scratch = false
    private val sounds by lazy { app.getSystemService(AudioManager::class.java) }
    // Pauses music and podcasts, which carry on afterwards.
    private val focus = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_EXCLUSIVE)
        .setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ASSISTANT).setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build())
        .build()

    /** What stops a dictation from starting, or null. */
    fun missing(): String? {
        val settings = app.rules()
        return when {
            app.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED -> "Open FlowVoice and allow the microphone"
            settings.engine == null && settings.privacy && app.settings.value.engine != null -> "Privacy Mode is on. Open FlowVoice and download an offline speech engine"
            settings.engine == null -> "Open FlowVoice and choose a speech engine"
            settings.engine == Engine.ElevenLabs && app.secrets.get(Secrets.Name.ElevenLabs).isEmpty() && backup(settings) == null -> "Open FlowVoice and enter your ElevenLabs key"
            settings.engine != Engine.ElevenLabs && app.listen(settings.engine, settings) == null -> app.lacks(settings.engine, settings) + ". Open FlowVoice"
            else -> null
        }
    }

    /**
     * With `keeps`, the dictation joins the history when the person keeps one. A quick note is saved as a note instead.
     * With `exact`, the words come back as they were heard, and a recording that fails is not kept: for a spoken instruction.
     * With `takesBack`, "scratch that" on its own ends in [Outcome.Scratch]. `likely` is true while there is something to take back.
     */
    fun start(keeps: Boolean = true, exact: Boolean = false, takesBack: Boolean = false, likely: Boolean = false, end: (Outcome) -> Unit) {
        if (now.value != DictationState.Idle) return
        if (app.recorder.busy) { end(Outcome.Failed("A meeting is being recorded. Stop it first")); return }
        missing()?.let { end(Outcome.Failed(it)); return }
        val settings = app.rules()
        val mine: Microphone
        coming.value = ""
        try {
            // A whispered recording is made louder as a whole, so nothing is recognised before it ends.
            if (!settings.quiet) {
                val key = app.secrets.get(Secrets.Name.ElevenLabs)
                if (settings.engine != null && settings.engine != Engine.ElevenLabs) live = app.offline.start(settings.engine, app.listen(settings.engine, settings).orEmpty(), terms() + if (likely) listOf(Scratch.WORDS) else emptyList())
                else if (settings.liveWords && key.isNotEmpty()) online = LiveWords(key, settings, app.library.dictionary.value) { coming.value = it }
            }
            val listener = live
            val words = online
            mine = Microphone(
                onSound = { listener?.feed(it); words?.feed(it) },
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
        raw = exact
        scratch = takesBack
        now.value = DictationState.Listening(SystemClock.elapsedRealtime())
    }

    fun cancel() {
        when (now.value) {
            is DictationState.Listening -> { microphone?.stop(); live?.cancel(); online?.cancel(); drop(); end(Outcome.Cancelled) }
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
        val words = online
        microphone = null
        live = null
        online = null
        work = app.scope.launch {
            val outcome = try {
                val pcm = withContext(Dispatchers.IO) { recorder?.stop() ?: ByteArray(0) }
                sounds.abandonAudioFocusRequest(focus)
                when {
                    listening.silence == Microphone.Silence.Blocked -> { listener?.cancel(); words?.cancel(); Outcome.Failed("Android gave the microphone to another app. Try again") }
                    listening.silence == Microphone.Silence.NoSound -> { listener?.cancel(); words?.cancel(); Outcome.Failed("The microphone sent no sound") }
                    Wav.seconds(pcm) < .4 -> { listener?.cancel(); words?.cancel(); Outcome.Failed("That was too short") }
                    else -> transcribe(pcm, listener, words)
                }
            } catch (e: CancellationException) { words?.cancel(); Outcome.Cancelled }
            end(outcome)
        }
    }

    private suspend fun transcribe(pcm: ByteArray, listener: OfflineSpeech.Live?, words: LiveWords?): Outcome {
        val item = Dictation(seconds = Wav.seconds(pcm), heard = "", text = "", engine = "")
        return try {
            val (done, note) = process(item, pcm, listener, words, raw, scratch)
            if (scratch && Scratch.isAlone(done.heard)) return Outcome.Scratch
            if (done.text.isBlank() && !Writing.isFormatting(done.text)) return Outcome.Failed("No speech heard")
            if (history && app.settings.value.saveHistory && !Writing.isFormatting(done.text)) app.library.save(done)
            Outcome.Text(done.text, note, done)
        } catch (e: Problem) {
            if (raw) return Outcome.Failed(e.message!!)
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
            val (done, _) = process(item, pcm)
            if (done.text.isBlank()) return "No speech heard"
            app.library.save(done.copy(problem = null))
            withContext(Dispatchers.IO) { file.delete() }
            null
        } catch (e: Problem) { e.message } finally { now.value = DictationState.Idle }
    }

    /** A recording from another app, as text. It does not join the history. */
    suspend fun read(pcm: ByteArray): Outcome {
        missing()?.let { if (app.rules().engine == null) return Outcome.Failed(it) }
        if (now.value != DictationState.Idle) return Outcome.Failed("Finish the current dictation first")
        now.value = DictationState.Working
        return try {
            val (done, note) = process(Dictation(seconds = Wav.seconds(pcm), heard = "", text = "", engine = ""), pcm)
            if (done.text.isBlank()) Outcome.Failed("No speech heard") else Outcome.Text(done.text, note, done)
        } catch (e: Problem) { Outcome.Failed(e.message!!) } finally { now.value = DictationState.Idle }
    }

    /** Tidies the words of an old dictation again, with the style chosen now. */
    suspend fun tidy(item: Dictation): String? {
        val settings = app.rules()
        val clean = withContext(Dispatchers.Default) { Writing.clean(paragraphs(item.heard, settings), settings, app.words(), app.secrets) }
        if (clean.text.isBlank() || Writing.isFormatting(clean.text)) return "Nothing was left after tidying, so the text stays as it was"
        app.library.save(item.copy(text = clean.text, tone = settings.tone.name.replaceFirstChar { it.lowercase() }))
        return clean.note
    }

    private suspend fun process(item: Dictation, recorded: ByteArray, listener: OfflineSpeech.Live? = null, words: LiveWords? = null, exact: Boolean = false, takesBack: Boolean = false): Pair<Dictation, String?> {
        val settings = app.rules()
        val pcm = if (settings.quiet) withContext(Dispatchers.Default) { Quiet.louder(recorded) } else recorded
        var engine = settings.engine ?: throw Problem("Choose a speech engine in Settings")
        var note: String? = null
        val heard = if (engine == Engine.ElevenLabs) {
            try {
                val key = app.secrets.get(Secrets.Name.ElevenLabs)
                if (key.isEmpty()) throw Problem("There is no ElevenLabs key")
                words?.finish() ?: ElevenLabs.transcribe(pcm, key, settings, app.library.dictionary.value)
            } catch (e: Problem) {
                engine = backup(settings) ?: throw e
                note = "${e.message}, so ${engine.title} was used"
                offline(pcm, engine, settings)
            }
        } else listener?.finish(pcm) ?: offline(pcm, engine, settings)
        if (heard.isBlank()) return item to note
        // Not tidied, because it is not text: it only says what to do.
        if (takesBack && Scratch.isAlone(heard)) return item.copy(heard = heard) to null
        if (exact) return item.copy(heard = heard, text = heard.trim(), engine = engine.title) to note
        val clean = withContext(Dispatchers.Default) { Writing.clean(paragraphs(heard, settings), settings, app.words(), app.secrets) }
        return item.copy(heard = heard, text = clean.text, engine = engine.title, language = settings.language.iphone, tone = settings.tone.name.replaceFirstChar { it.lowercase() }) to (note ?: clean.note)
    }

    private suspend fun offline(pcm: ByteArray, engine: Engine, settings: Settings) = app.offline.transcribe(pcm, engine, app.listen(engine, settings) ?: throw Problem(app.lacks(engine, settings)), terms())
    private fun backup(settings: Settings) = listOf(Engine.Nemotron, Engine.Tiny).firstOrNull { it != settings.engine && app.listen(it, settings) != null }
    /** Verbatim keeps the words as they came. */
    private fun paragraphs(heard: String, settings: Settings) = if (!settings.paragraphs || settings.mode == WritingMode.Verbatim) heard else
        Paragraphs.split(app, heard, if (settings.language != SpokenLanguage.Auto) settings.language.code else if (EnglishLetters.hasHindiScript(heard)) "hi" else "")
    private fun terms() = app.library.dictionary.value.map { it.term }

    private fun drop() { microphone = null; live = null; online = null; coming.value = ""; loud.value = 0f; sounds.abandonAudioFocusRequest(focus) }
    private fun end(outcome: Outcome) {
        now.value = DictationState.Idle
        loud.value = 0f
        coming.value = ""
        val tell = onEnd
        onEnd = {}
        tell(outcome)
    }
}
