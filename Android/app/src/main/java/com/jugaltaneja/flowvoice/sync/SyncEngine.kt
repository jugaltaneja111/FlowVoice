package com.jugaltaneja.flowvoice.sync

// Account sync. The same design as AccountSync.swift on iPhone and SyncEngine.cs on Windows, which share the account.
// Items are flat text fields. Each device remembers what it last agreed with the account, so it can tell its own edits
// from edits made elsewhere.

typealias Fields = Map<String, String>

class CloudRow(val id: String, val body: String, val deleted: Boolean, val rev: Long)
class CloudChange(val id: String, val body: String, val deleted: Boolean, val base: Long)

interface Sealing {
    fun seal(id: String, fields: Fields): String
    fun open(id: String, body: String): Fields
}

interface Cloud {
    suspend fun vault(): CloudRow?
    suspend fun pull(after: Long): List<CloudRow>
    /** The new version of each saved item. Items another device changed first are left out. */
    suspend fun push(changes: List<CloudChange>): Map<String, Long>
}

interface Side {
    val kinds: String
    fun handles(id: String): Boolean
    /** `agreed` is what the account holds for an item, or null when it has none. */
    fun read(agreed: (String) -> Fields?): Map<String, Fields>
    /** Null fields remove the item. */
    fun apply(id: String, fields: Fields?)
    /** The account's version wins. Keeps this device's text somewhere the person can find it. */
    fun keepCopy(id: String, fields: Fields)
    /** Saves everything done inside, or nothing. */
    fun commit(changes: () -> Unit)
    fun save(state: SyncState)
    /** Returns when no screen is open that would overwrite what sync brings in. */
    suspend fun ready()
}

/** `fields` is null after a deletion. `unsupported` is stored for the account but not shown on this device. */
data class Seen(val rev: Long, val fields: Fields?, val unsupported: Boolean = false)
data class SyncState(val vault: Long, var cursor: Long = 0, var kinds: String = "", val items: MutableMap<String, Seen> = mutableMapOf())

sealed class SyncProblem(message: String) : Exception(message) {
    /** Sync was reset from another device. `empty` when nothing replaced it yet. */
    class Reset(val empty: Boolean) : SyncProblem("The synced data was deleted or replaced from another device")
    class ManyDeletions(val count: Int) : SyncProblem("$count synced items are missing on this phone")
    class Busy : SyncProblem("Other changes kept arriving. Sync will try again")
    /** The account sent the same page again. */
    class Stuck : SyncProblem("The account sent a page FlowVoice could not use. Sync will try again")
    class Waiting : SyncProblem("Sync waits until you finish editing")
}

class SyncEngine(private val cloud: Cloud, private val side: Side, private val cipher: Sealing, private var state: SyncState) {
    private fun changed(local: Fields?, seen: Seen?): Boolean {
        val agreed = seen?.fields ?: return local != null
        if (local == null) return !seen.unsupported
        return local.any { (name, value) -> value != (agreed[name] ?: "") }
    }
    private fun matches(local: Fields, remote: Fields) = local.all { (name, value) -> remote[name] == null || remote[name] == value }
    private fun read() = side.read { state.items[it]?.fields }

    /** Returns true when something on this device changed. */
    suspend fun run(allowManyDeletions: Boolean = false): Boolean {
        val vault = cloud.vault()
        if (vault == null || vault.rev != state.vault) throw SyncProblem.Reset(vault == null)
        var changedHere = false
        repeat(6) {
            if (state.kinds != side.kinds) state.cursor = 0
            // An item can change while its page is being read, so keep only its newest version.
            val newest = HashMap<String, CloudRow>()
            var after = state.cursor
            while (true) {
                val page = cloud.pull(after)
                val last = page.lastOrNull() ?: break
                if (last.rev <= after) throw SyncProblem.Stuck()
                for (row in page) newest[row.id] = row
                after = last.rev
            }
            val incoming = newest.values.sortedBy { it.rev }.filter { row ->
                val seen = state.items[row.id]
                row.id != VAULT && side.handles(row.id) && !(seen != null && seen.rev >= row.rev && !seen.unsupported)
            }.map { it to if (it.deleted) null else cipher.open(it.id, it.body) }
            if (incoming.isNotEmpty()) side.ready()
            // Everything below happens in one piece, so the person cannot edit in between.
            var local: Map<String, Fields> = emptyMap()
            val kinds = side.kinds
            val before = state.copy(items = HashMap(state.items))
            try {
                side.commit {
                    local = read()
                    for ((row, fields) in incoming) {
                        val mine = local[row.id]
                        val edited = changed(mine, state.items[row.id])
                        if (fields != null) {
                            if (mine == null || !matches(mine, fields)) {
                                if (mine != null && edited) side.keepCopy(row.id, mine)
                                side.apply(row.id, fields)
                                changedHere = true
                            }
                        } else if (mine != null && !edited) {
                            side.apply(row.id, null)
                            changedHere = true
                        }
                        state.items[row.id] = Seen(row.rev, fields)
                    }
                    if (incoming.isNotEmpty()) {
                        // What this device now holds, plus fields only other devices use, is what was agreed.
                        local = read()
                        for ((row, fields) in incoming) if (fields != null) {
                            val mine = local[row.id]
                            state.items[row.id] = Seen(row.rev, if (mine == null) fields else fields + mine, unsupported = mine == null)
                        }
                    }
                }
            } catch (e: Throwable) {
                // Nothing was saved on this device, so nothing was agreed.
                state = before
                throw e
            }
            if (incoming.isNotEmpty() || state.cursor != after || state.kinds != kinds) {
                state.cursor = after
                state.kinds = kinds
                side.save(state)
            }

            val changes = local.filter { (id, mine) -> side.handles(id) && changed(mine, state.items[id]) }
                .map { (id, mine) -> Change(id, (state.items[id]?.fields ?: emptyMap()) + mine, state.items[id]?.rev ?: 0) }.toMutableList()
            val known = state.items.filter { it.value.fields != null }
            val gone = known.filter { (id, seen) -> local[id] == null && side.handles(id) && changed(null, seen) }
            if (gone.size > 10 && gone.size * 2 > known.size && !allowManyDeletions) throw SyncProblem.ManyDeletions(gone.size)
            gone.mapTo(changes) { Change(it.key, null, it.value.rev) }
            var conflict = false
            var at = 0
            while (at < changes.size) {
                val batch = mutableListOf<CloudChange>()
                val sent = mutableListOf<Change>()
                var size = 0
                while (at < changes.size && batch.size < 100 && (batch.isEmpty() || size < 400_000)) {
                    val change = changes[at++]
                    val body = change.fields?.let { cipher.seal(change.id, it) } ?: ""
                    // Too large for the account. It stays on this device.
                    if (body.length > 1_900_000) continue
                    size += body.length
                    batch += CloudChange(change.id, body, change.fields == null, change.base)
                    sent += change
                }
                if (batch.isEmpty()) continue
                val saved = cloud.push(batch)
                for (item in sent) { val rev = saved[item.id]; if (rev != null) state.items[item.id] = Seen(rev, item.fields) else conflict = true }
                side.save(state)
            }
            if (!conflict) return changedHere
            // Another device got there first. Read everything again, then retry.
            state.cursor = 0
        }
        throw SyncProblem.Busy()
    }

    /** Brings back items missing from this device instead of deleting them everywhere. */
    fun restoreMissing() {
        val local = read()
        state.items.entries.removeAll { (id, seen) -> seen.fields != null && local[id] == null }
        state.cursor = 0
        side.save(state)
    }

    private class Change(val id: String, val fields: Fields?, val base: Long)
    companion object { const val VAULT = "vault/check"; const val KEY = "vault/key" }
}
