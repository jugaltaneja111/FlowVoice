package com.jugaltaneja.flowvoice.ui

import android.content.Intent
import android.provider.Settings as Android
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.jugaltaneja.flowvoice.BuildConfig
import com.jugaltaneja.flowvoice.FlowVoice
import com.jugaltaneja.flowvoice.data.Cleanup
import com.jugaltaneja.flowvoice.data.Engine
import com.jugaltaneja.flowvoice.data.Region
import com.jugaltaneja.flowvoice.data.Secrets
import com.jugaltaneja.flowvoice.data.Settings
import com.jugaltaneja.flowvoice.data.SpokenLanguage
import com.jugaltaneja.flowvoice.speech.DownloadService
import com.jugaltaneja.flowvoice.speech.ElevenLabs
import com.jugaltaneja.flowvoice.speech.ModelState
import com.jugaltaneja.flowvoice.speech.ModelStore
import com.jugaltaneja.flowvoice.text.TextService
import com.jugaltaneja.flowvoice.text.ToneStyle
import com.jugaltaneja.flowvoice.text.WritingMode
import com.jugaltaneja.flowvoice.typing.FloatingMicService
import kotlinx.coroutines.launch

@Composable
fun SettingsPage(app: FlowVoice, edges: PaddingValues) {
    val s by app.settings.flow.collectAsStateWithLifecycle()
    val account by app.sync.state.collectAsStateWithLifecycle()
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    val on by FloatingMicService.isOn.collectAsStateWithLifecycle()
    var explain by remember { mutableStateOf(false) }
    var clearing by remember { mutableStateOf(false) }
    var notices by remember { mutableStateOf(false) }
    Column(Modifier.verticalScroll(rememberScrollState()).padding(edges.page()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Heading("Speech")
        Card {
            EngineRow(app, Engine.Tiny, "Recommended. Small, quick and offline. In Hinglish it keeps English words in English letters.")
            HorizontalDivider()
            EngineRow(app, Engine.Nemotron, "Also offline, but larger and slower. Needs a phone with 6 GB of memory or more.")
            HorizontalDivider()
            EngineRow(app, Engine.ElevenLabs, "Online, with your own key. Your recording goes to ElevenLabs.")
            if (s.engine == Engine.ElevenLabs) {
                KeyField(app, Secrets.Name.ElevenLabs) { ElevenLabs.test(it, app.settings.value) }
                Choice("Region", s.region, Region.entries, Region::title) { v -> app.settings.change { it.copy(region = v) } }
                Toggle("Send dictionary words as hints", s.keyterms, "Helps with names. ElevenLabs charges more for it.") { v -> app.settings.change { it.copy(keyterms = v) } }
                Toggle("Leave out “um” and false starts", s.fillers) { v -> app.settings.change { it.copy(fillers = v) } }
                Note("If ElevenLabs can't be reached, a downloaded offline model is used instead.")
            }
        }
        Card {
            Choice("Language", s.language, SpokenLanguage.entries, SpokenLanguage::title) { v -> app.settings.change { it.copy(language = v) } }
            Toggle("Hindi in English letters", s.englishLetters, "Writes “कल मीटिंग है” as “Kal meeting hai”.") { v -> app.settings.change { it.copy(englishLetters = v) } }
        }
        Heading("Writing")
        Card {
            Choice("Style", s.mode, WritingMode.entries, WritingMode::title) { v -> app.settings.change { it.copy(mode = v) } }
            if (s.mode == WritingMode.Natural) Choice("Tone", s.tone, ToneStyle.entries, ToneStyle::title, ToneStyle::note) { v -> app.settings.change { it.copy(tone = v) } }
            Choice("Tidied by", s.cleanup, Cleanup.entries, Cleanup::title, ::where) { v -> app.settings.change { it.copy(cleanup = v) } }
            if (s.cleanup != Cleanup.Local) {
                Service(app, s, s.cleanup)
                Wishes(app)
                Note("If ${s.cleanup.title} can't be reached, or answers your words instead of tidying them, the rules on this phone are used.")
            }
            Toggle("Voice commands", s.voiceCommands, "Start with “Flow email”, “Flow WhatsApp” or “Flow professional” to use that style once. “Flow new line” and “Flow bullet” work too.") { v -> app.settings.change { it.copy(voiceCommands = v) } }
        }
        Heading("Meetings")
        Card {
            Choice("Summaries by", s.summaries, Cleanup.entries, Cleanup::title, { if (it == Cleanup.Local) "Simple, and nothing leaves the phone" else where(it) }) { v -> app.settings.change { it.copy(summaries = v) } }
            if (s.summaries != Cleanup.Local) {
                if (s.summaries != s.cleanup) Service(app, s, s.summaries)
                Toggle("Summaries in English", s.englishSummaries, "Whatever language people spoke.") { v -> app.settings.change { it.copy(englishSummaries = v) } }
            }
            if (s.engine == Engine.ElevenLabs) Toggle("Tell speakers apart", s.speakers, "Only ElevenLabs can do this.") { v -> app.settings.change { it.copy(speakers = v) } }
            Note("Meetings use the speech engine you chose above. Offline, an hour of speech takes some minutes.")
        }
        Heading("Your account")
        AccountCard(app)
        Heading("Floating microphone")
        Card {
            if (!on) { Note("It is off in Android's settings."); Button({ explain = true }) { Text("Turn on") } }
            else OutlinedButton({ context.startActivity(Intent(Android.ACTION_ACCESSIBILITY_SETTINGS)) }) { Text("Android's accessibility settings") }
            Toggle("Show the button", s.showButton, "A purple microphone that appears while a keyboard is open. Drag it to move it.") { v -> app.settings.change { it.copy(showButton = v) } }
            Toggle("Show it all the time", s.alwaysShow, "For phones and tablets with a separate keyboard.") { v -> app.settings.change { it.copy(alwaysShow = v) } }
            Toggle("Vibrate", s.vibrate, "When a dictation starts and ends.") { v -> app.settings.change { it.copy(vibrate = v) } }
            Note("If the button goes missing, your phone may have stopped FlowVoice to save battery. Allow it to run in the background in the phone's battery settings.")
        }
        Heading("Privacy")
        Card {
            Toggle("Keep a history", s.saveHistory, "On this phone, and in your account if you turn on sync. A recording is kept only if it could not be written, until you try again or delete it.") { v -> app.settings.change { it.copy(saveHistory = v) } }
            TextButton({ clearing = true }) { Text("Delete all history", color = MaterialTheme.colorScheme.error) }
        }
        Heading("About")
        Card {
            Text("FlowVoice ${BuildConfig.VERSION_NAME} for Android")
            TextButton({ notices = true }) { Text("Licences") }
        }
    }
    if (explain) ButtonPermission(app) { explain = false }
    if (clearing) Confirm("Delete all history?", if (account.linked) "Every saved dictation is removed from all your devices. Your dictionary stays." else "Every saved dictation is removed from this phone. Your dictionary stays.", "Delete all", { clearing = false }) { scope.launch { app.library.deleteAll() } }
    if (notices) Notices { notices = false }
}

@Composable
private fun EngineRow(app: FlowVoice, engine: Engine, about: String) {
    val context = LocalContext.current
    val s by app.settings.flow.collectAsStateWithLifecycle()
    var removing by remember { mutableStateOf(false) }
    val state = if (engine == Engine.ElevenLabs) ModelState.Ready else app.models.state(engine).collectAsStateWithLifecycle().value
    val choose = { app.settings.change { it.copy(engine = engine) } }
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Row(
            Modifier.fillMaxWidth().selectable(s.engine == engine, enabled = state == ModelState.Ready, role = Role.RadioButton, onClick = choose),
            horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically,
        ) {
            RadioButton(s.engine == engine, null, enabled = state == ModelState.Ready)
            Column(Modifier.weight(1f)) { Text(engine.title, style = MaterialTheme.typography.titleMedium); Note(about) }
        }
        val size = if (engine == Engine.ElevenLabs) "" else "${ModelStore.size(engine) / 1_000_000} MB"
        fun get() { choose(); DownloadService.start(context, engine) }
        when (state) {
            ModelState.Absent -> Button(::get) { Text("Download ($size)") }
            is ModelState.Downloading -> {
                LinearProgressIndicator({ state.share }, Modifier.fillMaxWidth())
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Note("Downloading… ${(state.share * 100).toInt()}% of $size. You can leave FlowVoice.", Modifier.weight(1f))
                    TextButton({ DownloadService.cancel(context, engine) }) { Text("Cancel") }
                }
            }
            is ModelState.Failed -> { Note(state.message); Button(::get) { Text("Try again") } }
            ModelState.Ready -> if (engine != Engine.ElevenLabs) TextButton({ removing = true }) { Text("Remove ($size)") }
        }
    }
    if (removing) Confirm("Remove ${engine.title}?", "You can download it again at any time.", "Remove", { removing = false }) {
        app.offline.release(); app.models.remove(engine)
        app.settings.change { if (it.engine == engine) it.copy(engine = null) else it }
    }
}

private fun where(service: Cleanup) = if (service == Cleanup.Local) "Nothing leaves the phone" else if (service == Cleanup.Custom) "The words go to the address you enter" else "The words go to ${service.title}, with your own key"

/** The key and the model of one text service. */
@Composable
private fun Service(app: FlowVoice, s: Settings, service: Cleanup) {
    if (service == Cleanup.Custom) {
        Typed("Address", s.customUrl, "https://openrouter.ai/api/v1") { v -> app.settings.change { it.copy(customUrl = v) } }
        Typed("Model", s.customModel, "The name your service uses") { v -> app.settings.change { it.copy(customModel = v) } }
    }
    KeyField(app, when (service) { Cleanup.Groq -> Secrets.Name.Groq; Cleanup.Custom -> Secrets.Name.Custom; else -> Secrets.Name.OpenAI }, empty = service == Cleanup.Custom) { TextService.test(service, app.settings.value, app.secrets) }
    if (service == Cleanup.Custom) { Note("Any service that works like OpenAI's. Some need no key."); return }
    val groq = service == Cleanup.Groq
    val model = TextService.model(service, s)
    val offered = if (groq) TextService.groqModels else TextService.openAIModels
    Choice("Model", model, if (model in offered) offered else offered + model, { it }) { v -> app.settings.change { if (groq) it.copy(groqModel = v) else it.copy(openAIModel = v) } }
}

/** Keeps what is typed while it is typed, and follows a change that sync brings in. */
@Composable
private fun Typed(title: String, value: String, hint: String, save: (String) -> Unit) {
    var text by remember { mutableStateOf(value) }
    LaunchedEffect(value) { if (value != text.trim()) text = value }
    OutlinedTextField(text, { text = it; save(it.trim()) }, Modifier.fillMaxWidth(), label = { Text(title) }, placeholder = { Text(hint) }, singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, autoCorrectEnabled = false))
}

@Composable
private fun Wishes(app: FlowVoice) {
    val value = app.settings.flow.collectAsStateWithLifecycle().value.instructions
    var text by remember { mutableStateOf(value) }
    LaunchedEffect(value) { if (value != text.trim()) text = value }
    OutlinedTextField(text, { text = it.take(400); app.settings.change { s -> s.copy(instructions = text.trim()) } }, Modifier.fillMaxWidth(), label = { Text("Your writing wishes (optional)") }, placeholder = { Text("For example: use British spelling") }, minLines = 2, supportingText = { Text("${text.length} of 400") })
}

@Composable
private fun KeyField(app: FlowVoice, name: Secrets.Name, empty: Boolean = false, test: suspend (String) -> String) {
    val scope = rememberCoroutineScope()
    val changes by app.secrets.changes.collectAsStateWithLifecycle()
    var key by remember(name) { mutableStateOf(app.secrets.get(name)) }
    var result by remember(name) { mutableStateOf<String?>(null) }
    LaunchedEffect(name, changes) { app.secrets.get(name).let { if (it != key.trim()) key = it } }
    OutlinedTextField(
        key, { key = it; app.secrets.put(name, it); result = null }, Modifier.fillMaxWidth(), label = { Text("${name.name} key") }, singleLine = true,
        visualTransformation = PasswordVisualTransformation(), keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password, autoCorrectEnabled = false),
    )
    Row(verticalAlignment = Alignment.CenterVertically) {
        OutlinedButton({ result = "Checking…"; scope.launch { result = test(key) } }, enabled = empty || key.isNotBlank()) { Text("Test") }
        Note(result ?: "Kept encrypted on this phone.", Modifier.padding(start = 12.dp))
    }
}
