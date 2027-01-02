package com.jugaltaneja.flowvoice.ui

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.Settings as Android
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.isImeVisible
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.MenuBook
import androidx.compose.material.icons.automirrored.outlined.StickyNote2
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.Groups
import androidx.compose.material.icons.outlined.Mic
import androidx.compose.material.icons.outlined.RadioButtonUnchecked
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.repeatOnLifecycle
import com.jugaltaneja.flowvoice.FlowVoice
import com.jugaltaneja.flowvoice.Opening
import com.jugaltaneja.flowvoice.data.Engine
import com.jugaltaneja.flowvoice.data.Secrets
import com.jugaltaneja.flowvoice.speech.ModelState
import com.jugaltaneja.flowvoice.speech.ModelStore
import com.jugaltaneja.flowvoice.typing.AndroidShortcut
import com.jugaltaneja.flowvoice.typing.FloatingMicService
import kotlinx.coroutines.delay

private enum class Page(val title: String, val icon: ImageVector) {
    Dictation("Dictation", Icons.Outlined.Mic), Meetings("Meetings", Icons.Outlined.Groups), Notes("Notes", Icons.AutoMirrored.Outlined.StickyNote2),
    Words("Words", Icons.AutoMirrored.Outlined.MenuBook), Settings("Settings", Icons.Outlined.Settings)
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun Root(app: FlowVoice) = Look(app) {
    var page by rememberSaveable { mutableStateOf(Page.Dictation) }
    val opening by app.opening.collectAsStateWithLifecycle()
    LaunchedEffect(opening) {
        when (opening) {
            null -> Unit
            is Opening.Meeting, is Opening.Record -> page = Page.Meetings
            Opening.Settings -> { page = Page.Settings; app.opening.value = null }
            Opening.Dictate -> page = Page.Dictation
            Opening.Note -> page = Page.Notes
        }
    }
    LaunchedEffect(Unit) { app.opened() }
    // Someone who closes the keyboard has finished typing. A field that stays chosen would open it again at the next visit.
    val keyboard = WindowInsets.isImeVisible
    val focus = LocalFocusManager.current
    LaunchedEffect(keyboard) { if (!keyboard) focus.clearFocus() }
    val owner = LocalLifecycleOwner.current
    LaunchedEffect(owner) { owner.repeatOnLifecycle(Lifecycle.State.STARTED) { while (true) { app.sync.quietly(); delay(60_000) } } }
    // A page keeps its place, such as an open meeting, while another page is looked at.
    val places = rememberSaveableStateHolder()
    Scaffold(
        containerColor = MaterialTheme.colorScheme.background,
        bottomBar = {
            NavigationBar(containerColor = MaterialTheme.colorScheme.surfaceContainer) {
                for (p in Page.entries) NavigationBarItem(page == p, { page = p }, { Icon(p.icon, null) }, label = { Text(p.title) })
            }
        },
    ) { edges ->
        Box {
            places.SaveableStateProvider(page) {
                when (page) {
                    Page.Dictation -> DictationPage(app, edges) { page = Page.Settings }
                    Page.Meetings -> MeetingsPage(app, edges)
                    Page.Notes -> NotesPage(app, edges)
                    Page.Words -> WordsPage(app, edges)
                    Page.Settings -> SettingsPage(app, edges)
                }
            }
            // Keeps the clock readable while a page scrolls under it.
            Spacer(Modifier.fillMaxWidth().height(edges.calculateTopPadding()).background(MaterialTheme.colorScheme.background))
        }
    }
}

fun PaddingValues.page() = PaddingValues(start = 16.dp, end = 16.dp, top = calculateTopPadding() + 8.dp, bottom = calculateBottomPadding() + 24.dp)

/** What is left to set up, in order. Once it is all done, this shows how the floating microphone works until it has been used. */
@Composable
fun SetupCard(app: FlowVoice, openSettings: () -> Unit) {
    val context = LocalContext.current
    var looks by remember { mutableIntStateOf(0) }
    LifecycleResumeEffect(Unit) { looks++; onPauseOrDispose { } }
    val microphone = remember(looks) { context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED }
    val settings by app.settings.flow.collectAsStateWithLifecycle()
    val engine = settings.engine
    val states by app.models.states.collectAsStateWithLifecycle()
    val model = if (engine != null && engine != Engine.ElevenLabs) ModelStore.state(engine, states) else null
    val speech = if (engine == Engine.ElevenLabs) remember(looks) { app.secrets.get(Secrets.Name.ElevenLabs).isNotEmpty() } else model == ModelState.Ready
    val button by FloatingMicService.isOn.collectAsStateWithLifecycle()
    if (microphone && speech && button) { TryButton(app); return }
    var asked by rememberSaveable { mutableStateOf(false) }
    val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { asked = true; looks++ }
    var explain by rememberSaveable { mutableStateOf(false) }

    Card {
        Text("Set up FlowVoice", style = MaterialTheme.typography.titleMedium)
        Step("Allow the microphone", microphone) {
            // After two refusals Android stops asking, and only its own settings page helps.
            Button({ if (asked) context.startActivity(appInfo(context.packageName)) else ask.launch(Manifest.permission.RECORD_AUDIO) }) { Text(if (asked) "Open Android settings" else "Allow") }
        }
        Step("Choose a speech engine", speech) {
            Note(if (model is ModelState.Downloading) "Downloading ${engine?.title}… ${(model.share * 100).toInt()}%" else "Offline on this phone, or ElevenLabs with your own key.")
            Button(openSettings) { Text("Choose") }
        }
        Step("Turn on the floating microphone", button) { Button({ explain = true }) { Text("Continue") } }
    }
    if (explain) ButtonPermission(app) { explain = false }
}

/** A place to use the floating microphone for the first time, so that nobody has to guess where it appears. */
@Composable
private fun TryButton(app: FlowVoice) {
    var show by rememberSaveable { mutableStateOf(!app.settings.value.buttonTried) }
    var words by rememberSaveable { mutableStateOf("") }
    if (!show) return
    Card {
        Text("Try the floating microphone", style = MaterialTheme.typography.titleMedium)
        Text("Tap the box below. When the keyboard opens, a purple microphone appears above it. Tap that, speak, then tap the tick.")
        OutlinedTextField(words, { words = it }, Modifier.fillMaxWidth(), placeholder = { Text("Tap here") }, minLines = 2, maxLines = 6)
        Note("It works the same way in WhatsApp, Gmail and your other apps. Hold it to change the writing style or edit selected text. It is hidden while no keyboard is open.")
        Button({ app.settings.change { it.copy(buttonTried = true) }; show = false }) { Text("Done") }
    }
}

/** Android's own icon looks like the floating microphone and turns it off, so say so while it is there. */
@Composable
fun ShortcutCard() {
    val context = LocalContext.current
    var looks by remember { mutableIntStateOf(0) }
    LifecycleResumeEffect(Unit) { looks++; onPauseOrDispose { } }
    val button by FloatingMicService.isOn.collectAsStateWithLifecycle()
    if (!remember(looks, button) { AndroidShortcut.isOn(context) }) return
    Card {
        Text("Turn off Android's Shortcut", style = MaterialTheme.typography.titleMedium)
        Text("The FlowVoice icon at the edge of your screen is Android's own. It doesn't dictate. Each tap on it turns the floating microphone off or on.")
        Note("In the next screen, tap FlowVoice button. Keep FlowVoice button on and switch Shortcut off.")
        Button({ context.startActivity(Intent(Android.ACTION_ACCESSIBILITY_SETTINGS)) }) { Text("Open Android settings") }
    }
}

@Composable
private fun Step(title: String, done: Boolean, todo: @Composable () -> Unit) = Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.Top) {
    Icon(if (done) Icons.Outlined.CheckCircle else Icons.Outlined.RadioButtonUnchecked, if (done) "Done" else "To do", tint = if (done) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant)
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) { Text(title); if (!done) todo() }
}

private fun appInfo(name: String) = Intent(Android.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", name, null))

/** Says what the accessibility permission is for before Android asks for it. */
@Composable
fun ButtonPermission(app: FlowVoice, close: () -> Unit) {
    val context = LocalContext.current
    AlertDialog(
        onDismissRequest = close,
        title = { Text("The floating microphone") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text("To type into your other apps, FlowVoice needs Android's accessibility permission. Android describes it as full control of the screen, so here is all that FlowVoice does with it:")
                Text("•  sees when a keyboard is open, to show the button\n•  checks that you are not in a password field, and never types there\n•  reads the text just before the cursor, to get the spacing right\n•  types your words\n•  reads the text you selected, when you hold the button and choose to edit it\n•  when you say only “scratch that”, finds your last dictation before the cursor and removes it\n•  only if you turn on “Learn from my corrections”: looks at what you dictated for up to a minute, to see whether you correct a word")
                Text("FlowVoice does not keep your screen or send it anywhere. Selected text goes to a text service only when you ask for an edit that needs one. You can turn this off at any time in the same place.")
                Note("In the next screen, tap FlowVoice button (on some phones it is under Installed apps or Downloaded apps) and switch it on. Leave Shortcut off: that is Android's own icon, and it only turns FlowVoice off and on.")
                Note("If Android says it is a restricted setting: open App info below, tap ⋮ at the top right, tap Allow restricted settings, then come back here.")
            }
        },
        confirmButton = {
            Button({ app.settings.change { it.copy(permissionExplained = true) }; close(); context.startActivity(Intent(Android.ACTION_ACCESSIBILITY_SETTINGS)) }) { Text("Agree and open") }
        },
        dismissButton = {
            Row { OutlinedButton({ context.startActivity(appInfo(context.packageName)) }) { Text("App info") }; TextButton(close, Modifier.padding(start = 4.dp)) { Text("Not now") } }
        },
    )
}
