package com.jugaltaneja.flowvoice.speech

import android.content.Context
import android.os.StatFs
import com.jugaltaneja.flowvoice.data.Engine
import com.jugaltaneja.flowvoice.data.Settings
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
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

/** What is downloaded and removed as a whole: Nemotron, or one of TinyASR's language files. */
class Model(val id: String, val engine: Engine, val title: String, internal val own: List<Part>, internal val shared: List<Part> = emptyList()) {
    /** Without the small files that all languages share. */
    val size: Long get() = own.sumOf { it.size }
}

sealed interface ModelState {
    data object Absent : ModelState
    /** Another download goes first. */
    data object Waiting : ModelState
    data class Downloading(val share: Float) : ModelState
    data object Ready : ModelState
    data class Failed(val message: String) : ModelState
}

/** Downloads the offline speech models and checks every file before it is used. */
class ModelStore(private val context: Context) {
    private val now = MutableStateFlow(models.associate { it.id to if (ready(context, it)) ModelState.Ready else ModelState.Absent })
    /** The state of each model, by its id. */
    val states: StateFlow<Map<String, ModelState>> = now
    private val turn = Mutex()

    fun state(model: Model): ModelState = now.value.getValue(model.id)
    fun state(engine: Engine): ModelState = state(engine, now.value)
    fun set(model: Model, state: ModelState) = now.update { it + (model.id to state) }
    fun isReady(engine: Engine?) = engine != null && engine != Engine.ElevenLabs && state(engine) == ModelState.Ready

    /** The languages TinyASR listens for: those the person turned on, as far as they are on this phone. */
    fun spoken(settings: Settings, states: Map<String, ModelState> = now.value): List<String> =
        settings.spoken.ifEmpty { BEFORE }.filter { code -> Tongues.of(code)?.let { states[it.pack.id] } == ModelState.Ready }

    /** The same with languages that are still on their way. Empty at first, and what an older version listened for after an update. */
    fun chosen(settings: Settings): List<String> = settings.spoken.ifEmpty { spoken(settings) }

    /** The settings with a language on or off. One that is on this phone always stays on. */
    fun turn(settings: Settings, tongue: Tongue, on: Boolean): Settings {
        val rest = chosen(settings).filter { Tongues.base(it) != tongue.code }
        val next = settings.copy(spoken = if (on) rest + tongue.usual else rest)
        return if (on || rest.isNotEmpty() && spoken(next).isNotEmpty()) next else settings
    }
    /** The settings after a download was removed. */
    fun without(settings: Settings, pack: Pack): Settings {
        val next = settings.copy(spoken = chosen(settings).filter { Tongues.of(it)?.pack !== pack })
        if (spoken(next).isNotEmpty()) return next
        val other = Tongues.packs.firstOrNull { it !== pack && now.value[it.id] == ModelState.Ready }
        return if (other != null) next.copy(spoken = next.spoken + other.tongues[0].usual) else next.copy(engine = if (settings.engine == Engine.Tiny) null else settings.engine)
    }

    fun remove(model: Model) {
        for (part in model.own) clear(model, part)
        set(model, ModelState.Absent)
        tidy(model.engine)
    }
    private fun clear(model: Model, part: Part) { for (end in listOf("", ".ok", ".partial", ".unpacking")) File(folder(context, model.engine), part.name + end).delete() }
    /** The shared files go with the last language. */
    private fun tidy(engine: Engine) {
        if (models(engine).all { state(it) == ModelState.Absent }) folder(context, engine).deleteRecursively()
    }

    /** One download at a time, because languages share files. */
    suspend fun install(model: Model) = withContext(Dispatchers.IO) {
        if (state(model) == ModelState.Ready) return@withContext
        set(model, ModelState.Waiting)
        try {
            turn.withLock {
                try { download(model) } catch (e: CancellationException) {
                    for (part in model.own) clear(model, part)
                    set(model, ModelState.Absent)
                    tidy(model.engine)
                    throw e
                }
            }
        } finally { if (state(model) == ModelState.Waiting) set(model, ModelState.Absent) }
    }

    private suspend fun download(model: Model) {
        val folder = folder(context, model.engine).apply { mkdirs() }
        val parts = (model.own + model.shared).filter { !here(context, model.engine, it) }
        val total = parts.sumOf { it.size }
        var before = 0L
        set(model, ModelState.Downloading(0f))
        try {
            if (StatFs(folder.path).availableBytes < total * (if (parts.any { it.packed }) 3 else 1) + 200_000_000) throw Problem("There is not enough free space. ${model.title} needs ${total / 1_000_000} MB")
            for (part in parts) {
                fetch(part, folder) { set(model, ModelState.Downloading((before + it).toFloat() / total)) }
                File(folder, part.name + ".ok").writeText(part.hash)
                before += part.size
            }
            set(model, ModelState.Ready)
        } catch (e: Problem) {
            set(model, ModelState.Failed(e.message!!))
        } catch (e: IOException) {
            // What has arrived is kept, and the download goes on from there.
            set(model, ModelState.Failed("The download stopped. Check your connection and try again"))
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
        /** What versions before 0.4 downloaded and listened for. */
        private val BEFORE = listOf("hi", "en")

        private fun folder(context: Context, engine: Engine) = File(context.noBackupFilesDir, "models/${engine.name}")
        private fun here(context: Context, engine: Engine, part: Part) =
            File(folder(context, engine), part.name + ".ok").let { it.exists() && it.readText() == part.hash } && File(folder(context, engine), part.name).exists()
        private fun ready(context: Context, model: Model) = (model.own + model.shared).all { here(context, model.engine, it) }

        /** The files of a model that is completely here, by name. */
        fun files(context: Context, model: Model): Map<String, File>? =
            if (ready(context, model)) (model.own + model.shared).associate { it.name to File(folder(context, model.engine), it.name) } else null

        /** The best that can be said of an engine: TinyASR is ready as soon as one language is. */
        fun state(engine: Engine, states: Map<String, ModelState>): ModelState = models(engine).map { states.getValue(it.id) }.let { all ->
            all.firstOrNull { it == ModelState.Ready } ?: all.firstOrNull { it is ModelState.Downloading } ?: all.firstOrNull { it == ModelState.Waiting } ?: all.firstOrNull { it is ModelState.Failed } ?: ModelState.Absent
        }

        // The same files as Windows/Models.cs.
        private const val NEMOTRON = "https://huggingface.co/csukuangfj2/sherpa-onnx-nemotron-3.5-asr-streaming-0.6b-1120ms-int8-2026-06-11/resolve/cba1c96ca5ef0e8393b50584ae153a79145dc492/"
        private val nemotronParts = listOf(
            Part("encoder.int8.onnx", NEMOTRON + "encoder.int8.onnx", 657601521, "2fff2166acaa535bd969fb223c1f0783d71029f143cb298bc54c2afe85abf772"),
            Part("decoder.int8.onnx", NEMOTRON + "decoder.int8.onnx", 14978075, "19f9c98fc6d0a2c33a65a43b36fdb2e914c26c0aa9764be3aebc502a1e982fb0"),
            Part("joiner.int8.onnx", NEMOTRON + "joiner.int8.onnx", 9504438, "4101c7c679a0bc30483794b27a059e34e79232aa2068d78d51231a22c8b0d7ce"),
            Part("tokens.txt", NEMOTRON + "tokens.txt", 131440, "729cc103155bafa785f9cd45746cd41cabe97eab7182fc04d594129587958f8a"),
        )
        private const val TINY = "https://huggingface.co/TelegramMessenger/TinyASR/resolve/688bb321efd4609a4ff1378647faba0a6ce4e48e/models/"
        /** What every language of TinyASR needs: where speech is, and which language it is. */
        private val tinyParts = listOf(
            Part("silero_vad.onnx", TINY + "silero_vad.onnx.gz", 1936861, "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13", packed = true),
            Part("tinylid.bin", TINY + "tinylid.bin.gz", 3877996, "40237963d6012b31ac8a62a3efe887f0a1a1a07ed6dd99bf0b3e48b739029876", packed = true),
        )
        val sharedSize = tinyParts.sumOf { it.size }

        val nemotron = Model(Engine.Nemotron.name, Engine.Nemotron, Engine.Nemotron.title, nemotronParts)
        private val tiny = Tongues.packs.map { Model(it.id, Engine.Tiny, it.title, listOf(Part(it.id + ".tzf", TINY + it.id + ".tzf.gz", it.size, it.hash, packed = true)), tinyParts) }
        private val models = tiny + nemotron
        private fun models(engine: Engine) = models.filter { it.engine == engine }
        fun model(id: String): Model? = models.firstOrNull { it.id == id }
        fun model(pack: Pack): Model = tiny.first { it.id == pack.id }
    }
}
