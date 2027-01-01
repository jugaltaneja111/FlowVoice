package com.jugaltaneja.flowvoice.speech

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.InternalCoroutinesApi
import kotlinx.coroutines.Job
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.runInterruptible
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.net.HttpURLConnection
import java.net.SocketTimeoutException
import java.net.URI

/** A reason that can be shown to the person as it is. */
class Problem(message: String) : Exception(message)

class Reply(val status: Int, val body: String) { val ok: Boolean get() = status in 200..299 }

/** Small requests to the services the person chose. Redirects are refused, so a key never goes to another address. */
object Web {
    @OptIn(InternalCoroutinesApi::class)
    suspend fun send(
        service: String, url: String, headers: Map<String, String>, type: String? = null, seconds: Int = 30, body: ((OutputStream) -> Unit)? = null,
    ): Reply {
        val link = URI(url).toURL().openConnection() as HttpURLConnection
        // A blocking socket ignores interruption, so cancelling closes the connection.
        val watch = currentCoroutineContext()[Job]?.invokeOnCompletion(onCancelling = true) { if (it != null) link.disconnect() }
        try {
            return runInterruptible(Dispatchers.IO) {
                link.instanceFollowRedirects = false
                link.connectTimeout = 15_000
                link.readTimeout = seconds * 1000
                headers.forEach(link::setRequestProperty)
                link.setRequestProperty("User-Agent", "FlowVoice")
                if (body != null) {
                    link.requestMethod = "POST"
                    link.doOutput = true
                    link.setRequestProperty("Content-Type", type)
                    link.setChunkedStreamingMode(0)
                    link.outputStream.use(body)
                }
                val status = link.responseCode
                val stream = if (status in 200..299) link.inputStream else link.errorStream
                Reply(status, stream?.use { String(readAll(it)) } ?: "")
            }
        } catch (e: SocketTimeoutException) {
            throw Problem("$service took too long to answer")
        } catch (e: IOException) {
            throw Problem("Could not reach $service. Check your internet connection")
        } finally {
            watch?.dispose()
            link.disconnect()
        }
    }

    private const val LIMIT = 8_000_000

    private fun readAll(from: InputStream): ByteArray {
        val out = ByteArrayOutputStream()
        val piece = ByteArray(16_384)
        while (true) {
            val n = from.read(piece)
            if (n < 0) return out.toByteArray()
            if (out.size() + n > LIMIT) throw IOException("The reply is too long")
            out.write(piece, 0, n)
        }
    }
}
