package com.jugaltaneja.flowvoice.text

import com.jugaltaneja.flowvoice.data.Cleanup
import com.jugaltaneja.flowvoice.data.Settings
import com.jugaltaneja.flowvoice.speech.Problem
import com.jugaltaneja.flowvoice.speech.Web
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

/** Text requests to OpenAI or Groq, used for cleanup only when the person turned it on. Follows Windows/CloudText.cs. */
object TextService {
    val openAIModels = listOf("gpt-6-luna", "gpt-6.1-terra")
    val groqModels = listOf("openai/gpt-oss-120b", "openai/gpt-oss-20b", "qwen/qwen3.8-27b")

    fun model(settings: Settings) = if (settings.cleanup == Cleanup.Groq) settings.groqModel else settings.openAIModel

    suspend fun send(service: Cleanup, model: String, key: String, system: String, user: String): String {
        val base = if (service == Cleanup.Groq) "https://api.groq.com/openai/v1" else "https://api.openai.com/v1"
        val request = JSONObject().put("model", model).put("messages", JSONArray()
            .put(JSONObject().put("role", "system").put("content", system))
            .put(JSONObject().put("role", "user").put("content", user)))
        // These models think before answering. A little is enough here.
        effort(model)?.let { request.put("reasoning_effort", it) }
        val reply = Web.send(service.title, "$base/chat/completions", mapOf("Authorization" to "Bearer $key"), "application/json", 25) { it.write(request.toString().toByteArray()) }
        if (!reply.ok) throw Problem(problem(service.title, model, reply.status, reply.body))
        try {
            val choice = JSONObject(reply.body).getJSONArray("choices").getJSONObject(0)
            val message = choice.getJSONObject("message")
            if (!message.isNull("refusal")) throw Problem("${service.title} declined this text")
            if (choice.optString("finish_reason") != "stop") throw Problem("The reply was cut short")
            // Some models put their thinking in the answer.
            return message.getString("content").replace(Regex("^\\s*<think>[\\s\\S]*?</think>\\s*"), "").trim()
        } catch (e: JSONException) { throw Problem("${service.title} sent a reply FlowVoice could not read") }
    }

    suspend fun test(service: Cleanup, model: String, key: String): String {
        if (key.isBlank()) return "Enter a ${service.title} key first."
        return try { send(service, model, key.trim(), "Reply with the word OK.", "OK?"); "${service.title} works with $model." }
        catch (e: Problem) { e.message + "." }
    }

    private fun effort(model: String) = when {
        model.startsWith("openai/gpt-oss") || model.startsWith("gpt-6") -> "low"
        model.startsWith("qwen/") -> "none"
        else -> null
    }

    internal fun problem(service: String, model: String, status: Int, body: String): String {
        val code = try { JSONObject(body).optJSONObject("error")?.optString("code") ?: "" } catch (e: JSONException) { "" }
        return when {
            code == "model_not_found" || code == "model_decommissioned" || status == 404 -> "$service does not offer $model. Choose another model in Settings"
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
