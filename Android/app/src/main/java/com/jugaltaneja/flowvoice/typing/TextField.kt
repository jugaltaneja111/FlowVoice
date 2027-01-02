package com.jugaltaneja.flowvoice.typing

import android.accessibilityservice.AccessibilityService
import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.os.Build
import android.os.Bundle
import android.os.PersistableBundle
import android.text.InputType
import android.view.accessibility.AccessibilityNodeInfo
import android.view.inputmethod.EditorInfo
import androidx.annotation.RequiresApi
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext

enum class Typed { Yes, Copied, Password }

/**
 * The text field the person is in, in whichever app is open. FlowVoice looks at whether it is a password field and at the
 * text right before the cursor, to know if a space is needed. It reads the selected text only when the person asks to edit
 * it, and the text around a dictation only while learning from corrections is on. None of it is kept or logged.
 */
class TextField(private val service: AccessibilityService) {

    /** True or false for a field that takes text, null when there is none. */
    fun isPassword(): Boolean? {
        if (Build.VERSION.SDK_INT >= 33) editor()?.let { return secret(it.inputType) || focused()?.isPassword == true }
        val node = focused() ?: return null
        return node.isPassword || secret(node.inputType)
    }

    private class Seen(val text: String, val start: Int, val end: Int)
    /** What the field holds around the cursor. Never looks into a password field. */
    private fun look(before: Int, after: Int): Seen? {
        if (isPassword() != false) return null
        if (Build.VERSION.SDK_INT >= 33 && editor() != null) service.inputMethod?.currentInputConnection?.getSurroundingText(before, after, 0)?.let {
            val text = it.text.toString()
            return Seen(text, minOf(it.selectionStart, it.selectionEnd).coerceIn(0, text.length), maxOf(it.selectionStart, it.selectionEnd).coerceIn(0, text.length))
        }
        val node = focused() ?: return null
        node.refresh()
        val text = if (node.isShowingHintText) "" else node.text?.toString() ?: return null
        val from = minOf(node.textSelectionStart, node.textSelectionEnd)
        if (from < 0) return null
        val start = from.coerceAtMost(text.length)
        val end = maxOf(node.textSelectionStart, node.textSelectionEnd).coerceAtMost(text.length)
        val cut = maxOf(0, start - before)
        return Seen(text.substring(cut, minOf(text.length, end + after)), start - cut, end - cut)
    }

    /** The selected text, or null when nothing is selected. */
    suspend fun selected(): String? = withContext(Dispatchers.Default) { look(0, 0)?.let { it.text.substring(it.start, it.end) }?.takeIf { it.isNotBlank() } }

    /** Where the selected text is. A browser forgets a selection while another window is open over it. */
    class Mark(val app: String, val start: Int, val end: Int)
    private fun owner(): String? = focused()?.packageName?.toString() ?: if (Build.VERSION.SDK_INT >= 33) editor()?.packageName else null
    suspend fun mark(): Mark? = withContext(Dispatchers.Default) {
        val app = owner() ?: return@withContext null
        if (Build.VERSION.SDK_INT >= 33 && editor() != null) service.inputMethod?.currentInputConnection?.getSurroundingText(0, 0, 0)?.let {
            if (it.offset >= 0) return@withContext Mark(app, it.offset + minOf(it.selectionStart, it.selectionEnd), it.offset + maxOf(it.selectionStart, it.selectionEnd))
        }
        val node = focused() ?: return@withContext null
        node.refresh()
        val (start, end) = minOf(node.textSelectionStart, node.textSelectionEnd) to maxOf(node.textSelectionStart, node.textSelectionEnd)
        if (start < 0) null else Mark(app, start, end)
    }
    /** Selects the same place again, in the same app only. The caller looks at what is selected then, before it changes anything. */
    suspend fun select(mark: Mark) = withContext(Dispatchers.Default) {
        if (isPassword() != false || owner() != mark.app) return@withContext
        if (Build.VERSION.SDK_INT >= 33 && editor() != null) service.inputMethod?.currentInputConnection?.setSelection(mark.start, mark.end)
        else focused()?.performAction(AccessibilityNodeInfo.ACTION_SET_SELECTION, Bundle().apply {
            putInt(AccessibilityNodeInfo.ACTION_ARGUMENT_SELECTION_START_INT, mark.start); putInt(AccessibilityNodeInfo.ACTION_ARGUMENT_SELECTION_END_INT, mark.end)
        })
    }

    /** Something that stays the same as long as the person is in this field, and differs for any other. */
    suspend fun place(): Any? = withContext(Dispatchers.Default) { focused() ?: if (Build.VERSION.SDK_INT >= 33) editor()?.let { it.packageName to it.fieldId } else null }
    /** The text on both sides of the cursor in the field at `place`, and how much of it is before the cursor. Null once the person is somewhere else. */
    suspend fun around(place: Any): Pair<String, Int>? = withContext(Dispatchers.Default) { if (place() != place) null else look(4_000, 1_000)?.let { it.text to it.end } }

    /** Puts the text at the cursor, replacing what is selected. An edit goes in exactly as it is, without a space before it. */
    suspend fun type(text: String, exact: Boolean = false): Typed = withContext(Dispatchers.Default) {
        when (isPassword()) {
            true -> return@withContext Typed.Password
            null -> { copy(text); return@withContext Typed.Copied }
            false -> Unit
        }
        if (Build.VERSION.SDK_INT >= 33 && commit(text, exact)) return@withContext Typed.Yes
        if (set(text, exact) || paste(text, exact)) Typed.Yes else { copy(text); Typed.Copied }
    }

    /** The way a keyboard does it: works in browsers and mail apps, and leaves formatting and the clipboard alone. */
    @RequiresApi(33)
    private suspend fun commit(text: String, exact: Boolean): Boolean {
        if (editor() == null) return false
        val link = service.inputMethod?.currentInputConnection ?: return false
        fun look(): Pair<String, Int>? = link.getSurroundingText(200, 0, 0)?.let { it.text.toString() to it.selectionStart.coerceIn(0, it.text.length) }
        val was = look()
        val piece = if (!exact && needsSpace(was?.let { (seen, at) -> seen.substring(0, at) })) " $text" else text
        link.commitText(piece, 1, null)
        // Some fields accept the text and do nothing with it. Only an unchanged field is tried in another way, so nothing is typed twice.
        if (was == null) return true
        repeat(5) { delay(60); if (look() != was) return true }
        return false
    }

    private fun set(text: String, exact: Boolean): Boolean {
        val node = focused() ?: return false
        node.refresh()
        // A web page or document may hold more than plain text, which this would flatten.
        if (insideWeb(node) || AccessibilityNodeInfo.AccessibilityAction.ACTION_SET_TEXT !in node.actionList) return false
        val old = if (node.isShowingHintText) "" else node.text?.toString() ?: ""
        val from = node.textSelectionStart.let { if (it < 0) old.length else it.coerceAtMost(old.length) }
        val to = node.textSelectionEnd.let { if (it < 0) old.length else it.coerceAtMost(old.length) }
        val start = minOf(from, to)
        val piece = if (!exact && needsSpace(old.substring(0, start))) " $text" else text
        val whole = old.substring(0, start) + piece + old.substring(maxOf(from, to))
        if (!node.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, Bundle().apply { putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, whole) })) return false
        val end = start + piece.length
        node.performAction(AccessibilityNodeInfo.ACTION_SET_SELECTION, Bundle().apply {
            putInt(AccessibilityNodeInfo.ACTION_ARGUMENT_SELECTION_START_INT, end); putInt(AccessibilityNodeInfo.ACTION_ARGUMENT_SELECTION_END_INT, end)
        })
        return true
    }

    private fun paste(text: String, exact: Boolean): Boolean {
        val node = focused() ?: return false
        val at = node.textSelectionStart
        val before = if (node.isShowingHintText || at <= 0) null else node.text?.let { it.subSequence(0, at.coerceAtMost(it.length)).toString() }
        copy(if (!exact && needsSpace(before)) " $text" else text)
        return node.performAction(AccessibilityNodeInfo.ACTION_PASTE)
    }

    fun copy(text: String) {
        val clip = ClipData.newPlainText("FlowVoice", text)
        // Keeps the words out of the clipboard preview that Android shows.
        if (Build.VERSION.SDK_INT >= 33) clip.description.extras = PersistableBundle().apply { putBoolean(ClipDescription.EXTRA_IS_SENSITIVE, true) }
        service.getSystemService(ClipboardManager::class.java).setPrimaryClip(clip)
    }

    @RequiresApi(33)
    private fun editor(): EditorInfo? = service.inputMethod?.takeIf { it.currentInputStarted }?.currentInputEditorInfo?.takeIf { it.inputType != InputType.TYPE_NULL }

    private fun focused(): AccessibilityNodeInfo? = runCatching {
        val found = service.findFocus(AccessibilityNodeInfo.FOCUS_INPUT)
        if (found?.isEditable == true) return found
        // A browser may name only the page, or nothing. The field is then looked for, without reading any text.
        val queue = ArrayDeque(listOfNotNull(found ?: service.rootInActiveWindow))
        var left = 1_500
        while (queue.isNotEmpty() && left-- > 0) {
            val node = queue.removeFirst()
            if (node.isFocused && node.isEditable) return node
            for (i in 0 until node.childCount) node.getChild(i)?.let(queue::add)
        }
        null
    }.getOrNull()

    private fun insideWeb(node: AccessibilityNodeInfo): Boolean {
        var at: AccessibilityNodeInfo? = node
        repeat(40) { if (at?.className == "android.webkit.WebView") return true; at = at?.parent ?: return false }
        return false
    }

    companion object {
        /** The same rule as the iPhone keyboard (KeyboardTranscriptInsertion.swift). */
        fun needsSpace(before: String?) = !before.isNullOrEmpty() && !before.last().isWhitespace()

        fun secret(type: Int): Boolean {
            val kind = type and InputType.TYPE_MASK_VARIATION
            return when (type and InputType.TYPE_MASK_CLASS) {
                InputType.TYPE_CLASS_TEXT -> kind == InputType.TYPE_TEXT_VARIATION_PASSWORD || kind == InputType.TYPE_TEXT_VARIATION_WEB_PASSWORD || kind == InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD
                InputType.TYPE_CLASS_NUMBER -> kind == InputType.TYPE_NUMBER_VARIATION_PASSWORD
                else -> false
            }
        }
    }
}
