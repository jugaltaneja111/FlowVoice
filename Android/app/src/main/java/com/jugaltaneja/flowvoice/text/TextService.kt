package com.jugaltaneja.flowvoice.text

import com.jugaltaneja.flowvoice.BuildConfig
import com.jugaltaneja.flowvoice.data.Cleanup
import com.jugaltaneja.flowvoice.data.Secrets
import com.jugaltaneja.flowvoice.data.Settings
import com.jugaltaneja.flowvoice.speech.Problem
import com.jugaltaneja.flowvoice.speech.Web
import kotlinx.coroutines.delay
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import java.net.URI
import java.net.URISyntaxException

/** Text requests to the service the person chose, for cleanup, meeting summaries and questions. Nothing is sent until they choose one. Follows Windows/CloudText.cs. */
object TextService {
    val openAIModels = listOf("gpt-6-luna", "gpt-6.1-terra")
    val groqModels = listOf("openai/gpt-oss-120b", "openai/gpt-oss-20b", "qwen/qwen3.8-27b")

    fun model(kind: Cleanup, settings: Settings) = when (kind) { Cleanup.Groq -> settings.groqModel; Cleanup.Custom -> settings.customModel.trim(); else -> settings.openAIModel }
    /** Services stop offering old models. Another device may still name one. */
    fun current(model: String) = when (model.trim().lowercase()) {
        "llama-3.3-70b-versatile", "qwen/qwen3-32b", "meta-llama/llama-4-scout-17b-16e-instruct" -> "openai/gpt-oss-120b"
        "llama-3.1-8b-instant" -> "openai/gpt-oss-20b"
        "qwen/qwen3.6-27b" -> "qwen/qwen3.8-27b"
        "gpt-5-mini", "gpt-5-mini-2025-08-07", "gpt-5-nano", "gpt-5-nano-2025-08-07", "gpt-4o-mini", "gpt-4o-mini-2024-07-18" -> "gpt-6-luna"
        else -> model
    }

    /** The part before /chat/completions. Null when it is not an address that is safe to send a key to (CloudEndpointConfig.address). */
    fun address(typed: String): String? {
        var text = typed.trim()
        if (text.isEmpty() || text.any { it.isWhitespace() }) return null
        if ("://" !in text) text = "https://$text"
        val parts = try { URI(text) } catch (e: URISyntaxException) { return null }
        if (!(parts.scheme.equals("https", true) || BuildConfig.SPEECH.isNotEmpty() && text.startsWith("http://10.0.2.2:")) || parts.host.isNullOrEmpty() || parts.rawUserInfo != null) return null
        var url = text.substringBefore('?').substringBefore('#').trimEnd('/')
        for (end in listOf("/chat/completions", "/models")) url = url.removeSuffix(end)
        return url.trimEnd('/')
    }

    /** One place text can go, with everything a request needs. */
    class Service(val name: String, val base: String, val key: String, val model: String, val custom: Boolean)

    /** Null when the person has not finished setting it up. A custom service may need no key. */
    fun service(kind: Cleanup, settings: Settings, secrets: Secrets): Service? = when (kind) {
        Cleanup.Local -> null
        Cleanup.Custom -> address(settings.customUrl)?.takeIf { settings.customModel.isNotBlank() }?.let { Service(URI(it).authority, it, secrets.get(Secrets.Name.Custom), model(kind, settings), true) }
        else -> secrets.get(if (kind == Cleanup.Groq) Secrets.Name.Groq else Secrets.Name.OpenAI).takeIf { it.isNotEmpty() }
            ?.let { Service(kind.title, if (kind == Cleanup.Groq) "https://api.groq.com/openai/v1" else "https://api.openai.com/v1", it, model(kind, settings), false) }
    }

    /** With patience, waits when a free plan allows only so much text a minute. */
    suspend fun send(to: Service, system: String, user: String, seconds: Int = 25, patient: Boolean = false): String {
        val request = JSONObject().put("model", to.model).put("messages", JSONArray()
            .put(JSONObject().put("role", "system").put("content", system))
            .put(JSONObject().put("role", "user").put("content", user)))
        // These models think before answering. A little is enough here.
        if (!to.custom) effort(to.model)?.let { request.put("reasoning_effort", it) }
        val headers = if (to.key.isEmpty()) emptyMap() else mapOf("Authorization" to "Bearer ${to.key}")
        var tries = 0
        while (true) {
            val reply = Web.send(to.name, "${to.base}/chat/completions", headers, "application/json", seconds) { it.write(request.toString().toByteArray()) }
            val wait = reply.retryAfter ?: 20
            if (reply.status == 429 && patient && tries++ < 6 && "insufficient_quota" !in reply.body && wait < 90) { delay((wait + 1) * 1000L); continue }
            if (!reply.ok) throw Problem(problem(to.name, to.model, reply.status, reply.body, to.custom))
            try {
                val choice = JSONObject(reply.body).getJSONArray("choices").getJSONObject(0)
                val message = choice.getJSONObject("message")
                if (!message.isNull("refusal")) throw Problem("${to.name} declined this text")
                if (choice.optString("finish_reason") != "stop") throw Problem("The reply was cut short")
                // Some models put their thinking in the answer.
                return message.getString("content").replace(Regex("^\\s*<think>[\\s\\S]*?</think>\\s*"), "").trim()
            } catch (e: JSONException) { throw Problem("${to.name} sent a reply FlowVoice could not read") }
        }
    }

    /** The models a custom service says it has. Some services put the list one step further down. */
    suspend fun models(settings: Settings, secrets: Secrets): List<String> {
        val base = address(settings.customUrl) ?: throw Problem("Enter an address that starts with https:// first")
        val key = secrets.get(Secrets.Name.Custom)
        val headers = if (key.isEmpty()) emptyMap() else mapOf("Authorization" to "Bearer $key")
        val name = URI(base).authority
        for (url in listOf(base, "$base/v1").distinct()) {
            val reply = Web.send(name, "$url/models", headers, seconds = 20)
            if (!reply.ok) { if (reply.status == 404) continue; throw Problem(problem(name, "models", reply.status, reply.body, true)) }
            try {
                val all = JSONObject(reply.body).getJSONArray("data")
                return List(all.length()) { all.getJSONObject(it).getString("id") }.distinct().sorted().ifEmpty { throw Problem("$name lists no models") }
            } catch (e: JSONException) { continue }
        }
        throw Problem("$name does not say which models it has. Type the name instead")
    }

    suspend fun test(kind: Cleanup, settings: Settings, secrets: Secrets): String {
        val to = service(kind, settings, secrets) ?: return if (kind != Cleanup.Custom) "Enter a ${kind.title} key first." else if (address(settings.customUrl) == null) "Enter an address that starts with https://." else "Enter the name of a model."
        return try { send(to, "Reply with the word OK.", "OK?"); "${to.name} works with ${to.model}." } catch (e: Problem) { e.message + "." }
    }

    private fun effort(model: String) = when {
        model.startsWith("openai/gpt-oss") || model.startsWith("gpt-6") -> "low"
        model.startsWith("qwen/") -> "none"
        else -> null
    }

    internal fun problem(service: String, model: String, status: Int, body: String, custom: Boolean = false): String {
        val error = try { JSONObject(body).opt("error") } catch (e: JSONException) { null }
        val code = (error as? JSONObject)?.optString("code") ?: ""
        // A custom service often explains itself, so its own words are shown.
        val said = if (!custom) "" else ((error as? String) ?: (error as? JSONObject)?.optString("message") ?: "").replace(Regex("\\s+"), " ").trim().take(200)
        return when {
            code == "model_not_found" || code == "model_decommissioned" || status == 404 -> "$service does not offer $model. Choose another model in Settings"
            said.isNotEmpty() && status in listOf(400, 403, 422) -> "$service said: ${said.trimEnd('.')}"
            code == "insufficient_quota" || status == 402 -> "Your $service account has no credit left"
            status == 401 -> "$service refused the key. Check it in Settings"
            status == 403 -> "$service does not allow this key to use $model"
            status == 413 -> "The text is too long for your $service plan"
            status == 429 -> "Your $service limit is used up for now"
            status >= 500 -> "$service is having trouble"
            else -> "$service could not process this. Error $status"
        }
    }
}
