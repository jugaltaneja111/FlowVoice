package com.jugaltaneja.flowvoice

import android.app.ActivityManager
import android.net.Uri
import android.util.Log
import android.view.View
import android.widget.FrameLayout
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.jugaltaneja.flowvoice.data.Dictation
import com.jugaltaneja.flowvoice.data.Engine
import com.jugaltaneja.flowvoice.data.MeetingState
import com.jugaltaneja.flowvoice.data.Secrets
import com.jugaltaneja.flowvoice.data.Settings
import com.jugaltaneja.flowvoice.speech.ModelState
import com.jugaltaneja.flowvoice.speech.ModelStore
import com.jugaltaneja.flowvoice.speech.Paragraphs
import com.jugaltaneja.flowvoice.speech.Tongues
import com.jugaltaneja.flowvoice.speech.Wav
import com.jugaltaneja.flowvoice.text.DictionaryEntry
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

@RunWith(AndroidJUnit4::class)
class Checks {
    private val app = FlowVoice.of(InstrumentationRegistry.getInstrumentation().targetContext)
    private fun say(line: String) { Log.i("FlowVoiceCheck", line) }

    @Test fun cleanupMatchesTheIPhoneApp() {
        val answers = InstrumentationRegistry.getInstrumentation().context.assets.open("answers.jsonl").bufferedReader()
        val (count, wrong) = answers.useLines { SharedCases.differences(it) }
        say("RESULT cleanup: $count answers compared, ${wrong.size} differ")
        wrong.take(40).forEach { it.lines().forEach(::say) }
        assertTrue("${wrong.size} of $count answers differ", count > 3000 && wrong.isEmpty())
    }

    @Test fun featuresFollowTheRules() {
        LearnerChecks.all()
        val (count, wrong) = InstrumentationRegistry.getInstrumentation().context.assets.open("learned.tsv").bufferedReader().useLines { LearnerChecks.differences(it) }
        say("RESULT learning: $count answers compared with the iPhone app, ${wrong.size} differ")
        wrong.take(40).forEach { it.lines().forEach(::say) }
        assertTrue("${wrong.size} of $count answers differ", count > 1000 && wrong.isEmpty())
        FeatureChecks.all()
        // The widget as the home screen draws it.
        InstrumentationRegistry.getInstrumentation().runOnMainSync {
            val view = DictateWidget.view(app).apply(app, FrameLayout(app))
            assertTrue("The widget's buttons do nothing", view.findViewById<View>(R.id.dictate).hasOnClickListeners() && view.findViewById<View>(R.id.note).hasOnClickListeners())
        }
    }

    /** The language list, what an update keeps, and paragraphs. */
    @Test fun languagesFollowTheRules() {
        LanguageChecks.all()
        val folder = File(app.noBackupFilesDir, "models/Tiny").apply { deleteRecursively(); mkdirs() }
        // As version 0.3 left them: two language files, and no word in the settings on which languages are spoken.
        val (hindi, english, french) = listOf("hi", "en", "fr").map { Tongues.of(it)!! }
        for (part in listOf(hindi, english).flatMap { ModelStore.model(it.pack).let { m -> m.own + m.shared } }) { File(folder, part.name).writeText("x"); File(folder, part.name + ".ok").writeText(part.hash) }
        try {
            val store = ModelStore(app)
            val old = Settings(engine = Engine.Tiny)
            assertEquals(ModelState.Ready, store.state(Engine.Tiny))
            assertEquals(listOf("hi", "en"), store.spoken(old))
            val three = store.turn(old, Tongues.of("mr")!!, true)
            assertEquals(listOf("hi", "en", "mr"), store.spoken(three))
            // A language that is still coming is kept in mind, and does not count yet.
            val coming = store.turn(three, french, true)
            assertEquals(listOf("hi", "en", "mr") to listOf("hi", "en", "mr", "fr"), store.spoken(coming) to store.chosen(coming))
            assertEquals("The last one stays on", listOf("en"), store.spoken(listOf("hi", "mr", "en").fold(three) { s, code -> store.turn(s, Tongues.of(code)!!, false) }))
            store.remove(ModelStore.model(english.pack))
            assertEquals(listOf("hi", "mr"), store.spoken(store.without(three, english.pack)))
            assertTrue("A shared file went too early", File(folder, "silero_vad.onnx").exists() && File(folder, "hi-mr-ur.tzf").exists() && !File(folder, "en-ru-uk.tzf").exists())
            store.remove(ModelStore.model(hindi.pack))
            assertEquals(null, store.without(three.copy(spoken = listOf("hi")), hindi.pack).engine)
            assertTrue("Something was left behind", !folder.exists())
        } finally { folder.deleteRecursively() }
        val parted = Paragraphs.split(app, LanguageChecks.LONG, "")
        say("RESULT paragraphs: " + parted.replace("\n", "|"))
        assertEquals("Words changed", LanguageChecks.LONG, parted.replace("\n\n", " "))
        assertTrue(parted.contains("your name.\n\nOn a different note") && parted.contains("by Thursday.\n\nFinally"))
        assertEquals("A short text has no paragraphs", "Hello. How are you?", Paragraphs.split(app, "Hello. How are you?", "en"))
    }

    @Test fun backupForTheIPhone() = BackupChecks(app).write()
    @Test fun backupFromTheIPhone() = runBlocking { say("RESULT backup: " + BackupChecks(app).read()) }

    @Test fun syncKeepsPhonesTheSame() = runBlocking {
        EngineChecks.all()
        say("RESULT sync engine: the iPhone app's tests pass")
        PhoneChecks(app).all()
        val assets = InstrumentationRegistry.getInstrumentation().context.assets
        fun text(name: String) = assets.open(name).bufferedReader().use { it.readText() }
        PhoneChecks(app).meetingForm(text("meeting.json"), text("meeting-iphone.json"))
        say("RESULT sync: three phones with real databases end the same, and the iPhone app reads Android's meetings")
    }

    @Test fun meetingNotesAndUpgrade() = runBlocking { SummaryChecks.all(); PhoneChecks(app).upgrade() }

    @Test fun keepsWhatIsSaved() = runBlocking {
        app.library.load()
        val key = "test-" + System.nanoTime()
        app.secrets.put(Secrets.Name.Groq, key)
        assertEquals(key, Secrets(app).get(Secrets.Name.Groq))
        assertTrue("The key is readable on disk", File(app.applicationInfo.dataDir, "shared_prefs").walk().filter { it.isFile }.none { key in it.readText() })
        app.secrets.put(Secrets.Name.Groq, "")
        val word = DictionaryEntry(term = "Zyntra$key", spokenForms = listOf("zintra"))
        app.library.save(word)
        val item = Dictation(seconds = 2.0, heard = "नमस्ते hello", text = "नमस्ते hello", engine = "check")
        app.library.save(item)
        assertTrue(app.library.dictionary.value.any { it.term == word.term && it.spokenForms == word.spokenForms })
        assertTrue(app.library.history.value.any { it.id == item.id && it.text == item.text })
        app.library.deleteWord(word.id); app.library.delete(item.id)
        assertTrue(app.library.dictionary.value.none { it.id == word.id } && app.library.history.value.none { it.id == item.id })
    }

    /** Downloads each model as the app does and reads real recordings with it. The emulator is slower than most phones. */
    @Test fun speechModels() = runBlocking {
        val clips = File(app.filesDir, "clips").listFiles { f -> f.extension == "wav" && ("english" in f.name || "hindi" in f.name) }!!.sorted()
        for (engine in listOf(Engine.Tiny, Engine.Nemotron)) {
            val models = if (engine == Engine.Nemotron) listOf(ModelStore.nemotron) else listOf("hi", "en").map { ModelStore.model(Tongues.of(it)!!.pack) }
            for (model in models) { app.models.install(model); assertEquals(ModelState.Ready, app.models.state(model)) }
            val language = app.listen(engine, app.settings.value)!!
            for (clip in clips) {
                val pcm = clip.readBytes().drop(44).toByteArray()
                val began = System.nanoTime()
                val text = app.offline.transcribe(pcm, engine, language, listOf("FlowVoice"))
                say("RESULT ${engine.title} ${clip.name}: ${"%.1f".format(Wav.seconds(pcm))} s of speech in ${"%.1f".format((System.nanoTime() - began) / 1e9)} s: $text")
                assertTrue(text.isNotBlank())
            }
            val manager = app.getSystemService(ActivityManager::class.java)
            manager.runningAppProcesses.firstOrNull { it.processName.endsWith(":speech") }?.let {
                say("RESULT ${engine.title} memory: ${manager.getProcessMemoryInfo(intArrayOf(it.pid))[0].totalPss / 1024} MB")
            }
            if (engine == Engine.Tiny) {
                // A file from elsewhere becomes a meeting with text and a summary.
                app.settings.change { it.copy(engine = Engine.Tiny) }
                assertEquals(null, app.transcripts.import(Uri.fromFile(clips.first { "english-2" in it.name })))
                val end = System.nanoTime() + 60_000_000_000
                while (app.library.meetings.value.none { it.state == MeetingState.Ready || it.state == MeetingState.Stopped } && System.nanoTime() < end) delay(300)
                val meeting = app.library.meetings.value.first()
                val minutes = app.library.minutes(meeting.id)!!
                say("RESULT imported file: ${meeting.state} ${meeting.problem} ${minutes.seconds} s: ${minutes.transcript}")
                assertTrue(meeting.state == MeetingState.Ready && "Japanese" in minutes.transcript && minutes.summary.isNotEmpty() && minutes.seconds in 16.0..17.0)
                app.library.deleteMeeting(meeting.id)
            }
            app.offline.release()
            models.forEach(app.models::remove)
        }
    }
}
