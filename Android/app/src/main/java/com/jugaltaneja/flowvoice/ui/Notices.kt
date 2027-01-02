package com.jugaltaneja.flowvoice.ui

import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.platform.LocalContext

@Composable
fun Notices(close: () -> Unit) {
    val context = LocalContext.current
    val parts = remember { context.assets.open("notices.txt").bufferedReader().use { it.readText() }.split("\n\n").map { part -> part.lines().joinToString("\n") { it.trim() } } }
    AlertDialog(
        onDismissRequest = close, title = { Text("Licences") }, confirmButton = { TextButton(close) { Text("Close") } },
        text = { SelectionContainer { LazyColumn { items(parts) { Text(it + "\n", style = MaterialTheme.typography.bodySmall) } } } },
    )
}
