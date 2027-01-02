package com.jugaltaneja.flowvoice

import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import com.jugaltaneja.flowvoice.calendar.Reminders
import com.jugaltaneja.flowvoice.ui.Root

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        // After a turn of the phone the same intent is here again, and has been answered already.
        if (savedInstanceState == null) open(intent)
        setContent { Root(FlowVoice.of(this)) }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        open(intent)
    }

    private fun open(intent: Intent) {
        val app = FlowVoice.of(this)
        // Reopened from the list of recent apps: nothing new was asked.
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
        intent.data?.let { app.account.finish(it); return }
        intent.getStringExtra(MEETING)?.let { app.opening.value = Opening.Meeting(it); return }
        intent.getStringExtra(RECORD)?.let { app.opening.value = Opening.Record(it.take(80), start = intent.getStringExtra(TOKEN) == Reminders.token(this)) }
    }

    companion object {
        const val MEETING = "meeting"
        const val RECORD = "record"
        const val TOKEN = "token"
    }
}

/** What a notification asked the app to show. */
sealed interface Opening {
    data class Meeting(val id: String) : Opening
    /** Starts recording at once only when the person pressed FlowVoice's own reminder or shortcut. */
    data class Record(val title: String?, val start: Boolean) : Opening
    data object Settings : Opening
    /** From FlowVoice's own shortcut, tile or widget: starts at once. */
    data object Dictate : Opening
    data object Note : Opening
}
