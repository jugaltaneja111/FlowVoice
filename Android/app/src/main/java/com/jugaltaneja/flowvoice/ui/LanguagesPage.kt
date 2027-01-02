package com.jugaltaneja.flowvoice.ui

import android.os.LocaleList
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.outlined.FileDownload
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.jugaltaneja.flowvoice.FlowVoice
import com.jugaltaneja.flowvoice.data.Engine
import com.jugaltaneja.flowvoice.speech.DownloadService
import com.jugaltaneja.flowvoice.speech.ModelState
import com.jugaltaneja.flowvoice.speech.ModelStore
import com.jugaltaneja.flowvoice.speech.Pack
import com.jugaltaneja.flowvoice.speech.Tongue
import com.jugaltaneja.flowvoice.speech.Tongues
import com.jugaltaneja.flowvoice.speech.listed

/** Which languages TinyASR has on this phone, and which of them it listens for. */
@Composable
fun LanguagesPage(app: FlowVoice, edges: PaddingValues, close: () -> Unit) {
    val context = LocalContext.current
    val settings by app.settings.flow.collectAsStateWithLifecycle()
    val states by app.models.states.collectAsStateWithLifecycle()
    var query by rememberSaveable { mutableStateOf("") }
    BackHandler(onBack = close)
    val spoken = app.models.spoken(settings, states)
    val here = Tongues.packs.filter { states[it.id] != ModelState.Absent }
    // The phone's own languages first.
    val own = remember { LocaleList.getDefault().let { all -> List(all.size()) { i -> all[i].toLanguageTag().substringBefore('-').let { if (it == "nb" || it == "nn") "no" else it } } } }
    val more = remember(query, here) {
        val words = query.trim()
        Tongues.all.filter { it.pack !in here && (words.isEmpty() || it.title.contains(words, true) || it.native.contains(words, true)) }.sortedBy { own.indexOf(it.code).let { at -> if (at < 0) own.size else at } }
    }
    fun get(tongue: Tongue) {
        app.settings.change { s -> app.models.turn(s, tongue, true).copy(engine = s.engine ?: Engine.Tiny) }
        DownloadService.start(context, ModelStore.model(tongue.pack))
    }
    LazyColumn(Modifier.imePadding(), contentPadding = edges.page(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        item {
            Row(verticalAlignment = Alignment.CenterVertically) {
                IconButton(close) { Icon(Icons.AutoMirrored.Outlined.ArrowBack, "Back") }
                Text("Languages for TinyASR", style = MaterialTheme.typography.titleLarge)
            }
        }
        item { Note("Download the languages you speak. They work without internet. FlowVoice listens only for the ones you turn on, and makes fewer mistakes when there are few.", Modifier.padding(horizontal = 4.dp)) }
        if (here.isNotEmpty()) item { Heading("On this phone") }
        items(here, { it.id }) { Downloaded(app, it, states.getValue(it.id), spoken) }
        item { Heading(if (here.isEmpty()) "All languages" else "More languages") }
        item { OutlinedTextField(query, { query = it }, Modifier.fillMaxWidth(), placeholder = { Text("Search languages") }, leadingIcon = { Icon(Icons.Outlined.Search, null) }, singleLine = true, shape = CircleShape) }
        if (here.isEmpty()) item { Note("The first download also brings ${megabytes(ModelStore.sharedSize)} MB that every language needs.", Modifier.padding(horizontal = 4.dp)) }
        if (more.isEmpty()) item { Note(if (query.isBlank()) "You have them all." else "No other language matches “${query.trim()}”.", Modifier.padding(4.dp)) }
        items(more, { "get " + it.code }) { tongue ->
            Card {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    val others = tongue.pack.tongues.filter { it !== tongue }.map { it.title }
                    Column(Modifier.weight(1f)) {
                        Text(tongue.title, style = MaterialTheme.typography.titleMedium)
                        Note((if (tongue.native == tongue.title) "" else "\u2068${tongue.native}\u2069 · ") + "${megabytes(tongue.pack.size)} MB" + if (others.isEmpty()) "" else ". Comes with ${others.listed()}")
                    }
                    IconButton({ get(tongue) }) { Icon(Icons.Outlined.FileDownload, "Download ${tongue.title}", tint = MaterialTheme.colorScheme.primary) }
                }
            }
        }
    }
}

private fun megabytes(bytes: Long) = (bytes + 500_000) / 1_000_000

/** One download and the languages in it. */
@Composable
private fun Downloaded(app: FlowVoice, pack: Pack, state: ModelState, spoken: List<String>) {
    val context = LocalContext.current
    val model = ModelStore.model(pack)
    val size = "${megabytes(pack.size)} MB"
    var removing by remember { mutableStateOf(false) }
    Card {
        when (state) {
            ModelState.Ready -> {
                for (tongue in pack.tongues) {
                    val code = spoken.firstOrNull { Tongues.base(it) == tongue.code }
                    Toggle(tongue.title, code != null, tongue.native.takeIf { it != tongue.title }) { on -> app.settings.change { app.models.turn(it, tongue, on) } }
                    if (code != null && spoken.size == 1) Note("The only language that is on. Turn on another one before you turn this off.")
                    if (code != null && tongue.forms.isNotEmpty()) Choice(if (tongue.code == "ar" || tongue.code == "ku") "Dialect" else "Writing", tongue.forms.first { it.code == code }, tongue.forms, { it.title }) { form ->
                        app.settings.change { s -> s.copy(spoken = app.models.chosen(s).map { if (it == code) form.code else it }) }
                    }
                }
                if (listOf("hi", "mr").all { code -> pack.tongues.any { it.code == code } && spoken.any { Tongues.base(it) == code } }) Note("Hindi and Marathi sound alike, so FlowVoice can take one for the other. For a long text in one of them, pick it under Language in Settings.")
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Note(if (pack.tongues.size > 1) "One download, $size" else size, Modifier.weight(1f))
                    TextButton({ removing = true }) { Text("Remove") }
                }
            }
            is ModelState.Failed -> {
                Text(pack.title, style = MaterialTheme.typography.titleMedium)
                Note(state.message)
                Row { Button({ DownloadService.start(context, model) }) { Text("Try again") }; TextButton({ app.models.remove(model) }, Modifier.padding(start = 8.dp)) { Text("Cancel") } }
            }
            else -> {
                Text(pack.title, style = MaterialTheme.typography.titleMedium)
                val share = (state as? ModelState.Downloading)?.share ?: 0f
                LinearProgressIndicator({ share }, Modifier.fillMaxWidth())
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Note(if (state == ModelState.Waiting) "Waiting for the other download…" else "Downloading… ${(share * 100).toInt()}% of $size. You can leave FlowVoice.", Modifier.weight(1f))
                    TextButton({ DownloadService.cancel(context, model) }) { Text("Cancel") }
                }
            }
        }
    }
    if (removing) Confirm("Remove ${pack.title}?", (if (pack.tongues.size > 1) "They share one download, so they go together. " else "") + "You can download it again at any time.", "Remove", { removing = false }) {
        app.offline.release()
        app.models.remove(model)
        app.settings.change { app.models.without(it, pack) }
    }
}
