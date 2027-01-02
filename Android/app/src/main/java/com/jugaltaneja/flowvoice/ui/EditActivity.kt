package com.jugaltaneja.flowvoice.ui

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.jugaltaneja.flowvoice.FlowVoice
import com.jugaltaneja.flowvoice.MainActivity
import com.jugaltaneja.flowvoice.Opening
import com.jugaltaneja.flowvoice.dictation.Outcome
import com.jugaltaneja.flowvoice.meeting.Clip
import com.jugaltaneja.flowvoice.speech.Problem
import com.jugaltaneja.flowvoice.text.VoiceEdit
import com.jugaltaneja.flowvoice.text.WritingMode
import com.jugaltaneja.flowvoice.typing.FloatingMicService

/**
 * A small window over another app. It opens from Android's text selection menu, from the floating microphone, and for text
 * or a voice message that is shared with FlowVoice. Nothing is sent anywhere before the person picks what to do.
 */
class EditActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        val app = FlowVoice.of(this)
        val sound = if (intent.action == Intent.ACTION_SEND && intent.type?.startsWith("audio/") == true) intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)?.takeIf { it.scheme == "content" } else null
        val picked = intent.action == PICKED
        val source = when {
            picked -> FloatingMicService.picked
            intent.action == Intent.ACTION_PROCESS_TEXT -> intent.getCharSequenceExtra(Intent.EXTRA_PROCESS_TEXT)?.toString()
            intent.action == Intent.ACTION_SEND -> intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()
            else -> null
        }?.take(50_000)
        if (sound == null && source.isNullOrBlank()) { finish(); return }
        val writable = picked || intent.action == Intent.ACTION_PROCESS_TEXT && !intent.getBooleanExtra(Intent.EXTRA_PROCESS_TEXT_READONLY, false)
        setContent {
            Look(app) {
                Sheet(::finish) {
                    if (sound != null) Voice(app, sound) else Edit(app, source!!, if (!writable) null else { text ->
                        if (picked) { if (!FloatingMicService.putBack(source, text)) { copy(text); Toast.makeText(app, "Copied. Paste it over the text.", Toast.LENGTH_LONG).show() } }
                        else setResult(RESULT_OK, Intent().putExtra(Intent.EXTRA_PROCESS_TEXT, text))
                        finish()
                    })
                }
            }
        }
    }

    @Composable
    private fun Edit(app: FlowVoice, source: String, replace: ((String) -> Unit)?) {
        var text by rememberSaveable { mutableStateOf(source) }
        val style = intent.getStringExtra(STYLE)?.takeIf { intent.action == PICKED }?.let { name -> WritingMode.entries.firstOrNull { it.name == name } }
        Editor(app, text, { text = it }, { words, mode, settings -> VoiceEdit.style(words, mode, settings) }, ::openSettings, style)
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End)) {
            TextButton(::finish) { Text("Close") }
            if (replace == null) Button({ copy(text) }) { Text("Copy") } else {
                OutlinedButton({ copy(text) }) { Text("Copy") }
                Button({ replace(text) }, enabled = text != source && text.isNotBlank()) { Text("Replace") }
            }
        }
    }

    /** A short voice message becomes text here. A long recording joins the meetings. */
    @Composable
    private fun Voice(app: FlowVoice, from: Uri) {
        var text by rememberSaveable { mutableStateOf<String?>(null) }
        var problem by remember { mutableStateOf<String?>(null) }
        LaunchedEffect(Unit) {
            if (text != null) return@LaunchedEffect
            try {
                val pcm = Clip.read(app, from)
                if (pcm == null) {
                    problem = app.transcripts.import(from)?.let { "$it." }
                    if (problem == null) { Toast.makeText(app, "FlowVoice is turning the recording into text. It will be in Meetings.", Toast.LENGTH_LONG).show(); finish() }
                } else when (val end = app.dictations.read(pcm)) { is Outcome.Text -> text = end.text; is Outcome.Failed -> problem = end.message + "."; Outcome.Cancelled -> Unit }
            } catch (e: Problem) { problem = e.message + "." }
        }
        val words = text
        if (words != null) Edit(app, words, null) else {
            if (problem == null) { Text("Writing down what was said…"); LinearProgressIndicator(Modifier.fillMaxWidth()) } else Text(problem!!)
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) { TextButton(::finish) { Text("Close") } }
        }
    }

    private fun copy(text: String) {
        getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText("FlowVoice", text))
        finish()
    }
    private fun openSettings() {
        FlowVoice.of(this).opening.value = Opening.Settings
        startActivity(Intent(this, MainActivity::class.java))
        finish()
    }

    companion object {
        const val PICKED = "com.jugaltaneja.flowvoice.PICKED"
        /** The style to begin with. */
        const val STYLE = "style"
    }
}

/** At the bottom of the screen, above the keyboard. A tap outside closes it. */
@Composable
private fun Sheet(close: () -> Unit, content: @Composable () -> Unit) = Box(
    Modifier.fillMaxSize().clickable(remember { MutableInteractionSource() }, null, onClick = close).safeDrawingPadding().imePadding().padding(12.dp), contentAlignment = Alignment.BottomCenter,
) {
    Surface(Modifier.widthIn(max = 560.dp).fillMaxWidth().clickable(remember { MutableInteractionSource() }, null) { }, shape = RoundedCornerShape(24.dp), color = MaterialTheme.colorScheme.surfaceContainer) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text("FlowVoice", style = MaterialTheme.typography.titleMedium)
            content()
        }
    }
}
