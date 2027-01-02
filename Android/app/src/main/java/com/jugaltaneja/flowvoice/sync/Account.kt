package com.jugaltaneja.flowvoice.sync

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import com.jugaltaneja.flowvoice.BuildConfig
import com.jugaltaneja.flowvoice.FlowVoice
import com.jugaltaneja.flowvoice.data.Secrets
import com.jugaltaneja.flowvoice.speech.Problem
import com.jugaltaneja.flowvoice.speech.Reply
import com.jugaltaneja.flowvoice.speech.Unreached
import com.jugaltaneja.flowvoice.speech.Web
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.json.JSONException
import org.json.JSONObject
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Base64

/**
 * Sign-in with Google, in the person's own browser. The same account, address and steps as the iPhone app (DevicePilot.swift).
 * The code that comes back works only together with a secret made here (PKCE), so another app that catches it can do nothing with it.
 */
class Account(private val app: FlowVoice) {
    data class Person(val id: String, val email: String, val name: String?)
    private class Session(val access: String, val refresh: String, val expires: Long, val person: Person)

    private val file = app.getSharedPreferences("account", Context.MODE_PRIVATE)
    private val who = MutableStateFlow<Person?>(null)
    private val says = MutableStateFlow("")
    private val busy = MutableStateFlow(false)
    val person: StateFlow<Person?> = who
    val message: StateFlow<String> = says
    val working: StateFlow<Boolean> = busy
    private val turn = Mutex()
    @Volatile private var session: Session? = null

    init {
        session = app.secrets.get(Secrets.Name.Session).takeIf { it.isNotEmpty() }?.let { runCatching { JSONObject(it) }.getOrNull() }?.let { read(it, it.optLong("expires")) }?.takeIf { it.person.id == owner }
        who.value = session?.person
    }
    /** The first account used is linked to this phone, so two people's data never mix. */
    private val owner: String? get() = file.getString("owner", null)

    fun signIn(from: Context) {
        val verifier = encode(ByteArray(32).also(SecureRandom()::nextBytes))
        app.secrets.put(Secrets.Name.Verifier, verifier)
        val link = Uri.parse(BuildConfig.CLOUD + "/auth/v1/authorize").buildUpon()
            .appendQueryParameter("provider", "google").appendQueryParameter("redirect_to", CALLBACK)
            .appendQueryParameter("code_challenge", encode(MessageDigest.getInstance("SHA-256").digest(verifier.toByteArray()))).appendQueryParameter("code_challenge_method", "s256").build()
        // A browser that knows this extra opens the page on top of FlowVoice, and it goes away by itself afterwards. Others ignore it.
        val page = Intent(Intent.ACTION_VIEW, link).addCategory(Intent.CATEGORY_BROWSABLE).putExtras(Bundle().apply { putBinder("android.support.customtabs.extra.SESSION", null) })
        says.value = try { from.startActivity(page); "Finish signing in in your browser." } catch (e: ActivityNotFoundException) { "There is no browser to sign in with." }
    }

    /** The browser came back to flowvoice://auth/callback. Another app could open that address too, so it counts only after signIn. */
    fun finish(link: Uri) {
        if (link.scheme != "flowvoice" || link.host != "auth" || link.path != "/callback" || busy.value) return
        val verifier = app.secrets.get(Secrets.Name.Verifier)
        if (verifier.isEmpty()) return
        app.secrets.put(Secrets.Name.Verifier, "")
        val code = link.getQueryParameter("code")
        if (code.isNullOrEmpty()) { says.value = "Sign-in cancelled or unavailable."; return }
        busy.value = true
        app.scope.launch {
            try {
                val reply = post("/auth/v1/token?grant_type=pkce", JSONObject().put("auth_code", code).put("code_verifier", verifier))
                val next = if (reply.ok) runCatching { JSONObject(reply.body) }.getOrNull()?.let { read(it) } else null
                when {
                    next == null -> says.value = "Sign-in failed. Try again."
                    owner != null && owner != next.person.id -> says.value = "Use the Google account linked to this phone."
                    else -> { keep(next); says.value = ""; app.sync.afterSignIn() }
                }
            } catch (e: Problem) { says.value = e.message + "." } finally { busy.value = false }
        }
    }

    fun signOut() {
        val old = session
        session = null; who.value = null
        app.secrets.put(Secrets.Name.Session, "")
        says.value = "Signed out on this phone."
        if (old != null) app.scope.launch { try { Web.send(NAME, BuildConfig.CLOUD + "/auth/v1/logout?scope=local", headers(old.access), "application/json") { } } catch (e: Problem) { } }
    }

    /** A database request for the signed-in account. Renews the session when it is about to end. */
    suspend fun request(method: String, path: String, body: String? = null): String {
        val now = turn.withLock {
            val now = session ?: throw Problem("Session ended. Sign in again to sync")
            if (now.expires - System.currentTimeMillis() > 90_000) now
            else {
                val reply = post("/auth/v1/token?grant_type=refresh_token", JSONObject().put("refresh_token", now.refresh))
                if (reply.status in listOf(400, 401, 403)) { signOut(); throw Problem("Session ended. Sign in again to sync") }
                val next = if (reply.ok) runCatching { JSONObject(reply.body) }.getOrNull()?.let { read(it) } else null
                if (next == null || next.person.id != now.person.id) throw Problem("Your account could not be reached")
                if (session == null) throw Problem("Session ended. Sign in again to sync")
                next.also(::keep)
            }
        }
        suspend fun ask() = Web.send(NAME, BuildConfig.CLOUD + path, headers(now.access), "application/json", seconds = 60, method = method, limit = 250_000_000, body = body?.let { text -> { it.write(text.toByteArray()) } })
        // Phones often lose the connection for a moment when they come back from another app. Only reading is safe to repeat.
        val reply = try { ask() } catch (e: Unreached) { if (method != "GET") throw e; delay(2000); ask() }
        if (reply.status == 401) session?.let { session = Session(it.access, it.refresh, 0, it.person) }
        if (!reply.ok) throw Problem("Your account could not be reached. Error ${reply.status}")
        return reply.body
    }

    private suspend fun post(path: String, body: JSONObject): Reply = Web.send(NAME, BuildConfig.CLOUD + path, headers(null), "application/json") { it.write(body.toString().toByteArray()) }
    private fun headers(token: String?) = mapOf("apikey" to PUBLIC_KEY) + if (token == null) emptyMap() else mapOf("Authorization" to "Bearer $token")

    private fun keep(next: Session) {
        val user = JSONObject().put("id", next.person.id).put("email", next.person.email).put("user_metadata", JSONObject().put("name", next.person.name))
        app.secrets.put(Secrets.Name.Session, JSONObject().put("access_token", next.access).put("refresh_token", next.refresh).put("expires", next.expires).put("user", user).toString())
        file.edit().putString("owner", next.person.id).apply()
        session = next
        who.value = next.person
    }
    private fun read(from: JSONObject, expires: Long? = null): Session? = try {
        val user = from.getJSONObject("user")
        val about = user.optJSONObject("user_metadata")
        fun words(box: JSONObject, name: String) = (box.opt(name) as? String).orEmpty()
        val name = about?.let { words(it, "full_name").ifEmpty { words(it, "name") } }?.ifEmpty { null }
        Session(words(from, "access_token"), words(from, "refresh_token"), expires ?: (System.currentTimeMillis() + from.getLong("expires_in") * 1000), Person(words(user, "id").lowercase(), words(user, "email"), name))
            .takeIf { it.access.isNotEmpty() && it.refresh.isNotEmpty() && it.person.id.isNotEmpty() && it.person.email.isNotEmpty() }
    } catch (e: JSONException) { null }
    private fun encode(bytes: ByteArray) = Base64.getUrlEncoder().withoutPadding().encodeToString(bytes)

    private companion object {
        const val NAME = "your account"
        const val CALLBACK = "flowvoice://auth/callback"
        /** Meant to be public. Every row is open only to the account it belongs to. */
        const val PUBLIC_KEY = "sb_publishable_O69IfE9whv4Nn0lsd8oHNA_0fzKXvZ6"
    }
}
