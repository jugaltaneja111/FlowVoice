package com.jugaltaneja.flowvoice.speech

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.os.DeadObjectException
import android.os.IBinder
import android.os.RemoteException
import com.jugaltaneja.flowvoice.FlowVoice
import com.jugaltaneja.flowvoice.data.Engine
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.runInterruptible
import kotlinx.coroutines.withTimeout
import java.io.ByteArrayOutputStream
import java.util.concurrent.atomic.AtomicInteger

/** Talks to the process that holds the offline speech models. */
class OfflineSpeech(private val context: Context, private val scope: CoroutineScope) {
    private var service = CompletableDeferred<ISpeech>()
    private var bound = false
    private var idle: Job? = null
    private val numbers = AtomicInteger()

    private val link = object : ServiceConnection {
        override fun onServiceConnected(name: ComponentName, binder: IBinder) { service.complete(ISpeech.Stub.asInterface(binder)) }
        override fun onServiceDisconnected(name: ComponentName) { release() }
        override fun onBindingDied(name: ComponentName) { release() }
    }

    /** One dictation, recognised while it is being recorded so the text is nearly ready when the person stops. */
    inner class Live internal constructor(private val engine: Engine, private val language: String, private val terms: List<String>) {
        private val id = numbers.incrementAndGet()
        private var sent = 0
        private var open: ISpeech? = null

        private val waiting = ByteArrayOutputStream()

        /** Called from the microphone's thread, always in order. A lost connection is noticed at the end. */
        @OptIn(ExperimentalCoroutinesApi::class)
        fun feed(piece: ByteArray) = quietly {
            open?.let { send(it, piece); return }
            waiting.write(piece)
            // What was said before the connection was ready goes first.
            val ready = service.takeIf { it.isCompleted }?.getCompleted() ?: return
            open = ready
            ready.begin(id, engine.name, language, terms.toTypedArray())
            send(ready, waiting.toByteArray())
            waiting.reset()
        }

        private fun send(to: ISpeech, pcm: ByteArray) {
            for (from in pcm.indices step PIECE) {
                val part = pcm.copyOfRange(from, minOf(pcm.size, from + PIECE))
                to.feed(id, part); sent += part.size
            }
        }

        suspend fun finish(everything: ByteArray): String {
            val to = open
            if (to != null && sent == everything.size) {
                try { return read(to, id, sent) } catch (e: RemoteException) { release() }
            }
            return transcribe(everything, engine, language, terms)
        }

        fun cancel() = quietly { open?.cancel(id) }
    }

    /** `language` is what [FlowVoice.listen] says. */
    fun start(engine: Engine, language: String, terms: List<String>): Live {
        connect()
        return Live(engine, language, terms)
    }

    suspend fun transcribe(pcm: ByteArray, engine: Engine, language: String, terms: List<String>): String {
        repeat(2) { attempt ->
            connect()
            try {
                val to = withTimeout(20_000) { service.await() }
                val id = numbers.incrementAndGet()
                to.begin(id, engine.name, language, terms.toTypedArray())
                for (from in pcm.indices step PIECE) to.feed(id, pcm.copyOfRange(from, minOf(pcm.size, from + PIECE)))
                return read(to, id, pcm.size)
            } catch (e: DeadObjectException) {
                release()
                if (attempt == 1) throw Problem("The speech model stopped. This phone may be low on memory")
            } catch (e: RemoteException) { throw Problem("The speech model could not take this recording") }
        }
        throw Problem("The speech model could not be started")
    }

    private suspend fun read(from: ISpeech, id: Int, bytes: Int): String {
        val answer = runInterruptible(Dispatchers.IO) { from.finish(id, bytes) }
        rest()
        if (answer.startsWith("!")) throw Problem(answer.drop(1))
        return answer
    }

    fun warm(engine: Engine) {
        connect()
        scope.launch { quietly { service.await().warm(engine.name) }; rest() }
    }

    @Synchronized
    private fun connect() {
        idle?.cancel()
        if (bound) return
        bound = context.bindService(Intent(context, SpeechService::class.java), link, Context.BIND_AUTO_CREATE or Context.BIND_IMPORTANT)
        if (!bound) throw Problem("The speech model could not be started")
    }

    /** Gives the memory back after three quiet minutes, as the Windows app does. */
    @Synchronized
    private fun rest() {
        idle?.cancel()
        idle = scope.launch { delay(180_000); release() }
    }

    @Synchronized
    fun release() {
        if (bound) { bound = false; runCatching { context.unbindService(link) } }
        service = CompletableDeferred()
    }

    private inline fun quietly(act: () -> Unit) { try { act() } catch (_: RemoteException) { } }

    private companion object { const val PIECE = 64_000 }
}
