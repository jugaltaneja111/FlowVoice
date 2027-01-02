package com.jugaltaneja.flowvoice.data

import java.io.ByteArrayOutputStream
import java.util.Date

/**
 * Apple's binary property list, which the iPhone app's backups are made of. Values are Map with text keys, List, String,
 * Boolean, Long, Double, Date and ByteArray.
 */
object Plist {
    class Wrong(message: String) : Exception(message)
    private val head = "bplist00".toByteArray()
    /** Apple counts seconds from 2001. */
    private const val APPLE = 978_307_200_000L

    fun write(root: Any): ByteArray {
        val items = ArrayList<Any>()
        val texts = HashMap<String, Int>()
        val children = ArrayList<IntArray>()
        fun add(value: Any): Int {
            if (value is String) texts[value]?.let { return it }
            val at = items.size
            items += value; children += IntArray(0)
            if (value is String) texts[value] = at
            when (value) {
                is Map<*, *> -> children[at] = (value.keys.map { add(it as String) } + value.values.map { add(it!!) }).toIntArray()
                is List<*> -> children[at] = value.map { add(it!!) }.toIntArray()
            }
            return at
        }
        val top = add(root)
        val width = width(items.size.toLong())
        val out = ByteArrayOutputStream(items.sumOf { if (it is ByteArray) it.size + 16 else 16 })
        fun number(value: Long, bytes: Int) { for (i in bytes - 1 downTo 0) out.write((value shr (8 * i)).toInt() and 255) }
        fun count(kind: Int, size: Int) {
            if (size < 15) { out.write(kind shl 4 or size); return }
            out.write(kind shl 4 or 15)
            val power = if (size < 256) 0 else if (size < 65_536) 1 else 2
            out.write(0x10 or power); number(size.toLong(), 1 shl power)
        }
        out.write(head)
        val offsets = LongArray(items.size)
        for ((i, item) in items.withIndex()) {
            offsets[i] = out.size().toLong()
            when (item) {
                is Boolean -> out.write(if (item) 9 else 8)
                is Int, is Long -> { out.write(0x13); number((item as Number).toLong(), 8) }
                is Double -> { out.write(0x23); number(item.toRawBits(), 8) }
                is Date -> { out.write(0x33); number(((item.time - APPLE) / 1000.0).toRawBits(), 8) }
                is ByteArray -> { count(4, item.size); out.write(item) }
                is String -> if (item.all { it.code < 128 }) { count(5, item.length); out.write(item.toByteArray(Charsets.US_ASCII)) } else { count(6, item.length); out.write(item.toByteArray(Charsets.UTF_16BE)) }
                is List<*> -> { count(10, item.size); children[i].forEach { number(it.toLong(), width) } }
                is Map<*, *> -> { count(13, item.size); children[i].forEach { number(it.toLong(), width) } }
                else -> throw Wrong("No form for ${item::class.simpleName}")
            }
        }
        val table = out.size().toLong()
        val wide = width(table)
        offsets.forEach { number(it, wide) }
        number(0, 6); out.write(wide); out.write(width); number(items.size.toLong(), 8); number(top.toLong(), 8); number(table, 8)
        return out.toByteArray()
    }
    private fun width(largest: Long) = if (largest < 256) 1 else if (largest < 65_536) 2 else if (largest < 16_777_216) 3 else 4

    /** Checks every place it reads, because the file comes from outside. */
    fun read(file: ByteArray): Any = Reader(file).run { item(top, 0) }

    private class Reader(private val file: ByteArray) {
        private val wide: Int
        private val width: Int
        private val count: Long
        private val table: Long
        val top: Long
        private var left = 5_000_000

        init {
            if (file.size < 40 || !file.copyOf(6).contentEquals(head.copyOf(6))) throw Wrong("Not a property list")
            val end = file.size - 32
            wide = file[end + 6].toInt(); width = file[end + 7].toInt()
            count = number(end + 8L, 8); top = number(end + 16L, 8); table = number(end + 24L, 8)
            if (wide !in 1..8 || width !in 1..8 || count !in 1..file.size || table !in 8..end || count * wide > end - table) throw Wrong("The property list is damaged")
        }

        private fun number(at: Long, bytes: Int): Long {
            if (at < 0 || at + bytes > file.size) throw Wrong("The property list is cut off")
            var value = 0L
            for (i in 0 until bytes) value = value shl 8 or (file[at.toInt() + i].toLong() and 255)
            return value
        }

        fun item(id: Long, depth: Int): Any {
            if (id !in 0 until count || depth > 40 || left-- <= 0) throw Wrong("The property list is damaged")
            var at = number(table + id * wide, wide)
            val mark = number(at++, 1).toInt()
            val kind = mark shr 4
            val low = mark and 15
            fun size(): Int {
                if (low < 15) return low
                val more = number(at++, 1).toInt()
                if (more shr 4 != 1 || more and 15 > 3) throw Wrong("The property list is damaged")
                val bytes = 1 shl (more and 15)
                return number(at, bytes).also { at += bytes; if (it !in 0..file.size) throw Wrong("The property list is damaged") }.toInt()
            }
            fun bytes(size: Long): ByteArray { if (at + size > file.size) throw Wrong("The property list is cut off"); return file.copyOfRange(at.toInt(), (at + size).toInt()) }
            return when (kind) {
                0 -> when (low) { 8 -> false; 9 -> true; else -> throw Wrong("The property list holds something unknown") }
                1 -> if (low <= 3) number(at, 1 shl low) else number(at + 8, 8)
                2 -> if (low == 2) Float.fromBits(number(at, 4).toInt()).toDouble() else Double.fromBits(number(at, 8))
                3 -> Date(Math.round(Double.fromBits(number(at, 8)) * 1000) + APPLE)
                4 -> size().let { bytes(it.toLong()) }
                5 -> size().let { String(bytes(it.toLong()), Charsets.US_ASCII) }
                6 -> size().let { String(bytes(it * 2L), Charsets.UTF_16BE) }
                10 -> size().let { n -> List(n) { item(number(at + it.toLong() * width, width), depth + 1) } }
                13 -> size().let { n -> LinkedHashMap<String, Any>().apply { for (i in 0 until n) put(item(number(at + i.toLong() * width, width), depth + 1) as? String ?: throw Wrong("The property list is damaged"), item(number(at + (n + i.toLong()) * width, width), depth + 1)) } }
                else -> throw Wrong("The property list holds something unknown")
            }
        }
    }
}
