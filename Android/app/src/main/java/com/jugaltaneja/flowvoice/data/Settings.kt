package com.jugaltaneja.flowvoice.data

import android.content.Context
import android.content.SharedPreferences
import com.jugaltaneja.flowvoice.text.ToneStyle
import com.jugaltaneja.flowvoice.text.WritingMode
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow

enum class Engine(val title: String) { Tiny("TinyASR"), Nemotron("Nemotron 3.5"), ElevenLabs("ElevenLabs Scribe") }

/** Who tidies a dictation. The rules on this phone are the default; a text service is used only when chosen. */
enum class Cleanup(val title: String) { Local("On this phone"), OpenAI("OpenAI"), Groq("Groq"), Custom("Custom service") }

enum class Appearance(val title: String) { System("Same as the phone"), Light("Light"), Dark("Dark") }

enum class Region(val title: String, val host: String) {
    Global("Global", "api.elevenlabs.io"),
    India("India", "api.in.residency.elevenlabs.io"),
    UnitedStates("US", "api.us.elevenlabs.io"),
    Europe("EU", "api.eu.residency.elevenlabs.io"),
    Singapore("Singapore", "api.sg.residency.elevenlabs.io"),
}

data class Settings(
    /** Null until the person picks one. */
    val engine: Engine? = null,
    val language: SpokenLanguage = SpokenLanguage.Auto,
    /** The languages TinyASR listens for, as it names them (Tongues.kt). Empty until the person picks some. */
    val spoken: List<String> = emptyList(),
    /** Starts new paragraphs in a long dictation. */
    val paragraphs: Boolean = true,
    val englishLetters: Boolean = false,
    val mode: WritingMode = WritingMode.Natural,
    val tone: ToneStyle = ToneStyle.Casual,
    val cleanup: Cleanup = Cleanup.Local,
    val openAIModel: String = "gpt-6-luna",
    val groqModel: String = "openai/gpt-oss-120b",
    val region: Region = Region.Global,
    val scribeModel: String = "scribe_v3",
    /** Sends the sound to ElevenLabs while the person speaks, and shows the words as they come. */
    val liveWords: Boolean = false,
    val liveModel: String = "scribe_v3_live",
    /** Model names ElevenLabs listed for this key. */
    val foundModels: List<String> = emptyList(),
    /** Sends dictionary words to ElevenLabs as hints. Off by default, as on iPhone, because it costs more. */
    val keyterms: Boolean = false,
    /** Lets ElevenLabs leave out "um" and false starts. */
    val fillers: Boolean = true,
    /** The person's own style wishes, added to what a text service is asked. */
    val instructions: String = "",
    /** "Flow new line", "Flow email …" and similar at the start of a dictation. */
    val voiceCommands: Boolean = false,
    /** Any service that speaks OpenAI's format. */
    val customUrl: String = "",
    val customModel: String = "",
    /** Who writes meeting summaries. Local uses rules on this phone. */
    val summaries: Cleanup = Cleanup.Local,
    /** Who translates, proofreads and edits selected text. Null follows the service chosen for cleanup or summaries. */
    val edits: Cleanup? = null,
    /** Keeps every recording and text on this phone, whatever else is chosen. */
    val privacy: Boolean = false,
    /** Makes whispered speech louder before it is recognised. */
    val quiet: Boolean = false,
    /** Adds a word to the dictionary when the person corrects it after a dictation. */
    val learn: Boolean = false,
    /** Styles shown first. */
    val favourites: Set<WritingMode> = emptySet(),
    val appearance: Appearance = Appearance.System,
    /** Words a day, or 0 for no goal. */
    val dailyGoal: Int = 0,
    /** Words a minute the person types, for the time saved. */
    val typingSpeed: Int = 40,
    /** Summaries in English, whatever was spoken. */
    val englishSummaries: Boolean = true,
    /** Asks ElevenLabs who said what in meetings. */
    val speakers: Boolean = true,
    /** A notification when a calendar meeting starts. */
    val reminders: Boolean = false,
    /** The person has read what a meeting recording can and cannot hear. */
    val meetingExplained: Boolean = false,
    val showButton: Boolean = true,
    /** Shows the button even when no keyboard is open. */
    val alwaysShow: Boolean = false,
    val vibrate: Boolean = false,
    val saveHistory: Boolean = true,
    /** The person has read what the accessibility permission is for and agreed to go on. */
    val permissionExplained: Boolean = false,
    /** The floating button has typed something once, or the person closed the card that shows how it works. */
    val buttonTried: Boolean = false,
) {
    val styles: List<WritingMode> get() = WritingMode.entries.sortedBy { it !in favourites }
}

class SettingsStore(context: Context, name: String = "settings") {
    private val file: SharedPreferences = context.getSharedPreferences(name, Context.MODE_PRIVATE)
    private val state = MutableStateFlow(read())
    val flow: StateFlow<Settings> = state
    val value: Settings get() = state.value

    @Synchronized
    fun change(edit: (Settings) -> Settings) {
        val next = edit(state.value)
        write(next)
        state.value = next
    }

    /** Every choice as it is stored, for a backup. What the person agreed to on this phone is not a choice to carry over, and neither is a list of models. */
    fun export(): Map<String, Any> = file.all.filterKeys { it !in STAYS }.mapNotNull { (key, value) -> when (value) { is Set<*> -> key to value.map { it.toString() }.sorted(); null -> null; else -> key to value } }.toMap()
    /** Takes over choices from a backup. Anything of another kind than this version stores is left out. */
    @Synchronized
    fun import(values: Map<String, Any>) {
        // Every key is stored after this, so each value has something to be compared with.
        write(state.value)
        val now = file.all
        file.edit().apply {
            for ((key, value) in values) if (key !in STAYS) when {
                value is Boolean && now[key] is Boolean -> putBoolean(key, value)
                value is Long && now[key] is Int -> putInt(key, value.toInt())
                value is String && (now[key] is String || key == "edits") -> putString(key, value)
                value is List<*> && now[key] is Set<*> -> putStringSet(key, value.map { it.toString() }.toSet())
            }
        }.commit()
        state.value = read()
    }

    private inline fun <reified T : Enum<T>> SharedPreferences.choice(key: String, fallback: T): T =
        getString(key, null)?.let { saved -> enumValues<T>().firstOrNull { it.name == saved } } ?: fallback

    private fun read(): Settings {
        val d = Settings()
        return with(file) {
            Settings(
                engine = getString("engine", null)?.let { saved -> Engine.entries.firstOrNull { it.name == saved } },
                language = SpokenLanguage.of(getString("language", null)),
                spoken = getString("spoken", null)?.split(',')?.filter { it.isNotEmpty() } ?: d.spoken,
                paragraphs = getBoolean("paragraphs", d.paragraphs),
                englishLetters = getBoolean("englishLetters", d.englishLetters),
                mode = choice("mode", d.mode),
                tone = choice("tone", d.tone),
                cleanup = choice("cleanup", d.cleanup),
                openAIModel = getString("openAIModel", null) ?: d.openAIModel,
                groqModel = getString("groqModel", null) ?: d.groqModel,
                region = choice("region", d.region),
                scribeModel = getString("scribeModel", null) ?: d.scribeModel,
                liveWords = getBoolean("liveWords", d.liveWords),
                liveModel = getString("liveModel", null) ?: d.liveModel,
                foundModels = getString("foundModels", null)?.split('\n')?.filter { it.isNotEmpty() } ?: d.foundModels,
                edits = getString("edits", null)?.let { saved -> Cleanup.entries.firstOrNull { it.name == saved } },
                privacy = getBoolean("privacy", d.privacy),
                quiet = getBoolean("quiet", d.quiet),
                learn = getBoolean("learn", d.learn),
                favourites = getStringSet("favourites", null)?.mapNotNull { saved -> WritingMode.entries.firstOrNull { it.name == saved } }?.toSet() ?: d.favourites,
                appearance = choice("appearance", d.appearance),
                dailyGoal = getInt("dailyGoal", d.dailyGoal),
                typingSpeed = getInt("typingSpeed", d.typingSpeed),
                keyterms = getBoolean("keyterms", d.keyterms),
                showButton = getBoolean("showButton", d.showButton),
                fillers = getBoolean("fillers", d.fillers),
                voiceCommands = getBoolean("voiceCommands", d.voiceCommands),
                englishSummaries = getBoolean("englishSummaries", d.englishSummaries),
                speakers = getBoolean("speakers", d.speakers),
                reminders = getBoolean("reminders", d.reminders),
                meetingExplained = getBoolean("meetingExplained", d.meetingExplained),
                instructions = getString("instructions", null) ?: d.instructions,
                customUrl = getString("customUrl", null) ?: d.customUrl,
                customModel = getString("customModel", null) ?: d.customModel,
                summaries = choice("summaries", d.summaries),
                alwaysShow = getBoolean("alwaysShow", d.alwaysShow),
                vibrate = getBoolean("vibrate", d.vibrate),
                saveHistory = getBoolean("saveHistory", d.saveHistory),
                permissionExplained = getBoolean("permissionExplained", d.permissionExplained),
                buttonTried = getBoolean("buttonTried", d.buttonTried),
            )
        }
    }

    private fun write(s: Settings) = file.edit().apply {
        putString("engine", s.engine?.name)
        putString("language", if (s.language == SpokenLanguage.Auto) "" else s.language.iphone)
        putString("spoken", s.spoken.joinToString(","))
        putBoolean("paragraphs", s.paragraphs)
        putBoolean("englishLetters", s.englishLetters)
        putString("mode", s.mode.name)
        putString("tone", s.tone.name)
        putString("cleanup", s.cleanup.name)
        putString("openAIModel", s.openAIModel)
        putString("groqModel", s.groqModel)
        putString("region", s.region.name)
        putString("scribeModel", s.scribeModel)
        putBoolean("liveWords", s.liveWords)
        putString("liveModel", s.liveModel)
        putString("foundModels", s.foundModels.joinToString("\n"))
        putString("edits", s.edits?.name)
        putBoolean("privacy", s.privacy)
        putBoolean("quiet", s.quiet)
        putBoolean("learn", s.learn)
        putStringSet("favourites", s.favourites.map { it.name }.toSet())
        putString("appearance", s.appearance.name)
        putInt("dailyGoal", s.dailyGoal)
        putInt("typingSpeed", s.typingSpeed)
        putBoolean("keyterms", s.keyterms)
        putBoolean("showButton", s.showButton)
        putBoolean("fillers", s.fillers)
        putBoolean("voiceCommands", s.voiceCommands)
        putBoolean("englishSummaries", s.englishSummaries)
        putBoolean("speakers", s.speakers)
        putBoolean("reminders", s.reminders)
        putBoolean("meetingExplained", s.meetingExplained)
        putString("instructions", s.instructions)
        putString("customUrl", s.customUrl)
        putString("customModel", s.customModel)
        putString("summaries", s.summaries.name)
        putBoolean("alwaysShow", s.alwaysShow)
        putBoolean("vibrate", s.vibrate)
        putBoolean("saveHistory", s.saveHistory)
        putBoolean("permissionExplained", s.permissionExplained)
        putBoolean("buttonTried", s.buttonTried)
    }.apply()

    private companion object { val STAYS = setOf("engine", "spoken", "foundModels", "permissionExplained", "meetingExplained", "buttonTried", "reminders") }
}
