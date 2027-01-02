package com.jugaltaneja.flowvoice.speech

import android.util.Base64
import com.jugaltaneja.flowvoice.data.Settings
import com.jugaltaneja.flowvoice.data.SpokenLanguage
import com.jugaltaneja.flowvoice.text.DictionaryEntry
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.withTimeoutOrNull
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import org.json.JSONException
import org.json.JSONObject
import java.util.concurrent.TimeUnit

/**
 * Sends the sound to ElevenLabs while the person speaks and hands back the words as they come. The same messages as
 * ElevenLabsRealtimeSession in ElevenLabsClient.swift. The recording is kept aside by the caller, so a connection that
 * breaks costs nothing: `finish` then gives null and the whole recording is sent in the usual way.
 */
class LiveWords(key: String, settings: Settings, dictionary: List<DictionaryEntry>, private val onWords: (String) -> Unit) : WebSocketListener() {
    private val answer = CompletableDeferred<String?>()
    private val done = ArrayList<String>()
    private var asked = false
    private val link = client.newWebSocket(Request.Builder().url(address(settings, dictionary)).header("xi-api-key", key).header("User-Agent", "FlowVoice").build(), this)

    fun feed(pcm: ByteArray) { if (!link.send(message(pcm, false))) answer.complete(null) }
    fun cancel() { answer.complete(null); link.cancel() }

    /** Everything that was said, or null when ElevenLabs did not confirm it in time. */
    suspend fun finish(): String? = try {
        synchronized(done) { asked = true }
        if (link.send(message(ByteArray(0), true))) withTimeoutOrNull(4_000) { answer.await() } else null
    } finally { link.cancel() }

    override fun onMessage(webSocket: WebSocket, text: String) {
        val event = try { JSONObject(text) } catch (e: JSONException) { return }
        val said = event.optString("text").trim()
        when (event.optString("message_type")) {
            "partial_transcript" -> if (said.isNotEmpty()) onWords(synchronized(done) { (done + said).joinToString(" ") })
            "committed_transcript", "committed_transcript_with_timestamps" -> {
                val (words, last) = synchronized(done) { if (said.isNotEmpty() && said != done.lastOrNull()) done += said; done.joinToString(" ") to asked }
                if (words.isNotEmpty()) { onWords(words); if (last) answer.complete(words) }
            }
            in errors -> answer.complete(null)
            else -> if (!event.isNull("error")) answer.complete(null)
        }
    }
    override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) { answer.complete(null) }
    override fun onClosing(webSocket: WebSocket, code: Int, reason: String) { answer.complete(null); webSocket.close(1000, null) }

    companion object {
        val models = listOf("scribe_v3_live", "scribe_v2_realtime")
        fun isLive(model: String) = model.lowercase().let { "live" in it || "realtime" in it }
        private val client by lazy { OkHttpClient.Builder().connectTimeout(10, TimeUnit.SECONDS).followRedirects(false).followSslRedirects(false).build() }
        private val errors = setOf("error", "auth_error", "quota_exceeded", "rate_limited", "commit_throttled", "unaccepted_terms", "queue_overflow", "resource_exhausted", "session_time_limit_exceeded", "input_error", "invalid_request", "chunk_size_exceeded", "insufficient_audio_activity", "transcriber_error")

        internal fun address(s: Settings, dictionary: List<DictionaryEntry>): HttpUrl = "${ElevenLabs.base(s)}/v1/speech-to-text/realtime".toHttpUrl().newBuilder().apply {
            addQueryParameter("model_id", s.liveModel)
            addQueryParameter("audio_format", "pcm_16000")
            addQueryParameter("commit_strategy", "manual")
            if (s.fillers) addQueryParameter("no_verbatim", "true")
            if (s.language != SpokenLanguage.Auto) addQueryParameter("language_code", s.language.code)
            if (s.keyterms) ElevenLabs.keyterms(dictionary.flatMap { it.allForms }).forEach { addQueryParameter("keyterms", it) }
        }.build()
        private fun message(pcm: ByteArray, last: Boolean) = JSONObject().put("message_type", "input_audio_chunk").put("audio_base_64", Base64.encodeToString(pcm, Base64.NO_WRAP)).put("commit", last).put("sample_rate", Wav.RATE).toString()
    }
}
