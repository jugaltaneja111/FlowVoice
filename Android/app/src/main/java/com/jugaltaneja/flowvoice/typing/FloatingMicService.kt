package com.jugaltaneja.flowvoice.typing

import android.accessibilityservice.AccessibilityService
import android.app.KeyguardManager
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Rect
import android.os.Build
import android.os.SystemClock
import android.os.VibrationEffect
import android.os.Vibrator
import android.util.Log
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityWindowInfo
import android.widget.Toast
import com.jugaltaneja.flowvoice.FlowVoice
import com.jugaltaneja.flowvoice.MainActivity
import com.jugaltaneja.flowvoice.dictation.DictationState
import com.jugaltaneja.flowvoice.dictation.Outcome
import com.jugaltaneja.flowvoice.text.Learner
import com.jugaltaneja.flowvoice.text.Scratch
import com.jugaltaneja.flowvoice.text.WritingMode
import com.jugaltaneja.flowvoice.ui.EditActivity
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
        service = this
        if (switchedOff) { switchedOff = false; tell("FlowVoice's microphone is on. It appears when a keyboard opens.") }
        app.library // Reads the dictionary before the first dictation.
        val view = FloatingMic(this, onTap = ::tap, onHold = ::hold, onCancel = { app.dictations.cancel() })
        button = view
        scope.launch { app.dictations.state.collect { if (mine || it == DictationState.Idle) { view.show(it); refresh(0) } } }
        scope.launch { app.dictations.level.collect { if (mine) view.level(it) } }
        scope.launch { app.dictations.words.collect { if (mine) view.words(it) } }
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
                endWatch()
                mine = true
                val last = field.left?.takeIf { SystemClock.elapsedRealtime() - it.time <= Scratch.TIME }
                app.dictations.start(takesBack = true, likely = last != null) { end(it, last) }
                if (app.dictations.state.value is DictationState.Listening) buzz()
            }
            is DictationState.Listening -> if (mine) { buzz(); app.dictations.finish() }
            DictationState.Working -> Unit
        }
    }

    /** `last` is the dictation that "scratch that" takes back now. */
    private fun end(outcome: Outcome, last: TextField.Left?) {
        scope.launch {
            val message = when (outcome) {
                is Outcome.Text -> when (field.type(outcome.text)) {
                    Typed.Yes -> { if (app.settings.value.learn) watch(outcome.text); if (!app.settings.value.buttonTried) app.settings.change { it.copy(buttonTried = true) }; outcome.note }
                    Typed.Copied -> "Copied. Tap in a text field and paste"
                    Typed.Password -> "FlowVoice never types in password fields" + if (app.settings.value.saveHistory) ". The text is in your history" else ""
                }
                is Outcome.Failed -> outcome.message
                Outcome.Scratch -> when {
                    last == null -> "Nothing to remove. Say “scratch that” within 15 seconds of a dictation"
                    field.takeBack(last) -> "Removed" + if (app.settings.value.saveHistory) ". It is still in your history" else ""
                    else -> "Nothing was removed, because the text has changed since"
                }
                Outcome.Cancelled -> null
            }
            mine = false
            button?.show(DictationState.Idle)
            if (message != null) say(message)
            refresh(0)
        }
    }
    private suspend fun say(message: String, then: (() -> Unit)? = null) {
        val mark = Any().also { said = it }
        button?.say(message, then)
        delay(5_000)
        if (said === mark) button?.say(null)
    }
    private var said: Any? = null

    /** What a long press offers: changing the selected text, or the style of the next dictation when nothing is selected. */
    private fun hold() {
        if (app.dictations.state.value != DictationState.Idle) return
        scope.launch {
            if (inPassword()) return@launch
            val text = field.selected()
            val mark = if (text == null) null else field.mark()
            val s = app.settings.value
            button?.openMenu(buildList {
                if (text == null) {
                    add(FloatingMic.Item("Style for your next dictation. Select text first to rewrite or translate it", act = null))
                    for (mode in s.styles) add(FloatingMic.Item(mode.title, on = mode == s.mode) { app.settings.change { it.copy(mode = mode) }; scope.launch { say("Your next dictation: ${mode.title}") } })
                } else {
                    add(FloatingMic.Item("Edit the selected text") { edit(text, mark, null) })
                    add(FloatingMic.Item("Or rewrite it as", act = null))
                    for (mode in s.styles) if (mode != WritingMode.Verbatim) add(FloatingMic.Item(mode.title) { edit(text, mark, mode) })
                }
                add(FloatingMic.Item("Open FlowVoice") { startActivity(Intent(this@FloatingMicService, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) })
            })
        }
    }

    private fun edit(text: String, at: TextField.Mark?, style: WritingMode?) {
        picked = text
        mark = at
        startActivity(Intent(this, EditActivity::class.java).setAction(EditActivity.PICKED).putExtra(EditActivity.STYLE, style?.name).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_NO_ANIMATION))
    }

    /** Puts an edit in place of the text it was made from. If that text can't be selected again, nothing is touched and the edit is copied. */
    private fun putBack(source: String, result: String) {
        scope.launch {
            for (i in 1..15) {
                delay(200)
                if (i % 3 == 0 && field.selected() != source) mark?.let { field.select(it); delay(150) }
                if (field.selected() == source) {
                    if (field.type(result, exact = true) != Typed.Yes) say("Copied. Paste it over the text")
                    return@launch
                }
            }
            Log.i("FlowVoice", "The edited text could not be selected again, place known: ${mark != null}, field: ${field.mark()?.let { it.app == mark?.app }}")
            field.copy(result)
            say("The text is no longer selected. The edit is copied")
        }
    }

    // Learning

    private var watching: Job? = null
    private var session: Learner.Session? = null

    /** Looks at the dictated text for up to a minute, to see whether the person corrects a word. */
    private fun watch(text: String) {
        watching?.cancel()
        session = null
        watching = scope.launch {
            val place = field.place() ?: return@launch
            val start = SystemClock.elapsedRealtime()
            fun seconds() = (SystemClock.elapsedRealtime() - start) / 1000.0
            while (seconds() < 60) {
                val seen = field.around(place)
                val now = session
                if (now == null) {
                    val part = seen?.let { (all, at) -> Learner.visible(text, all.substring(0, at)) }.orEmpty()
                    if (part.isNotEmpty()) session = Learner.Session(part).also { it.look(seen!!.first, 0.0) } else if (seconds() > 3) return@launch
                } else {
                    if (seen == null) break
                    learn(withContext(Dispatchers.Default) { now.look(seen.first, seconds()) })
                    if (now.isOver) return@launch
                }
                delay(400)
            }
            endWatch()
        }
    }
    /** The person goes on to something else, so what they have corrected by now counts. */
    private fun endWatch() {
        val last = session
        session = null
        if (last != null) learn(last.end())
        watching?.cancel()
    }
    private fun learn(fixes: List<Learner.Fix>) {
        if (fixes.isNotEmpty() && app.settings.value.learn) scope.launch {
            for (fix in fixes) { val lesson = app.learning.take(fix) ?: continue; say(lesson.message + " · Undo") { scope.launch { app.learning.undo(lesson) } } }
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
        service = null
        scope.cancel()
        button?.visible = false
        button = null
    }

    companion object {
        private val running = MutableStateFlow(false)
        private var switchedOff = false
        private var service: FloatingMicService? = null
        /** The selected text that the edit window was opened for. */
        var picked: String? = null
            private set
        /** Where that text was. Kept here, because Android may start the service anew while the window is open. */
        private var mark: TextField.Mark? = null
        /** False when the button has been turned off meanwhile. */
        fun putBack(source: String, result: String): Boolean { picked = null; return service?.putBack(source, result) != null }
        /** Whether the person has turned the button on in Android's settings. */
        val isOn: StateFlow<Boolean> = running
    }
}
