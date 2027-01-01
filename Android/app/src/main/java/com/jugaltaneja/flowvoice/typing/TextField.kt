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
 * The text field the person is in, in whichever app is open. FlowVoice looks only at whether it is a password field and at
 * the text right before the cursor, to know if a space is needed. None of it is kept, logged or sent anywhere.
 */
class TextField(private val service: AccessibilityService) {

    /** True or false for a field that takes text, null when there is none. */
    fun isPassword(): Boolean? {
        if (Build.VERSION.SDK_INT >= 33) editor()?.let { return secret(it.inputType) || focused()?.isPassword == true }
        val node = focused() ?: return null
        return node.isPassword || secret(node.inputType)
    }

    /** Puts the text at the cursor, replacing what is selected. */
    suspend fun type(text: String): Typed = withContext(Dispatchers.Default) {
        when (isPassword()) {
            true -> return@withContext Typed.Password
            null -> { copy(text); return@withContext Typed.Copied }
            false -> Unit
        }
        if (Build.VERSION.SDK_INT >= 33 && commit(text)) return@withContext Typed.Yes
        if (set(text) || paste(text)) Typed.Yes else { copy(text); Typed.Copied }
    }

    /** The way a keyboard does it: works in browsers and mail apps, and leaves formatting and the clipboard alone. */
    @RequiresApi(33)
    private suspend fun commit(text: String): Boolean {
        if (editor() == null) return false
        val link = service.inputMethod?.currentInputConnection ?: return false
        fun before(): String? = link.getSurroundingText(200, 0, 0)?.let { it.text.subSequence(0, it.selectionStart.coerceIn(0, it.text.length)).toString() }
        val was = before()
        val piece = if (needsSpace(was)) " $text" else text
        link.commitText(piece, 1, null)
        // Some fields accept the text and do nothing with it. Only an unchanged field is tried in another way, so nothing is typed twice.
        if (was == null) return true
        repeat(5) { delay(60); if (before() != was) return true }
        return false
    }

    private fun set(text: String): Boolean {
        val node = focused() ?: return false
        node.refresh()
        // A web page or document may hold more than plain text, which this would flatten.
        if (insideWeb(node) || AccessibilityNodeInfo.AccessibilityAction.ACTION_SET_TEXT !in node.actionList) return false
        val old = if (node.isShowingHintText) "" else node.text?.toString() ?: ""
        val from = node.textSelectionStart.let { if (it < 0) old.length else it.coerceAtMost(old.length) }
        val to = node.textSelectionEnd.let { if (it < 0) old.length else it.coerceAtMost(old.length) }
        val start = minOf(from, to)
        val piece = if (needsSpace(old.substring(0, start))) " $text" else text
        val whole = old.substring(0, start) + piece + old.substring(maxOf(from, to))
        if (!node.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, Bundle().apply { putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, whole) })) return false
        val end = start + piece.length
        node.performAction(AccessibilityNodeInfo.ACTION_SET_SELECTION, Bundle().apply {
            putInt(AccessibilityNodeInfo.ACTION_ARGUMENT_SELECTION_START_INT, end); putInt(AccessibilityNodeInfo.ACTION_ARGUMENT_SELECTION_END_INT, end)
        })
        return true
    }

    private fun paste(text: String): Boolean {
        val node = focused() ?: return false
        val at = node.textSelectionStart
        val before = if (node.isShowingHintText || at <= 0) null else node.text?.let { it.subSequence(0, at.coerceAtMost(it.length)).toString() }
        copy(if (needsSpace(before)) " $text" else text)
        return node.performAction(AccessibilityNodeInfo.ACTION_PASTE)
    }

    private fun copy(text: String) {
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
