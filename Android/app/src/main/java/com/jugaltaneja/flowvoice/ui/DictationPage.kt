package com.jugaltaneja.flowvoice.ui

import android.content.ClipData
import android.content.Intent
import android.os.SystemClock
import android.text.format.DateUtils
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Mic
import androidx.compose.material.icons.filled.Stop
import androidx.compose.material.icons.outlined.ArrowDropDown
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.MoreVert
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.outlined.Star
import androidx.compose.material.icons.outlined.StarBorder
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconToggleButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.ClipEntry
import androidx.compose.ui.platform.LocalClipboard
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.jugaltaneja.flowvoice.FlowVoice
import com.jugaltaneja.flowvoice.Opening
import com.jugaltaneja.flowvoice.data.Dictation
import com.jugaltaneja.flowvoice.data.Settings
import com.jugaltaneja.flowvoice.dictation.DictationState
import com.jugaltaneja.flowvoice.dictation.Microphone
import com.jugaltaneja.flowvoice.dictation.Outcome
import com.jugaltaneja.flowvoice.text.Pace
import com.jugaltaneja.flowvoice.text.Scratch
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.text.DateFormat
import java.util.Date

@Composable
fun DictationPage(app: FlowVoice, edges: PaddingValues, openSettings: () -> Unit) {
    val history by app.library.history.collectAsStateWithLifecycle()
    val settings by app.settings.flow.collectAsStateWithLifecycle()
    var query by rememberSaveable { mutableStateOf("") }
    var pad by rememberSaveable { mutableStateOf("") }
    var editing by rememberSaveable { mutableStateOf<String?>(null) }
    var insights by rememberSaveable { mutableStateOf(false) }
    val opening by app.opening.collectAsStateWithLifecycle()
    LaunchedEffect(opening) { if (opening == Opening.Dictate) { editing = null; insights = false } }
    val edited = history.firstOrNull { it.id == editing }
    if (edited != null) { EditPage(app, edges, edited, openSettings) { editing = null }; return }
    if (insights) { InsightsPage(app, edges) { insights = false }; return }
    DisposableEffect(Unit) { onDispose { app.aloud.stop() } }
    val shown = remember(history, query) {
        val words = query.trim()
        if (words.isEmpty()) history else history.filter { it.text.contains(words, true) || it.heard.contains(words, true) }
    }
    val days = remember(shown) { shown.groupBy { DateUtils.getRelativeTimeSpanString(it.createdAt, System.currentTimeMillis(), DateUtils.DAY_IN_MILLIS).toString() } }
    val list = rememberLazyListState()
    val scope = rememberCoroutineScope()
    // A dictation that was started from outside is shown, also when the history was scrolled to.
    LaunchedEffect(opening) { if (opening == Opening.Dictate) scope.launch { list.scrollToItem(1) } }
    LazyColumn(state = list, contentPadding = edges.page(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        item { Column(verticalArrangement = Arrangement.spacedBy(12.dp)) { ShortcutCard(); SetupCard(app, openSettings) } }
        item {
            Talk(app, history, { insights = true }, { last -> pad.endsWith(last).also { if (it) pad = pad.dropLast(last.length).trimEnd() } }) { pad = if (pad.isEmpty()) it else pad.trimEnd() + " " + it }
        }
        if (pad.isNotEmpty()) item {
            Card {
                OutlinedTextField(pad, { pad = it }, Modifier.fillMaxWidth(), label = { Text("Your words") }, minLines = 2, maxLines = 8)
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) { Copy(pad); TextButton({ pad = "" }) { Text("Clear") } }
            }
        }
        if (!settings.saveHistory) item { Note("New dictations aren't saved. History is off in Settings.") }
        if (history.size > 5 || query.isNotEmpty()) item {
            OutlinedTextField(query, { query = it }, Modifier.fillMaxWidth(), placeholder = { Text("Search dictations") }, leadingIcon = { Icon(Icons.Outlined.Search, null) }, singleLine = true, shape = CircleShape)
        }
        if (history.isEmpty()) item { Note("No dictations yet. Dictate here, or tap the floating microphone in any app.", Modifier.padding(4.dp)) }
        else if (shown.isEmpty()) item { Note("Nothing found for “${query.trim()}”.", Modifier.padding(4.dp)) }
        for ((day, records) in days) {
            item(day) { Heading(day) }
            items(records, { it.id }) { Entry(app, it) { editing = it.id } }
        }
    }
}

@Composable
private fun Talk(app: FlowVoice, history: List<Dictation>, insights: () -> Unit, takeBack: (String) -> Boolean, add: (String) -> Unit) {
    val state by app.dictations.state.collectAsStateWithLifecycle()
    val level by app.dictations.level.collectAsStateWithLifecycle()
    var message by remember { mutableStateOf<String?>(null) }
    val settings by app.settings.flow.collectAsStateWithLifecycle()
    val words by app.dictations.words.collectAsStateWithLifecycle()
    val opening by app.opening.collectAsStateWithLifecycle()
    val listening = state as? DictationState.Listening
    /** The last dictation here and when it came, for "scratch that". */
    var last by remember { mutableStateOf<Pair<String, Long>?>(null) }
    fun start() {
        message = null
        val before = last?.takeIf { SystemClock.elapsedRealtime() - it.second <= Scratch.TIME }?.first
        last = null
        app.dictations.start(takesBack = true, likely = before != null) { end ->
            when (end) {
                is Outcome.Text -> { add(end.text); last = end.text to SystemClock.elapsedRealtime(); message = end.note }
                is Outcome.Failed -> message = end.message
                Outcome.Scratch -> message = if (before == null) "Nothing to remove. Say “scratch that” within 15 seconds of a dictation" else if (takeBack(before)) "Removed" else "Nothing was removed, because the text has changed since"
                Outcome.Cancelled -> Unit
            }
        }
    }
    LaunchedEffect(opening) { if (opening == Opening.Dictate) { app.opening.value = null; if (listening != null) app.dictations.finish() else start() } }
    var clock by remember { mutableLongStateOf(0) }
    LaunchedEffect(listening?.since) { while (listening != null) { clock = (SystemClock.elapsedRealtime() - listening.since) / 1000; delay(250) } }
    Card {
        Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Spacer(Modifier.height(4.dp))
            val colour = if (listening != null) Color(0xFFE5383B) else Color(0xFF5856D6)
            val says = if (listening != null) "Stop recording" else "Start dictation"
            Box(
                Modifier.clip(CircleShape).background(colour.copy(alpha = .15f)).padding(8.dp).clip(CircleShape).background(colour).size(80.dp)
                    .clickable(enabled = state != DictationState.Working, role = Role.Button) {
                        if (listening != null) app.dictations.finish() else start()
                    }.semantics { contentDescription = says },
                contentAlignment = Alignment.Center,
            ) {
                if (state == DictationState.Working) CircularProgressIndicator(color = Color.White)
                else Icon(if (listening != null) Icons.Filled.Stop else Icons.Filled.Mic, null, Modifier.size(36.dp), tint = Color.White)
            }
            Text(
                when {
                    listening?.silence == Microphone.Silence.NoSound -> "No sound from the microphone"
                    listening?.silence == Microphone.Silence.Blocked -> "Another app is using the microphone"
                    listening != null -> "%d:%02d · Tap to finish".format(clock / 60, clock % 60)
                    state == DictationState.Working -> "Writing your words…"
                    else -> "Tap to dictate"
                },
                style = MaterialTheme.typography.titleMedium,
            )
            if (listening != null) {
                LinearProgressIndicator({ level }, Modifier.width(160.dp))
                if (words.isNotEmpty()) Text(if (words.length > 260) "…" + words.takeLast(240).substringAfter(' ') else words, Modifier.fillMaxWidth())
                TextButton({ app.dictations.cancel() }) { Text("Cancel") }
            } else if (state == DictationState.Idle) Styles(app, settings)
            message?.let { Text(it, Modifier.semantics { liveRegion = LiveRegionMode.Polite }, color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium) }
            val done = history.filter { it.problem == null }
            if (done.isNotEmpty() && listening == null) {
                val (total, pace) = remember(done) { done.sumOf { it.words } to Pace(done.map { it.words to it.seconds }).wordsPerMinute }
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceEvenly) { Figure("${done.size}", "Dictations"); Figure("$total", "Words"); Figure(pace?.toString() ?: "–", "Words a minute") }
                TextButton(insights) { Text("See insights") }
            }
        }
    }
}

/** The writing style for the next dictation. A star puts a style first here and in the floating microphone's menu. */
@Composable
private fun Styles(app: FlowVoice, s: Settings) {
    var open by remember { mutableStateOf(false) }
    Box {
        TextButton({ open = true }) { Text("Style: ${s.mode.title}"); Icon(Icons.Outlined.ArrowDropDown, null) }
        DropdownMenu(open, { open = false }) {
            for (mode in s.styles) DropdownMenuItem(
                { Text(mode.title) }, { app.settings.change { it.copy(mode = mode) }; open = false },
                leadingIcon = { if (mode == s.mode) Icon(Icons.Outlined.Check, "Chosen") },
                trailingIcon = {
                    val loved = mode in s.favourites
                    IconToggleButton(loved, { on -> app.settings.change { it.copy(favourites = if (on) it.favourites + mode else it.favourites - mode) } }) { Icon(if (loved) Icons.Outlined.Star else Icons.Outlined.StarBorder, "Favourite ${mode.title}") }
                },
            )
        }
    }
}

@Composable
private fun Figure(value: String, name: String) = Column(horizontalAlignment = Alignment.CenterHorizontally) { Text(value, style = MaterialTheme.typography.titleLarge); Note(name) }

@Composable
private fun Entry(app: FlowVoice, item: Dictation, edit: () -> Unit) {
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    var open by rememberSaveable(item.id) { mutableStateOf(false) }
    var original by rememberSaveable(item.id) { mutableStateOf(false) }
    var menu by remember { mutableStateOf(false) }
    var deleting by remember { mutableStateOf(false) }
    var failed by remember { mutableStateOf<String?>(null) }
    var busy by remember { mutableStateOf(false) }
    val reading by app.aloud.reading.collectAsStateWithLifecycle()
    val text = if (original) item.heard else item.text
    Card {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Note(DateFormat.getTimeInstance(DateFormat.SHORT).format(Date(item.createdAt)) + if (item.problem == null) " · ${item.words} ${if (item.words == 1) "word" else "words"}" else " · ${item.seconds.toInt()} s", Modifier.weight(1f))
            if (item.problem == null) Copy(text)
            Box {
                IconButton({ menu = true }) { Icon(Icons.Outlined.MoreVert, "More actions") }
                DropdownMenu(menu, { menu = false }) {
                    if (item.problem == null) {
                        DropdownMenuItem({ Text(if (original) "Show tidied text" else "Show original words") }, { original = !original; open = true; menu = false })
                        DropdownMenuItem({ Text("Edit and rewrite") }, { menu = false; edit() })
                        DropdownMenuItem({ Text("Tidy again") }, { menu = false; original = false; busy = true; failed = null; app.scope.launch { failed = app.dictations.tidy(item) ?: "Tidied again in the style you use now."; busy = false } }, enabled = !busy && item.heard.isNotBlank())
                        DropdownMenuItem({ Text(if (reading == item.id) "Stop reading" else "Read aloud") }, { menu = false; failed = null; if (reading == item.id) app.aloud.stop() else app.aloud.read(item.id, text) { failed = it } })
                        DropdownMenuItem({ Text("Share") }, {
                            menu = false
                            context.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text), null))
                        })
                    }
                    DropdownMenuItem({ Text("Delete") }, { menu = false; deleting = true })
                }
            }
        }
        if (item.problem != null) {
            Text("Not written yet", color = MaterialTheme.colorScheme.error)
            Note(failed ?: item.problem)
            TextButton({ app.scope.launch { failed = app.dictations.retry(item) } }) { Text("Try again") }
        } else {
            if (open) SelectionContainer { Text(text) } else Text(text, Modifier.fillMaxWidth().clickable { open = true }, maxLines = 3, overflow = TextOverflow.Ellipsis)
            if (busy) Note("Tidying…") else if (reading == item.id) TextButton({ app.aloud.stop() }) { Text("Stop reading") } else failed?.let { Note(it) }
            if (open) Note("${if (original) "Original words" else "Tidied"} · ${item.engine} · ${"%.1f".format(item.seconds)} s", Modifier.clickable { open = false; original = false })
        }
    }
    if (deleting) Confirm("Delete this dictation?", "It is removed from this phone.", "Delete", { deleting = false }) { scope.launch { app.library.delete(item.id) } }
}

@Composable
fun Copy(text: String) {
    val clipboard = LocalClipboard.current
    val scope = rememberCoroutineScope()
    IconButton({ scope.launch { clipboard.setClipEntry(ClipEntry(ClipData.newPlainText("FlowVoice", text))) } }) { Icon(Icons.Outlined.ContentCopy, "Copy") }
}
