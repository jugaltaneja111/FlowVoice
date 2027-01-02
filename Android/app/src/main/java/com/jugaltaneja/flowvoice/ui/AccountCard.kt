package com.jugaltaneja.flowvoice.ui

import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.Button
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.jugaltaneja.flowvoice.FlowVoice
import kotlinx.coroutines.launch

/** The same choices and words as on iPhone (AccountSyncPanel.swift). */
@Composable
fun AccountCard(app: FlowVoice) {
    val context = LocalContext.current
    val person by app.account.person.collectAsStateWithLifecycle()
    val signing by app.account.working.collectAsStateWithLifecycle()
    val says by app.account.message.collectAsStateWithLifecycle()
    val sync by app.sync.state.collectAsStateWithLifecycle()
    var wiping by remember { mutableStateOf(false) }
    val busy = signing || sync.working
    fun run(work: suspend () -> Unit) { app.scope.launch { work() } }
    Card {
        val now = person
        if (now == null) {
            Note("Optional. FlowVoice works on this phone without an account. Sign in with the same Google account on each device to keep them the same. The first account you use is linked to this phone.")
            Button({ app.account.signIn(context) }, enabled = !busy) { Text("Sign in with Google") }
        } else {
            Column { now.name?.let { Text(it, style = MaterialTheme.typography.titleMedium) }; Note(now.email) }
            when {
                sync.noKey && !sync.linked -> {
                    Button({ run { app.sync.connect(create = true) } }, enabled = !busy) { Text("Try again") }
                    TextButton({ wiping = true }, enabled = !busy) { Text("Delete account copy and start over", color = MaterialTheme.colorScheme.error) }
                }
                !sync.linked -> {
                    Note("Sync keeps your API keys, settings, dictionary, snippets, history, notes and meeting text the same on every device you sign in to. Everything is encrypted on this phone first, and only your Google sign-in opens it. Recordings, the speech engine choice and language stay on each device. Deleting an item deletes it on all of them.")
                    Button({ run { app.sync.connect(create = true) } }, enabled = !busy) { Text("Turn on sync") }
                }
                sync.missing > 0 -> {
                    Button({ run { app.sync.bringBack() } }, enabled = !busy) { Text("Bring them back") }
                    TextButton({ run { app.sync.deleteEverywhere() } }, enabled = !busy) { Text("Delete them everywhere", color = MaterialTheme.colorScheme.error) }
                }
                else -> {
                    OutlinedButton({ run { app.sync.now() } }, enabled = !busy) { Text("Sync now") }
                    TextButton({ app.sync.stop() }, enabled = !busy) { Text("Stop on this phone") }
                    TextButton({ wiping = true }, enabled = !busy) { Text("Delete account copy", color = MaterialTheme.colorScheme.error) }
                }
            }
            TextButton({ app.account.signOut() }, enabled = !busy) { Text("Sign out") }
        }
        if (busy) LinearProgressIndicator(Modifier.fillMaxWidth())
        for (line in listOf(says, sync.message)) if (line.isNotEmpty()) Note(line)
        Row {
            fun open(page: String) { runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("https://flowvoice.jtlab.in/$page"))) } }
            TextButton({ open("privacy") }) { Text("Privacy policy") }
            TextButton({ open("terms") }) { Text("Terms of service") }
        }
    }
    if (wiping) Confirm("Delete the account copy?", "Everything FlowVoice stored in your account is deleted. Data on each device stays. Other devices stop syncing.", "Delete account copy", { wiping = false }) { run { app.sync.wipe() } }
}
