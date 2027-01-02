package com.jugaltaneja.flowvoice.speech

import com.jugaltaneja.flowvoice.BuildConfig
import com.jugaltaneja.flowvoice.data.Settings
import com.jugaltaneja.flowvoice.data.SpokenLanguage
import com.jugaltaneja.flowvoice.text.DictionaryEntry
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import java.io.File
import java.io.OutputStream
import java.util.UUID

/** ElevenLabs Scribe. The same request as the iPhone app (ElevenLabsProtocol.swift). */
object ElevenLabs {
    private const val NAME = "ElevenLabs"
    val models = listOf("scribe_v3", "scribe_v2", "scribe_v2_medical")

    /** The emulator checks use a stand-in on their own computer. */
    fun base(settings: Settings) = BuildConfig.SPEECH.ifEmpty { "https://${settings.region.host}" }

    /** The speech models this key may use. */
    suspend fun listed(key: String, settings: Settings): List<String> {
        if (key.isBlank()) throw Problem("Enter an ElevenLabs key first")
        val reply = Web.send(NAME, "${base(settings)}/v1/models", mapOf("xi-api-key" to key.trim()), seconds = 20)
        if (!reply.ok) throw Problem(if ("missing_permissions" in reply.body) "This key may not list models. You can type a model's name" else problem(reply))
        return try { JSONArray(reply.body).let { all -> List(all.length()) { all.getJSONObject(it).getString("model_id") } }.filter { "scribe" in it.lowercase() }.distinct() }
        catch (e: JSONException) { throw Problem("$NAME sent a reply FlowVoice could not read") }
    }

    suspend fun transcribe(pcm: ByteArray, key: String, settings: Settings, dictionary: List<DictionaryEntry>): String {
        val reply = ask(key, settings, dictionary, "dictation.wav", "audio/wav", seconds = 120) { it.write(Wav.header(pcm.size)); it.write(pcm) }
        return read(reply) { it.getString("text").trim() }
    }

    /** One stretch of speech by one person. Times are in seconds. */
    class Said(val speaker: String?, val text: String, val start: Double, val end: Double)

    /** A whole meeting, sent from its file so that it never sits in memory. ElevenLabs answers only when it has heard everything. */
    suspend fun meeting(file: File, key: String, settings: Settings, dictionary: List<DictionaryEntry>): List<Said> {
        val more = listOf("timestamps_granularity" to "word", "diarize" to settings.speakers.toString())
        val reply = ask(key, settings, dictionary, "meeting." + file.extension, "application/octet-stream", more, seconds = 3600) { out -> file.inputStream().use { it.copyTo(out, 65_536) } }
        return read(reply, ::split)
    }

    private suspend fun ask(key: String, settings: Settings, dictionary: List<DictionaryEntry>, name: String, type: String, more: List<Pair<String, String>> = emptyList(), seconds: Int, sound: (OutputStream) -> Unit): Reply {
        val edge = "FlowVoiceBoundary" + UUID.randomUUID().toString().replace("-", "")
        val fields = buildList {
            add("model_id" to settings.scribeModel)
            // Otherwise a pause can come back as "[Laughs]".
            add("tag_audio_events" to "false")
            add("no_verbatim" to settings.fillers.toString())
            if (settings.language != SpokenLanguage.Auto) add("language_code" to settings.language.code)
            if (settings.keyterms) keyterms(dictionary.flatMap { it.allForms }).forEach { add("keyterms" to it) }
            addAll(more)
        }
        val reply = Web.send(NAME, "${base(settings)}/v1/speech-to-text", mapOf("xi-api-key" to key), type = "multipart/form-data; boundary=$edge", seconds = seconds, limit = 64_000_000) { out ->
            fun line(text: String) = out.write((text + "\r\n").toByteArray())
            line("--$edge"); line("Content-Disposition: form-data; name=\"file\"; filename=\"$name\""); line("Content-Type: $type"); line("")
            sound(out); line("")
            for ((field, value) in fields) { line("--$edge"); line("Content-Disposition: form-data; name=\"$field\""); line(""); line(value) }
            line("--$edge--")
        }
        if (!reply.ok) throw Problem(problem(reply))
        return reply
    }
    private fun <T> read(reply: Reply, take: (JSONObject) -> T): T = try { take(JSONObject(reply.body)) } catch (e: JSONException) { throw Problem("$NAME sent a reply FlowVoice could not read") }

    /** Puts the words together by speaker (ElevenLabsProtocol.diarizedSegments), and starts a new piece at a sentence end after half a minute so that long talks stay easy to find one's way in. */
    internal fun split(reply: JSONObject): List<Said> {
        val words = reply.optJSONArray("words")
        if (words == null || words.length() == 0) return listOfNotNull(reply.getString("text").trim().takeIf { it.isNotEmpty() }?.let { Said(null, it, 0.0, 0.0) })
        val result = mutableListOf<Said>()
        val text = StringBuilder()
        var speaker: String? = null
        var start = 0.0
        var end = 0.0
        fun flush() { val words = text.toString().trim(); if (words.isNotEmpty()) result += Said(speaker, words, start, end); text.clear() }
        for (i in 0 until words.length()) {
            val word = words.getJSONObject(i)
            val said = word.getString("text")
            if (word.optString("type") == "spacing") { text.append(said); continue }
            val who = if (word.isNull("speaker_id")) null else word.getString("speaker_id")
            val from = word.optDouble("start", end)
            if (text.isNotBlank() && (who != null && speaker != null && who != speaker || end - start > 30 && text.trimEnd().last() in ".?!।")) flush()
            if (text.isBlank()) { text.clear(); speaker = who; start = from } else if (speaker == null) speaker = who
            text.append(said)
            end = word.optDouble("end", from)
        }
        flush()
        return result
    }

    suspend fun test(key: String, settings: Settings): String {
        if (key.isBlank()) return "Enter an ElevenLabs key first."
        return try {
            val reply = Web.send(NAME, "${base(settings)}/v1/user", mapOf("xi-api-key" to key.trim()), seconds = 20)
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
