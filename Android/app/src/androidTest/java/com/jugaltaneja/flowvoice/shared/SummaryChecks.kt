package com.jugaltaneja.flowvoice

import com.jugaltaneja.flowvoice.data.ActionItem
import com.jugaltaneja.flowvoice.data.Minutes
import com.jugaltaneja.flowvoice.data.Segment
import com.jugaltaneja.flowvoice.meeting.Cuts
import com.jugaltaneja.flowvoice.meeting.PhoneSummary
import com.jugaltaneja.flowvoice.meeting.Resampler
import com.jugaltaneja.flowvoice.meeting.Sharing
import com.jugaltaneja.flowvoice.meeting.Summary
import com.jugaltaneja.flowvoice.speech.ElevenLabs
import com.jugaltaneja.flowvoice.speech.Wav
import org.json.JSONObject
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.time.LocalDate
import java.time.ZoneId
import java.util.zip.ZipInputStream
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.sin
import kotlin.math.sqrt

/** Meeting notes: the cases of MeetingSummary.Check in Windows/MeetingNotes.cs, and what only Android has. */
internal object SummaryChecks {
    private fun need(ok: Boolean, what: String) = check(ok) { what }

    suspend fun all() {
        val r = Summary.parse("**TITLE:** Launch plan\nSUMMARY: We ship Friday.\nTesting needs two days.\n\nPOINTS:\n- Design is ready\n* Budget is Rs 50,000\nACTIONS:\n- Send the invoice | Me | by Friday\n- Book a room | - | end of the month\n- Call the bank by Monday | Me | -\n- none")
        need(r.title == "Launch plan" && r.summary == "We ship Friday. Testing needs two days." && r.points.size == 2 && r.tasks.size == 3 && r.tasks[1].owner == "", "reply")
        need(Summary.parse("TITLE: a\nSUMMARY: b\nPOINTS:\nACTIONS:\n- - none\n- none | - | -").tasks.isEmpty(), "no tasks")
        val day = LocalDate.of(2026, 12, 23) // a Wednesday
        fun on(said: String, y: Int, m: Int, d: Int) = need(Summary.date(said, day) == LocalDate.of(y, m, d), "deadline $said: ${Summary.date(said, day)}")
        on("by Friday", 2026, 12, 25); on("Wednesday", 2026, 12, 30); on("tomorrow", 2026, 12, 24); on("कल शाम तक", 2026, 12, 24); on("by tomorrow evening", 2026, 12, 24)
        on("5th January", 2027, 1, 5); on("on 31 December", 2026, 12, 31); on("2027-02-01", 2027, 2, 1)
        for (unclear in listOf("next week", "", "29 February")) need(Summary.date(unclear, day) == null, "unclear deadline $unclear")
        val at = day.atTime(15, 0).atZone(ZoneId.systemDefault()).toInstant().toEpochMilli()
        val old = Minutes("Meeting · 23 Dec", segments = listOf(Segment(speaker = "Me", text = "हम भेजेंगे", start = 0.0, end = 4.0)),
            actions = listOf(ActionItem(title = "Old", source = "Old"), ActionItem(title = "Mine"), ActionItem(title = "Done", source = "x", done = true)))
        val made = Summary.apply(old, r, at, true) { it }
        need(made.title == "Launch plan" && made.actions.joinToString("|") { it.title } == "Mine|Done|Send the invoice|Book a room (end of the month)|Call the bank by Monday", "apply")
        need(made.actions[4].due == LocalDate.of(2026, 12, 28).atStartOfDay(ZoneId.systemDefault()).toInstant().toEpochMilli(), "deadline in the task")
        need(Summary.apply(old, r, at, false) { it }.title == old.title, "a title the person wrote stays")
        need(Minutes.parse(made.json()).json() == made.json() && Minutes.parse(made.json()).actions.map { it.due }.toSet() == made.actions.map { it.due }.toSet(), "stored form")
        val phone = Minutes.parse("""{"actions":[{"dueDate":788918400,"id":"A","isCompleted":false,"sourceExcerpt":"","title":"Call"}],"duration":12,"highlights":[],"language":"en-IN","segments":[{"endTime":3.5,"id":"B","speakerLabel":"Speaker 1","startTime":0,"text":"a\/b"}],"summary":"","takeaways":[],"title":"T"}""")
        need(phone.segments[0].text == "a/b" && phone.actions[0].owner == null && phone.actions[0].due == 1_767_225_600_000, "iPhone form")

        // Nine parts, combined in rounds. Repeated tasks appear once.
        val parts = Minutes("t", segments = List(9) { Segment(speaker = "S", text = "w".repeat(87) + ".", start = it.toDouble(), end = it + 1.0) })
        var asked = 0
        var joined = 0
        val whole = Summary.write(parts, 110, "English", { system, _ -> if ("consecutive" in system) joined++ else asked++; Summary.Result("t", "s".repeat(60), emptyList(), listOf(Summary.Task("Send the report", "", ""))) }, {})
        need(asked == 9 && joined in 4..8 && whole.tasks.size == 1, "long meeting $asked $joined")
        val hindi = "आज की बैठक में सभी दस्तावेज़ तैयार हो गए। ".repeat(60) + "\nend 😀"
        val pieces = Summary.pieces(hindi, 900)
        need(pieces.size > 2 && pieces.joinToString("") == hindi && pieces.all { it.trimEnd().toByteArray().size <= 900 } && pieces[0].trimEnd().endsWith('।'), "long text pieces")

        val spoken = Minutes("Fee", segments = listOf("We discussed the audit fee for Mehta Traders.", "The audit fee is fifty thousand rupees.", "Priya will send the engagement letter by Friday.", "Okay.", "ऑडिट फीस तय हो गई। मुझे पत्र भेजना है।").mapIndexed { i, t -> Segment(speaker = "Speaker", text = t, start = i * 5.0, end = i * 5 + 4.0) })
        val own = PhoneSummary.write(spoken)
        need("audit fee" in own.summary && own.tasks.any { it.owner == "Priya" && "engagement letter" in it.title } && own.tasks.any { "पत्र" in it.title }, "summary on the phone: ${own.summary} ${own.tasks.map { it.owner + ": " + it.title }}")
        need(PhoneSummary.find("when does the engagement letter go out", listOf(spoken)).first().second.start == 10.0, "finding a place")

        val said = ElevenLabs.split(JSONObject("""{"text":"x","words":[{"text":"Hello","type":"word","start":0.1,"end":0.5,"speaker_id":"speaker_0"},{"text":" ","type":"spacing"},{"text":"there.","type":"word","start":0.6,"end":1.0,"speaker_id":"speaker_0"},{"text":" ","type":"spacing"},{"text":"Hi.","type":"word","start":1.5,"end":2.0,"speaker_id":"speaker_1"}]}"""))
        need(said.map { it.speaker + ":" + it.text } == listOf("speaker_0:Hello there.", "speaker_1:Hi.") && said[1].start == 1.5 && said[0].end == 1.0, "speakers")

        sound()
        val word = ZipInputStream(Sharing.word(made.copy(title = "A & <b>\u0001"), at, true).inputStream()).use { zip -> generateSequence { zip.nextEntry }.associate { it.name to String(zip.readBytes()) } }
        need(word.size == 3 && "A &amp; &lt;b&gt;</w:t>" in word.getValue("word/document.xml") && "हम भेजेंगे" in word.getValue("word/document.xml"), "Word document")
    }

    private fun tone(seconds: Double, rate: Int, high: Double, loud: Double = 8000.0) = ShortArray((seconds * rate).toInt()) { (loud * sin(2 * PI * high * it / rate)).toInt().toShort() }
    private fun bytes(samples: ShortArray, channels: Int = 1) = ByteBuffer.allocate(samples.size * 2 * channels).order(ByteOrder.nativeOrder()).also { b -> samples.forEach { s -> repeat(channels) { b.putShort(s) } }; b.flip() }
    private fun loud(samples: List<Short>) = sqrt(samples.sumOf { it.toDouble() * it } / samples.size)

    private fun sound() {
        for (rate in listOf(8000, 16_000, 22_050, 44_100, 48_000)) {
            fun run(high: Double): List<Short> { val r = Resampler(rate, 2); val all = bytes(tone(2.0, rate, high), 2); val out = mutableListOf<Short>(); while (all.hasRemaining()) { val n = minOf(all.remaining(), 4096); val part = all.duplicate().order(ByteOrder.nativeOrder()); part.limit(all.position() + n); out += r.take(part.slice().order(ByteOrder.nativeOrder()), false).toList(); all.position(all.position() + n) }; return out }
            val voice = run(440.0)
            need(abs(voice.size - 32_000) < 200 && abs(loud(voice.drop(500)) - 5657) < 200, "changing $rate to 16000: ${voice.size} ${loud(voice.drop(500))}")
            // A sound above what 16 kHz can hold must vanish, not turn into a lower one.
            if (rate > 22_050) need(loud(run(11_000.0).drop(500)) < 120, "no false tones from $rate")
        }
        // Ten seconds of sound, a pause of one second, then forty seconds without one.
        val all = tone(10.0, Wav.RATE, 300.0) + ShortArray(Wav.RATE) { (it % 7).toShort() } + tone(40.0, Wav.RATE, 300.0)
        val cuts = Cuts()
        val pcm = ByteArray(all.size * 2).also { ByteBuffer.wrap(it).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer().put(all) }
        val pieces = (pcm.indices step 6400).flatMap { cuts.add(pcm.copyOfRange(it, minOf(pcm.size, it + 6400))) } + cuts.rest()
        need(pieces.sumOf { it.size } == pcm.size && pieces.all { Wav.seconds(it) <= 28.5 } && abs(Wav.seconds(pieces[0]) - 10.25) < .3, "cuts: ${pieces.map { Wav.seconds(it) }}")
        need(Cuts.silent(ByteArray(64_000)) && !Cuts.silent(pcm.copyOf(64_000)), "silence")
    }
}
