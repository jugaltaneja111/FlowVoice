package com.jugaltaneja.flowvoice.typing

import android.accessibilityservice.AccessibilityService
import android.app.KeyguardManager
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Rect
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.util.Log
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityWindowInfo
import android.widget.Toast
import com.jugaltaneja.flowvoice.FlowVoice
import com.jugaltaneja.flowvoice.dictation.DictationState
import com.jugaltaneja.flowvoice.dictation.Outcome
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * Shows the floating microphone while a keyboard is open and types the result. It asks Android only for two things: when
 * the focused field or the open windows change, and the field that is being typed in.
 */
class FloatingMicService : AccessibilityService() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val app by lazy { FlowVoice.of(this) }
    private val field = TextField(this)
    private var button: FloatingMic? = null
    private var look: Job? = null
    /** This button started the dictation, and not the one inside the app. */
    private var mine = false
    private var opening: Job? = null

    override fun onServiceConnected() {
        running.value = true
        if (switchedOff) { switchedOff = false; tell("FlowVoice's microphone is on. It appears when a keyboard opens.") }
        app.library // Reads the dictionary before the first dictation.
        val view = FloatingMic(this, onTap = ::tap, onCancel = { app.dictations.cancel() })
        button = view
        scope.launch { app.dictations.state.collect { if (mine || it == DictationState.Idle) { view.show(it); refresh(0) } } }
        scope.launch { app.dictations.level.collect { if (mine) view.level(it) } }
        scope.launch { app.settings.flow.collect { refresh(0) } }
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent) = refresh(80)
    override fun onInterrupt() = Unit
    override fun onConfigurationChanged(newConfig: Configuration) { super.onConfigurationChanged(newConfig); button?.place(); refresh(150) }

    /** Looks again a little later, because web pages tell Android what kind of field was tapped only after a moment. */
    private fun refresh(wait: Long) {
        look?.cancel()
        look = scope.launch { for (pause in longArrayOf(wait, 400, 1_000)) { delay(pause); update() } }
    }

    private suspend fun update() {
        val view = button ?: return
        val settings = app.settings.value
        val keyboard = keyboardTop()
        view.keyboardTop = keyboard
        val busy = mine && app.dictations.state.value != DictationState.Idle
        val locked = getSystemService(KeyguardManager::class.java).isKeyguardLocked
        val wanted = settings.showButton && (keyboard != null || settings.alwaysShow) && !inPassword()
        if (locked && busy) app.dictations.cancel()
        view.visible = (wanted || busy || view.hasMessage) && !locked
    }

    private suspend fun inPassword() = withContext(Dispatchers.Default) { field.isPassword() == true }

    /** Where the open keyboard begins, or null. */
    private fun keyboardTop(): Int? = runCatching {
        windows.firstOrNull { it.type == AccessibilityWindowInfo.TYPE_INPUT_METHOD }?.let { window -> Rect().also(window::getBoundsInScreen).takeIf { it.height() > 0 }?.top }
    }.getOrNull()

    private fun tap() {
        when (app.dictations.state.value) {
            DictationState.Idle -> if (opening?.isActive != true) opening = scope.launch {
                if (inPassword()) return@launch
                mine = true
                app.dictations.start(end = ::end)
                if (app.dictations.state.value is DictationState.Listening) buzz()
            }
            is DictationState.Listening -> if (mine) { buzz(); app.dictations.finish() }
            DictationState.Working -> Unit
        }
    }

    private fun end(outcome: Outcome) {
        scope.launch {
            val message = when (outcome) {
                is Outcome.Text -> when (field.type(outcome.text)) {
                    Typed.Yes -> { if (!app.settings.value.buttonTried) app.settings.change { it.copy(buttonTried = true) }; outcome.note }
                    Typed.Copied -> "Copied. Tap in a text field and paste"
                    Typed.Password -> "FlowVoice never types in password fields" + if (app.settings.value.saveHistory) ". The text is in your history" else ""
                }
                is Outcome.Failed -> outcome.message
                Outcome.Cancelled -> null
            }
            mine = false
            button?.show(DictationState.Idle)
            if (message != null) { button?.say(message); delay(5_000); button?.say(null) }
            refresh(0)
        }
    }

    private fun buzz() {
        if (app.settings.value.vibrate) getSystemService(Vibrator::class.java).vibrate(VibrationEffect.createPredefined(VibrationEffect.EFFECT_CLICK))
    }

    override fun onUnbind(intent: Intent?): Boolean {
        stop()
        // Someone who taps Android's icon expects to dictate, so say what it did.
        if (AndroidShortcut.isOn(this)) { switchedOff = true; tell("FlowVoice's microphone is off. Android's shortcut only turns it on and off.") }
        return super.onUnbind(intent)
    }
    private fun tell(words: String) = Toast.makeText(applicationContext, words, Toast.LENGTH_LONG).show()
    override fun onDestroy() { stop(); super.onDestroy() }
    private fun stop() {
        if (mine) app.dictations.cancel()
        running.value = false
        scope.cancel()
        button?.visible = false
        button = null
    }

    companion object {
        private val running = MutableStateFlow(false)
        private var switchedOff = false
        /** Whether the person has turned the button on in Android's settings. */
        val isOn: StateFlow<Boolean> = running
    }
}
