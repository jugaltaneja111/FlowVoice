package com.jugaltaneja.flowvoice.ui

import android.content.ClipData
import android.content.Intent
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
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Mic
import androidx.compose.material.icons.filled.Stop
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.MoreVert
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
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
import com.jugaltaneja.flowvoice.data.Dictation
import com.jugaltaneja.flowvoice.dictation.DictationState
import com.jugaltaneja.flowvoice.dictation.Microphone
import com.jugaltaneja.flowvoice.dictation.Outcome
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
    val shown = remember(history, query) {
        val words = query.trim()
        if (words.isEmpty()) history else history.filter { it.text.contains(words, true) || it.heard.contains(words, true) }
    }
    val days = remember(shown) { shown.groupBy { DateUtils.getRelativeTimeSpanString(it.createdAt, System.currentTimeMillis(), DateUtils.DAY_IN_MILLIS).toString() } }
    LazyColumn(contentPadding = edges.page(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        item { Column(verticalArrangement = Arrangement.spacedBy(12.dp)) { ShortcutCard(); SetupCard(app, openSettings) } }
        item { Talk(app, history) { pad = if (pad.isEmpty()) it else pad.trimEnd() + " " + it } }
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
            items(records, { it.id }) { Entry(app, it) }
        }
    }
}

@Composable
private fun Talk(app: FlowVoice, history: List<Dictation>, add: (String) -> Unit) {
    val state by app.dictations.state.collectAsStateWithLifecycle()
    val level by app.dictations.level.collectAsStateWithLifecycle()
    var message by remember { mutableStateOf<String?>(null) }
    val listening = state as? DictationState.Listening
    var clock by remember { mutableLongStateOf(0) }
    LaunchedEffect(listening?.since) { while (listening != null) { clock = (android.os.SystemClock.elapsedRealtime() - listening.since) / 1000; delay(250) } }
    Card {
        Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Spacer(Modifier.height(4.dp))
            val colour = if (listening != null) Color(0xFFE5383B) else Color(0xFF5856D6)
            val says = if (listening != null) "Stop recording" else "Start dictation"
            Box(
                Modifier.clip(CircleShape).background(colour.copy(alpha = .15f)).padding(8.dp).clip(CircleShape).background(colour).size(80.dp)
                    .clickable(enabled = state != DictationState.Working, role = Role.Button) {
                        if (listening != null) app.dictations.finish() else {
                            message = null
                            app.dictations.start { end -> when (end) { is Outcome.Text -> { add(end.text); message = end.note }; is Outcome.Failed -> message = end.message; Outcome.Cancelled -> Unit } }
                        }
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
                TextButton({ app.dictations.cancel() }) { Text("Cancel") }
            }
            message?.let { Text(it, Modifier.semantics { liveRegion = LiveRegionMode.Polite }, color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium) }
            val done = history.filter { it.problem == null }
            if (done.isNotEmpty() && listening == null) Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceEvenly) {
                val words = done.sumOf { it.words }
                val minutes = done.sumOf { it.seconds } / 60
                Figure("${done.size}", "Dictations"); Figure("$words", "Words"); Figure(if (minutes > 0) "${(words / minutes).toInt()}" else "–", "Words a minute")
            }
        }
    }
}

@Composable
private fun Figure(value: String, name: String) = Column(horizontalAlignment = Alignment.CenterHorizontally) { Text(value, style = MaterialTheme.typography.titleLarge); Note(name) }

@Composable
private fun Entry(app: FlowVoice, item: Dictation) {
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    var open by rememberSaveable(item.id) { mutableStateOf(false) }
    var original by rememberSaveable(item.id) { mutableStateOf(false) }
    var menu by remember { mutableStateOf(false) }
    var deleting by remember { mutableStateOf(false) }
    var failed by remember { mutableStateOf<String?>(null) }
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
