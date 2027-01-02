package com.jugaltaneja.flowvoice.speech

import android.app.Service
import android.content.Intent
import android.os.IBinder
import android.os.Process
import android.util.Log
import com.jugaltaneja.flowvoice.data.Engine
import java.util.concurrent.Callable
import java.util.concurrent.ExecutionException
import java.util.concurrent.Executors

/** A model that turns sound into text, one dictation at a time. */
interface Recognizer {
    fun begin(language: String, terms: List<String>): Take
    fun close()

    interface Take {
        fun feed(pcm: ByteArray)
        fun finish(): String
        fun close()
    }
}

/** Runs in the ":speech" process. Everything happens on one thread, in the order it arrives. */
class SpeechService : Service() {
    private val worker = Executors.newSingleThreadExecutor { Thread(it, "FlowVoice speech") }
    private var loaded: Pair<Engine, Recognizer>? = null
    private val takes = HashMap<Int, Open>()

    private class Open(val engine: Engine, val take: Recognizer.Take?, val problem: String?) { @Volatile var bytes = 0; var failed: String? = problem }

    private fun model(engine: Engine): Recognizer {
        loaded?.let { if (it.first == engine) return it.second; takes.values.forEach { t -> t.take?.close() }; takes.clear(); it.second.close(); loaded = null }
        fun files(model: Model) = ModelStore.files(this, model) ?: throw Problem("Download ${model.title} in Settings first")
        val made = if (engine == Engine.Nemotron) Nemotron(files(ModelStore.nemotron)) else Tiny(::files)
        loaded = engine to made
        return made
    }

    private val binder = object : ISpeech.Stub() {
        override fun warm(engine: String) { worker.execute { runCatching { model(Engine.valueOf(engine)) } } }

        override fun begin(id: Int, engine: String, language: String, terms: Array<String>) = worker.execute {
            val kind = Engine.valueOf(engine)
            takes[id] = try { Open(kind, model(kind).begin(language, terms.toList()), null) } catch (e: Throwable) { Open(kind, null, say(e)) }
        }

        override fun feed(id: Int, pcm: ByteArray) = worker.execute {
            val open = takes[id] ?: return@execute
            try { if (open.failed == null) open.take?.feed(pcm) } catch (e: Throwable) { open.failed = say(e) }
            open.bytes += pcm.size
        }

        override fun finish(id: Int, bytes: Int): String {
            // Android does not promise that the last piece of sound arrives before this call.
            val end = System.nanoTime() + 5_000_000_000
            while (System.nanoTime() < end) {
                val arrived = worker.submit(Callable { takes[id]?.bytes ?: -1 }).get()
                if (arrived >= bytes) break
                Thread.sleep(5)
            }
            return try {
                worker.submit(Callable {
                    val open = takes.remove(id) ?: return@Callable "!The speech model was restarted. Try again"
                    try { open.failed?.let { "!$it" } ?: if (open.bytes < bytes) "!Part of the recording did not arrive. Try again" else open.take!!.finish() }
                    catch (e: Throwable) { "!" + say(e) }
                    finally { open.take?.close() }
                }).get()
            } catch (e: ExecutionException) { "!" + say(e.cause ?: e) }
        }

        override fun cancel(id: Int) { worker.execute { takes.remove(id)?.take?.close() } }
    }

    /** What can be shown. Never the text of a dictation. */
    private fun say(e: Throwable): String {
        Log.w("FlowVoice", "speech: ${e.javaClass.simpleName}")
        return when (e) {
            is Problem -> e.message!!
            is OutOfMemoryError -> "This phone does not have enough free memory for the speech model"
            else -> "The speech model could not read this recording"
        }
    }

    override fun onBind(intent: Intent): IBinder = binder

    override fun onDestroy() {
        super.onDestroy()
        // Ending the process is the only sure way to give a model's memory back.
        Process.killProcess(Process.myPid())
    }
}
