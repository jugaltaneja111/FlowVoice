package com.jugaltaneja.flowvoice.ui

import android.media.MediaPlayer
import android.text.format.DateUtils
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.MoreVert
import androidx.compose.material.icons.outlined.Pause
import androidx.compose.material.icons.outlined.PlayArrow
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.Checkbox
import androidx.compose.material3.DatePicker
import androidx.compose.material3.DatePickerDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Slider
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberDatePickerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.jugaltaneja.flowvoice.FlowVoice
import com.jugaltaneja.flowvoice.data.ActionItem
import com.jugaltaneja.flowvoice.data.Meeting
import com.jugaltaneja.flowvoice.data.MeetingState
import com.jugaltaneja.flowvoice.data.Minutes
import com.jugaltaneja.flowvoice.data.Segment
import com.jugaltaneja.flowvoice.meeting.Sharing
import com.jugaltaneja.flowvoice.meeting.Summary
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.io.IOException
import java.time.Instant
import java.time.ZoneId
import java.time.ZoneOffset

@Composable
fun MeetingPage(app: FlowVoice, edges: PaddingValues, meeting: Meeting, close: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val changes by app.library.changes.collectAsStateWithLifecycle()
    val minutes by produceState<Minutes?>(null, meeting.id, changes) { app.library.minutes(meeting.id)?.let { value = it } }
    val work by app.transcripts.now.collectAsStateWithLifecycle()
    val account by app.sync.state.collectAsStateWithLifecycle()
    val busy = work?.id == meeting.id || meeting.state == MeetingState.Waiting
    var menu by remember { mutableStateOf(false) }
    var naming by remember { mutableStateOf(false) }
    var wording by remember { mutableStateOf(false) }
    var segment by remember { mutableStateOf<Segment?>(null) }
    var action by remember { mutableStateOf<ActionItem?>(null) }
    var asking by remember { mutableStateOf(false) }
    var again by remember { mutableStateOf(false) }
    var deleting by remember { mutableStateOf(false) }
    var message by remember { mutableStateOf<String?>(null) }
    val sound = remember(meeting.audio) { meeting.audio?.let(app.library::sound)?.takeIf { it.exists() } }
    val player = remember(sound) { sound?.let { runCatching { Player(it) }.getOrNull() } }
    DisposableEffect(player) { onDispose { player?.close() } }
    var writing by rememberSaveable { mutableStateOf(false) }
    var query by rememberSaveable { mutableStateOf<String?>(null) }
    minutes?.let { if (writing) { MinutesPage(edges, it, meeting.createdAt) { writing = false }; return } }
    BackHandler(onBack = close)
    fun edit(change: (Minutes) -> Minutes) { scope.launch { app.library.change(meeting.id) { m, all -> m to change(all) } } }
    fun share(word: Boolean) {
        val all = minutes ?: return
        if (!word) { Sharing.send(context, Sharing.text(all, meeting.createdAt, transcript = false)); return }
        scope.launch {
            try { Sharing.send(context, withContext(Dispatchers.IO) { Sharing.file(context, all.title, "docx") { it.writeBytes(Sharing.word(all, meeting.createdAt, transcript = true)) } }, "application/vnd.openxmlformats-officedocument.wordprocessingml.document") }
            catch (e: IOException) { message = "The document could not be made." }
        }
    }

    // The part of the transcript that is being played.
    var playing by remember { mutableStateOf<String?>(null) }
    val parts = minutes?.segments
    LaunchedEffect(player, parts) { while (player != null) { playing = if (player.playing) player.at.let { at -> parts?.lastOrNull { it.start <= at + .2 && it.end > it.start }?.id } else null; delay(300) } }

    LazyColumn(contentPadding = edges.page(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        item {
            Row(verticalAlignment = Alignment.CenterVertically) {
                IconButton(close) { Icon(Icons.AutoMirrored.Outlined.ArrowBack, "Back") }
                Column(Modifier.weight(1f).clickable(onClickLabel = "Change the title") { naming = true }.padding(4.dp)) {
                    Text(meeting.title, style = MaterialTheme.typography.titleLarge)
                    Note(DateUtils.formatDateTime(context, meeting.createdAt, DateUtils.FORMAT_SHOW_DATE or DateUtils.FORMAT_SHOW_TIME) + if (meeting.seconds > 0) " · " + Summary.clock(meeting.seconds) else "")
                }
                Box {
                    IconButton({ menu = true }) { Icon(Icons.Outlined.MoreVert, "More actions") }
                    DropdownMenu(menu, { menu = false }) {
                        @Composable fun Choice(name: String, on: Boolean = true, act: () -> Unit) = DropdownMenuItem({ Text(name) }, { menu = false; act() }, enabled = on)
                        val written = minutes?.segments?.isNotEmpty() == true && !busy
                        Choice("Share as a message", written) { share(false) }
                        Choice("Share as a Word document", written) { share(true) }
                        Choice("Write minutes (PDF or Word)", written) { player?.stop(); writing = true }
                        Choice("Search the transcript", minutes?.segments?.isNotEmpty() == true) { query = "" }
                        Choice("Share the recording", sound != null) { scope.launch { try { Sharing.send(context, withContext(Dispatchers.IO) { Sharing.file(context, meeting.title, sound!!.extension) { sound.copyTo(it, true) } }, "audio/*") } catch (e: IOException) { message = "The recording could not be copied." } } }
                        Choice("Change the title") { naming = true }
                        Choice("Write the summary again", written && work == null) { message = null; app.scope.launch { message = app.transcripts.summariseAgain(meeting.id) } }
                        Choice("Turn into text again", sound != null && !busy) { again = true }
                        Choice("Delete", work?.id != meeting.id) { deleting = true }
                    }
                }
            }
        }
        if (busy) item {
            Card { Text(work?.takeIf { it.id == meeting.id }?.says ?: "Waiting to be turned into text"); Progress(work?.takeIf { it.id == meeting.id }?.share); Row(verticalAlignment = Alignment.CenterVertically) { Note("You can leave FlowVoice. It goes on by itself.", Modifier.weight(1f)); if (meeting.state == MeetingState.Waiting) TextButton({ app.transcripts.cancel(meeting.id) }) { Text("Stop") } } }
        }
        if (meeting.state == MeetingState.Stopped) item {
            Card { Text("Not finished", style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.error); Text((meeting.problem ?: "Something went wrong") + "."); if (sound != null) Button({ app.scope.launch { app.library.change(meeting.id) { m, all -> m.copy(state = MeetingState.Waiting, problem = null) to all }; app.transcripts.go() } }) { Text("Try again") } }
        } else if (meeting.problem != null && !busy) item { Note(meeting.problem + ".") }
        message?.let { item { Note("$it.".replace("..", ".")) } }
        if (player != null) item { Card { Playing(player) } }

        val all = minutes
        if (all != null && !busy && all.segments.isNotEmpty()) {
            item {
                Card {
                    Row(verticalAlignment = Alignment.CenterVertically) { Text("Summary", Modifier.weight(1f), style = MaterialTheme.typography.titleMedium); IconButton({ wording = true }) { Icon(Icons.Outlined.Edit, "Edit the summary") }; Copy(Sharing.text(all, meeting.createdAt, transcript = false)) }
                    Text(all.summary.ifEmpty { "No summary yet." })
                    for (point in all.takeaways) Text("•  $point")
                    OutlinedButton({ asking = true }) { Text("Ask about this meeting") }
                }
            }
            item {
                Card {
                    Text("Action points", style = MaterialTheme.typography.titleMedium)
                    if (all.actions.isEmpty()) Note("None found.")
                    for (item in all.actions) Row(verticalAlignment = Alignment.CenterVertically) {
                        Checkbox(item.done, { on -> edit { m -> m.copy(actions = m.actions.map { if (it.id == item.id) it.copy(done = on) else it }) } }, Modifier.semantics { contentDescription = item.title })
                        Column(Modifier.weight(1f).clickable { action = item }) {
                            Text(item.title, textDecoration = if (item.done) TextDecoration.LineThrough else null)
                            listOfNotNull(item.owner, item.due?.let { "by " + Sharing.day(it) }).joinToString(" · ").let { if (it.isNotEmpty()) Note(it) }
                        }
                    }
                    TextButton({ action = ActionItem(title = "") }) { Text("Add one") }
                }
            }
        }
        if (all != null && all.highlights.isNotEmpty() && !busy) item {
            Card {
                Text("Marked moments", style = MaterialTheme.typography.titleMedium)
                for (mark in all.highlights) Row(Modifier.fillMaxWidth().clickable(enabled = player != null) { player?.play(mark.at - 10) }) { Text(Summary.clock(mark.at), Modifier.padding(end = 12.dp), color = MaterialTheme.colorScheme.primary); Text(all.segments.lastOrNull { it.start <= mark.at }?.text?.take(120) ?: mark.note) }
            }
        }
        if (all != null && all.segments.isNotEmpty()) {
            item { Heading(if (busy) "Transcript so far" else "Transcript · tap a time to listen, or the words to correct them") }
            val words = query?.trim().orEmpty()
            val shown = if (words.isEmpty()) all.segments else all.segments.filter { it.text.contains(words, true) || it.speaker.contains(words, true) }
            if (query != null) item {
                OutlinedTextField(query!!, { query = it }, Modifier.fillMaxWidth(), placeholder = { Text("Search the transcript") }, singleLine = true, leadingIcon = { Icon(Icons.Outlined.Search, null) },
                    trailingIcon = { IconButton({ query = null }) { Icon(Icons.Outlined.Close, "Close the search") } }, supportingText = if (words.isEmpty()) null else ({ Text(if (shown.isEmpty()) "Nothing found" else "${shown.size} of ${all.segments.size} parts") }))
            }
            items(shown, { it.id }) { part ->
                val heard = part.id == playing
                Column(Modifier.fillMaxWidth().background(if (heard) MaterialTheme.colorScheme.primaryContainer else Color.Transparent, RoundedCornerShape(8.dp)).padding(horizontal = 4.dp).semantics { if (heard) stateDescription = "Playing now" }) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Note(part.speaker, Modifier.padding(end = 8.dp))
                        if (all.seconds > 0 && part.end > 0) Text(Summary.clock(part.start), Modifier.clickable(enabled = player != null) { player?.play(part.start) }.padding(6.dp), color = MaterialTheme.colorScheme.primary, style = MaterialTheme.typography.bodySmall)
                    }
                    Text(if (words.isEmpty()) AnnotatedString(part.text) else marked(part.text, words), Modifier.fillMaxWidth().clickable(enabled = !busy) { segment = part })
                }
            }
        }
    }

    if (naming) Words(app, "Title", meeting.title, lines = 1, close = { naming = false }) { name -> scope.launch { app.library.change(meeting.id) { m, all -> m.copy(named = true) to all.copy(title = name) } } }
    if (wording) minutes?.let { all -> Words(app, "Summary", all.summary, lines = 6, close = { wording = false }) { text -> edit { it.copy(summary = text) } } }
    segment?.let { part -> Said(app, part, { segment = null }) { speaker, everywhere, text -> edit { m -> m.copy(segments = m.segments.map { if (it.id == part.id) it.copy(speaker = speaker, text = text) else if (everywhere && it.speaker == part.speaker) it.copy(speaker = speaker) else it }) } } }
    action?.let { item -> Todo(app, item, minutes?.actions?.any { it.id == item.id } == true, { action = null }) { changed -> edit { m -> m.copy(actions = if (changed == null) m.actions.filter { it.id != item.id } else if (m.actions.any { it.id == item.id }) m.actions.map { if (it.id == item.id) changed else it } else m.actions + changed) } } }
    if (asking) Ask(app, minutes) { asking = false }
    if (again) Confirm("Turn it into text again?", "The transcript is replaced, with any corrections you made in it. Action points you ticked or wrote stay.", "Start", { again = false }) { player?.stop(); app.scope.launch { app.transcripts.again(meeting.id) } }
    if (deleting) Confirm("Delete this meeting?", "Its text and recording are removed from this phone" + if (account.linked) ", and its text from all your devices." else ".", "Delete", { deleting = false }) { player?.close(); close(); app.scope.launch { app.library.deleteMeeting(meeting.id) } }
}

@Composable
private fun marked(text: String, words: String): AnnotatedString {
    val style = SpanStyle(background = MaterialTheme.colorScheme.tertiaryContainer, color = MaterialTheme.colorScheme.onTertiaryContainer)
    return buildAnnotatedString {
        append(text)
        var at = text.indexOf(words, ignoreCase = true)
        while (at >= 0) { addStyle(style, at, at + words.length); at = text.indexOf(words, at + words.length, ignoreCase = true) }
    }
}

@Composable
private fun Words(app: FlowVoice, title: String, old: String, lines: Int, close: () -> Unit, save: (String) -> Unit) {
    HoldSync(app)
    var text by rememberSaveable { mutableStateOf(old) }
    AlertDialog(close, { TextButton({ save(text.trim()); close() }, enabled = text.isNotBlank()) { Text("Save") } }, dismissButton = { TextButton(close) { Text("Cancel") } }, title = { Text(title) },
        text = { OutlinedTextField(text, { text = it }, Modifier.fillMaxWidth(), minLines = lines, singleLine = lines == 1) })
}

@Composable
private fun Said(app: FlowVoice, part: Segment, close: () -> Unit, save: (String, Boolean, String) -> Unit) {
    HoldSync(app)
    var speaker by rememberSaveable { mutableStateOf(part.speaker) }
    var everywhere by rememberSaveable { mutableStateOf(true) }
    var text by rememberSaveable { mutableStateOf(part.text) }
    AlertDialog(close, { TextButton({ save(speaker.trim(), everywhere, text.trim()); close() }, enabled = speaker.isNotBlank() && text.isNotBlank()) { Text("Save") } }, dismissButton = { TextButton(close) { Text("Cancel") } }, title = { Text("Correct this part") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                OutlinedTextField(speaker, { speaker = it }, Modifier.fillMaxWidth(), label = { Text("Who spoke") }, singleLine = true)
                if (speaker.trim() != part.speaker) Toggle("Rename “${part.speaker}” everywhere", everywhere) { everywhere = it }
                OutlinedTextField(text, { text = it }, Modifier.fillMaxWidth(), label = { Text("Words") }, minLines = 3, maxLines = 10)
            }
        })
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun Todo(app: FlowVoice, item: ActionItem, old: Boolean, close: () -> Unit, save: (ActionItem?) -> Unit) {
    HoldSync(app)
    var title by rememberSaveable { mutableStateOf(item.title) }
    var owner by rememberSaveable { mutableStateOf(item.owner ?: "") }
    var due by rememberSaveable { mutableStateOf(item.due) }
    var picking by remember { mutableStateOf(false) }
    AlertDialog(close, title = { Text("Action point") },
        // Written by the person from now on, so a new summary leaves it alone.
        confirmButton = { TextButton({ save(item.copy(title = title.trim(), owner = owner.trim().ifEmpty { null }, due = due, source = if (title.trim() == item.title && owner.trim() == (item.owner ?: "") && due == item.due) item.source else "")); close() }, enabled = title.isNotBlank()) { Text("Save") } },
        dismissButton = { Row { if (old) TextButton({ save(null); close() }) { Text("Delete", color = MaterialTheme.colorScheme.error) }; TextButton(close) { Text("Cancel") } } },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                OutlinedTextField(title, { title = it }, Modifier.fillMaxWidth(), label = { Text("What") }, maxLines = 4)
                OutlinedTextField(owner, { owner = it }, Modifier.fillMaxWidth(), label = { Text("Who (optional)") }, singleLine = true)
                Row(verticalAlignment = Alignment.CenterVertically) { OutlinedButton({ picking = true }) { Text(due?.let { "By " + Sharing.day(it) } ?: "Add a date") }; if (due != null) TextButton({ due = null }) { Text("Remove") } }
            }
        })
    if (picking) {
        // The picker counts in days of Greenwich, and a deadline is a day where the person is.
        val state = rememberDatePickerState(due?.let { Instant.ofEpochMilli(it).atZone(ZoneId.systemDefault()).toLocalDate().atStartOfDay(ZoneOffset.UTC).toInstant().toEpochMilli() })
        DatePickerDialog({ picking = false }, { TextButton({ state.selectedDateMillis?.let { due = Instant.ofEpochMilli(it).atZone(ZoneOffset.UTC).toLocalDate().atStartOfDay(ZoneId.systemDefault()).toInstant().toEpochMilli() }; picking = false }) { Text("OK") } }) { DatePicker(state) }
    }
}

/** Plays the recording. Everything here runs on the main thread. */
internal class Player(file: File) {
    private val media = MediaPlayer().apply { try { setDataSource(file.path); prepare() } catch (e: Exception) { release(); throw e } }
    private var open = true
    val length: Float = media.duration / 1000f
    val playing: Boolean get() = open && media.isPlaying
    val at: Float get() = if (open) media.currentPosition / 1000f else 0f
    fun seek(to: Float) { if (open) media.seekTo((to * 1000).toLong().coerceIn(0, media.duration.toLong()), MediaPlayer.SEEK_CLOSEST) }
    fun play(from: Double? = null) { if (!open) return; from?.let { seek(it.toFloat()) }; media.start() }
    fun stop() { if (playing) media.pause() }
    fun close() { if (open) { open = false; media.release() } }
}

@Composable
private fun Playing(player: Player) {
    var at by remember { mutableFloatStateOf(0f) }
    var on by remember { mutableStateOf(false) }
    var dragged by remember { mutableStateOf<Float?>(null) }
    LaunchedEffect(player) { while (true) { at = player.at; on = player.playing; delay(250) } }
    Row(verticalAlignment = Alignment.CenterVertically) {
        IconButton({ if (player.playing) player.stop() else player.play(); on = player.playing }) { Icon(if (on) Icons.Outlined.Pause else Icons.Outlined.PlayArrow, if (on) "Pause" else "Play the recording") }
        Slider(dragged ?: at.coerceIn(0f, player.length), { dragged = it }, Modifier.weight(1f).padding(horizontal = 8.dp), valueRange = 0f..maxOf(.1f, player.length), onValueChangeFinished = { dragged?.let { player.seek(it); at = it }; dragged = null })
        Note(Summary.clock((dragged ?: at).toDouble()) + " / " + Summary.clock(player.length.toDouble()))
    }
}
