package com.jugaltaneja.flowvoice.ui

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings as Android
import android.text.format.DateUtils
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Mic
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.outlined.Stop
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.jugaltaneja.flowvoice.FlowVoice
import com.jugaltaneja.flowvoice.Opening
import com.jugaltaneja.flowvoice.calendar.Calendar
import com.jugaltaneja.flowvoice.calendar.Reminders
import com.jugaltaneja.flowvoice.calendar.Upcoming
import com.jugaltaneja.flowvoice.data.Meeting
import com.jugaltaneja.flowvoice.data.MeetingState
import com.jugaltaneja.flowvoice.data.Minutes
import com.jugaltaneja.flowvoice.meeting.Summary
import com.jugaltaneja.flowvoice.speech.Problem
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

@Composable
fun MeetingsPage(app: FlowVoice, edges: PaddingValues) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val meetings by app.library.meetings.collectAsStateWithLifecycle()
    val opening by app.opening.collectAsStateWithLifecycle()
    val settings by app.settings.flow.collectAsStateWithLifecycle()
    var open by rememberSaveable { mutableStateOf<String?>(null) }
    var message by remember { mutableStateOf<String?>(null) }
    var wanted by rememberSaveable { mutableStateOf<String?>(null) }
    var asking by rememberSaveable { mutableStateOf(false) }
    var question by rememberSaveable { mutableStateOf(false) }

    fun record(title: String?) { message = null; scope.launch { message = app.recorder.start(title) } }
    val allow = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { given ->
        if (context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) record(wanted) else message = "FlowVoice needs the microphone to record. Allow it in Android's settings for FlowVoice."
    }
    fun begin(title: String?) {
        wanted = title
        if (!app.settings.value.meetingExplained) { asking = true; return }
        val need = listOfNotNull(Manifest.permission.RECORD_AUDIO, if (Build.VERSION.SDK_INT >= 33) Manifest.permission.POST_NOTIFICATIONS else null)
        val missing = need.filter { context.checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED }
        // The notification is helpful and not needed, so a no to it does not stop the recording.
        if (Manifest.permission.RECORD_AUDIO in missing || missing.isNotEmpty() && app.library.meetings.value.isEmpty()) allow.launch(missing.toTypedArray()) else record(title)
    }
    LaunchedEffect(opening) {
        when (val now = opening) {
            is Opening.Meeting -> { open = now.id.takeIf { it != app.recorder.live.value?.id }; app.opening.value = null }
            is Opening.Record -> { open = null; app.opening.value = null; if (now.start && !app.recorder.busy) begin(now.title) else wanted = now.title }
            null -> Unit
        }
    }
    val shownMeeting = meetings.firstOrNull { it.id == open }
    if (shownMeeting != null) { MeetingPage(app, edges, shownMeeting) { open = null }; return }

    var query by rememberSaveable { mutableStateOf("") }
    val found by produceState<Set<String>?>(null, query, meetings) { value = query.trim().let { if (it.isEmpty()) null else app.library.find(it) } }
    val shown = meetings.filter { it.state != MeetingState.Recording && (found == null || it.id in found!!) }
    val pick = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { file -> if (file != null) { message = "Copying the file…"; scope.launch { message = app.transcripts.import(file) } } }

    LazyColumn(contentPadding = edges.page(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        item { Record(app, message, { begin(null) }) { pick.launch(arrayOf("audio/*", "video/*")) } }
        item { Ahead(app, settings.reminders, ::begin) }
        if (meetings.size > 3 || query.isNotEmpty()) item {
            OutlinedTextField(query, { query = it }, Modifier.fillMaxWidth(), placeholder = { Text("Search meetings") }, leadingIcon = { Icon(Icons.Outlined.Search, null) }, singleLine = true, shape = CircleShape)
        }
        if (meetings.any { it.state == MeetingState.Ready }) item { OutlinedButton({ question = true }) { Text("Ask about your meetings") } }
        if (shown.isEmpty()) item { Note(if (query.isBlank()) "No meetings yet." else "Nothing found for “${query.trim()}”.", Modifier.padding(4.dp)) }
        items(shown, { it.id }) { Row(app, it) { open = it.id } }
    }
    if (asking) Explain({ asking = false }) { app.settings.change { it.copy(meetingExplained = true) }; asking = false; begin(wanted) }
    if (question) Ask(app, null) { question = false }
}

@Composable
private fun Explain(close: () -> Unit, go: () -> Unit) = AlertDialog(
    onDismissRequest = close, title = { Text("Before you record") },
    text = {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text("FlowVoice records what this phone's microphone hears. Put the phone on the table, near everyone who speaks.")
            Text("Android doesn't let apps record the other people in a call on this same phone. For an online meeting, join on your computer with its speaker on, and keep this phone beside it.")
            Text("Tell the others that you are recording, and ask if they agree. In many places that is the law.")
            Note("Recording goes on with the screen off or FlowVoice closed, until you stop it.")
        }
    },
    confirmButton = { Button(go) { Text("Record") } }, dismissButton = { TextButton(close) { Text("Not now") } },
)

@Composable
private fun Record(app: FlowVoice, message: String?, begin: () -> Unit, import: () -> Unit) {
    val live by app.recorder.live.collectAsStateWithLifecycle()
    Card {
        val now = live
        if (now == null) {
            Text("Record a meeting", style = MaterialTheme.typography.titleLarge)
            Note("You get the words, a summary and the action points. The recording stays on this phone unless you chose ElevenLabs for speech.")
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Button(begin) { Icon(Icons.Outlined.Mic, null); Text("Record", Modifier.padding(start = 8.dp)) }
                OutlinedButton(import) { Text("Use a file") }
            }
        } else {
            Text(now.title, style = MaterialTheme.typography.titleLarge)
            Text("Recording · " + Summary.clock(now.seconds.toDouble()), color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.titleMedium)
            LinearProgressIndicator({ now.level }, Modifier.fillMaxWidth())
            if (now.blocked) Text("Android has given the microphone to a call or another app. Nothing is heard until that ends.", color = MaterialTheme.colorScheme.error)
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Button({ app.recorder.stop() }, colors = ButtonDefaults.buttonColors(containerColor = MaterialTheme.colorScheme.error, contentColor = MaterialTheme.colorScheme.onError)) { Icon(Icons.Outlined.Stop, null); Text("Stop", Modifier.padding(start = 8.dp)) }
                OutlinedButton({ app.recorder.mark() }) { Text(if (now.marks == 0) "Mark this moment" else "Mark this moment (${now.marks})") }
            }
            Note("You can lock the phone or leave FlowVoice. Recording goes on.")
        }
        message?.let { Text(it, color = MaterialTheme.colorScheme.onSurfaceVariant) }
    }
}

/** Meetings from the phone's calendars, once the person has allowed it. */
@Composable
private fun Ahead(app: FlowVoice, on: Boolean, record: (String) -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var looks by remember { mutableIntStateOf(0) }
    LifecycleResumeEffect(Unit) { looks++; onPauseOrDispose { } }
    val allowed = remember(looks) { Calendar.allowed(context) }
    val events by produceState(emptyList<Upcoming>(), looks, on) { value = if (on && allowed) withContext(Dispatchers.IO) { runCatching { Calendar.read(context).take(5) }.getOrDefault(emptyList()) } else emptyList() }
    val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
        looks++
        if (Calendar.allowed(context)) { app.settings.change { it.copy(reminders = true) }; scope.launch(Dispatchers.IO) { Reminders.plan(context) } }
    }
    fun turnOn() = ask.launch(listOfNotNull(Manifest.permission.READ_CALENDAR, if (Build.VERSION.SDK_INT >= 33) Manifest.permission.POST_NOTIFICATIONS else null).toTypedArray())
    Card {
        Text("From your calendar", style = MaterialTheme.typography.titleMedium)
        if (!on || !allowed) {
            Note("See your next meetings here, and get a reminder with a Record button when one starts. FlowVoice reads the calendars already on this phone and sends nothing anywhere.")
            OutlinedButton(::turnOn) { Text("Turn on reminders") }
            return@Card
        }
        if (events.isEmpty()) Note("Nothing today or tomorrow.")
        for (item in events) Row(verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) { Text(item.title, maxLines = 1, overflow = TextOverflow.Ellipsis); Note(DateUtils.formatDateTime(context, item.start, DateUtils.FORMAT_SHOW_TIME or DateUtils.FORMAT_SHOW_WEEKDAY or DateUtils.FORMAT_ABBREV_ALL) + if (item.isMeeting) "" else " · no reminder") }
            item.link?.let { link -> TextButton({ runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(link))) } }) { Text("Join") } }
            TextButton({ record(item.title) }) { Text("Record") }
        }
        Note("You are reminded of meetings that have a joining link or other guests.")
        if (!remember(looks) { Reminders.canNotify(context) }) {
            Text("Android is blocking FlowVoice's notifications, so no reminder can appear.", color = MaterialTheme.colorScheme.error)
            TextButton({ context.startActivity(Intent(Android.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Android.EXTRA_APP_PACKAGE, context.packageName)) }) { Text("Allow notifications") }
        } else if (Build.VERSION.SDK_INT >= 31 && !remember(looks) { Reminders.isExact(context) }) {
            Note("Reminders can come a few minutes early or late until you allow exact alarms.")
            TextButton({ context.startActivity(Intent(Android.ACTION_REQUEST_SCHEDULE_EXACT_ALARM, Uri.fromParts("package", context.packageName, null))) }) { Text("Allow exact alarms") }
        }
        TextButton({ app.settings.change { it.copy(reminders = false) }; scope.launch(Dispatchers.IO) { Reminders.plan(context) } }) { Text("Turn off") }
    }
}

@Composable
private fun Row(app: FlowVoice, meeting: Meeting, open: () -> Unit) {
    val work by app.transcripts.now.collectAsStateWithLifecycle()
    Card(Modifier.clickable(onClick = open)) {
        Text(meeting.title, style = MaterialTheme.typography.titleMedium, maxLines = 2, overflow = TextOverflow.Ellipsis)
        Note(DateUtils.getRelativeTimeSpanString(meeting.createdAt, System.currentTimeMillis(), DateUtils.MINUTE_IN_MILLIS).toString() + if (meeting.seconds > 0) " · " + Summary.clock(meeting.seconds) else "")
        val mine = work?.takeIf { it.id == meeting.id }
        when {
            mine != null -> { Note(mine.says); Progress(mine.share) }
            meeting.state == MeetingState.Waiting -> Note("Waiting to be turned into text")
            meeting.state == MeetingState.Stopped -> Text("Not finished: ${meeting.problem}", color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall)
        }
    }
}

@Composable
internal fun Progress(share: Float?) = if (share == null) LinearProgressIndicator(Modifier.fillMaxWidth()) else LinearProgressIndicator({ share }, Modifier.fillMaxWidth())

/** A question about one meeting, or about all of them. */
@Composable
internal fun Ask(app: FlowVoice, one: Minutes?, close: () -> Unit) {
    val scope = rememberCoroutineScope()
    var question by rememberSaveable { mutableStateOf("") }
    var answer by rememberSaveable { mutableStateOf("") }
    var working by remember { mutableStateOf(false) }
    val service = app.settings.value.summaries
    AlertDialog(
        onDismissRequest = close, title = { Text(if (one == null) "Ask about your meetings" else "Ask about this meeting") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                OutlinedTextField(question, { question = it }, Modifier.fillMaxWidth(), placeholder = { Text("What did we agree about the fee?") }, maxLines = 4)
                Note(if (service == com.jugaltaneja.flowvoice.data.Cleanup.Local) "This phone looks for the places that use the same words. For a written answer, choose OpenAI, Groq or your own service for summaries in Settings." else "The meeting text goes to ${service.title} to write the answer.")
                if (working) CircularProgressIndicator()
                if (answer.isNotEmpty()) SelectionContainer { LazyColumn { item { Text(answer) } } }
            }
        },
        confirmButton = {
            TextButton({
                working = true; answer = ""
                scope.launch {
                    answer = try {
                        val all = if (one != null) listOf(one) else app.library.meetings.value.filter { it.state == MeetingState.Ready }.take(200).mapNotNull { app.library.minutes(it.id) }
                        withContext(Dispatchers.Default) { Summary.ask(question.trim(), all, app.settings.value, app.secrets) }
                    } catch (e: Problem) { e.message + "." } finally { working = false }
                }
            }, enabled = question.isNotBlank() && !working) { Text("Ask") }
        },
        dismissButton = { TextButton(close) { Text("Close") } },
    )
}
