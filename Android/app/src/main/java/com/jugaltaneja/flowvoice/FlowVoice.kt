package com.jugaltaneja.flowvoice

import android.app.Application
import android.content.Context
import com.jugaltaneja.flowvoice.calendar.Reminders
import com.jugaltaneja.flowvoice.data.Cleanup
import com.jugaltaneja.flowvoice.data.Engine
import com.jugaltaneja.flowvoice.data.Library
import com.jugaltaneja.flowvoice.data.Secrets
import com.jugaltaneja.flowvoice.data.Settings
import com.jugaltaneja.flowvoice.data.SettingsStore
import com.jugaltaneja.flowvoice.data.SpokenLanguage
import com.jugaltaneja.flowvoice.dictation.Aloud
import com.jugaltaneja.flowvoice.dictation.Dictations
import com.jugaltaneja.flowvoice.meeting.Recorder
import com.jugaltaneja.flowvoice.meeting.Transcripts
import com.jugaltaneja.flowvoice.speech.ModelState
import com.jugaltaneja.flowvoice.speech.ModelStore
import com.jugaltaneja.flowvoice.speech.OfflineSpeech
import com.jugaltaneja.flowvoice.speech.Tongues
import com.jugaltaneja.flowvoice.sync.Account
import com.jugaltaneja.flowvoice.sync.AccountSync
import com.jugaltaneja.flowvoice.text.Learning
import com.jugaltaneja.flowvoice.text.Vocabulary
import com.jugaltaneja.flowvoice.text.WordTable
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Everything here is made when it is first used, because the speech process starts this class too. */
class FlowVoice : Application() {
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    val settings by lazy { SettingsStore(this) }
    val secrets by lazy { Secrets(this) }
    val library by lazy { Library(this).also { scope.launch { it.load() } } }
    val models by lazy { ModelStore(this) }
    val offline by lazy { OfflineSpeech(this, scope) }
    val dictations by lazy { Dictations(this) }
    val aloud by lazy { Aloud(this) }
    val learning by lazy { Learning(this) }
    val recorder by lazy { Recorder(this) }
    val transcripts by lazy { Transcripts(this) }
    val account by lazy { Account(this) }
    val sync by lazy { AccountSync(this).also { it.watch() } }

    /** Set by a notification and cleared by the screen that shows it. */
    val opening = MutableStateFlow<Opening?>(null)
    fun words() = Vocabulary(library.dictionary.value, library.snippets.value)

    /** The settings as they may be used now. Privacy Mode keeps recordings and text on this phone, whatever services are chosen. */
    fun rules(): Settings = settings.value.let { s ->
        if (!s.privacy) s else s.copy(cleanup = Cleanup.Local, summaries = Cleanup.Local, edits = Cleanup.Local, engine = if (s.engine == Engine.ElevenLabs) offlineEngine(s) else s.engine)
    }
    /** A speech model that is on this phone, the better one first. */
    fun offlineEngine(s: Settings): Engine? = listOf(Engine.Tiny, Engine.Nemotron).firstOrNull { listen(it, s) != null }

    /** What an offline engine is told to listen for: one language, several to choose from, or "" to find out by itself. Null when it is not ready for that. */
    fun listen(engine: Engine, s: Settings): String? = when {
        !models.isReady(engine) -> null
        engine != Engine.Tiny -> s.language.code
        s.language == SpokenLanguage.Auto -> models.spoken(s).joinToString(",").ifEmpty { null }
        else -> Tongues.code(s.language, s.spoken)?.takeIf { models.state(ModelStore.model(Tongues.of(it)!!.pack)) == ModelState.Ready }
    }
    /** Why [listen] has no answer. */
    fun lacks(engine: Engine, s: Settings): String = when {
        !models.isReady(engine) -> "${engine.title} is not downloaded yet"
        s.language == SpokenLanguage.Auto -> "No language is turned on for TinyASR"
        Tongues.code(s.language, s.spoken) == null -> "TinyASR does not know ${s.language.title}"
        else -> "${s.language.title} is not downloaded for TinyASR yet"
    }

    private var started = false
    /** Once, when the app is first on the screen: picks up meetings that were cut off and sets the next reminder. */
    fun opened() {
        if (started) return
        started = true
        scope.launch { library.load(); transcripts.recover(); withContext(Dispatchers.IO) { Reminders.plan(this@FlowVoice) } }
    }

    override fun onCreate() {
        super.onCreate()
        WordTable.source = { assets.open("Words.tsv") }
    }

    companion object { fun of(context: Context) = context.applicationContext as FlowVoice }
}
