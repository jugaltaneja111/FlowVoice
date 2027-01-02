package com.jugaltaneja.flowvoice.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.jugaltaneja.flowvoice.FlowVoice
import com.jugaltaneja.flowvoice.data.Dictation
import com.jugaltaneja.flowvoice.text.Correction
import com.jugaltaneja.flowvoice.text.DictionaryEntry
import com.jugaltaneja.flowvoice.text.Writing
import kotlinx.coroutines.launch

/** One old dictation, to change by hand or to have rewritten. A word the person corrects can go into the dictionary on the way. */
@Composable
fun EditPage(app: FlowVoice, edges: PaddingValues, item: Dictation, openSettings: () -> Unit, close: () -> Unit) {
    HoldSync(app)
    val scope = rememberCoroutineScope()
    val dictionary by app.library.dictionary.collectAsStateWithLifecycle()
    var text by rememberSaveable { mutableStateOf(item.text) }
    var original by rememberSaveable { mutableStateOf(false) }
    var remembers by rememberSaveable { mutableStateOf(false) }
    val correction = remember(text) { Correction.of(item.text, text.trim()) }
    val taken = correction?.let { c -> dictionary.firstOrNull { e -> e.term != c.preferred && e.allForms.any { it.equals(c.spoken, true) } } }
    BackHandler(onBack = close)
    Column(Modifier.imePadding().verticalScroll(rememberScrollState()).padding(edges.page()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            IconButton(close) { Icon(Icons.AutoMirrored.Outlined.ArrowBack, "Back") }
            Text("Edit and rewrite", Modifier.weight(1f).padding(start = 4.dp), style = MaterialTheme.typography.titleLarge)
            if (text.isNotBlank()) Copy(text)
        }
        Card {
            Editor(app, text, { text = it }, { words, mode, settings ->
                val clean = Writing.clean(words, settings.copy(mode = mode), app.words(), app.secrets, commands = false)
                clean.text to (clean.note ?: mode.title)
            }, openSettings)
        }
        if (correction != null && taken == null) Card {
            Toggle("Remember “${correction.spoken}” as “${correction.preferred}”", remembers, "Adds it to your dictionary, so the next dictation is right.") { remembers = it }
        } else if (correction != null) Note("Your dictionary already writes “${correction.spoken}” as “${taken!!.term}”. You can change that in Words.")
        TextButton({ original = !original }) { Text(if (original) "Hide original words" else "Show original words") }
        if (original) Card { SelectionContainer { Text(item.heard) }; TextButton({ text = item.heard }) { Text("Start from these") } }
        Button({
            scope.launch {
                if (remembers && correction != null && taken == null) {
                    val known = dictionary.firstOrNull { it.term == correction.preferred }
                    app.library.save(known?.copy(spokenForms = (known.spokenForms + correction.spoken).distinct()) ?: DictionaryEntry(term = correction.preferred, spokenForms = listOf(correction.spoken)))
                }
                app.library.save(item.copy(text = text.trim()))
                close()
            }
        }, Modifier.fillMaxWidth(), enabled = text.isNotBlank() && text.trim() != item.text) { Text("Save") }
    }
}
