package com.jugaltaneja.flowvoice.calendar

import android.Manifest
import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.ContentUris
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.CalendarContract
import com.jugaltaneja.flowvoice.FlowVoice
import com.jugaltaneja.flowvoice.MainActivity
import com.jugaltaneja.flowvoice.R
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.net.URI
import java.net.URISyntaxException
import java.util.UUID

/** One meeting from the phone's calendar. `key` names this occurrence of it. */
data class Upcoming(val key: String, val title: String, val start: Long, val end: Long, val link: String?, val others: Boolean) {
    /** A dentist or a birthday needs no recording. A joining link or other guests make it a meeting. */
    val isMeeting: Boolean get() = link != null || others
}

/** The address for joining an online meeting, found in a calendar event (MeetingLink.swift). */
object MeetingLink {
    private val hosts = listOf("meet.google.com", "zoom.us", "teams.microsoft.com", "teams.live.com", "webex.com", "gotomeeting.com", "whereby.com", "meet.jit.si")
    fun find(texts: List<String?>): String? = texts.asSequence().filterNotNull().flatMap { it.splitToSequence(' ', '\n', '\r', '\t', '<', '>', '"', '\'', '(', ')', '[', ']', ',', ';') }
        .filter { it.startsWith("https://", true) }.map { it.trim('.') }.firstOrNull { text ->
            val url = try { URI(text) } catch (e: URISyntaxException) { return@firstOrNull false }
            val host = url.host?.lowercase() ?: return@firstOrNull false
            url.rawUserInfo == null && (url.rawPath?.length ?: 0) > 1 && hosts.any { host == it || host.endsWith(".$it") }
        }
}

/**
 * Meetings in the calendars that are already on this phone, whichever account they come from. Nothing is sent anywhere: FlowVoice
 * asks Android for them, not Google.
 */
object Calendar {
    fun allowed(context: Context) = context.checkSelfPermission(Manifest.permission.READ_CALENDAR) == PackageManager.PERMISSION_GRANTED

    fun read(context: Context, from: Long = System.currentTimeMillis(), until: Long = from + 2 * DAY): List<Upcoming> {
        if (!allowed(context)) return emptyList()
        val span = CalendarContract.Instances.CONTENT_URI.buildUpon().also { ContentUris.appendId(it, from); ContentUris.appendId(it, until) }.build()
        val found = mutableListOf<Upcoming>()
        context.contentResolver.query(
            span, arrayOf(CalendarContract.Instances.EVENT_ID, CalendarContract.Instances.TITLE, CalendarContract.Instances.BEGIN, CalendarContract.Instances.END, CalendarContract.Instances.EVENT_LOCATION, CalendarContract.Instances.DESCRIPTION),
            "${CalendarContract.Instances.ALL_DAY}=0 AND ${CalendarContract.Instances.VISIBLE}=1 AND ifnull(${CalendarContract.Instances.STATUS},0)!=${CalendarContract.Events.STATUS_CANCELED} AND " +
                "ifnull(${CalendarContract.Instances.SELF_ATTENDEE_STATUS},0)!=${CalendarContract.Attendees.ATTENDEE_STATUS_DECLINED}",
            null, "${CalendarContract.Instances.BEGIN} ASC",
        )?.use { c ->
            while (c.moveToNext()) {
                val event = c.getLong(0)
                found += Upcoming("$event/${c.getLong(2)}", c.getString(1)?.trim().orEmpty().ifEmpty { "Meeting" }, c.getLong(2), c.getLong(3), MeetingLink.find(listOf(c.getString(4), c.getString(5))), guests(context, event) > 1)
            }
        }
        // The same meeting can be in two calendars.
        return found.distinctBy { it.title to it.start }
    }
    private fun guests(context: Context, event: Long): Int = context.contentResolver.query(
        CalendarContract.Attendees.CONTENT_URI, arrayOf(CalendarContract.Attendees._ID), "${CalendarContract.Attendees.EVENT_ID}=? AND ifnull(${CalendarContract.Attendees.ATTENDEE_TYPE},0)!=${CalendarContract.Attendees.TYPE_RESOURCE}", arrayOf(event.toString()), null)?.use { it.count } ?: 0

    const val DAY = 86_400_000L
}

/** A notification when a meeting starts. One alarm is set at a time, for the next meeting, and set again whenever the calendar changes. */
object Reminders {
    private const val CHANNEL = "reminders"
    private fun file(context: Context) = context.getSharedPreferences("reminders", Context.MODE_PRIVATE)
    /** Only notifications made here know it, so another app cannot make FlowVoice start recording. */
    fun token(context: Context): String = file(context).run { getString("token", null) ?: UUID.randomUUID().toString().also { edit().putString("token", it).apply() } }

    fun canNotify(context: Context) = context.getSystemService(NotificationManager::class.java).areNotificationsEnabled()
    fun isExact(context: Context) = Build.VERSION.SDK_INT < 31 || context.getSystemService(AlarmManager::class.java).canScheduleExactAlarms()

    private fun alarm(context: Context) = PendingIntent.getBroadcast(context, 1, Intent(context, ReminderReceiver::class.java), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)

    /** Call it off the main thread. */
    fun plan(context: Context, again: Boolean = false) {
        val app = FlowVoice.of(context)
        val alarms = context.getSystemService(AlarmManager::class.java)
        val jobs = context.getSystemService(JobScheduler::class.java)
        if (!app.settings.value.reminders || !Calendar.allowed(context)) { alarms.cancel(alarm(context)); jobs.cancel(WATCH); jobs.cancel(DAILY); return }
        val now = System.currentTimeMillis()
        val told = file(context).getStringSet("told", emptySet())!!
        Calendar.read(context, now).firstOrNull { it.isMeeting && it.start > now && it.key !in told }?.let { next ->
            // Without the permission for exact alarms Android may be up to ten minutes late, so it is asked a little early.
            if (isExact(context)) alarms.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, next.start - 60_000, alarm(context)) else alarms.setWindow(AlarmManager.RTC_WAKEUP, next.start - 5 * 60_000, 10 * 60_000, alarm(context))
        } ?: alarms.cancel(alarm(context))
        val here = ComponentName(context, CalendarJob::class.java)
        if (again || jobs.getPendingJob(WATCH) == null) jobs.schedule(JobInfo.Builder(WATCH, here).addTriggerContentUri(JobInfo.TriggerContentUri(CalendarContract.CONTENT_URI, JobInfo.TriggerContentUri.FLAG_NOTIFY_FOR_DESCENDANTS)).setTriggerContentUpdateDelay(5_000).setTriggerContentMaxDelay(60_000).build())
        if (jobs.getPendingJob(DAILY) == null) jobs.schedule(JobInfo.Builder(DAILY, here).setPeriodic(Calendar.DAY / 2).setPersisted(true).build())
    }

    fun tell(context: Context) {
        val now = System.currentTimeMillis()
        val told = file(context).getStringSet("told", emptySet())!!
        val due = Calendar.read(context, now - 10 * 60_000, now + 6 * 60_000).filter { it.isMeeting && it.key !in told && it.start in now - 10 * 60_000..now + 6 * 60_000 }
        if (due.isEmpty() || !FlowVoice.of(context).settings.value.reminders) return
        val notices = context.getSystemService(NotificationManager::class.java)
        notices.createNotificationChannel(NotificationChannel(CHANNEL, "Meeting reminders", NotificationManager.IMPORTANCE_HIGH))
        for (item in due) notices.notify(item.key, 3, notice(context, item, now))
        // Old ones are dropped, so the list stays short.
        file(context).edit().putStringSet("told", told.filter { (it.substringAfter('/').toLongOrNull() ?: 0) > now - Calendar.DAY }.toSet() + due.map { it.key }).apply()
    }

    private fun notice(context: Context, item: Upcoming, now: Long): Notification {
        val record = PendingIntent.getActivity(context, item.key.hashCode(), Intent(context, MainActivity::class.java).setAction("record/" + item.key).putExtra(MainActivity.RECORD, item.title).putExtra(MainActivity.TOKEN, token(context)), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        return Notification.Builder(context, CHANNEL).setSmallIcon(R.drawable.ic_mic).setContentTitle(item.title).setContentText(if (item.start > now + 90_000) "Starts in ${(item.start - now + 30_000) / 60_000} minutes" else "Starting now")
            .setCategory(Notification.CATEGORY_EVENT).setVisibility(Notification.VISIBILITY_PRIVATE).setAutoCancel(true).setTimeoutAfter(maxOf(item.end - now, 15 * 60_000)).setContentIntent(record).setWhen(item.start).setShowWhen(true)
            .addAction(Notification.Action.Builder(null, "Record notes", record).build())
            .apply { item.link?.let { addAction(Notification.Action.Builder(null, "Join", PendingIntent.getActivity(context, item.key.hashCode() + 1, Intent(Intent.ACTION_VIEW, Uri.parse(it)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK), PendingIntent.FLAG_IMMUTABLE)).build()) } }
            .build()
    }

    internal const val WATCH = 11
    private const val DAILY = 12
}

/** The alarm for the next meeting, and the moments when Android forgets alarms: a restart, an update and a changed clock. */
class ReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val later = goAsync()
        FlowVoice.of(context).scope.launch { try { withContext(Dispatchers.IO) { Reminders.tell(context); Reminders.plan(context) } } finally { later.finish() } }
    }
}

/** Runs when the calendar changed, and twice a day. */
class CalendarJob : JobService() {
    override fun onStartJob(params: JobParameters): Boolean {
        FlowVoice.of(this).scope.launch {
            withContext(Dispatchers.IO) { Reminders.tell(this@CalendarJob) }
            jobFinished(params, false)
            // A watch for changes works once, so it is set again.
            withContext(Dispatchers.IO) { Reminders.plan(this@CalendarJob, again = params.jobId == Reminders.WATCH) }
        }
        return true
    }
    override fun onStopJob(params: JobParameters) = false
}
