package com.jugaltaneja.flowvoice.sync

import com.jugaltaneja.flowvoice.FlowVoice
import com.jugaltaneja.flowvoice.data.Secrets
import com.jugaltaneja.flowvoice.speech.Problem
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.FlowPreview
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.debounce
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.merge
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.text.DateFormat
import java.util.Date
import java.util.concurrent.atomic.AtomicInteger

private class RestCloud(private val account: Account) : Cloud {
    private val table = "/rest/v1/flowvoice_items"
    private suspend fun rows(query: String): List<CloudRow> {
        val all = JSONArray(account.request("GET", "$table?select=id,body,deleted,rev&$query"))
        return List(all.length()) { all.getJSONObject(it).run { CloudRow(getString("id"), getString("body"), getBoolean("deleted"), getLong("rev")) } }
    }
    override suspend fun vault() = rows("id=eq." + SyncEngine.VAULT).firstOrNull()
    suspend fun key(): String? = rows("id=eq." + SyncEngine.KEY).firstOrNull()?.takeIf { !it.deleted }?.body
    override suspend fun pull(after: Long) = rows("rev=gt.$after&order=rev&limit=100")
    override suspend fun push(changes: List<CloudChange>): Map<String, Long> {
        val items = JSONArray()
        for (change in changes) items.put(JSONObject().put("id", change.id).put("body", change.body).put("deleted", change.deleted).put("base", change.base))
        val saved = JSONArray(account.request("POST", "/rest/v1/rpc/flowvoice_push", JSONObject().put("items", items).toString()))
        return buildMap { for (i in 0 until saved.length()) saved.getJSONObject(i).let { if (!it.isNull("rev")) put(it.getString("id"), it.getLong("rev")) } }
    }
    suspend fun wipe() { account.request("DELETE", "$table?rev=gt.0") }
}

/** Keeps this phone and the person's account the same once they turn it on. Follows AccountSync in AccountSyncPanel.swift. */
class AccountSync(private val app: FlowVoice) {
    data class State(val linked: Boolean, val working: Boolean = false, val noKey: Boolean = false, val missing: Int = 0, val message: String = "")

    private val cloud by lazy { RestCloud(app.account) }
    private val file = File(app.noBackupFilesDir, "sync.dat")
    private val now = MutableStateFlow(State(file.exists()))
    val state: StateFlow<State> = now
    private var engine: SyncEngine? = null
    private var side: PhoneSide? = null
    private val editors = AtomicInteger()

    /** Keeps synced changes away while a screen that edits one item is open. */
    fun hold() { editors.incrementAndGet() }
    fun release() { editors.decrementAndGet() }

    @OptIn(FlowPreview::class)
    fun watch() { app.scope.launch { merge(app.library.changes.drop(1), app.settings.flow.drop(1), app.secrets.changes.drop(1)).debounce(4000).collect { quietly() } } }

    private fun cipher(code: String): SyncCipher = SyncCipher.of(code, app.account.person.value?.id ?: throw Problem("Sign in again to sync")) ?: throw Problem("The account holds a key FlowVoice could not read")
    private val code: String? get() = app.secrets.get(Secrets.Name.AccountCode).ifEmpty { null }
    private fun opens(code: String, vault: CloudRow) = runCatching { cipher(code).open(vault.id, vault.body) }.isSuccess

    private fun link(code: String, vault: Long) {
        app.secrets.put(Secrets.Name.AccountCode, code)
        PhoneSide.store(SyncState(vault), file, cipher(code))
        engine = null
        now.update { it.copy(linked = true, noKey = false, missing = 0) }
    }
    private fun forget() {
        file.delete()
        app.secrets.put(Secrets.Name.AccountCode, "")
        engine = null
        now.update { it.copy(linked = false, missing = 0) }
    }
    private fun say(text: String) = now.update { it.copy(message = text) }

    private suspend fun exchange(quiet: Boolean = false, allowManyDeletions: Boolean = false) {
        val running = engine ?: run {
            val cipher = cipher(code ?: throw Problem("Turn sync off and on again on this phone"))
            val mine = PhoneSide(app.library, app.settings, app.secrets, cipher, file) { editors.get() > 0 }
            side = mine
            SyncEngine(cloud, mine, cipher, PhoneSide.load(file, cipher)).also { engine = it }
        }
        // Accounts started by early iPhone versions do not hold their key yet.
        val marks = app.getSharedPreferences("account", 0)
        val code = code
        if (!marks.getBoolean("keyShared", false) && code != null) {
            val vault = cloud.vault()
            if (vault != null && opens(code, vault) && cloud.key() == null) cloud.push(listOf(CloudChange(SyncEngine.KEY, code, false, 0)))
            marks.edit().putBoolean("keyShared", true).apply()
        }
        side?.patience = if (quiet) 5_000 else 40_000
        if (running.run(allowManyDeletions)) app.library.showAll()
        now.update { it.copy(missing = 0, message = "Up to date · " + DateFormat.getTimeInstance(DateFormat.SHORT).format(Date())) }
    }

    private suspend fun perform(start: String, quiet: Boolean = false, work: suspend () -> Unit) {
        if (now.value.working || app.account.person.value == null) return
        now.update { it.copy(working = true, message = if (quiet) it.message else start) }
        var again = false
        try { withContext(Dispatchers.IO) { work() } }
        catch (e: CancellationException) { engine = null; throw e }
        catch (e: SyncProblem) {
            engine = null
            when (e) {
                is SyncProblem.Reset -> {
                    forget()
                    again = !e.empty
                    say(if (e.empty) "The account copy was deleted on another device. Data on this phone is unchanged. Turn on sync to start again." else "Sync was restarted on another device. Connecting again…")
                }
                is SyncProblem.ManyDeletions -> now.update { it.copy(missing = e.count, message = "${e.count} items are missing on this phone. Choose what to do before sync continues.") }
                is SyncProblem.Waiting -> say("Close the open note or word to finish syncing.")
                else -> say("Something is still being prepared. FlowVoice will try again.")
            }
        } catch (e: Exception) {
            // Whatever went wrong, nothing half-done was kept (SyncEngine.run), so the next try starts from what was agreed.
            engine = null
            val why = if (e is Problem) " ${e.message}." else ""
            say(when {
                app.account.person.value == null -> "Session ended. Sign in again to sync."
                now.value.linked -> "Sync could not finish. Your data is safe on this phone and FlowVoice will try again.$why"
                else -> "Sync is not on yet.$why Then choose Turn on sync."
            })
        } finally { now.update { it.copy(working = false) } }
        if (again) connect(create = false)
    }

    /** Syncs without interrupting: when the app opens, every minute while it is open and after edits. */
    suspend fun quietly() { if (now.value.linked && now.value.missing == 0 && !app.recorder.busy && app.transcripts.now.value == null) perform("", quiet = true) { exchange(quiet = true) } }
    suspend fun now() = perform("Syncing…") { exchange() }
    fun afterSignIn() { app.scope.launch { if (now.value.linked) now() else connect(create = false) } }

    /** The first device makes the account key. Later devices read it after signing in. */
    suspend fun connect(create: Boolean) = perform("Checking your account…") {
        repeat(2) {
            val vault = cloud.vault()
            if (vault != null) {
                val key = code?.takeIf { opens(it, vault) } ?: cloud.key()
                if (key == null) {
                    now.update { it.copy(noKey = true, message = "Your account was set up by an earlier version. Update FlowVoice on the device that already syncs, open it once, then choose Try again here.") }
                    return@perform
                }
                if (!opens(key, vault)) throw Problem("The account holds a key FlowVoice could not read")
                link(key, vault.rev)
                exchange()
                return@perform
            }
            now.update { it.copy(noKey = false) }
            if (!create) { say(""); return@perform }
            val key = AccountCode.make()
            // Saved together, so an account never has data without its key. If another device was first, its key is used.
            cloud.push(listOf(CloudChange(SyncEngine.VAULT, cipher(key).seal(SyncEngine.VAULT, mapOf("check" to "flowvoice")), false, 0), CloudChange(SyncEngine.KEY, key, false, 0)))
        }
    }
    suspend fun bringBack() = perform("Restoring…") {
        if (engine == null) try { exchange() } catch (e: SyncProblem.ManyDeletions) { }
        engine?.restoreMissing()
        exchange()
    }
    suspend fun deleteEverywhere() = perform("Syncing…") { exchange(allowManyDeletions = true) }
    fun stop() { if (!now.value.working) { forget(); say("Sync is off on this phone. Your data stays here and in your account.") } }
    suspend fun wipe() = perform("Deleting…") {
        cloud.wipe()
        forget()
        now.update { it.copy(noKey = false, message = "Your account copy is deleted. Data on this phone is unchanged.") }
    }
}
