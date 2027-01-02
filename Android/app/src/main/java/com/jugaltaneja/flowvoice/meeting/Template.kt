package com.jugaltaneja.flowvoice.meeting

import android.graphics.Color
import android.graphics.Typeface
import android.graphics.pdf.PdfDocument
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import com.jugaltaneja.flowvoice.data.Minutes
import java.io.OutputStream
import java.text.DateFormat
import java.util.Date

/** The kinds of minutes the iPhone app offers (MinutesStyle in DomainModels.swift). The headings are empty, for the person to fill in. */
internal enum class Template(val title: String, private val prompts: List<String> = emptyList()) {
    General("General"),
    Client("Client meeting", listOf("Client priorities", "Agreed deliverables")),
    Audit("Audit discussion", listOf("Evidence reviewed", "Outstanding queries")),
    Tax("Tax consultation", listOf("Facts and assumptions", "Filing deadlines")),
    Team("Team meeting", listOf("Blockers", "Next milestones")),
    Board("Board meeting", listOf("Attendance and quorum", "Resolutions and votes"));

    /** The minutes as text to go over before they are saved. */
    fun draft(m: Minutes, at: Long): String = buildList {
        add(m.title)
        add(title + " · " + DateFormat.getDateTimeInstance(DateFormat.LONG, DateFormat.SHORT).format(Date(at)))
        add(m.summary)
        if (m.takeaways.isNotEmpty()) add(POINTS + "\n" + m.takeaways.joinToString("\n"))
        addAll(prompts)
        if (m.actions.isNotEmpty()) add(TASKS + "\n" + m.actions.joinToString("\n") { a -> (if (a.done) "[x] " else "[ ] ") + listOfNotNull(a.title, a.owner, a.due?.let(Sharing::day)).joinToString(" · ") })
    }.filter { it.isNotEmpty() }.joinToString("\n\n")

    companion object {
        private const val POINTS = "Key points"
        private const val TASKS = "Follow-up"
        const val TRANSCRIPT = "Transcript"
        private val headings = entries.flatMap { it.prompts }.toSet() + POINTS + TASKS + TRANSCRIPT

        fun whole(draft: String, m: Minutes, transcript: Boolean) = draft.trim() + if (transcript) "\n\n$TRANSCRIPT\n" + m.transcript else ""

        /** Finds the title, the headings and the lists again in text the person may have changed. */
        fun lines(text: String): List<Pair<Sharing.Style, String>> = buildList {
            var part = ""
            for (line in text.lines().map { it.trim() }) when {
                line.isEmpty() -> Unit
                isEmpty() -> add(Sharing.Style.Title to line)
                line in headings && part != TRANSCRIPT -> { part = line; add(Sharing.Style.Heading to line) }
                part == POINTS || part == TASKS -> add(Sharing.Style.Item to line.removePrefix("•").trim())
                else -> add(Sharing.Style.Body to line)
            }
        }

        /** A4 pages. Android's own fonts also draw Hindi. */
        fun pdf(lines: List<Pair<Sharing.Style, String>>, out: OutputStream) {
            val (width, height, side, edge) = listOf(595, 842, 50, 56)
            val file = PdfDocument()
            try {
                var number = 0
                var page: PdfDocument.Page? = null
                var y = 0f
                val small = TextPaint(TextPaint.ANTI_ALIAS_FLAG).apply { textSize = 9f; color = Color.DKGRAY; textAlign = android.graphics.Paint.Align.RIGHT }
                fun close() { page?.let { it.canvas.drawText("$number", width - side.toFloat(), height - 30f, small); file.finishPage(it) }; page = null }
                fun open() { close(); page = file.startPage(PdfDocument.PageInfo.Builder(width, height, ++number).create()); y = edge.toFloat() }
                open()
                for ((style, text) in lines) {
                    val paint = TextPaint(TextPaint.ANTI_ALIAS_FLAG).apply {
                        color = Color.BLACK
                        textSize = when (style) { Sharing.Style.Title -> 20f; Sharing.Style.Heading -> 14f; else -> 11f }
                        if (style == Sharing.Style.Title || style == Sharing.Style.Heading) typeface = Typeface.DEFAULT_BOLD
                    }
                    val indent = if (style == Sharing.Style.Item) 14 else 0
                    val block = StaticLayout.Builder.obtain(text, 0, text.length, paint, width - 2 * side - indent).setAlignment(Layout.Alignment.ALIGN_NORMAL).setLineSpacing(2f, 1f).build()
                    if (style == Sharing.Style.Heading) { y += 10; if (y + block.height + 30 > height - edge) open() }
                    for (i in 0 until block.lineCount) {
                        val tall = block.getLineBottom(i) - block.getLineTop(i)
                        if (y + tall > height - edge) open()
                        val canvas = page!!.canvas
                        if (i == 0 && indent > 0) canvas.drawText("•", side.toFloat(), y + block.getLineBaseline(0) - block.getLineTop(0), paint)
                        canvas.save()
                        canvas.translate((side + indent).toFloat(), y - block.getLineTop(i))
                        canvas.clipRect(0, block.getLineTop(i), width, block.getLineBottom(i))
                        block.draw(canvas)
                        canvas.restore()
                        y += tall
                    }
                    y += if (style == Sharing.Style.Item) 3 else 6
                }
                close()
                file.writeTo(out)
            } finally { file.close() }
        }
    }
}
