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
import com.jugaltaneja.flowvoice.data.Engine
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch

/** Keeps a model download going when the person leaves the app. */
class DownloadService : Service() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private val jobs = HashMap<Engine, Job>()

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val engine = intent?.getStringExtra(ENGINE)?.let(Engine::valueOf)
        if (engine == null) { stopSelf(); return START_NOT_STICKY }
        val store = FlowVoice.of(this).models
        if (intent.action == CANCEL) { jobs.remove(engine)?.cancel() ?: store.remove(engine); if (jobs.isEmpty()) stopSelf(); return START_NOT_STICKY }
        val channel = NotificationChannel("downloads", "Downloads", NotificationManager.IMPORTANCE_LOW)
        val notices = getSystemService(NotificationManager::class.java)
        notices.createNotificationChannel(channel)
        fun notice(share: Float) = Notification.Builder(this, channel.id)
            .setSmallIcon(R.drawable.ic_mic)
            .setContentTitle("Downloading ${engine.title}")
            .setProgress(100, (share * 100).toInt(), false)
            .setOngoing(true)
            .setContentIntent(PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE))
            .build()
        startForeground(1, notice(0f), ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        if (jobs[engine]?.isActive == true) return START_NOT_STICKY
        jobs[engine] = scope.launch {
            val show = launch {
                var shown = -1
                store.state(engine).collect { if (it is ModelState.Downloading && (it.share * 100).toInt() != shown) { shown = (it.share * 100).toInt(); notices.notify(1, notice(it.share)) } }
            }
            try { store.install(engine) } finally {
                show.cancel()
                jobs.remove(engine)
                if (jobs.isEmpty()) { stopForeground(STOP_FOREGROUND_REMOVE); stopSelf() }
            }
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() { scope.cancel(); super.onDestroy() }
    override fun onBind(intent: Intent?): IBinder? = null

    companion object {
        private const val ENGINE = "engine"
        private const val CANCEL = "cancel"
        fun start(context: Context, engine: Engine) { context.startForegroundService(Intent(context, DownloadService::class.java).putExtra(ENGINE, engine.name)) }
        fun cancel(context: Context, engine: Engine) { context.startService(Intent(context, DownloadService::class.java).setAction(CANCEL).putExtra(ENGINE, engine.name)) }
    }
}
