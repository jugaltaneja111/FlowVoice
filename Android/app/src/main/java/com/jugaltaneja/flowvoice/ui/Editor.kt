package com.jugaltaneja.flowvoice.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Send
import androidx.compose.material.icons.automirrored.outlined.Undo
import androidx.compose.material.icons.outlined.Mic
import androidx.compose.material.icons.outlined.Star
import androidx.compose.material.icons.outlined.Stop
import androidx.compose.material3.AssistChip
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.jugaltaneja.flowvoice.FlowVoice
import com.jugaltaneja.flowvoice.data.Cleanup
import com.jugaltaneja.flowvoice.data.Settings
import com.jugaltaneja.flowvoice.dictation.DictationState
import com.jugaltaneja.flowvoice.dictation.Outcome
import com.jugaltaneja.flowvoice.speech.Problem
import com.jugaltaneja.flowvoice.text.TextService
import com.jugaltaneja.flowvoice.text.VoiceEdit
import com.jugaltaneja.flowvoice.text.WritingMode
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** What the phone's own rules for a style make of a text. Null means that nothing changed. */
typealias Restyle = (String, WritingMode, Settings) -> String?

/** A text with everything that can be done to it: styles, translation, proofreading and a spoken or typed wish. Each step can be undone. */
@Composable
fun Editor(app: FlowVoice, text: String, change: (String) -> Unit, restyle: Restyle, openSettings: () -> Unit, first: WritingMode? = null) {
    val chosen by app.settings.flow.collectAsStateWithLifecycle()
    val settings = remember(chosen) { app.rules() }
    val kind = VoiceEdit.editor(settings)
    val scope = rememberCoroutineScope()
    val state by app.dictations.state.collectAsStateWithLifecycle()
    var wish by rememberSaveable { mutableStateOf("") }
    var earlier by rememberSaveable { mutableStateOf(emptyList<String>()) }
    var doing by remember { mutableStateOf<String?>(null) }
    var said by remember { mutableStateOf<String?>(null) }
    var work by remember { mutableStateOf<Job?>(null) }
    var mine by remember { mutableStateOf(false) }
    val listening = mine && state is DictationState.Listening
    val busy = doing != null || mine
    DisposableEffect(Unit) { onDispose { if (mine) app.dictations.cancel() } }

    // Every style starts from the text as it was before the first one. On top of each other they would change less and less.
    var base by rememberSaveable { mutableStateOf<String?>(null) }
    var styled by rememberSaveable { mutableStateOf<String?>(null) }
    var style by rememberSaveable { mutableStateOf<WritingMode?>(null) }

    fun run(title: String, same: String, make: suspend () -> Pair<String?, String?>) {
        said = null
        doing = title
        work = scope.launch {
            try {
                val (new, note) = withContext(Dispatchers.Default) { make() }
                if (new == null || new == text) said = note ?: same else { earlier = earlier + text; change(new); said = note }
            } catch (e: Problem) { said = e.message + "." } finally { doing = null }
        }
    }
    fun service() = TextService.service(kind, settings, app.secrets) ?: throw Problem("${kind.title} is not set up yet. Finish it in FlowVoice, under Settings")
    fun restyle(mode: WritingMode) {
        val from = base.takeIf { styled == text } ?: text
        run("Rewriting as ${mode.title}", "") {
            val service = if (kind == Cleanup.Local || from.length > VoiceEdit.LIMIT) null else TextService.service(kind, settings, app.secrets)
            var failed: String? = if (kind != Cleanup.Local && from.length > VoiceEdit.LIMIT) "The text is longer than 2,000 characters" else if (kind != Cleanup.Local && service == null) "${kind.title} is not set up yet" else null
            val reworded = if (service == null) null else try { VoiceEdit.apply(mode, from, service, settings) } catch (e: Problem) { failed = e.message; null }
            val new = reworded ?: restyle(from, mode, settings) ?: from
            base = from; styled = new; style = mode
            new to when {
                reworded != null -> if (new == text) "${mode.title}: ${service!!.name} found nothing to change." else "${mode.title} · ${service!!.name}"
                failed != null -> "$failed, so only capitals, punctuation and layout were checked."
                new == text -> "No change. Without a text service, ${mode.title} only checks capitals, punctuation and layout."
                else -> "${mode.title} · capitals, punctuation and layout only"
            }
        }
    }
    LaunchedEffect(Unit) { if (first != null && style == null) restyle(first) }
    fun ask(words: String) = run("Changing", "Nothing to change.") { service().let { VoiceEdit.apply(words, text, it, settings.englishLetters) to "“$words” · ${it.name}" } }
    fun speak() {
        said = null
        mine = true
        app.dictations.start(keeps = false, exact = true) { end ->
            mine = false
            when (end) { is Outcome.Text -> ask(end.text); is Outcome.Failed -> said = end.message + "."; Outcome.Cancelled -> Unit }
        }
    }

    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        OutlinedTextField(text, change, Modifier.fillMaxWidth().heightIn(max = 260.dp), label = { Text("Text") }, minLines = 3, enabled = !busy)
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            if (doing != null) {
                CircularProgressIndicator(Modifier.padding(end = 12.dp).size(20.dp), strokeWidth = 2.dp)
                Note("$doing…", Modifier.weight(1f))
                TextButton({ work?.cancel() }) { Text("Cancel") }
            } else Text(said.orEmpty(), Modifier.weight(1f).semantics { liveRegion = LiveRegionMode.Polite }, style = MaterialTheme.typography.bodyMedium)
            if (earlier.isNotEmpty() && !busy) TextButton({ change(earlier.last()); earlier = earlier.dropLast(1); said = null }) { Icon(Icons.AutoMirrored.Outlined.Undo, null, Modifier.size(18.dp)); Text("Undo", Modifier.padding(start = 6.dp)) }
        }
        val ready = text.isNotBlank() && !busy
        Note("Style")
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            for (mode in chosen.styles) if (mode != WritingMode.Verbatim) FilterChip(
                mode == style && styled == text, { restyle(mode) }, { Text(mode.title) }, enabled = ready,
                leadingIcon = if (mode in chosen.favourites) ({ Icon(Icons.Outlined.Star, "Favourite", Modifier.size(18.dp)) }) else null,
            )
        }
        if (kind == Cleanup.Local) {
            if (chosen.privacy) Note("Privacy Mode is on, so styles only set capitals, punctuation and layout, on this phone.")
            else Row(verticalAlignment = Alignment.CenterVertically) {
                Note("To reword, translate or proofread the text, choose OpenAI, Groq or your own service. Without one, styles only set capitals, punctuation and layout.", Modifier.weight(1f))
                TextButton(openSettings) { Text("Choose") }
            }
            return@Column
        }
        val fits = ready && text.length <= VoiceEdit.LIMIT
        Note("Translate or proofread")
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            for (action in VoiceEdit.Action.entries.sortedBy { it == VoiceEdit.Action.Proofread }) AssistChip(
                { run(action.progress, action.unchanged) { service().let { VoiceEdit.apply(action, text, it) to "${action.title} · ${it.name}" } } }, { Text(action.title) }, enabled = fits,
            )
        }
        OutlinedTextField(
            wish, { wish = it }, Modifier.fillMaxWidth(), enabled = doing == null && !listening, maxLines = 3,
            label = { Text(if (listening) "Listening. Tap the square to finish" else "What should change?") }, placeholder = { Text("Make it shorter") },
            trailingIcon = {
                when {
                    listening -> IconButton({ app.dictations.finish() }) { Icon(Icons.Outlined.Stop, "Finish speaking", tint = MaterialTheme.colorScheme.error) }
                    mine -> CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
                    wish.isNotBlank() -> IconButton({ val words = wish.trim(); wish = ""; ask(words) }, enabled = fits) { Icon(Icons.AutoMirrored.Outlined.Send, "Change the text") }
                    else -> IconButton(::speak, enabled = fits && state == DictationState.Idle) { Icon(Icons.Outlined.Mic, "Say what should change") }
                }
            },
        )
        Note(if (text.length > VoiceEdit.LIMIT) "Up to 2,000 characters can be translated, proofread or changed at a time." else if (kind == Cleanup.Custom) "The text goes to your own service." else "The text goes to ${kind.title}.")
    }
}
