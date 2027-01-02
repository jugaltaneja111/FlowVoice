package com.jugaltaneja.flowvoice.meeting

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.IBinder
import com.jugaltaneja.flowvoice.FlowVoice
import com.jugaltaneja.flowvoice.MainActivity
import com.jugaltaneja.flowvoice.R
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.launch

/** Shows that a meeting is being recorded or turned into text, and keeps Android from stopping that work. The work itself is in Recorder and Transcripts. */
class MeetingService : Service() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private val app by lazy { FlowVoice.of(this) }
    private var watching = false

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == STOP) { app.recorder.stop(); if (!watching) stopSelf(); return START_NOT_STICKY }
        getSystemService(NotificationManager::class.java).createNotificationChannel(NotificationChannel(CHANNEL, "Meeting recording", NotificationManager.IMPORTANCE_LOW))
        show(app.recorder.live.value, app.transcripts.now.value)
        if (watching) return START_NOT_STICKY
        watching = true
        scope.launch {
            combine(app.recorder.live, app.transcripts.now) { live, work -> Triple(live?.let { it.id to it.blocked }, work, live) }.distinctUntilChanged { a, b -> a.first == b.first && a.second == b.second }
                .collect { (_, work, live) -> if (live == null && work == null) { stopForeground(STOP_FOREGROUND_REMOVE); stopSelf() } else show(live, work) }
        }
        return START_NOT_STICKY
    }

    private fun show(live: Recorder.Live?, work: Transcripts.Work?) {
        val open = PendingIntent.getActivity(this, 2, Intent(this, MainActivity::class.java).putExtra(MainActivity.MEETING, live?.id ?: work?.id), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val note = Notification.Builder(this, CHANNEL).setSmallIcon(R.drawable.ic_mic).setOngoing(true).setContentIntent(open).setForegroundServiceBehavior()
        if (live != null) {
            note.setContentTitle("Recording ${live.title}").setContentText(if (live.blocked) "Android has given the microphone to a call or another app" else "Hears what this phone's microphone hears")
                .setUsesChronometer(true).setWhen(System.currentTimeMillis() - live.seconds * 1000L)
                .addAction(Notification.Action.Builder(null, "Stop", PendingIntent.getService(this, 3, Intent(this, MeetingService::class.java).setAction(STOP), PendingIntent.FLAG_IMMUTABLE)).build())
        } else note.setContentTitle(work?.says ?: "Getting ready…").setContentText(work?.title.orEmpty()).setShowWhen(false).apply { work?.share?.let { setProgress(100, (it * 100).toInt(), false) } }
        startForeground(ID, note.build(), if (live != null) ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE else ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
    }
    private fun Notification.Builder.setForegroundServiceBehavior() = apply { if (android.os.Build.VERSION.SDK_INT >= 31) setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE) }

    /** Android allows such work six hours a day. The rest goes on when FlowVoice is opened. */
    override fun onTimeout(startId: Int, type: Int) { stopSelf() }
    override fun onDestroy() { scope.cancel(); super.onDestroy() }
    override fun onBind(intent: Intent?): IBinder? = null

    companion object {
        private const val CHANNEL = "meetings"
        private const val STOP = "stop"
        private const val ID = 2
        /** Throws when Android refuses it. */
        fun record(context: Context) { context.startForegroundService(Intent(context, MeetingService::class.java)) }
        /** From the background Android may refuse this. The work then goes on as long as the app is alive, and again when it is opened. */
        fun work(context: Context) { try { context.startForegroundService(Intent(context, MeetingService::class.java)) } catch (e: IllegalStateException) { } }
    }
}
