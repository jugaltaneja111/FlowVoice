package com.jugaltaneja.flowvoice.ui

import android.text.format.DateUtils
import android.text.format.Formatter
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.outlined.Visibility
import androidx.compose.material.icons.outlined.VisibilityOff
import androidx.compose.material3.Button
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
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
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.jugaltaneja.flowvoice.FlowVoice
import com.jugaltaneja.flowvoice.data.Backup
import com.jugaltaneja.flowvoice.data.Library
import com.jugaltaneja.flowvoice.data.Meeting
import com.jugaltaneja.flowvoice.data.MeetingState
import com.jugaltaneja.flowvoice.data.Minutes
import com.jugaltaneja.flowvoice.data.QuickNote
import com.jugaltaneja.flowvoice.dictation.Outcome
import com.jugaltaneja.flowvoice.meeting.Sharing
import com.jugaltaneja.flowvoice.meeting.SoundReader
import com.jugaltaneja.flowvoice.speech.Problem
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.io.IOException

/** A backup in the person's own hands, what recordings take up, and clearing out old history. */
@Composable
fun DataPage(app: FlowVoice, edges: PaddingValues, close: () -> Unit) {
    HoldSync(app)
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val account by app.sync.state.collectAsStateWithLifecycle()
    val changes by app.library.changes.collectAsStateWithLifecycle()
    var looks by remember { mutableIntStateOf(0) }
    val storage by produceState<Library.Storage?>(null, changes, looks) { value = app.library.storage() }
    // Kept only while this page is open.
    var passphrase by remember { mutableStateOf("") }
    var shown by remember { mutableStateOf(false) }
    var sound by rememberSaveable { mutableStateOf(false) }
    var choices by rememberSaveable { mutableStateOf(false) }
    var busy by remember { mutableStateOf<String?>(null) }
    var message by remember { mutableStateOf<String?>(null) }
    var preview by remember { mutableStateOf<Backup?>(null) }
    var removing by remember { mutableStateOf<File?>(null) }
    var days by rememberSaveable { mutableIntStateOf(30) }
    var old by remember { mutableStateOf<Pair<Long, Int>?>(null) }
    val safety = remember { File(context.noBackupFilesDir, "Before-restore.${Backup.ENDING}") }
    var safe by remember { mutableStateOf(safety.exists()) }

    fun run(says: String, work: suspend () -> String?) {
        busy = says; message = null
        scope.launch {
            message = try { withContext(Dispatchers.IO) { work() } } catch (e: Problem) { e.message + "." } catch (e: IOException) { "The file could not be read or saved." } catch (e: SecurityException) { "FlowVoice may not use this file." }
                catch (e: OutOfMemoryError) { "This is too large for the phone's memory. Leave the meeting audio out." } finally { busy = null }
        }
    }
    val save = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/octet-stream")) { to ->
        if (to != null) run("Making the backup…") {
            val all = Backup.make(context, app.library, app.settings, sound)
            (context.contentResolver.openOutputStream(to, "wt") ?: throw IOException()).use { Backup.seal(all, passphrase, it) }
            "The backup is saved. Without the passphrase nobody can open it, and nobody can reset it."
        }
    }
    val open = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { from ->
        if (from != null) run("Opening the backup…") { preview = null; preview = (context.contentResolver.openInputStream(from) ?: throw IOException()).use { Backup.open(it, passphrase) }; null }
    }
    fun restore(backup: Backup) = run("Restoring…") {
        // A way back, in case the person did not want this after all.
        val next = File(safety.path + ".new")
        next.outputStream().use { Backup.seal(Backup.make(context, app.library, app.settings, false), passphrase, it) }
        if (!next.renameTo(safety)) throw IOException()
        safe = true
        val added = backup.merge(app.library)
        app.library.showAll()
        if (choices) backup.apply(app.settings)
        preview = null
        "Added $added. ${backup.total - added} were already here and stayed as they are." + if (choices) " Your choices are in place, with Privacy Mode on." else ""
    }
    fun recover(file: File) = run("Turning the recording into text…") {
        if (file.extension == "pcm") when (val end = withContext(Dispatchers.Main) { app.dictations.read(file.readBytes()) }) {
            is Outcome.Text -> { app.library.save(QuickNote(seconds = end.dictation.seconds, title = "Recovered note", raw = end.dictation.heard, text = end.text)); file.delete(); "Saved in Notes as “Recovered note”." }
            is Outcome.Failed -> end.message + "."
            Outcome.Cancelled -> null
        } else {
            val seconds = SoundReader(file).use { it.length }
            app.library.save(Meeting(title = "Recovered recording", state = MeetingState.Waiting, audio = file.name, createdAt = file.lastModified(), named = true), Minutes("Recovered recording", language = app.settings.value.language.iphone, seconds = seconds))
            withContext(Dispatchers.Main) { app.transcripts.go() }
            "It is in Meetings now and is being turned into text."
        }
    }.also { looks++ }

    BackHandler(onBack = close)
    val idle = busy == null
    fun size(bytes: Long) = Formatter.formatShortFileSize(context, bytes)
    Column(Modifier.imePadding().verticalScroll(rememberScrollState()).padding(edges.page()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) { IconButton(close) { Icon(Icons.AutoMirrored.Outlined.ArrowBack, "Back") }; Text("Backup and storage", Modifier.padding(start = 4.dp), style = MaterialTheme.typography.titleLarge) }
        if (busy != null) { Note(busy!!); LinearProgressIndicator(Modifier.fillMaxWidth()) }
        message?.let { Text(it, Modifier.semantics { liveRegion = LiveRegionMode.Polite }) }
        Card {
            Text("Encrypted backup", style = MaterialTheme.typography.titleMedium)
            Note("Notes, meetings, history, dictionary, snippets and your choices in one file, which FlowVoice on iPhone can open too. Keys are not in it.")
            OutlinedTextField(
                passphrase, { passphrase = it; preview = null }, Modifier.fillMaxWidth(), label = { Text("Passphrase") }, singleLine = true, enabled = idle,
                supportingText = { Text(if (passphrase.length < Backup.LEAST) "At least ${Backup.LEAST} characters. Keep it safe: it cannot be reset." else "Keep it safe: it cannot be reset.") },
                visualTransformation = if (shown) VisualTransformation.None else PasswordVisualTransformation(), keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password, autoCorrectEnabled = false),
                trailingIcon = { IconButton({ shown = !shown }) { Icon(if (shown) Icons.Outlined.VisibilityOff else Icons.Outlined.Visibility, if (shown) "Hide the passphrase" else "Show the passphrase") } },
            )
            Toggle("Include meeting recordings", sound, "A backup holds 96 MB at most, about four hours of recordings made here.") { sound = it }
            val ready = idle && passphrase.length >= Backup.LEAST
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Button({ save.launch("FlowVoice-${System.currentTimeMillis() / 1000}.${Backup.ENDING}") }, enabled = ready) { Text("Save a backup") }
                OutlinedButton({ open.launch(arrayOf("*/*")) }, enabled = ready) { Text("Open one") }
            }
        }
        preview?.let { backup ->
            Card {
                Text("In this backup", style = MaterialTheme.typography.titleMedium)
                Text("${backup.meetings} meetings, ${backup.notes} notes, ${backup.dictations} dictations, ${backup.words} dictionary words, ${backup.snippets} snippets and ${backup.recordings} recordings.")
                Note("Only what is missing here is added. FlowVoice first keeps a copy of what is here now, with the same passphrase." + if (account.linked) " What is added also goes to your account, and so to your other devices." else "")
                Toggle("Use its choices too", choices, "Style, language and services. Privacy Mode is switched on, so nothing is sent before you have looked.") { choices = it }
                Button({ restore(backup) }, enabled = idle) { Text("Add what is missing") }
            }
        }
        if (safe) OutlinedButton({ run("Copying…") { val copy = Sharing.file(context, "Before-restore", Backup.ENDING) { safety.copyTo(it, true) }; withContext(Dispatchers.Main) { Sharing.send(context, copy, "application/octet-stream") }; null } }, enabled = idle) { Text("Save the copy from before the last restore") }

        storage?.let { all ->
            Card {
                Text("Recordings", style = MaterialTheme.typography.titleMedium)
                Text("${size(all.meetings)} in meetings, ${size(all.dictations)} in dictations.")
                Note("A dictation's recording is deleted as soon as its text is written. Meeting recordings stay until you delete the meeting.")
                for (file in all.loose) {
                    HorizontalDivider()
                    Text("Leftover ${if (file.extension == "pcm") "dictation" else "recording"} · ${size(file.length())}")
                    Note("From " + DateUtils.formatDateTime(context, file.lastModified(), DateUtils.FORMAT_SHOW_DATE or DateUtils.FORMAT_SHOW_TIME) + ". It belongs to nothing any more.")
                    Row { TextButton({ recover(file) }, enabled = idle) { Text("Turn into text") }; TextButton({ removing = file }, enabled = idle) { Text("Delete", color = MaterialTheme.colorScheme.error) } }
                }
            }
        }
        Card {
            Text("Dictation history", style = MaterialTheme.typography.titleMedium)
            Choice("Keep the last", days, listOf(7, 30, 90), { "$it days" }) { days = it }
            TextButton({ scope.launch { val than = System.currentTimeMillis() - days * 86_400_000L; val count = app.library.older(than); if (count == 0) message = "There is nothing older than $days days." else old = than to count } }, enabled = idle) { Text("Delete older dictations", color = MaterialTheme.colorScheme.error) }
        }
    }
    removing?.let { file -> Confirm("Delete this recording?", "It can't be brought back.", "Delete", { removing = null }) { scope.launch { withContext(Dispatchers.IO) { file.delete() }; looks++ } } }
    old?.let { (than, count) -> Confirm("Delete $count ${if (count == 1) "dictation" else "dictations"}?", "Everything older than $days days is removed from ${if (account.linked) "all your devices" else "this phone"}. Notes and meetings stay.", "Delete", { old = null }) { scope.launch { app.library.deleteOlder(than); message = "Deleted $count." } } }
}
