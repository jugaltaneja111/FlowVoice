package com.jugaltaneja.flowvoice.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.outlined.Share
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Slider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.jugaltaneja.flowvoice.FlowVoice
import com.jugaltaneja.flowvoice.meeting.Sharing
import com.jugaltaneja.flowvoice.text.Activity
import com.jugaltaneja.flowvoice.text.Pace
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import kotlin.math.roundToInt

/** What the person's own history adds up to. It is counted on this phone and is shared only as totals, never as text. */
@Composable
fun InsightsPage(app: FlowVoice, edges: PaddingValues, close: () -> Unit) {
    val context = LocalContext.current
    val s by app.settings.flow.collectAsStateWithLifecycle()
    val changes by app.library.changes.collectAsStateWithLifecycle()
    var days by rememberSaveable { mutableIntStateOf(7) }
    // The page before this one knows only the newest dictations.
    val all by produceState<List<Triple<Long, Int, Double>>?>(null, changes) { value = withContext(Dispatchers.IO) { app.library.allHistory().filter { it.problem == null }.map { Triple(it.createdAt, it.words, it.seconds) } } }
    BackHandler(onBack = close)
    val records = all
    Column(Modifier.verticalScroll(rememberScrollState()).padding(edges.page()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        val activity = remember(records, days) { records?.let { Activity(it.map { r -> r.first to r.second }, days) } }
        Row(verticalAlignment = Alignment.CenterVertically) {
            IconButton(close) { Icon(Icons.AutoMirrored.Outlined.ArrowBack, "Back") }
            Text("Insights", Modifier.weight(1f).padding(start = 4.dp), style = MaterialTheme.typography.titleLarge)
            if (activity != null && activity.total > 0) IconButton({ Sharing.send(context, "My last $days days with FlowVoice: ${count(activity.total)} words on ${activity.active} active ${if (activity.active == 1) "day" else "days"}.") }) { Icon(Icons.Outlined.Share, "Share the totals") }
        }
        if (activity == null) return@Column
        if (records!!.isEmpty()) { Note("There is nothing to count yet. Your words are counted from the history on this phone."); return@Column }
        SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
            listOf(7, 14, 30).forEachIndexed { i, n -> SegmentedButton(days == n, { days = n }, SegmentedButtonDefaults.itemShape(i, 3)) { Text("$n days") } }
        }
        Card {
            Text("${count(activity.total)} ${if (activity.total == 1) "word" else "words"}", style = MaterialTheme.typography.headlineMedium)
            Note("${activity.active} active ${if (activity.active == 1) "day" else "days"} · " + when {
                activity.previous == 0 -> "nothing in the $days days before"
                else -> "${count(activity.previous)} in the $days days before"
            })
            Bars(activity, s.dailyGoal)
        }
        val pace = remember(records) { Pace(records.map { it.second to it.third }) }
        Card {
            Text("All your dictations", style = MaterialTheme.typography.titleMedium)
            Line("Words", count(records.sumOf { it.second }))
            Line("Speaking speed", pace.wordsPerMinute?.let { "$it words a minute" } ?: "–")
            Line("Time saved", pace.minutesSaved(s.typingSpeed).let { if (it >= 60) "${it / 60} h ${it % 60} min" else "$it min" })
            HorizontalDivider()
            Steps("Your typing speed", s.typingSpeed, 10..150, 5, { "$it words a minute" }) { v -> app.settings.change { it.copy(typingSpeed = v) } }
            Note("Time saved compares your speaking time with typing the same words at this speed.")
        }
        Card {
            Text("Daily goal", style = MaterialTheme.typography.titleMedium)
            val today = activity.daily.last()
            if (s.dailyGoal > 0) {
                LinearProgressIndicator({ (today / s.dailyGoal.toFloat()).coerceAtMost(1f) }, Modifier.fillMaxWidth())
                Note(if (today >= s.dailyGoal) "Done for today: ${count(today)} words." else "${count(today)} of ${count(s.dailyGoal)} words today.")
            }
            Steps("Words a day", s.dailyGoal, 0..10_000, 100, { if (it == 0) "No goal" else count(it) }) { v -> app.settings.change { it.copy(dailyGoal = v) } }
        }
        Note("Counted on this phone from your saved history. Deleted dictations no longer count.")
    }
}

private fun count(n: Int) = "%,d".format(n)

@Composable
private fun Line(name: String, value: String) = Row(Modifier.fillMaxWidth()) { Text(name, Modifier.weight(1f)); Text(value, style = MaterialTheme.typography.titleSmall) }

/** Saves when the finger lifts, so that sliding does not write the settings a hundred times. */
@Composable
private fun Steps(title: String, value: Int, range: IntRange, step: Int, name: (Int) -> String, change: (Int) -> Unit) {
    var at by remember(value) { mutableFloatStateOf(value.toFloat()) }
    val now = (at / step).roundToInt() * step
    Line(title, name(now))
    Slider(at, { at = it }, Modifier.semantics { contentDescription = title }, valueRange = range.first.toFloat()..range.last.toFloat(), onValueChangeFinished = { change(now) })
}

/** One bar a day. A tap on a bar says which day it is and how many words it has. */
@Composable
private fun Bars(activity: Activity, goal: Int) {
    val daily = activity.daily
    var chosen by remember(activity) { mutableStateOf<Int?>(null) }
    val top = maxOf(daily.max(), 1)
    fun day(i: Int): LocalDate = activity.today.minusDays((daily.size - 1 - i).toLong())
    val long = remember { DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM) }
    val short = remember { DateTimeFormatter.ofPattern("d MMM") }
    val at = chosen ?: daily.indices.maxBy { daily[it] }
    Note((if (chosen == null) "Most on " else "") + "${day(at).format(long)}: ${count(daily[at])} words" + if (goal > 0 && daily[at] >= goal) " · goal reached" else "")
    Row(Modifier.fillMaxWidth().height(140.dp), horizontalArrangement = Arrangement.spacedBy(2.dp), verticalAlignment = Alignment.Bottom) {
        for (i in daily.indices) Box(
            Modifier.weight(1f).fillMaxHeight().clickable { chosen = i }.semantics { contentDescription = "${day(i).format(long)}, ${daily[i]} words" }, contentAlignment = Alignment.BottomCenter,
        ) {
            val colour = MaterialTheme.colorScheme.primary
            Box(Modifier.fillMaxWidth(if (daily.size > 14) .9f else .6f).fillMaxHeight(maxOf(.012f, daily[i] / top.toFloat())).background(if (daily[i] == 0) MaterialTheme.colorScheme.outlineVariant else if (chosen == null || chosen == i) colour else colour.copy(alpha = .45f), RoundedCornerShape(topStart = 4.dp, topEnd = 4.dp)))
        }
    }
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) { Note(day(0).format(short)); Note("Today") }
}
