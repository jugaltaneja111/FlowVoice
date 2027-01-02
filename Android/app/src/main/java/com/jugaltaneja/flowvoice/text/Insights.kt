package com.jugaltaneja.flowvoice.text

import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.temporal.ChronoUnit
import kotlin.math.roundToInt

/** Words a day over a period that ends today (DictationActivity in FlowVoiceSettings.swift). */
class Activity(entries: List<Pair<Long, Int>>, days: Int, now: Long = System.currentTimeMillis(), zone: ZoneId = ZoneId.systemDefault()) {
    val daily = IntArray(days)
    /** Words in the same number of days before the period. */
    val previous: Int
    val today: LocalDate = Instant.ofEpochMilli(now).atZone(zone).toLocalDate()
    val total: Int get() = daily.sum()
    val active: Int get() = daily.count { it > 0 }

    init {
        var prior = 0
        for ((at, words) in entries) {
            if (at > now || words <= 0) continue
            val age = ChronoUnit.DAYS.between(Instant.ofEpochMilli(at).atZone(zone).toLocalDate(), today).toInt()
            if (age in 0 until days) daily[days - age - 1] += words else if (age in days until days * 2) prior += words
        }
        previous = prior
    }
}

/** Words and speaking time of the dictations whose length is known. Some have none, and their words must not count as spoken in no time (SpeakingPace). */
class Pace(entries: List<Pair<Int, Double>>) {
    private val timed = entries.filter { it.second.isFinite() && it.second > 0 }
    private val words = timed.sumOf { it.first }
    private val seconds = timed.sumOf { it.second }
    val wordsPerMinute: Int? get() = if (seconds > 0) (words / (seconds / 60)).roundToInt() else null
    fun minutesSaved(typingSpeed: Int): Int = if (typingSpeed <= 0) 0 else maxOf(0.0, words / typingSpeed.toDouble() - seconds / 60).roundToInt()
}
