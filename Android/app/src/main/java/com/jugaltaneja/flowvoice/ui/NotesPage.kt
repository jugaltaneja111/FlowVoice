package com.jugaltaneja.flowvoice.ui

import android.text.format.DateUtils
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.outlined.DeleteOutline
import androidx.compose.material.icons.outlined.Mic
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.outlined.Share
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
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
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.jugaltaneja.flowvoice.FlowVoice
import com.jugaltaneja.flowvoice.Opening
import com.jugaltaneja.flowvoice.data.QuickNote
import com.jugaltaneja.flowvoice.dictation.DictationState
import com.jugaltaneja.flowvoice.dictation.Outcome
import com.jugaltaneja.flowvoice.meeting.Sharing
import kotlinx.coroutines.launch

/** Keeps synced changes away while this is on the screen. */
@Composable
fun HoldSync(app: FlowVoice) = DisposableEffect(Unit) { app.sync.hold(); onDispose { app.sync.release() } }

@Composable
fun NotesPage(app: FlowVoice, edges: PaddingValues) {
    val notes by app.library.notes.collectAsStateWithLifecycle()
    var open by rememberSaveable { mutableStateOf<String?>(null) }
    var fresh by rememberSaveable { mutableStateOf(false) }
    val shownNote = notes.firstOrNull { it.id == open }
    if (shownNote != null || fresh) { NotePage(app, edges, shownNote) { open = null; fresh = false }; return }
    var query by rememberSaveable { mutableStateOf("") }
    val shown = remember(notes, query) { query.trim().let { words -> if (words.isEmpty()) notes else notes.filter { it.title.contains(words, true) || it.text.contains(words, true) } } }
    LazyColumn(contentPadding = edges.page(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        item { Speak(app, { open = it }) { fresh = true } }
        if (notes.size > 5 || query.isNotEmpty()) item {
            OutlinedTextField(query, { query = it }, Modifier.fillMaxWidth(), placeholder = { Text("Search notes") }, leadingIcon = { Icon(Icons.Outlined.Search, null) }, singleLine = true, shape = CircleShape)
        }
        if (notes.isEmpty()) item { Note("No notes yet.", Modifier.padding(4.dp)) } else if (shown.isEmpty()) item { Note("Nothing found for “${query.trim()}”.", Modifier.padding(4.dp)) }
        items(shown, { it.id }) { note ->
            Card(Modifier.clickable { open = note.id }) {
                Text(note.title, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                if (note.text != note.title) Text(note.text, maxLines = 2, overflow = TextOverflow.Ellipsis)
                Note(DateUtils.getRelativeTimeSpanString(note.createdAt, System.currentTimeMillis(), DateUtils.MINUTE_IN_MILLIS).toString())
            }
        }
    }
}

@Composable
private fun Speak(app: FlowVoice, opened: (String) -> Unit, type: () -> Unit) {
    val state by app.dictations.state.collectAsStateWithLifecycle()
    var mine by remember { mutableStateOf(false) }
    var problem by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(state) { if (state == DictationState.Idle) mine = false }
    fun speak() {
        problem = null
        mine = true
        app.dictations.start(keeps = false) { end ->
            when (end) {
                is Outcome.Text -> if (end.text.isNotBlank()) {
                    val said = end.dictation
                    val note = QuickNote(seconds = said.seconds, title = QuickNote.title(end.text), raw = said.heard, text = end.text)
                    app.scope.launch { app.library.save(note); opened(note.id) }
                    problem = end.note
                }
                is Outcome.Failed -> problem = end.message
                Outcome.Cancelled -> Unit
            }
        }
    }
    val opening by app.opening.collectAsStateWithLifecycle()
    LaunchedEffect(opening) { if (opening == Opening.Note) { app.opening.value = null; speak() } }
    Card {
        Text("Quick notes", style = MaterialTheme.typography.titleLarge)
        Note("Say something you want to keep. It is saved here instead of being typed.")
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            when {
                mine && state is DictationState.Listening -> { Button({ app.dictations.finish() }) { Text("Finish note") }; TextButton({ app.dictations.cancel() }) { Text("Cancel") } }
                mine && state == DictationState.Working -> Note("Writing your words…")
                else -> {
                    Button(::speak, enabled = state == DictationState.Idle) { Icon(Icons.Outlined.Mic, null); Text("Speak a note", Modifier.padding(start = 8.dp)) }
                    OutlinedButton(type) { Text("Type one") }
                }
            }
        }
        problem?.let { Note(it) }
    }
}

@Composable
private fun NotePage(app: FlowVoice, edges: PaddingValues, note: QuickNote?, close: () -> Unit) {
    HoldSync(app)
    val context = LocalContext.current
    val account by app.sync.state.collectAsStateWithLifecycle()
    val scope = rememberCoroutineScope()
    var title by rememberSaveable { mutableStateOf(note?.title ?: "") }
    var text by rememberSaveable { mutableStateOf(note?.text ?: "") }
    var original by rememberSaveable { mutableStateOf(false) }
    var deleting by remember { mutableStateOf(false) }
    fun done() {
        val name = title.trim()
        val words = text.trim()
        scope.launch {
            if (words.isNotEmpty() && (note == null || note.title != name || note.text != words)) {
                // A title nobody wrote follows the text.
                val auto = name.isEmpty() || note != null && name == note.title && name == QuickNote.title(note.text)
                app.library.save((note ?: QuickNote(title = "", raw = words, text = words)).copy(title = if (auto) QuickNote.title(words) else name, text = words))
            }
            close()
        }
    }
    BackHandler(onBack = ::done)
    // A new note was asked for from outside the app. This one is saved first.
    val opening by app.opening.collectAsStateWithLifecycle()
    LaunchedEffect(opening) { if (opening == Opening.Note) done() }
    Column(Modifier.imePadding().verticalScroll(rememberScrollState()).padding(edges.page()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            IconButton(::done) { Icon(Icons.AutoMirrored.Outlined.ArrowBack, "Back") }
            Text(if (note == null) "New note" else "Note", Modifier.weight(1f).padding(start = 4.dp), style = MaterialTheme.typography.titleLarge)
            if (text.isNotBlank()) { Copy(text); IconButton({ Sharing.send(context, text) }) { Icon(Icons.Outlined.Share, "Share") } }
            if (note != null) IconButton({ deleting = true }) { Icon(Icons.Outlined.DeleteOutline, "Delete") }
        }
        OutlinedTextField(title, { title = it }, Modifier.fillMaxWidth(), label = { Text("Title") }, singleLine = true)
        OutlinedTextField(text, { text = it }, Modifier.fillMaxWidth(), label = { Text("Note") }, minLines = 8)
        if (note != null && note.raw.isNotEmpty() && note.raw != note.text) {
            TextButton({ original = !original }) { Text(if (original) "Hide original words" else "Show original words") }
            if (original) Card { Text(note.raw) }
        }
        Button(::done) { Text("Done") }
    }
    if (deleting && note != null) Confirm("Delete this note?", if (account.linked) "It is deleted on all your devices." else "It is removed from this phone.", "Delete", { deleting = false }) { scope.launch { close(); app.library.deleteNote(note.id) } }
}
