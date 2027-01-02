package com.jugaltaneja.flowvoice.meeting

import android.net.Uri
import com.jugaltaneja.flowvoice.FlowVoice
import com.jugaltaneja.flowvoice.speech.Problem
import com.jugaltaneja.flowvoice.speech.Wav
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException

/** A voice message that another app shared. */
object Clip {
    /** Its sound, or null when it is longer than five minutes. */
    suspend fun read(app: FlowVoice, from: Uri): ByteArray? = withContext(Dispatchers.IO) {
        val file = File.createTempFile("clip", null, app.cacheDir)
        try {
            (app.contentResolver.openInputStream(from) ?: throw IOException()).use { input -> file.outputStream().use { input.copyTo(it, 65_536) } }
            SoundReader(file).use { sound ->
                if (sound.length > 300) return@withContext null
                val out = ByteArrayOutputStream()
                // Some files do not say how long they are.
                while (true) { out.write(sound.next() ?: break); if (out.size() > 300 * Wav.BYTES_PER_SECOND) return@withContext null }
                out.toByteArray()
            }
        } catch (e: IOException) { throw Problem("The recording could not be opened") } catch (e: SecurityException) { throw Problem("FlowVoice may not open this recording") } finally { file.delete() }
    }
}
