package com.jugaltaneja.flowvoice.speech

import android.content.Context
import android.os.StatFs
import com.jugaltaneja.flowvoice.data.Engine
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.withContext
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URI
import java.security.MessageDigest
import java.util.zip.GZIPInputStream

/** One file of a model, as it is downloaded. `name` is what it is called once it is unpacked. */
class Part(val name: String, val url: String, val size: Long, val hash: String, val packed: Boolean = false)

sealed interface ModelState {
    data object Absent : ModelState
    data class Downloading(val share: Float) : ModelState
    data object Ready : ModelState
    data class Failed(val message: String) : ModelState
}

/** Downloads the offline speech models and checks every file before it is used. */
class ModelStore(private val context: Context) {
    private val states = Engine.entries.filter { it != Engine.ElevenLabs }.associateWith { MutableStateFlow(if (ready(context, it)) ModelState.Ready else ModelState.Absent) }
    fun state(engine: Engine): StateFlow<ModelState> = states.getValue(engine)
    fun set(engine: Engine, state: ModelState) { states.getValue(engine).value = state }
    fun isReady(engine: Engine?) = engine != null && states[engine]?.value == ModelState.Ready

    fun remove(engine: Engine) { folder(context, engine).deleteRecursively(); set(engine, ModelState.Absent) }

    suspend fun install(engine: Engine) = withContext(Dispatchers.IO) {
        val folder = folder(context, engine).apply { mkdirs() }
        val parts = parts(engine)
        val total = parts.sumOf { it.size }
        var before = 0L
        set(engine, ModelState.Downloading(0f))
        try {
            if (StatFs(folder.path).availableBytes < total * (if (parts.any { it.packed }) 3 else 1) + 200_000_000) throw Problem("There is not enough free space. ${engine.title} needs ${total / 1_000_000} MB")
            for (part in parts) {
                val done = File(folder, part.name + ".ok")
                if (!done.exists()) {
                    fetch(part, folder) { set(engine, ModelState.Downloading((before + it).toFloat() / total)) }
                    done.writeText(part.hash)
                }
                before += part.size
            }
            set(engine, ModelState.Ready)
        } catch (e: CancellationException) {
            folder.deleteRecursively()
            set(engine, ModelState.Absent)
            throw e
        } catch (e: Problem) {
            set(engine, ModelState.Failed(e.message!!))
        } catch (e: IOException) {
            // What has arrived is kept, and the download goes on from there.
            set(engine, ModelState.Failed("The download stopped. Check your connection and try again"))
        }
    }

    private suspend fun fetch(part: Part, folder: File, progress: (Long) -> Unit) {
        val partial = File(folder, part.name + ".partial")
        val digest = MessageDigest.getInstance("SHA-256")
        if (partial.length() > part.size) partial.delete()
        if (partial.exists()) partial.inputStream().use { it.each { bytes, n -> digest.update(bytes, 0, n) } }
        var have = partial.length()
        if (have < part.size) {
            val link = URI(part.url).toURL().openConnection() as HttpURLConnection
            link.connectTimeout = 20_000
            link.readTimeout = 60_000
            link.setRequestProperty("User-Agent", "FlowVoice")
            // The size and the checksum are those of the file itself.
            link.setRequestProperty("Accept-Encoding", "identity")
            if (have > 0) link.setRequestProperty("Range", "bytes=$have-")
            try {
                val status = link.responseCode
                if (status == 200 && have > 0) { partial.delete(); digest.reset(); have = 0 }
                else if (status != 200 && status != 206) throw IOException("HTTP $status")
                FileOutputStream(partial, have > 0).use { out ->
                    link.inputStream.use { input ->
                        input.each { bytes, n ->
                            kotlin.coroutines.coroutineContext.ensureActive()
                            if (have + n > part.size) throw IOException("Too long")
                            out.write(bytes, 0, n); digest.update(bytes, 0, n); have += n
                            progress(have)
                        }
                    }
                }
            } finally { link.disconnect() }
        }
        if (have < part.size) throw IOException("Cut short")
        if (digest.digest().joinToString("") { "%02x".format(it) } != part.hash) { partial.delete(); throw Problem("The downloaded file was damaged. Try again") }
        val target = File(folder, part.name)
        if (part.packed) {
            val whole = File(folder, part.name + ".unpacking")
            GZIPInputStream(partial.inputStream(), 65_536).use { input -> whole.outputStream().use { input.copyTo(it, 65_536) } }
            if (!whole.renameTo(target)) throw IOException("Rename")
            partial.delete()
        } else if (!partial.renameTo(target)) throw IOException("Rename")
    }

    private inline fun InputStream.each(act: (ByteArray, Int) -> Unit) {
        val bytes = ByteArray(131_072)
        while (true) { val n = read(bytes); if (n < 0) return; act(bytes, n) }
    }

    companion object {
        private fun folder(context: Context, engine: Engine) = File(context.noBackupFilesDir, "models/${engine.name}")
        private fun ready(context: Context, engine: Engine) = parts(engine).all { part ->
            File(folder(context, engine), part.name + ".ok").let { it.exists() && it.readText() == part.hash } && File(folder(context, engine), part.name).exists()
        }
        /** The files of a model that is completely here, by name. */
        fun files(context: Context, engine: Engine): Map<String, File>? =
            if (ready(context, engine)) parts(engine).associate { it.name to File(folder(context, engine), it.name) } else null

        fun size(engine: Engine) = parts(engine).sumOf { it.size }

        private fun parts(engine: Engine) = if (engine == Engine.Nemotron) nemotron else tiny

        // The same files as Windows/Models.cs.
        private const val NEMOTRON = "https://huggingface.co/csukuangfj2/sherpa-onnx-nemotron-3.5-asr-streaming-0.6b-1120ms-int8-2026-06-11/resolve/cba1c96ca5ef0e8393b50584ae153a79145dc492/"
        private val nemotron = listOf(
            Part("encoder.int8.onnx", NEMOTRON + "encoder.int8.onnx", 657601521, "2fff2166acaa535bd969fb223c1f0783d71029f143cb298bc54c2afe85abf772"),
            Part("decoder.int8.onnx", NEMOTRON + "decoder.int8.onnx", 14978075, "19f9c98fc6d0a2c33a65a43b36fdb2e914c26c0aa9764be3aebc502a1e982fb0"),
            Part("joiner.int8.onnx", NEMOTRON + "joiner.int8.onnx", 9504438, "4101c7c679a0bc30483794b27a059e34e79232aa2068d78d51231a22c8b0d7ce"),
            Part("tokens.txt", NEMOTRON + "tokens.txt", 131440, "729cc103155bafa785f9cd45746cd41cabe97eab7182fc04d594129587958f8a"),
        )
        private const val TINY = "https://huggingface.co/TelegramMessenger/TinyASR/resolve/0b8ad96c026b90e3d47e20fa2b3d7b0c87a68239/models/"
        private val tiny = listOf(
            Part("hi-mr-ur.tzf", TINY + "hi-mr-ur.tzf.gz", 31845582, "e3e961db0dfb0fc7508b70015280a1e7aae97d5a458840ca08b7d475e59a94ed", packed = true),
            Part("en-ru-uk.tzf", TINY + "en-ru-uk.tzf.gz", 33400935, "5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53", packed = true),
            Part("silero_vad.onnx", TINY + "silero_vad.onnx.gz", 1936861, "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13", packed = true),
            Part("tinylid.bin", TINY + "tinylid.bin.gz", 3877996, "40237963d6012b31ac8a62a3efe887f0a1a1a07ed6dd99bf0b3e48b739029876", packed = true),
        )
    }
}
