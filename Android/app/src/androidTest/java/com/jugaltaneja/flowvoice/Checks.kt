package com.jugaltaneja.flowvoice

import android.app.ActivityManager
import android.content.Intent
import android.util.Log
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.jugaltaneja.flowvoice.data.Dictation
import com.jugaltaneja.flowvoice.data.Engine
import com.jugaltaneja.flowvoice.data.Secrets
import com.jugaltaneja.flowvoice.data.SpokenLanguage
import com.jugaltaneja.flowvoice.dictation.Microphone
import com.jugaltaneja.flowvoice.speech.ModelState
import com.jugaltaneja.flowvoice.speech.Wav
import com.jugaltaneja.flowvoice.text.DictionaryEntry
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

    /** Records nine seconds at a time, as the app does, for emulator.py to compare with what it played. */
    @Test fun listen() {
        app.startActivity(Intent(app, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        Thread.sleep(3_000)
        for (i in 0 until InstrumentationRegistry.getArguments().getString("times", "1").toInt()) {
            val microphone = Microphone({}, {}, { say("silence: $it") }, {})
            microphone.start()
            say("LISTEN $i")
            Thread.sleep(9_000)
            File(app.filesDir, "mic-$i.pcm").writeBytes(microphone.stop())
        }
    }

    /** Downloads each model as the app does and reads real recordings with it. The emulator is slower than most phones. */
    @Test fun speechModels() = runBlocking {
        val clips = File(app.filesDir, "clips").listFiles { f -> f.extension == "wav" }!!.sorted()
        for (engine in listOf(Engine.Tiny, Engine.Nemotron)) {
            app.models.install(engine)
            assertEquals(ModelState.Ready, app.models.state(engine).value)
            for (clip in clips) {
                val pcm = clip.readBytes().drop(44).toByteArray()
                val began = System.nanoTime()
                val text = app.offline.transcribe(pcm, engine, SpokenLanguage.Auto, listOf("FlowVoice"))
                say("RESULT ${engine.title} ${clip.name}: ${"%.1f".format(Wav.seconds(pcm))} s of speech in ${"%.1f".format((System.nanoTime() - began) / 1e9)} s: $text")
                assertTrue(text.isNotBlank())
            }
            val manager = app.getSystemService(ActivityManager::class.java)
            manager.runningAppProcesses.firstOrNull { it.processName.endsWith(":speech") }?.let {
                say("RESULT ${engine.title} memory: ${manager.getProcessMemoryInfo(intArrayOf(it.pid))[0].totalPss / 1024} MB")
            }
            app.offline.release()
            app.models.remove(engine)
        }
    }
}
