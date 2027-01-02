package com.jugaltaneja.flowvoice

import com.jugaltaneja.flowvoice.sync.AccountCode
import com.jugaltaneja.flowvoice.sync.Cloud
import com.jugaltaneja.flowvoice.sync.CloudChange
import com.jugaltaneja.flowvoice.sync.CloudRow
import com.jugaltaneja.flowvoice.sync.Fields
import com.jugaltaneja.flowvoice.sync.Sealing
import com.jugaltaneja.flowvoice.sync.Side
import com.jugaltaneja.flowvoice.sync.SyncCipher
import com.jugaltaneja.flowvoice.sync.SyncEngine
import com.jugaltaneja.flowvoice.sync.SyncProblem
import com.jugaltaneja.flowvoice.sync.SyncState
import kotlin.random.Random

/** An account server in memory, with the rules of supabase/migrations. Pages are small so that paging is tested too. */
internal class TestCloud : Cloud {
    val rows = HashMap<String, CloudRow>()
    private var rev = 0L
    var pause: (suspend () -> Unit)? = null
    var pushes = 0
    var repeats = false
    override suspend fun vault() = rows[SyncEngine.VAULT]
    override suspend fun pull(after: Long): List<CloudRow> { pause?.invoke(); return rows.values.filter { repeats || it.rev > after }.sortedBy { it.rev }.take(7) }
    override suspend fun push(changes: List<CloudChange>): Map<String, Long> {
        pause?.invoke()
        pushes++
        return changes.filter { (rows[it.id]?.rev ?: 0) == it.base }.associate { rows[it.id] = CloudRow(it.id, it.body, it.deleted, ++rev); it.id to rev }
    }
}

/** The tests of AccountSyncTests.swift for the Kotlin engine and cipher. Needs nothing from Android. */
internal object EngineChecks {
    private object Plain : Sealing {
        override fun seal(id: String, fields: Fields) = fields.entries.joinToString("\u0001") { it.key + "\u0002" + it.value }
        override fun open(id: String, body: String) = if (body.isEmpty()) emptyMap() else body.split('\u0001').associate { it.substringBefore('\u0002') to it.substringAfter('\u0002') }
    }
    private class Device(vararg own: String) : Side {
        private val own = own.toSet()
        var items = HashMap<String, Map<String, String>>()
        val copies = mutableListOf<String>()
        var saved: SyncState? = null
        var full = false
        override var kinds = "hist note snip"
        override fun handles(id: String) = id.substringBefore('/') in kinds
        override fun read(agreed: (String) -> Fields?) = items.mapValues { (_, f) -> f.filterKeys { it in own } }
        override fun apply(id: String, fields: Fields?) { if (fields == null) items.remove(id) else if (fields["text"] != "refuse") items[id] = fields.filterKeys { it in own } }
        override fun keepCopy(id: String, fields: Fields) { copies += fields.getValue("text") }
        override fun commit(changes: () -> Unit) { val before = HashMap(items); try { changes(); check(!full) { "full" } } catch (e: Throwable) { items = before; throw e } }
        override fun save(state: SyncState) { saved = state.copy(items = HashMap(state.items)) }
        override suspend fun ready() {}
        val view get() = items.toSortedMap().entries.joinToString("|") { it.key + "=" + it.value["text"] }
    }
    private suspend fun cloud() = TestCloud().also { it.push(listOf(CloudChange(SyncEngine.VAULT, "x", false, 0))) }
    private fun engine(cloud: TestCloud, device: Device) = SyncEngine(cloud, device, Plain, SyncState(1))
    private fun same(got: Any?, want: Any?, what: String) = check(got == want) { "$what\n  got  $got\n  want $want" }
    private suspend inline fun <reified T : Throwable> fails(what: String, work: suspend () -> Unit): T { try { work() } catch (e: Throwable) { if (e is T) return e; throw e }; error("$what did not fail") }

    suspend fun all() { randomEdits(); lostData(); failedSave(); cipher() }

    private suspend fun randomEdits() {
        for (seed in 1..60) {
            val random = Random(seed * 7919)
            val cloud = cloud()
            // The third device has a field the others do not know, and the second may start with history switched off.
            val devices = listOf(Device("text"), Device("text"), Device("text", "extra"))
            if (seed % 2 == 0) devices[1].kinds = "note snip"
            val engines = devices.map { engine(cloud, it) }.toMutableList()
            var n = 0
            fun edit(device: Device) {
                n++
                val id = listOf("hist/", "note/", "snip/").random(random) + random.nextInt(9)
                if (random.nextInt(4) == 0) { device.items.remove(id); return }
                device.items[id] = (device.items[id] ?: emptyMap()) + ("text" to "t$n") + if (device === devices[2]) mapOf("extra" to "e$n") else emptyMap()
            }
            repeat(60) {
                val i = random.nextInt(3)
                edit(devices[i])
                if (random.nextInt(3) == 0) {
                    val j = (i + 1) % 3
                    var once = false
                    // Another device changes things while this sync is part way through.
                    cloud.pause = { if (!once && !random.nextBoolean()) { once = true; edit(devices[i]); edit(devices[j]); engines[j].run(true) } }
                    engines[i].run(true)
                    cloud.pause = null
                }
                val saved = devices[i].saved
                if (random.nextInt(10) == 0 && saved != null) engines[i] = SyncEngine(cloud, devices[i], Plain, saved.copy(items = HashMap(saved.items)))
            }
            devices[1].kinds = "hist note snip"
            repeat(3) { for (engine in engines) engine.run(true) }
            same(devices[1].view, devices[0].view, "seed $seed"); same(devices[2].view, devices[1].view, "seed $seed")
            val pushes = cloud.pushes
            for (engine in engines) check(!engine.run()) { "seed $seed changed something again" }
            same(cloud.pushes, pushes, "nothing is sent twice")
            val late = Device("text")
            val first = devices[0].items.keys.firstOrNull()
            if (first != null) late.items[first] = mapOf("text" to "mine")
            engine(cloud, late).run()
            same(late.view, devices[0].view, "a late device")
            check(first == null || "mine" in late.copies) { "The late device's own text was lost" }
        }
    }

    private suspend fun lostData() {
        val cloud = cloud()
        val plain = Device("text")
        val rich = Device("text", "extra")
        val one = engine(cloud, plain)
        val two = engine(cloud, rich)
        for (n in 0 until 20) plain.items["snip/$n"] = mapOf("text" to "m")
        one.run()
        val full = plain.view
        plain.items.clear()
        same(fails<SyncProblem.ManyDeletions>("deleting everything") { one.run() }.count, 20, "many deletions")
        one.restoreMissing(); one.run()
        same(plain.view, full, "brought back")
        rich.items["note/x"] = mapOf("text" to "a", "extra" to "keep")
        two.run(); one.run()
        plain.items["note/x"] = mapOf("text" to "b")
        one.run(); two.run()
        same(rich.items["note/x"], mapOf("text" to "b", "extra" to "keep"), "unknown fields")
        rich.items["note/x"] = mapOf("text" to "", "extra" to "keep")
        two.run(); one.run()
        same(plain.items["note/x"]!!["text"], "", "emptied text")
        rich.items["note/r"] = mapOf("text" to "refuse")
        two.run(); one.run(); one.run(); two.run()
        check(rich.items["note/r"] != null) { "An item one device cannot show was deleted" }
        cloud.rows.clear()
        check(fails<SyncProblem.Reset>("a reset") { one.run() }.empty)
    }

    private suspend fun failedSave() {
        val cloud = cloud()
        val first = Device("text")
        val second = Device("text")
        for (i in 0 until 12) first.items["note/$i"] = mapOf("text" to "t$i")
        engine(cloud, first).run()
        val sync = engine(cloud, second)
        second.full = true
        fails<IllegalStateException>("a full phone") { sync.run() }
        check(second.items.isEmpty())
        // The same engine must not believe it holds what was never saved, or it would delete it everywhere.
        second.full = false
        val pushes = cloud.pushes
        sync.run(true)
        same(second.view, first.view, "after a failed save"); same(cloud.pushes, pushes, "after a failed save")
        cloud.repeats = true
        fails<SyncProblem.Stuck>("the same page again") { engine(cloud, second).run() }
    }

    const val CODE = "008J4-CT4AN-K7F24-SNAXW-SQFEZ-W"
    const val ACCOUNT = "11111111-2222-4333-8444-555555555555"

    private suspend fun cipher() {
        val secret = ByteArray(16) { (it * 17).toByte() }
        same(AccountCode.encode(secret), CODE, "code")
        check(AccountCode.decode(CODE.lowercase().replace('0', 'o').replace('-', ' ')).contentEquals(secret))
        check(AccountCode.decode(CODE.dropLast(1)) == null && AccountCode.decode("") == null && AccountCode.make() != AccountCode.make())
        check(AccountCode.decode(AccountCode.make()) != null)
        // The same values as AccountSyncTests.swift on iPhone and SyncCheck in Windows/SyncEngine.cs.
        val cipher = SyncCipher.of(CODE, ACCOUNT.uppercase())!!
        same(cipher.name("dict", " Kal "), "dict/8c48db3357e72d5e7059a73cc39c72e2", "name")
        val fields = mapOf("text" to "कल \"GST\" <a> & é 😀\n", "created" to "1766400000123")
        val windows = "AAECAwQFBgcICQoLIMe01jA/7l5N0zJo10XI6iUo5hbXc2bepOSX6srei137Gkvmfinyc0iX51iSZMGvr2FkCyJ1lLRJugfY3IAJWKtSCGg0Zyv9PFJylnHeqZs73LZW6wePpu5Rr0RDlcH/VYP1aweqRGOu/PsS/R58RIuqcxeB4wRVKMGIfw=="
        same(cipher.open("hist/abc", windows), fields, "what Windows writes")
        val body = cipher.seal("hist/abc", fields)
        same(cipher.open("hist/abc", body), fields, "what Android writes")
        fails<java.security.GeneralSecurityException>("another item's text") { cipher.open("hist/abd", body) }
        fails<java.security.GeneralSecurityException>("another key") { SyncCipher.of(AccountCode.make(), ACCOUNT)!!.open("hist/abc", body) }
    }
}
