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
open class Problem(message: String) : Exception(message)
/** The connection itself failed, which often passes within seconds. */
class Unreached(service: String) : Problem("Could not reach $service. Check your internet connection")

class Reply(val status: Int, val body: String, val retryAfter: Int? = null) { val ok: Boolean get() = status in 200..299 }

/** Small requests to the services the person chose. Redirects are refused, so a key never goes to another address. */
object Web {
    @OptIn(InternalCoroutinesApi::class)
    suspend fun send(
        service: String, url: String, headers: Map<String, String>, type: String? = null, seconds: Int = 30, method: String? = null, limit: Int = 8_000_000, body: ((OutputStream) -> Unit)? = null,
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
                link.requestMethod = method ?: if (body != null) "POST" else "GET"
                if (body != null) {
                    link.doOutput = true
                    link.setRequestProperty("Content-Type", type)
                    link.setChunkedStreamingMode(0)
                    link.outputStream.use(body)
                }
                val status = link.responseCode
                val stream = if (status in 200..299) link.inputStream else link.errorStream
                Reply(status, stream?.use { String(readAll(it, limit)) } ?: "", link.getHeaderField("Retry-After")?.toIntOrNull())
            }
        } catch (e: SocketTimeoutException) {
            throw Problem("$service took too long to answer")
        } catch (e: IOException) {
            throw Unreached(service)
        } finally {
            watch?.dispose()
            link.disconnect()
        }
    }

    private fun readAll(from: InputStream, limit: Int): ByteArray {
        val out = ByteArrayOutputStream()
        val piece = ByteArray(16_384)
        while (true) {
            val n = from.read(piece)
            if (n < 0) return out.toByteArray()
            if (out.size() + n > limit) throw IOException("The reply is too long")
            out.write(piece, 0, n)
        }
    }
}
