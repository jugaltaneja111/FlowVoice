package com.jugaltaneja.flowvoice.ui

import android.content.Intent
import android.provider.Settings as Android
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsFocusedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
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
import androidx.compose.runtime.saveable.rememberSaveable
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
import com.jugaltaneja.flowvoice.data.Appearance
import com.jugaltaneja.flowvoice.data.Cleanup
import com.jugaltaneja.flowvoice.data.Engine
import com.jugaltaneja.flowvoice.data.Region
import com.jugaltaneja.flowvoice.data.Secrets
import com.jugaltaneja.flowvoice.data.Settings
import com.jugaltaneja.flowvoice.data.SpokenLanguage
import com.jugaltaneja.flowvoice.speech.DownloadService
import com.jugaltaneja.flowvoice.speech.ElevenLabs
import com.jugaltaneja.flowvoice.speech.LiveWords
import com.jugaltaneja.flowvoice.speech.ModelState
import com.jugaltaneja.flowvoice.speech.ModelStore
import com.jugaltaneja.flowvoice.speech.Problem
import com.jugaltaneja.flowvoice.speech.Tongues
import com.jugaltaneja.flowvoice.speech.listed
import com.jugaltaneja.flowvoice.text.TextService
import com.jugaltaneja.flowvoice.text.ToneStyle
import com.jugaltaneja.flowvoice.text.VoiceEdit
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
    var data by rememberSaveable { mutableStateOf(false) }
    if (data) { DataPage(app, edges) { data = false }; return }
    var languages by rememberSaveable { mutableStateOf(false) }
    if (languages) { LanguagesPage(app, edges) { languages = false }; return }
    Column(Modifier.verticalScroll(rememberScrollState()).padding(edges.page()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Card {
            Toggle("Privacy Mode", s.privacy, "Recordings and text stay on this phone. ElevenLabs, OpenAI, Groq and your own service are not used. Syncing your account has its own switch.") { v -> app.settings.change { it.copy(privacy = v) } }
            if (s.privacy && app.rules().engine == null) Note("Download TinyASR or Nemotron below, or you can't dictate in Privacy Mode.")
        }
        Heading("Speech")
        Card {
            EngineRow(app, Engine.Tiny, "Recommended. Small, quick and offline, in ${Tongues.all.size} languages. In Hinglish it keeps English words in English letters.") { languages = true }
            HorizontalDivider()
            EngineRow(app, Engine.Nemotron, "Also offline, but larger and slower. Needs a phone with 6 GB of memory or more.")
            HorizontalDivider()
            EngineRow(app, Engine.ElevenLabs, "Online, with your own key. Your recording goes to ElevenLabs.")
            if (s.engine == Engine.ElevenLabs) {
                KeyField(app, Secrets.Name.ElevenLabs, off = s.privacy) { ElevenLabs.test(it, app.settings.value) }
                Choice("Region", s.region, Region.entries, Region::title) { v -> app.settings.change { it.copy(region = v) } }
                Scribe(app, s)
                Toggle("Send dictionary words as hints", s.keyterms, "Helps with names. ElevenLabs charges more for it.") { v -> app.settings.change { it.copy(keyterms = v) } }
                Toggle("Leave out “um” and false starts", s.fillers) { v -> app.settings.change { it.copy(fillers = v) } }
                Note("If ElevenLabs can't be reached, a downloaded offline model is used instead.")
            }
        }
        Card {
            val states by app.models.states.collectAsStateWithLifecycle()
            Language(s.language, if (s.engine != Engine.Tiny) null else { item -> Tongues.code(item, s.spoken)?.let { states[Tongues.of(it)!!.pack.id] } == ModelState.Ready }) { v -> app.settings.change { it.copy(language = v) } }
            if (s.engine == Engine.Tiny && ModelStore.state(Engine.Tiny, states) == ModelState.Ready && app.listen(Engine.Tiny, s) == null) { Note(app.lacks(Engine.Tiny, s) + "."); Button({ languages = true }) { Text("Choose languages") } }
            if (s.engine == Engine.Nemotron && s.language != SpokenLanguage.Auto && s.language.code !in SpokenLanguage.tested) Note("Nemotron was tested with English and Hindi only. ElevenLabs understands ${s.language.title}.")
            Toggle("Quiet mode", s.quiet, "For whispering. Makes your recording louder before it is written down, so the words come only when you finish.") { v -> app.settings.change { it.copy(quiet = v) } }
            Toggle("Hindi in English letters", s.englishLetters, "Writes “कल मीटिंग है” as “Kal meeting hai”. Marathi too.") { v -> app.settings.change { it.copy(englishLetters = v) } }
        }
        Heading("Writing")
        Card {
            Choice("Style", s.mode, s.styles, { (if (it in s.favourites) "★ " else "") + it.title }) { v -> app.settings.change { it.copy(mode = v) } }
            if (s.mode == WritingMode.Natural) Choice("Tone", s.tone, ToneStyle.entries, ToneStyle::title, ToneStyle::note) { v -> app.settings.change { it.copy(tone = v) } }
            Toggle("Start new paragraphs", s.paragraphs, "Splits a long dictation where the subject changes. Works without internet, with every speech engine.") { v -> app.settings.change { it.copy(paragraphs = v) } }
            Choice("Tidied by", s.cleanup, Cleanup.entries, Cleanup::title, ::where) { v -> app.settings.change { it.copy(cleanup = v) } }
            if (s.cleanup != Cleanup.Local) {
                Service(app, s, s.cleanup)
                Wishes(app)
                Note("If ${s.cleanup.title} can't be reached, or answers your words instead of tidying them, the rules on this phone are used.")
            }
            Note("To remove your last dictation, say only “scratch that” within 15 seconds.")
            val edits = VoiceEdit.editor(s)
            Choice("Rewrite and translate with", edits, Cleanup.entries, { if (it == Cleanup.Local) "Nobody" else it.title }, { if (it == Cleanup.Local) "Styles then only set capitals, punctuation and layout" else where(it) }) { v -> app.settings.change { it.copy(edits = v) } }
            if (edits != Cleanup.Local && edits != s.cleanup) Service(app, s, edits)
            Note("To edit text in any app, select it and choose FlowVoice in the menu, or hold the floating microphone.")
            Toggle("Learn from my corrections", s.learn, LEARNING) { v -> app.settings.change { it.copy(learn = v) } }
            Toggle("Voice commands", s.voiceCommands, "Start with “Flow email”, “Flow WhatsApp” or “Flow professional” to use that style once. “Flow new line” and “Flow bullet” work too.") { v -> app.settings.change { it.copy(voiceCommands = v) } }
        }
        Heading("Meetings")
        Card {
            Choice("Summaries by", s.summaries, Cleanup.entries, Cleanup::title, { if (it == Cleanup.Local) "Simple, and nothing leaves the phone" else where(it) }) { v -> app.settings.change { it.copy(summaries = v) } }
            if (s.summaries != Cleanup.Local) {
                if (s.summaries != s.cleanup && s.summaries != VoiceEdit.editor(s)) Service(app, s, s.summaries)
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
            TextButton({ data = true }) { Text("Backup and storage") }
            TextButton({ clearing = true }) { Text("Delete all history", color = MaterialTheme.colorScheme.error) }
        }
        Heading("Look")
        Card { Choice("Light or dark", s.appearance, Appearance.entries, Appearance::title) { v -> app.settings.change { it.copy(appearance = v) } } }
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

internal const val LEARNING = "When you correct a word right after a dictation, FlowVoice adds it to your dictionary. For this it looks at what you dictated, in the field you dictated into, for up to a minute. Nothing of it is kept but the word."

/** A long list, so it has a search. With `here`, the languages that are ready on this phone come first. */
@Composable
private fun Language(value: SpokenLanguage, here: ((SpokenLanguage) -> Boolean)?, change: (SpokenLanguage) -> Unit) {
    var open by remember { mutableStateOf(false) }
    var query by remember { mutableStateOf("") }
    Row(
        Modifier.fillMaxWidth().selectable(false, role = Role.Button) { query = ""; open = true }.padding(vertical = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically,
    ) { Text("Language", Modifier.weight(1f)); Text(value.title, color = MaterialTheme.colorScheme.primary) }
    if (!open) return
    AlertDialog({ open = false }, { TextButton({ open = false }) { Text("Close") } }, title = { Text("Language") }, text = {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            OutlinedTextField(query, { query = it }, Modifier.fillMaxWidth(), placeholder = { Text("Search languages") }, singleLine = true)
            val found = remember(query) { (if (query.isBlank()) listOf(SpokenLanguage.Auto) else emptyList()) + SpokenLanguage.find(query).let { all -> if (here == null) all else all.sortedBy { !here(it) } } }
            LazyColumn(Modifier.heightIn(max = 380.dp)) {
                items(found, { it.title }) { item ->
                    Row(
                        Modifier.fillMaxWidth().selectable(item == value, role = Role.RadioButton) { change(item); open = false }.padding(vertical = 10.dp),
                        horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically,
                    ) { RadioButton(item == value, null); Column { Text(item.title); Note(item.native.ifEmpty { "FlowVoice finds out by itself" } + if (here == null || item == SpokenLanguage.Auto || here(item)) "" else " · not downloaded") } }
                }
            }
        }
    })
}

/** Which ElevenLabs models are used, and whether the words come while the person speaks. */
@Composable
private fun Scribe(app: FlowVoice, s: Settings) {
    val scope = rememberCoroutineScope()
    var says by remember { mutableStateOf<String?>(null) }
    Model("Model for recordings", s.scribeModel, (ElevenLabs.models + s.foundModels.filter { !LiveWords.isLive(it) }).distinct()) { v -> app.settings.change { it.copy(scribeModel = v) } }
    Toggle("Words as you speak", s.liveWords, "Sends the sound to ElevenLabs while you speak, and shows the words as they come." + if (s.quiet) " Not while quiet mode is on." else "") { v -> app.settings.change { it.copy(liveWords = v) } }
    if (s.liveWords) Model("Model for live words", s.liveModel, (LiveWords.models + s.foundModels.filter(LiveWords::isLive)).distinct()) { v -> app.settings.change { it.copy(liveModel = v) } }
    Row(verticalAlignment = Alignment.CenterVertically) {
        TextButton({
            says = "Asking ElevenLabs…"
            scope.launch { says = try { val found = ElevenLabs.listed(app.secrets.get(Secrets.Name.ElevenLabs), app.settings.value); app.settings.change { it.copy(foundModels = found) }; if (found.isEmpty()) "ElevenLabs listed no speech models." else "Found ${found.size}." } catch (e: Problem) { e.message + "." } }
        }, enabled = !s.privacy) { Text("Look for newer models") }
        says?.let { Note(it) }
    }
}

/** A model from a list, or one typed by name. */
@Composable
private fun Model(title: String, value: String, known: List<String>, change: (String) -> Unit) {
    var typing by remember { mutableStateOf(false) }
    Choice(title, value, (if (value in known) known else known + value) + "", { it.ifEmpty { "Another one…" } }) { v -> if (v.isEmpty()) typing = true else change(v) }
    if (!typing) return
    var name by remember { mutableStateOf("") }
    AlertDialog({ typing = false }, { TextButton({ change(name.trim()); typing = false }, enabled = name.isNotBlank()) { Text("Use it") } }, dismissButton = { TextButton({ typing = false }) { Text("Cancel") } }, title = { Text(title) },
        text = { OutlinedTextField(name, { name = it }, Modifier.fillMaxWidth(), label = { Text("Model name") }, singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, autoCorrectEnabled = false)) })
}

/** With `languages`, the engine is downloaded language by language on a page of its own. */
@Composable
private fun EngineRow(app: FlowVoice, engine: Engine, about: String, languages: (() -> Unit)? = null) {
    val context = LocalContext.current
    val s by app.settings.flow.collectAsStateWithLifecycle()
    val states by app.models.states.collectAsStateWithLifecycle()
    var removing by remember { mutableStateOf(false) }
    val state = if (engine == Engine.ElevenLabs) ModelState.Ready else ModelStore.state(engine, states)
    val choose = { app.settings.change { it.copy(engine = engine) } }
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Row(
            Modifier.fillMaxWidth().selectable(s.engine == engine, enabled = state == ModelState.Ready, role = Role.RadioButton, onClick = choose),
            horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically,
        ) {
            RadioButton(s.engine == engine, null, enabled = state == ModelState.Ready)
            Column(Modifier.weight(1f)) { Text(engine.title, style = MaterialTheme.typography.titleMedium); Note(about) }
        }
        if (languages != null) {
            val spoken = app.models.spoken(s, states).mapNotNull { Tongues.of(it)?.title }
            val coming = ModelStore.state(engine, states.filterValues { it != ModelState.Ready }.withDefault { ModelState.Absent })
            if (spoken.isNotEmpty()) Note("Listens for ${spoken.listed()}.")
            if (coming is ModelState.Downloading) Note("Downloading… ${(coming.share * 100).toInt()}%")
            if (state == ModelState.Ready) OutlinedButton(languages) { Text("Languages") } else Button(languages) { Text("Choose languages") }
        } else if (engine == Engine.Nemotron) {
            val model = ModelStore.nemotron
            val size = "${model.size / 1_000_000} MB"
            fun get() { choose(); DownloadService.start(context, model) }
            when (state) {
                ModelState.Absent -> Button(::get) { Text("Download ($size)") }
                ModelState.Waiting, is ModelState.Downloading -> {
                    val share = (state as? ModelState.Downloading)?.share ?: 0f
                    LinearProgressIndicator({ share }, Modifier.fillMaxWidth())
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Note(if (state == ModelState.Waiting) "Waiting for the other download…" else "Downloading… ${(share * 100).toInt()}% of $size. You can leave FlowVoice.", Modifier.weight(1f))
                        TextButton({ DownloadService.cancel(context, model) }) { Text("Cancel") }
                    }
                }
                is ModelState.Failed -> { Note(state.message); Button(::get) { Text("Try again") } }
                ModelState.Ready -> TextButton({ removing = true }) { Text("Remove ($size)") }
            }
        }
    }
    if (removing) Confirm("Remove ${engine.title}?", "You can download it again at any time.", "Remove", { removing = false }) {
        app.offline.release(); app.models.remove(ModelStore.nemotron)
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
        Listed(app, s)
    }
    KeyField(app, when (service) { Cleanup.Groq -> Secrets.Name.Groq; Cleanup.Custom -> Secrets.Name.Custom; else -> Secrets.Name.OpenAI }, empty = service == Cleanup.Custom, off = s.privacy) { TextService.test(service, app.settings.value, app.secrets) }
    if (service == Cleanup.Custom) { Note("Any service that works like OpenAI's. Some need no key."); return }
    val groq = service == Cleanup.Groq
    val model = TextService.model(service, s)
    val offered = if (groq) TextService.groqModels else TextService.openAIModels
    Choice("Model", model, if (model in offered) offered else offered + model, { it }) { v -> app.settings.change { if (groq) it.copy(groqModel = v) else it.copy(openAIModel = v) } }
}

/** Picks a model from the service's own list. */
@Composable
private fun Listed(app: FlowVoice, s: Settings) {
    val scope = rememberCoroutineScope()
    var says by remember { mutableStateOf<String?>(null) }
    var found by remember { mutableStateOf<List<String>?>(null) }
    Row(verticalAlignment = Alignment.CenterVertically) {
        TextButton({ says = "Asking…"; scope.launch { says = try { found = TextService.models(app.settings.value, app.secrets); null } catch (e: Problem) { e.message + "." } } }, enabled = s.customUrl.isNotBlank() && !s.privacy) { Text("Choose from its list") }
        says?.let { Note(it) }
    }
    found?.let { all ->
        AlertDialog({ found = null }, { TextButton({ found = null }) { Text("Close") } }, title = { Text("Model") }, text = {
            LazyColumn(Modifier.heightIn(max = 420.dp)) { items(all) { name -> Text(name, Modifier.fillMaxWidth().selectable(name == s.customModel, role = Role.RadioButton) { app.settings.change { it.copy(customModel = name) }; found = null }.padding(vertical = 12.dp)) } }
        })
    }
}

/** Follows a change that sync brings in, but never while the person types: saving runs a little behind, and would take letters away. */
@Composable
private fun typing(vararg value: Any, follow: () -> Unit): MutableInteractionSource {
    val touches = remember { MutableInteractionSource() }
    val focused by touches.collectIsFocusedAsState()
    LaunchedEffect(focused, *value) { if (!focused) follow() }
    return touches
}

@Composable
private fun Typed(title: String, value: String, hint: String, save: (String) -> Unit) {
    var text by remember { mutableStateOf(value) }
    val touches = typing(value) { if (value != text.trim()) text = value }
    OutlinedTextField(text, { text = it; save(it.trim()) }, Modifier.fillMaxWidth(), interactionSource = touches, label = { Text(title) }, placeholder = { Text(hint) }, singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, autoCorrectEnabled = false))
}

@Composable
private fun Wishes(app: FlowVoice) {
    val value = app.settings.flow.collectAsStateWithLifecycle().value.instructions
    var text by remember { mutableStateOf(value) }
    val touches = typing(value) { if (value != text.trim()) text = value }
    OutlinedTextField(text, { text = it.take(400); app.settings.change { s -> s.copy(instructions = text.trim()) } }, Modifier.fillMaxWidth(), interactionSource = touches, label = { Text("Your writing wishes (optional)") }, placeholder = { Text("For example: use British spelling") }, minLines = 2, supportingText = { Text("${text.length} of 400") })
}

@Composable
private fun KeyField(app: FlowVoice, name: Secrets.Name, empty: Boolean = false, off: Boolean = false, test: suspend (String) -> String) {
    val scope = rememberCoroutineScope()
    val changes by app.secrets.changes.collectAsStateWithLifecycle()
    var key by remember(name) { mutableStateOf(app.secrets.get(name)) }
    var result by remember(name) { mutableStateOf<String?>(null) }
    val touches = typing(name, changes) { app.secrets.get(name).let { if (it != key.trim()) key = it } }
    OutlinedTextField(
        key, { key = it; app.secrets.put(name, it); result = null }, Modifier.fillMaxWidth(), interactionSource = touches, label = { Text("${name.name} key") }, singleLine = true,
        visualTransformation = PasswordVisualTransformation(), keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password, autoCorrectEnabled = false),
    )
    Row(verticalAlignment = Alignment.CenterVertically) {
        OutlinedButton({ result = "Checking…"; scope.launch { result = test(key) } }, enabled = !off && (empty || key.isNotBlank())) { Text("Test") }
        Note(result ?: if (off) "Not used in Privacy Mode." else "Kept encrypted on this phone.", Modifier.padding(start = 12.dp))
    }
}
