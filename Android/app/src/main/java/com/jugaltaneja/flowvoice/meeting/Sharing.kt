package com.jugaltaneja.flowvoice.meeting

import android.content.Context
import android.content.Intent
import androidx.core.content.FileProvider
import com.jugaltaneja.flowvoice.data.Minutes
import java.io.ByteArrayOutputStream
import java.io.File
import java.text.DateFormat
import java.util.Date
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

/** Minutes to send to other people, as a message or as a Word document. Nothing leaves the phone until the person picks where it goes. */
internal object Sharing {
    enum class Style { Title, Heading, Body, Item }

    fun lines(m: Minutes, at: Long, transcript: Boolean): List<Pair<Style, String>> = buildList {
        add(Style.Title to m.title)
        add(Style.Body to DateFormat.getDateTimeInstance(DateFormat.LONG, DateFormat.SHORT).format(Date(at)) + if (m.seconds > 0) " · " + Summary.clock(m.seconds) else "")
        if (m.summary.isNotEmpty()) { add(Style.Heading to "Summary"); m.summary.lines().filter { it.isNotBlank() }.forEach { add(Style.Body to it) } }
        if (m.takeaways.isNotEmpty()) { add(Style.Heading to "Key points"); m.takeaways.forEach { add(Style.Item to it) } }
        if (m.actions.isNotEmpty()) { add(Style.Heading to "Action points"); m.actions.forEach { a -> add(Style.Item to a.title + (a.owner?.let { " · $it" } ?: "") + (a.due?.let { " · by " + day(it) } ?: "") + if (a.done) " · done" else "") } }
        if (transcript) { add(Style.Heading to "Transcript"); m.segments.forEach { add(Style.Body to "[${Summary.clock(it.start)}] ${it.speaker}: ${it.text}") } }
    }
    fun day(at: Long): String = DateFormat.getDateInstance(DateFormat.MEDIUM).format(Date(at))

    fun text(m: Minutes, at: Long, transcript: Boolean) = lines(m, at, transcript).joinToString("\n") { (style, line) -> when (style) { Style.Title -> line; Style.Heading -> "\n$line"; Style.Body -> line; Style.Item -> "• $line" } }

    fun word(m: Minutes, at: Long, transcript: Boolean) = word(lines(m, at, transcript))
    fun word(lines: List<Pair<Style, String>>): ByteArray {
        fun safe(text: String) = text.filter { it >= ' ' && it != '\uFFFE' && it != '\uFFFF' }.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")
        val body = lines.joinToString("") { (style, line) ->
            val (size, bold, before) = when (style) { Style.Title -> Triple(36, true, 0); Style.Heading -> Triple(26, true, 240); else -> Triple(22, false, 0) }
            "<w:p><w:pPr>" + (if (style == Style.Heading || style == Style.Title) "<w:keepNext/>" else "") + "<w:spacing w:before=\"$before\" w:after=\"100\"/>" + (if (style == Style.Item) "<w:ind w:left=\"360\" w:hanging=\"240\"/>" else "") + "</w:pPr><w:r><w:rPr>" +
                "<w:rFonts w:ascii=\"Calibri\" w:hAnsi=\"Calibri\" w:cs=\"Nirmala UI\"/>" + (if (bold) "<w:b/><w:bCs/>" else "") + "<w:sz w:val=\"$size\"/><w:szCs w:val=\"$size\"/></w:rPr><w:t xml:space=\"preserve\">" + (if (style == Style.Item) "•  " else "") + safe(line) + "</w:t></w:r></w:p>"
        }
        val start = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
        val out = ByteArrayOutputStream()
        ZipOutputStream(out).use { zip ->
            fun part(name: String, text: String) { zip.putNextEntry(ZipEntry(name)); zip.write((start + text).toByteArray()); zip.closeEntry() }
            part("[Content_Types].xml", "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/word/document.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml\"/></Types>")
            part("_rels/.rels", "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"r1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"word/document.xml\"/></Relationships>")
            part("word/document.xml", "<w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"><w:body>$body<w:sectPr><w:pgSz w:w=\"11906\" w:h=\"16838\"/><w:pgMar w:top=\"1134\" w:right=\"1134\" w:bottom=\"1134\" w:left=\"1134\" w:header=\"708\" w:footer=\"708\" w:gutter=\"0\"/></w:sectPr></w:body></w:document>")
        }
        return out.toByteArray()
    }

    fun send(context: Context, text: String) = context.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text), null))

    /** Call `file` off the main thread, and this with what it returned. */
    fun send(context: Context, file: File, type: String) {
        val link = FileProvider.getUriForFile(context, "com.jugaltaneja.flowvoice.files", file)
        val send = Intent(Intent.ACTION_SEND).setType(type).putExtra(Intent.EXTRA_STREAM, link).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        send.clipData = android.content.ClipData.newRawUri(file.name, link)
        context.startActivity(Intent.createChooser(send, null))
    }
    fun file(context: Context, title: String, ending: String, write: (File) -> Unit): File {
        val folder = File(context.cacheDir, "shared").apply { deleteRecursively(); mkdirs() }
        return File(folder, title.replace(Regex("[\\\\/:*?\"<>|\\p{Cntrl}]"), " ").trim().take(60).ifEmpty { "Meeting" } + "." + ending).also(write)
    }
}
