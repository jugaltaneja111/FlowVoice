package com.jugaltaneja.flowvoice.typing

import android.content.ComponentName
import android.content.Context
import android.provider.Settings

/**
 * Android can put its own icon for an accessibility service at the edge of the screen, or on the volume keys. For FlowVoice
 * that icon is only an on and off switch. Android would hand its taps to FlowVoice instead only if the icon were always on
 * the screen (flagRequestAccessibilityButton), and FlowVoice's microphone is there only while a keyboard is open.
 */
object AndroidShortcut {
    private val places = listOf("accessibility_button_targets", "accessibility_shortcut_target_service", "accessibility_gesture_targets")

    /** False too where a phone does not let apps look. */
    fun isOn(context: Context): Boolean {
        val us = ComponentName(context, FloatingMicService::class.java)
        return places.any { place ->
            runCatching { Settings.Secure.getString(context.contentResolver, place) }.getOrNull().orEmpty().split(':').any { ComponentName.unflattenFromString(it) == us }
        }
    }
}
