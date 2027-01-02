package com.jugaltaneja.flowvoice.ui

import android.net.Uri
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
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import com.jugaltaneja.flowvoice.data.Minutes
import com.jugaltaneja.flowvoice.meeting.Sharing
import com.jugaltaneja.flowvoice.meeting.Template
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.IOException
import java.io.OutputStream

private const val PDF = "application/pdf"
private const val WORD = "application/vnd.openxmlformats-officedocument.wordprocessingml.document"

/** Minutes to go over and then save or send as a document. Changes here stay in the document and leave the meeting alone. */
@Composable
fun MinutesPage(edges: PaddingValues, minutes: Minutes, at: Long, close: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var template by rememberSaveable { mutableStateOf(Template.General) }
    var draft by rememberSaveable { mutableStateOf(template.draft(minutes, at)) }
    var transcript by rememberSaveable { mutableStateOf(false) }
    var word by rememberSaveable { mutableStateOf(false) }
    var wanted by remember { mutableStateOf<Template?>(null) }
    var message by remember { mutableStateOf<String?>(null) }
    fun use(next: Template) { template = next; draft = next.draft(minutes, at) }
    fun write(out: OutputStream) { val lines = Template.lines(Template.whole(draft, minutes, transcript)); if (word) out.write(Sharing.word(lines)) else Template.pdf(lines, out) }
    fun save(to: Uri?) {
        if (to == null) return
        scope.launch {
            message = try { withContext(Dispatchers.IO) { (context.contentResolver.openOutputStream(to, "wt") ?: throw IOException()).use(::write) }; "Saved." } catch (e: IOException) { "The document could not be saved there." } catch (e: SecurityException) { "The document could not be saved there." }
        }
    }
    val savePdf = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument(PDF), ::save)
    val saveWord = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument(WORD), ::save)
    BackHandler(onBack = close)
    Column(Modifier.imePadding().verticalScroll(rememberScrollState()).padding(edges.page()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) { IconButton(close) { Icon(Icons.AutoMirrored.Outlined.ArrowBack, "Back") }; Text("Meeting minutes", Modifier.padding(start = 4.dp), style = MaterialTheme.typography.titleLarge) }
        Card {
            Choice("Template", template, Template.entries, Template::title) { next -> if (next != template) { if (draft == template.draft(minutes, at)) use(next) else wanted = next } }
            Toggle("Add the whole transcript", transcript) { transcript = it }
            SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
                SegmentedButton(!word, { word = false }, SegmentedButtonDefaults.itemShape(0, 2)) { Text("PDF") }
                SegmentedButton(word, { word = true }, SegmentedButtonDefaults.itemShape(1, 2)) { Text("Word") }
            }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Button({
                    scope.launch {
                        try { Sharing.send(context, withContext(Dispatchers.IO) { Sharing.file(context, minutes.title, if (word) "docx" else "pdf") { file -> file.outputStream().use(::write) } }, if (word) WORD else PDF) }
                        catch (e: IOException) { message = "The document could not be made." }
                    }
                }, enabled = draft.isNotBlank()) { Text("Share") }
                OutlinedButton({ val name = minutes.title.replace(Regex("[\\\\/:*?\"<>|]"), " ").trim().take(60).ifEmpty { "Minutes" }; if (word) saveWord.launch("$name.docx") else savePdf.launch("$name.pdf") }, enabled = draft.isNotBlank()) { Text("Save on phone") }
            }
            message?.let { Note(it) }
        }
        OutlinedTextField(draft, { draft = it }, Modifier.fillMaxWidth(), label = { Text("Go over it first") }, minLines = 12)
        Note("Empty headings are for you to fill in. Changes here go into the document only.")
    }
    wanted?.let { next -> Confirm("Use “${next.title}”?", "Your changes to this draft are replaced.", "Replace", { wanted = null }) { use(next) } }
}
