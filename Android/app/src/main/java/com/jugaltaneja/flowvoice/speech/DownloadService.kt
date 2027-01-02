package com.jugaltaneja.flowvoice.speech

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
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch

/** Keeps a model download going when the person leaves the app. */
class DownloadService : Service() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private val jobs = HashMap<String, Job>()

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val model = intent?.getStringExtra(MODEL)?.let(ModelStore::model)
        if (model == null) { if (jobs.isEmpty()) stopSelf(); return START_NOT_STICKY }
        val store = FlowVoice.of(this).models
        if (intent.action == CANCEL) { jobs.remove(model.id)?.cancel() ?: store.remove(model); if (jobs.isEmpty()) stopSelf(); return START_NOT_STICKY }
        val channel = NotificationChannel("downloads", "Downloads", NotificationManager.IMPORTANCE_LOW)
        val notices = getSystemService(NotificationManager::class.java)
        notices.createNotificationChannel(channel)
        fun notice(share: Float) = Notification.Builder(this, channel.id)
            .setSmallIcon(R.drawable.ic_mic)
            .setContentTitle("Downloading ${model.title}")
            .setProgress(100, (share * 100).toInt(), false)
            .setOngoing(true)
            .setContentIntent(PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE))
            .build()
        startForeground(1, notice(0f), ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        if (jobs[model.id]?.isActive == true) return START_NOT_STICKY
        jobs[model.id] = scope.launch {
            val show = launch {
                var shown = -1
                store.states.collect { all -> val state = all[model.id]; if (state is ModelState.Downloading && (state.share * 100).toInt() != shown) { shown = (state.share * 100).toInt(); notices.notify(1, notice(state.share)) } }
            }
            try { store.install(model) } finally {
                show.cancel()
                if (jobs[model.id] === coroutineContext[Job]) jobs.remove(model.id)
                if (jobs.isEmpty()) { stopForeground(STOP_FOREGROUND_REMOVE); stopSelf() }
            }
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() { scope.cancel(); super.onDestroy() }
    override fun onBind(intent: Intent?): IBinder? = null

    companion object {
        private const val MODEL = "model"
        private const val CANCEL = "cancel"
        fun start(context: Context, model: Model) { context.startForegroundService(Intent(context, DownloadService::class.java).putExtra(MODEL, model.id)) }
        fun cancel(context: Context, model: Model) { context.startService(Intent(context, DownloadService::class.java).setAction(CANCEL).putExtra(MODEL, model.id)) }
    }
}
