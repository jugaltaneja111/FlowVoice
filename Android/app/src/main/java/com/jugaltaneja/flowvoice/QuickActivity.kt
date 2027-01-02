package com.jugaltaneja.flowvoice

import android.app.Activity
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.service.quicksettings.TileService
import android.widget.RemoteViews

/**
 * Starts something at once from outside the app: a long press on FlowVoice's icon, the Quick Settings tile or the widget.
 * It shows nothing itself. Other apps cannot open it, so none of them can turn the microphone on.
 */
class QuickActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        FlowVoice.of(this).opening.value = when (intent.action) { NOTE -> Opening.Note; MEETING -> Opening.Record(null, start = true); else -> Opening.Dictate }
        startActivity(Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        finish()
    }

    companion object {
        const val DICTATE = "com.jugaltaneja.flowvoice.DICTATE"
        const val NOTE = "com.jugaltaneja.flowvoice.NOTE"
        const val MEETING = "com.jugaltaneja.flowvoice.MEETING"
        fun press(context: Context, action: String): PendingIntent =
            PendingIntent.getActivity(context, 0, Intent(context, QuickActivity::class.java).setAction(action).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    }
}

class DictateTile : TileService() {
    override fun onClick() = unlockAndRun {
        if (Build.VERSION.SDK_INT >= 34) startActivityAndCollapse(QuickActivity.press(this, QuickActivity.DICTATE))
        else @Suppress("DEPRECATION", "StartActivityAndCollapseDeprecated") startActivityAndCollapse(Intent(this, QuickActivity::class.java).setAction(QuickActivity.DICTATE).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }
}

class DictateWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, widgets: AppWidgetManager, ids: IntArray) = widgets.updateAppWidget(ids, view(context))

    companion object {
        fun view(context: Context) = RemoteViews(context.packageName, R.layout.widget).apply {
            setOnClickPendingIntent(R.id.dictate, QuickActivity.press(context, QuickActivity.DICTATE))
            setOnClickPendingIntent(R.id.note, QuickActivity.press(context, QuickActivity.NOTE))
        }
    }
}
