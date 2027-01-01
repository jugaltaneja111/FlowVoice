package com.jugaltaneja.flowvoice.speech

import com.jugaltaneja.flowvoice.data.Settings
import com.jugaltaneja.flowvoice.data.SpokenLanguage
import com.jugaltaneja.flowvoice.text.DictionaryEntry
import org.json.JSONException
import org.json.JSONObject
import java.util.UUID

/** ElevenLabs Scribe. The same request as the iPhone app (ElevenLabsProtocol.swift). */
object ElevenLabs {
    private const val NAME = "ElevenLabs"

    suspend fun transcribe(pcm: ByteArray, key: String, settings: Settings, dictionary: List<DictionaryEntry>): String {
        val edge = "FlowVoiceBoundary" + UUID.randomUUID().toString().replace("-", "")
        val fields = buildList {
            add("model_id" to settings.scribeModel)
            // Otherwise a pause can come back as "[Laughs]".
            add("tag_audio_events" to "false")
            add("no_verbatim" to "true")
            if (settings.language != SpokenLanguage.Auto) add("language_code" to settings.language.code)
            if (settings.keyterms) keyterms(dictionary.flatMap { it.allForms }).forEach { add("keyterms" to it) }
        }
        val reply = Web.send(
            NAME, "https://${settings.region.host}/v1/speech-to-text", mapOf("xi-api-key" to key),
            type = "multipart/form-data; boundary=$edge", seconds = 120,
        ) { out ->
            fun line(text: String) = out.write((text + "\r\n").toByteArray())
            line("--$edge"); line("Content-Disposition: form-data; name=\"file\"; filename=\"dictation.wav\""); line("Content-Type: audio/wav"); line("")
            out.write(Wav.header(pcm.size)); out.write(pcm); line("")
            for ((name, value) in fields) { line("--$edge"); line("Content-Disposition: form-data; name=\"$name\""); line(""); line(value) }
            line("--$edge--")
        }
        if (!reply.ok) throw Problem(problem(reply))
        return try { JSONObject(reply.body).getString("text").trim() } catch (e: JSONException) { throw Problem("$NAME sent a reply FlowVoice could not read") }
    }

    suspend fun test(key: String, settings: Settings): String {
        if (key.isBlank()) return "Enter an ElevenLabs key first."
        return try {
            val reply = Web.send(NAME, "https://${settings.region.host}/v1/user", mapOf("xi-api-key" to key.trim()), seconds = 20)
            when {
                reply.ok -> "Account verified · ${settings.region.title}. Dictate to check speech access."
                "missing_permissions" in reply.body -> "The key works but is restricted. Dictate to check speech access."
                else -> problem(reply) + "."
            }
        } catch (e: Problem) { e.message + "." }
    }

    private fun problem(reply: Reply) = when {
        "quota_exceeded" in reply.body -> "Your ElevenLabs account has no credit left"
        "invalid_api_key" in reply.body || reply.status == 401 -> "ElevenLabs refused the key. Check the key and the region in Settings"
        reply.status == 403 || "missing_permissions" in reply.body -> "This ElevenLabs key may not use speech to text"
        reply.status == 429 -> "ElevenLabs is busy. Try again soon"
        reply.status >= 500 -> "ElevenLabs is having trouble. Try again soon"
        else -> "ElevenLabs could not process this. Error ${reply.status}"
    }

    internal fun keyterms(terms: List<String>): List<String> {
        val result = mutableListOf<String>()
        var total = 0
        for (term in terms.distinct()) {
            val clean = term.replace(Regex("[<>{}\\[\\]\\\\]"), "").trim()
            if (clean.isEmpty() || clean.length > 50 || clean.split(' ').size > 5) continue
            if (result.size >= 100 || total + clean.length > 1000) break
            result += clean
            total += clean.length
        }
        return result
    }
}
