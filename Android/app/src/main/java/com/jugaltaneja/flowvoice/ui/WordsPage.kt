package com.jugaltaneja.flowvoice.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.jugaltaneja.flowvoice.FlowVoice
import com.jugaltaneja.flowvoice.text.DictionaryEntry
import com.jugaltaneja.flowvoice.text.Learner
import com.jugaltaneja.flowvoice.text.Snippet
import kotlinx.coroutines.launch

@Composable
fun WordsPage(app: FlowVoice, edges: PaddingValues) {
    val words by app.library.dictionary.collectAsStateWithLifecycle()
    val settings by app.settings.flow.collectAsStateWithLifecycle()
    val learned by app.learning.phrases.collectAsStateWithLifecycle()
    val snippets by app.library.snippets.collectAsStateWithLifecycle()
    var phrases by rememberSaveable { mutableStateOf(false) }
    var editing by remember { mutableStateOf<DictionaryEntry?>(null) }
    var changing by remember { mutableStateOf<Snippet?>(null) }
    LazyColumn(contentPadding = edges.page(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        item {
            SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
                SegmentedButton(!phrases, { phrases = false }, SegmentedButtonDefaults.itemShape(0, 2)) { Text("Dictionary") }
                SegmentedButton(phrases, { phrases = true }, SegmentedButtonDefaults.itemShape(1, 2)) { Text("Snippets") }
            }
        }
        if (!phrases) {
            item {
                Card {
                    Text("Your dictionary", style = MaterialTheme.typography.titleLarge)
                    Note("Names and terms that should always be written your way. Add what FlowVoice writes instead, and it is put right every time.")
                    Button({ editing = DictionaryEntry(term = "") }) { Text("Add a word") }
                    Toggle("Learn from my corrections", settings.learn, LEARNING) { v -> app.settings.change { it.copy(learn = v) } }
                }
            }
            items(words, { it.id }) { word ->
                Card(Modifier.clickable { editing = word }) {
                    Text(word.term, style = MaterialTheme.typography.titleMedium)
                    if (word.spokenForms.isNotEmpty()) Note("Instead of " + word.spokenForms.joinToString(", "))
                    if (Learner.rules(listOf(word)).any { it.spoken.lowercase() in learned }) Note("Learned from your correction")
                }
            }
        } else {
            item {
                Card {
                    Text("Your snippets", style = MaterialTheme.typography.titleLarge)
                    Note("Say a short phrase and FlowVoice writes the whole text, exactly as you saved it. For example, “my office address”.")
                    Button({ changing = Snippet(trigger = "", text = "") }) { Text("Add a snippet") }
                }
            }
            items(snippets, { it.id }) { snippet ->
                Card(Modifier.clickable { changing = snippet }) {
                    Text("“${snippet.trigger}”", style = MaterialTheme.typography.titleMedium)
                    Text(snippet.text, maxLines = 3, overflow = TextOverflow.Ellipsis)
                }
            }
        }
    }
    editing?.let { Edit(app, it, words) { editing = null } }
    changing?.let { Change(app, it, snippets) { changing = null } }
}

@Composable
private fun Change(app: FlowVoice, snippet: Snippet, all: List<Snippet>, close: () -> Unit) {
    HoldSync(app)
    val scope = rememberCoroutineScope()
    val old = all.any { it.id == snippet.id }
    var trigger by remember { mutableStateOf(snippet.trigger) }
    var text by remember { mutableStateOf(snippet.text) }
    val same = all.any { it.id != snippet.id && it.trigger.trim().equals(trigger.trim(), true) }
    AlertDialog(
        onDismissRequest = close,
        title = { Text(if (old) "Edit snippet" else "Add a snippet") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                OutlinedTextField(trigger, { trigger = it }, Modifier.fillMaxWidth(), label = { Text("When you say") }, singleLine = true, isError = same, supportingText = if (same) ({ Text("You already have a snippet for this") }) else null, keyboardOptions = KeyboardOptions(KeyboardCapitalization.None))
                OutlinedTextField(text, { text = it }, Modifier.fillMaxWidth(), label = { Text("Write") }, minLines = 3, maxLines = 10)
            }
        },
        confirmButton = { TextButton({ scope.launch { app.library.save(snippet.copy(trigger = trigger.trim(), text = text.trim())); close() } }, enabled = trigger.isNotBlank() && text.isNotBlank() && !same) { Text("Save") } },
        dismissButton = {
            Row {
                if (old) TextButton({ scope.launch { app.library.deleteSnippet(snippet.id); close() } }) { Text("Delete", color = MaterialTheme.colorScheme.error) }
                TextButton(close) { Text("Cancel") }
            }
        },
    )
}

@Composable
private fun Edit(app: FlowVoice, word: DictionaryEntry, all: List<DictionaryEntry>, close: () -> Unit) {
    HoldSync(app)
    val scope = rememberCoroutineScope()
    val old = all.any { it.id == word.id }
    var term by remember { mutableStateOf(word.term) }
    var spoken by remember { mutableStateOf(word.spokenForms.joinToString(", ")) }
    val same = all.any { it.id != word.id && it.term.equals(term.trim(), true) }
    AlertDialog(
        onDismissRequest = close,
        title = { Text(if (old) "Edit word" else "Add a word") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                OutlinedTextField(term, { term = it }, Modifier.fillMaxWidth(), label = { Text("Write it as") }, singleLine = true, isError = same,
                    supportingText = if (same) ({ Text("This word is already in your dictionary") }) else null, keyboardOptions = KeyboardOptions(KeyboardCapitalization.None))
                OutlinedTextField(spoken, { spoken = it }, Modifier.fillMaxWidth(), label = { Text("When it hears (optional)") }, supportingText = { Text("Separate several with commas") }, keyboardOptions = KeyboardOptions(KeyboardCapitalization.None))
            }
        },
        confirmButton = {
            TextButton({
                val forms = spoken.split(',').map { it.trim() }.filter { it.isNotEmpty() }.distinct()
                scope.launch { app.library.save(word.copy(term = term.trim(), spokenForms = forms)); close() }
            }, enabled = term.isNotBlank() && !same) { Text("Save") }
        },
        dismissButton = {
            Row {
                if (old) TextButton({ scope.launch { app.library.deleteWord(word.id); close() } }) { Text("Delete", color = MaterialTheme.colorScheme.error) }
                TextButton(close) { Text("Cancel") }
            }
        },
    )
}
