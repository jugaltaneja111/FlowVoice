package com.jugaltaneja.flowvoice.ui

import android.view.WindowInsetsController
import androidx.activity.compose.LocalActivity
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.jugaltaneja.flowvoice.FlowVoice
import com.jugaltaneja.flowvoice.data.Appearance

// The iPhone app's colours (FlowTheme.swift).
private val light = lightColorScheme(
    primary = Color(0xFF5856D6), onPrimary = Color.White, primaryContainer = Color(0xFFEAE7FA), onPrimaryContainer = Color(0xFF3A2A86),
    secondaryContainer = Color(0xFFEAE7FA), onSecondaryContainer = Color(0xFF3A2A86),
    background = Color(0xFFF2F2F7), onBackground = Color(0xFF111114), surface = Color(0xFFF2F2F7), onSurface = Color(0xFF111114),
    surfaceContainer = Color.White, surfaceContainerHigh = Color.White, surfaceContainerHighest = Color(0xFFE9E9EF),
    onSurfaceVariant = Color(0xFF5F5F68), outlineVariant = Color(0xFFDCDCE2), error = Color(0xFFC62828),
)
private val dark = darkColorScheme(
    primary = Color(0xFFBDADFF), onPrimary = Color(0xFF241A57), primaryContainer = Color(0xFF2E2752), onPrimaryContainer = Color(0xFFE2DAFF),
    secondaryContainer = Color(0xFF2E2752), onSecondaryContainer = Color(0xFFE2DAFF),
    background = Color(0xFF0E0E11), onBackground = Color(0xFFF3F3F6), surface = Color(0xFF0E0E11), onSurface = Color(0xFFF3F3F6),
    surfaceContainer = Color(0xFF1F1F21), surfaceContainerHigh = Color(0xFF26262A), surfaceContainerHighest = Color(0xFF303036),
    onSurfaceVariant = Color(0xFFA9A9B2), outlineVariant = Color(0xFF34343A), error = Color(0xFFFF8A80),
)

@Composable
fun Look(app: FlowVoice, content: @Composable () -> Unit) {
    val dim = when (app.settings.flow.collectAsStateWithLifecycle().value.appearance) { Appearance.System -> isSystemInDarkTheme(); Appearance.Light -> false; Appearance.Dark -> true }
    // The clock and the battery sign have to stand out from the page behind them.
    val window = LocalActivity.current?.window
    LaunchedEffect(dim, window) {
        window?.insetsController?.setSystemBarsAppearance(if (dim) 0 else BARS, BARS)
        // Android shades its own buttons by this, but looks again only when the colour is set.
        @Suppress("DEPRECATION") window?.run { navigationBarColor = navigationBarColor }
    }
    MaterialTheme(colorScheme = if (dim) dark else light, content = content)
}
private const val BARS = WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS or WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS

@Composable
fun Card(modifier: Modifier = Modifier, content: @Composable ColumnScope.() -> Unit) = Surface(
    modifier.fillMaxWidth(), shape = RoundedCornerShape(16.dp), color = MaterialTheme.colorScheme.surfaceContainer,
    border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
) { Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp), content = content) }

@Composable
fun Heading(text: String) = Text(text, Modifier.padding(start = 4.dp, top = 12.dp).semantics { heading() }, style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)

@Composable
fun Note(text: String, modifier: Modifier = Modifier) = Text(text, modifier, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)

@Composable
fun Toggle(title: String, on: Boolean, note: String? = null, change: (Boolean) -> Unit) = Row(
    Modifier.fillMaxWidth().toggleable(on, role = Role.Switch, onValueChange = change), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
) {
    Column(Modifier.weight(1f)) { Text(title); if (note != null) Note(note) }
    Switch(on, onCheckedChange = null)
}

/** A setting with a few choices, opened in a dialog. */
@Composable
fun <T> Choice(title: String, value: T, choices: List<T>, name: (T) -> String, note: (T) -> String? = { null }, change: (T) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Row(
        Modifier.fillMaxWidth().selectable(false, role = Role.Button) { open = true }.padding(vertical = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(title, Modifier.weight(1f))
        Text(name(value), color = MaterialTheme.colorScheme.primary)
    }
    if (open) AlertDialog(
        onDismissRequest = { open = false },
        confirmButton = { TextButton(onClick = { open = false }) { Text("Close") } },
        title = { Text(title) },
        text = {
            Column(Modifier.selectableGroup()) {
                for (item in choices) Row(
                    Modifier.fillMaxWidth().selectable(item == value, role = Role.RadioButton) { change(item); open = false }.padding(vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    RadioButton(item == value, onClick = null)
                    Column { Text(name(item), style = MaterialTheme.typography.bodyLarge); note(item)?.let { Note(it) } }
                }
            }
        },
    )
}

@Composable
fun Confirm(title: String, text: String, yes: String, close: () -> Unit, act: () -> Unit) = AlertDialog(
    onDismissRequest = close, title = { Text(title) }, text = { Text(text) },
    confirmButton = { TextButton(onClick = { act(); close() }) { Text(yes, color = MaterialTheme.colorScheme.error) } },
    dismissButton = { TextButton(onClick = close) { Text("Cancel") } },
)
