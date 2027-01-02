package com.jugaltaneja.flowvoice.data

import android.content.Context
import android.content.SharedPreferences
import com.jugaltaneja.flowvoice.text.ToneStyle
import com.jugaltaneja.flowvoice.text.WritingMode
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow

enum class Engine(val title: String) { Tiny("TinyASR"), Nemotron("Nemotron 3.5"), ElevenLabs("ElevenLabs Scribe") }

/** Who tidies a dictation. The rules on this phone are the default; a text service is used only when chosen. */
enum class Cleanup(val title: String) { Local("On this phone"), OpenAI("OpenAI"), Groq("Groq") }

enum class SpokenLanguage(val title: String, val code: String) {
    Auto("Automatic", ""), English("English", "en"), Hindi("Hindi", "hi")
}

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
    val englishLetters: Boolean = false,
    val mode: WritingMode = WritingMode.Natural,
    val tone: ToneStyle = ToneStyle.Casual,
    val cleanup: Cleanup = Cleanup.Local,
    val openAIModel: String = "gpt-6-luna",
    val groqModel: String = "openai/gpt-oss-120b",
    val region: Region = Region.Global,
    val scribeModel: String = "scribe_v3",
    /** Sends dictionary words to ElevenLabs as hints. Off by default, as on iPhone, because it costs more. */
    val keyterms: Boolean = false,
    val showButton: Boolean = true,
    /** Shows the button even when no keyboard is open. */
    val alwaysShow: Boolean = false,
    val vibrate: Boolean = false,
    val saveHistory: Boolean = true,
    /** The person has read what the accessibility permission is for and agreed to go on. */
    val permissionExplained: Boolean = false,
    /** The floating button has typed something once, or the person closed the card that shows how it works. */
    val buttonTried: Boolean = false,
)

class SettingsStore(context: Context) {
    private val file: SharedPreferences = context.getSharedPreferences("settings", Context.MODE_PRIVATE)
    private val state = MutableStateFlow(read())
    val flow: StateFlow<Settings> = state
    val value: Settings get() = state.value

    @Synchronized
    fun change(edit: (Settings) -> Settings) {
        val next = edit(state.value)
        write(next)
        state.value = next
    }

    private inline fun <reified T : Enum<T>> SharedPreferences.choice(key: String, fallback: T): T =
        getString(key, null)?.let { saved -> enumValues<T>().firstOrNull { it.name == saved } } ?: fallback

    private fun read(): Settings {
        val d = Settings()
        return with(file) {
            Settings(
                engine = getString("engine", null)?.let { saved -> Engine.entries.firstOrNull { it.name == saved } },
                language = choice("language", d.language),
                englishLetters = getBoolean("englishLetters", d.englishLetters),
                mode = choice("mode", d.mode),
                tone = choice("tone", d.tone),
                cleanup = choice("cleanup", d.cleanup),
                openAIModel = getString("openAIModel", null) ?: d.openAIModel,
                groqModel = getString("groqModel", null) ?: d.groqModel,
                region = choice("region", d.region),
                scribeModel = getString("scribeModel", null) ?: d.scribeModel,
                keyterms = getBoolean("keyterms", d.keyterms),
                showButton = getBoolean("showButton", d.showButton),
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
        putString("language", s.language.name)
        putBoolean("englishLetters", s.englishLetters)
        putString("mode", s.mode.name)
        putString("tone", s.tone.name)
        putString("cleanup", s.cleanup.name)
        putString("openAIModel", s.openAIModel)
        putString("groqModel", s.groqModel)
        putString("region", s.region.name)
        putString("scribeModel", s.scribeModel)
        putBoolean("keyterms", s.keyterms)
        putBoolean("showButton", s.showButton)
        putBoolean("alwaysShow", s.alwaysShow)
        putBoolean("vibrate", s.vibrate)
        putBoolean("saveHistory", s.saveHistory)
        putBoolean("permissionExplained", s.permissionExplained)
        putBoolean("buttonTried", s.buttonTried)
    }.apply()
}
