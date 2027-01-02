package com.jugaltaneja.flowvoice

import com.jugaltaneja.flowvoice.data.ActionItem
import com.jugaltaneja.flowvoice.data.Highlight
import com.jugaltaneja.flowvoice.data.Minutes
import com.jugaltaneja.flowvoice.data.Plist
import com.jugaltaneja.flowvoice.data.Segment
import com.jugaltaneja.flowvoice.data.SpokenLanguage
import com.jugaltaneja.flowvoice.meeting.Sharing
import com.jugaltaneja.flowvoice.meeting.Template
import com.jugaltaneja.flowvoice.speech.Quiet
import com.jugaltaneja.flowvoice.text.Activity
import com.jugaltaneja.flowvoice.text.Pace
import com.jugaltaneja.flowvoice.text.VoiceEdit
import java.time.LocalDateTime
import java.time.ZoneId
import java.util.Date
import kotlin.math.abs
import kotlin.math.sin

internal object FeatureChecks {
    private fun same(got: Any?, want: Any?, what: String) = check(got == want) { "$what\n  got  $got\n  want $want" }
    private fun fails(what: String, work: () -> Unit) = check(runCatching(work).exceptionOrNull() is Plist.Wrong) { "$what was not refused" }

    fun all() {
        // Property lists, also the ways a damaged one can look.
        val big = ByteArray(70_000) { it.toByte() }
        val tree = mapOf("text" to "plain", "हिन्दी" to "नमस्ते 😀", "yes" to true, "no" to false, "count" to 5L, "minus" to -7L, "large" to 9_000_000_000L, "share" to 2.5, "day" to Date(1_767_225_600_123), "bytes" to big,
            "list" to List(300) { "item $it" }, "none" to emptyList<Any>(), "deep" to mapOf("a" to listOf(mapOf("b" to "c"))), "long" to "x".repeat(40_000))
        val file = Plist.write(tree)
        fun plain(x: Any?): Any? = when (x) { is ByteArray -> x.toList(); is List<*> -> x.map(::plain); is Map<*, *> -> x.mapValues { plain(it.value) }; else -> x }
        same(plain(Plist.read(file)), plain(tree), "a property list comes back as it was")
        fails("An empty file") { Plist.read(ByteArray(0)) }
        fails("Something else") { Plist.read("FLOWVOICE1 is not a property list at all, whatever it says".toByteArray()) }
        fails("A file that was cut off") { Plist.read(file.copyOf(file.size / 2)) }
        // A list that holds itself must end.
        val loop = Plist.write(listOf("a")).also { bytes -> val at = bytes.indexOfFirst { it == 0xA1.toByte() }; bytes[at + 1] = 0 }
        fails("A list inside itself") { Plist.read(loop) }
        for (i in file.indices step 97) { val bad = file.clone(); bad[i] = (bad[i] + 1).toByte(); runCatching { Plist.read(bad) }.exceptionOrNull()?.let { check(it is Plist.Wrong) { "Damage at $i: $it" } } }

        // Quiet speech becomes as loud as normal speech. Loud speech and silence stay as they are.
        fun tone(level: Int) = ByteArray(32_000).also { for (i in 0 until 16_000) { val v = (sin(i * .1) * level).toInt(); it[i * 2] = v.toByte(); it[i * 2 + 1] = (v shr 8).toByte() } }
        fun peak(pcm: ByteArray) = (0 until pcm.size / 2).maxOf { abs((pcm[it * 2].toInt() and 255) or (pcm[it * 2 + 1].toInt() shl 8)) }
        check(peak(Quiet.louder(tone(300))) in 5_000..6_500) { "A whisper: ${peak(Quiet.louder(tone(300)))}" }
        check(Quiet.louder(tone(8_000)).contentEquals(tone(8_000)) && Quiet.louder(tone(4)).contentEquals(tone(4)) && Quiet.louder(ByteArray(0)).isEmpty()) { "Loud speech or silence changed" }

        val zone = ZoneId.of("Asia/Kolkata")
        fun at(day: Int, hour: Int) = LocalDateTime.of(2026, 3, day, hour, 0).atZone(zone).toInstant().toEpochMilli()
        val week = Activity(listOf(at(10, 0) to 5, at(10, 9) to 7, at(4, 23) to 3, at(3, 23) to 11, at(11, 1) to 100, at(9, 5) to 0), 7, at(10, 12), zone)
        same(week.daily.toList(), listOf(3, 0, 0, 0, 0, 0, 12), "words a day"); same(listOf(week.total, week.active, week.previous), listOf(15, 2, 11), "the totals")
        val pace = Pace(listOf(100 to 60.0, 50 to 30.0, 500 to 0.0, 9 to Double.NaN))
        same(listOf(pace.wordsPerMinute, pace.minutesSaved(40), pace.minutesSaved(1000), pace.minutesSaved(0)), listOf(100, 2, 0, 0), "speaking speed, without dictations of unknown length")

        // Minutes find their headings again after the person has changed them.
        val m = Minutes("Fee review", summary = "We agreed the fee.\nसब तय है।", takeaways = listOf("Rs 50,000 a year"), segments = listOf(Segment(speaker = "Priya", text = "Key points", start = 0.0, end = 1.0)),
            actions = listOf(ActionItem(title = "Send the letter", owner = "Me"), ActionItem(title = "Book a room", done = true)), highlights = listOf(Highlight(at = 1.0, note = "x")))
        val draft = Template.Audit.draft(m, 0)
        same(draft.split("\n\n").let { listOf(it[0], it[2], it[3], it[4], it[5], it[6]) }, listOf("Fee review", "We agreed the fee.\nसब तय है।", "Key points\nRs 50,000 a year", "Evidence reviewed", "Outstanding queries", "Follow-up\n[ ] Send the letter · Me\n[x] Book a room"), "the draft")
        val lines = Template.lines(Template.whole(draft.replace("Evidence reviewed", "Evidence reviewed\nBank statements"), m, true))
        same(lines.filter { it.first == Sharing.Style.Heading }.map { it.second }, listOf("Key points", "Evidence reviewed", "Outstanding queries", "Follow-up", "Transcript"), "the headings")
        check(lines[0] == Sharing.Style.Title to "Fee review" && Sharing.Style.Body to "Bank statements" in lines && Sharing.Style.Item to "[x] Book a room" in lines && lines.last() == Sharing.Style.Body to "Priya: Key points") { "$lines" }

        same(VoiceEdit.around("  hello \n", "Hi"), "  Hi \n", "spaces around a selection stay")
        same(listOf(null, "Auto", "English", "Hindi", "mr-IN", "xx").map { SpokenLanguage.of(it).let { l -> l.title + l.code } }, listOf("Automatic", "Automatic", "English (US)en", "Hindihi", "Marathimr", "Automatic"), "languages, also as older versions saved them")
        same(SpokenLanguage.all.size, SpokenLanguage.all.map { it.iphone }.distinct().size, "no language twice"); same(SpokenLanguage.find("मरा").single().title, "Marathi", "found by its own name")
    }
}
