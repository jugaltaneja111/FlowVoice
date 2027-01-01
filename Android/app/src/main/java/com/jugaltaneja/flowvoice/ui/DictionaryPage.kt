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
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.jugaltaneja.flowvoice.FlowVoice
import com.jugaltaneja.flowvoice.text.DictionaryEntry
import kotlinx.coroutines.launch

@Composable
fun DictionaryPage(app: FlowVoice, edges: PaddingValues) {
    val words by app.library.dictionary.collectAsStateWithLifecycle()
    var editing by remember { mutableStateOf<DictionaryEntry?>(null) }
    LazyColumn(contentPadding = edges.page(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        item {
            Card {
                Text("Your dictionary", style = MaterialTheme.typography.titleLarge)
                Note("Names and terms that should always be written your way. Add what FlowVoice writes instead, and it is put right every time.")
                Button({ editing = DictionaryEntry(term = "") }) { Text("Add a word") }
            }
        }
        items(words, { it.id }) { word ->
            Card(Modifier.clickable { editing = word }) {
                Text(word.term, style = MaterialTheme.typography.titleMedium)
                if (word.spokenForms.isNotEmpty()) Note("Instead of " + word.spokenForms.joinToString(", "))
            }
        }
    }
    editing?.let { Edit(app, it, words) { editing = null } }
}

@Composable
private fun Edit(app: FlowVoice, word: DictionaryEntry, all: List<DictionaryEntry>, close: () -> Unit) {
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
