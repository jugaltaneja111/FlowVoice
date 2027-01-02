package com.jugaltaneja.flowvoice.typing

import android.accessibilityservice.AccessibilityService
import android.annotation.SuppressLint
import android.content.Context
import android.content.res.ColorStateList
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.PixelFormat
import android.graphics.drawable.ColorDrawable
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.RippleDrawable
import android.text.TextUtils
import android.view.Gravity
import android.view.HapticFeedbackConstants
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.WindowManager
import android.view.WindowManager.LayoutParams
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.ScrollView
import android.widget.TextView
import com.jugaltaneja.flowvoice.R
import com.jugaltaneja.flowvoice.dictation.DictationState
import com.jugaltaneja.flowvoice.dictation.Microphone
import kotlin.math.abs

/**
 * The round button over other apps. It is an accessibility overlay, so FlowVoice does not need the separate permission to
 * draw over other apps, and it never takes the keyboard's focus.
 */
@SuppressLint("ClickableViewAccessibility", "ViewConstructor")
class FloatingMic(private val service: AccessibilityService, private val onTap: () -> Unit, private val onHold: () -> Unit, private val onCancel: () -> Unit) {
    private val windows = service.getSystemService(WindowManager::class.java)
    private val saved = service.getSharedPreferences("button", Context.MODE_PRIVATE)
    private val dp = service.resources.displayMetrics.density
    private fun Int.dp() = (this * dp).toInt()

    private val mic = ImageView(service).apply {
        setImageResource(R.drawable.ic_mic)
        imageTintList = ColorStateList.valueOf(Color.WHITE)
        setPadding(13.dp(), 13.dp(), 13.dp(), 13.dp())
        contentDescription = "Dictate with FlowVoice"
    }
    private val cancel = icon(R.drawable.ic_close, "Cancel dictation")
    private val done = icon(R.drawable.ic_check, "Finish dictation")
    private val bars = Bars(service)
    private val hint = label(13f)
    /** The newest words, while they come in live. */
    private val coming = label(14f).apply { isSingleLine = true; ellipsize = TextUtils.TruncateAt.START; gravity = Gravity.CENTER_VERTICAL or Gravity.END; setPadding(4.dp(), 0, 8.dp(), 0) }
    private val wait = ProgressBar(service).apply { indeterminateTintList = ColorStateList.valueOf(Color.WHITE); setPadding(13.dp(), 13.dp(), 13.dp(), 13.dp()); contentDescription = "Writing your words" }
    private val message = label(14f).apply { maxWidth = 260.dp(); setPadding(16.dp(), 12.dp(), 16.dp(), 12.dp()); accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE }
    private val shape = GradientDrawable().apply { cornerRadius = 26 * dp; setColor(INDIGO); setStroke(1.dp(), 0x33FFFFFF) }
    private val box = LinearLayout(service).apply {
        gravity = Gravity.CENTER_VERTICAL
        background = shape
        elevation = 6 * dp
        addView(mic, 52.dp(), 52.dp())
        addView(cancel, 48.dp(), 52.dp())
        addView(bars, 66.dp(), 52.dp())
        addView(hint)
        addView(coming, 150.dp(), 52.dp())
        addView(done, 48.dp(), 52.dp())
        addView(wait, 52.dp(), 52.dp())
        addView(message)
    }
    private val params = LayoutParams(
        LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
        LayoutParams.FLAG_NOT_FOCUSABLE or LayoutParams.FLAG_LAYOUT_IN_SCREEN or LayoutParams.FLAG_LAYOUT_NO_LIMITS, PixelFormat.TRANSLUCENT,
    ).apply { gravity = Gravity.TOP or Gravity.START; title = "FlowVoice button" }

    private var state: DictationState = DictationState.Idle
    private var text: String? = null
    private var act: (() -> Unit)? = null
    private var menu: View? = null
    val hasMessage get() = text != null
    /** Set by the service. The button stays above the keyboard. */
    var keyboardTop: Int? = null
        set(value) { if (field != value) { field = value; place() } }
    private var right = saved.getBoolean("right", true)
    /** How far above the keyboard, or above the bottom of the screen without one. */
    private var lift = saved.getInt("lift", 84.dp())

    var visible = false
        set(value) {
            if (field == value) return
            field = value
            if (value) { draw(); measure(); windows.addView(box, params) } else { closeMenu(); runCatching { windows.removeViewImmediate(box) } }
        }

    init {
        val drag = Drag()
        for (v in listOf(mic, bars, hint, coming, message)) v.setOnTouchListener(drag)
        mic.setOnClickListener { onTap() }
        mic.setOnLongClickListener { mic.performHapticFeedback(HapticFeedbackConstants.LONG_PRESS); onHold(); true }
        message.setOnClickListener { val next = act; say(null); next?.invoke() }
        cancel.setOnClickListener { onCancel() }
        done.setOnClickListener { onTap() }
        draw()
    }

    fun show(next: DictationState) { state = next; if (next != DictationState.Idle) { text = null; closeMenu() } else coming.text = ""; draw(); place() }
    /** A short message in place of the button. A tap closes it, and does `then` when there is something to do. */
    fun say(words: String?, then: (() -> Unit)? = null) { text = words; act = then; draw(); place() }
    fun words(heard: String) { val first = coming.text.isEmpty() != heard.isEmpty(); coming.text = heard.takeLast(80); if (first) { draw(); place() } }
    fun level(value: Float) = bars.push(value)

    private fun draw() {
        val now = state
        val listening = now is DictationState.Listening
        val problem = (now as? DictationState.Listening)?.silence?.takeIf { it != Microphone.Silence.None }
        fun View.only(on: Boolean) { visibility = if (on) View.VISIBLE else View.GONE }
        mic.only(now == DictationState.Idle && text == null)
        cancel.only(listening); done.only(listening)
        bars.only(listening && problem == null)
        hint.only(problem != null)
        hint.text = if (problem == Microphone.Silence.Blocked) "Microphone in use elsewhere" else "No sound from the microphone"
        coming.only(listening && problem == null && coming.text.isNotEmpty())
        wait.only(now == DictationState.Working)
        message.only(now == DictationState.Idle && text != null)
        message.text = text ?: ""
        shape.setColor(if (listening) RED else INDIGO)
        if (!listening) bars.clear()
    }

    private fun measure() {
        val screen = windows.currentWindowMetrics.bounds
        val any = View.MeasureSpec.makeMeasureSpec(screen.width() - 24.dp(), View.MeasureSpec.AT_MOST)
        box.measure(any, View.MeasureSpec.makeMeasureSpec(screen.height(), View.MeasureSpec.AT_MOST))
        val floor = keyboardTop ?: (screen.height() - 48.dp())
        params.x = if (right) screen.width() - box.measuredWidth - 12.dp() else 12.dp()
        params.y = (floor - lift - 52.dp()).coerceIn(48.dp(), maxOf(48.dp(), floor - box.measuredHeight - 8.dp()))
    }

    class Item(val title: String, val on: Boolean = false, val act: (() -> Unit)?)

    /** A short list above the button. An item without `act` only says something. */
    fun openMenu(items: List<Item>) {
        closeMenu()
        if (!visible) return
        val list = LinearLayout(service).apply { orientation = LinearLayout.VERTICAL; setPadding(0, 8.dp(), 0, 8.dp()) }
        for (item in items) list.addView(label(16f).apply {
            text = item.title
            minWidth = 220.dp(); minHeight = 48.dp(); gravity = Gravity.CENTER_VERTICAL
            setPadding(20.dp(), 0, 20.dp(), 0)
            if (item.on) { setCompoundDrawablesRelativeWithIntrinsicBounds(0, 0, R.drawable.ic_check, 0); compoundDrawableTintList = ColorStateList.valueOf(Color.WHITE); stateDescription = "Chosen" }
            if (item.act == null) { alpha = .65f; textSize = 14f; maxWidth = 260.dp() } else {
                foreground = RippleDrawable(ColorStateList.valueOf(0x33FFFFFF), null, ColorDrawable(Color.WHITE))
                setOnClickListener { closeMenu(); item.act.invoke() }
            }
        })
        val sheet = ScrollView(service).apply { background = GradientDrawable().apply { cornerRadius = 16 * dp; setColor(0xFF26262A.toInt()); setStroke(1.dp(), 0x33FFFFFF) }; clipToOutline = true; elevation = 8 * dp; addView(list) }
        val screen = windows.currentWindowMetrics.bounds
        val room = params.y - 56.dp()
        sheet.measure(View.MeasureSpec.makeMeasureSpec(screen.width() - 24.dp(), View.MeasureSpec.AT_MOST), View.MeasureSpec.makeMeasureSpec(maxOf(room, 160.dp()), View.MeasureSpec.AT_MOST))
        val at = LayoutParams(sheet.measuredWidth, sheet.measuredHeight, LayoutParams.TYPE_ACCESSIBILITY_OVERLAY, LayoutParams.FLAG_NOT_FOCUSABLE or LayoutParams.FLAG_LAYOUT_IN_SCREEN or LayoutParams.FLAG_WATCH_OUTSIDE_TOUCH, PixelFormat.TRANSLUCENT).apply {
            gravity = Gravity.TOP or Gravity.START; title = "FlowVoice menu"
            x = if (right) screen.width() - sheet.measuredWidth - 12.dp() else 12.dp()
            y = maxOf(48.dp(), params.y - sheet.measuredHeight - 8.dp())
        }
        sheet.setOnTouchListener { _, e -> if (e.actionMasked == MotionEvent.ACTION_OUTSIDE) { closeMenu(); true } else false }
        windows.addView(sheet, at)
        menu = sheet
    }
    fun closeMenu() { menu?.let { runCatching { windows.removeViewImmediate(it) } }; menu = null }

    fun place() { if (visible) { measure(); runCatching { windows.updateViewLayout(box, params) } } }

    private fun icon(image: Int, says: String) = ImageView(service).apply {
        setImageResource(image); imageTintList = ColorStateList.valueOf(Color.WHITE); setPadding(12.dp(), 14.dp(), 12.dp(), 14.dp()); contentDescription = says
    }
    private fun label(size: Float) = TextView(service).apply { setTextColor(Color.WHITE); textSize = size }

    /** A tap is a tap, and a longer movement carries the button to another place. */
    private inner class Drag : View.OnTouchListener {
        private val slop = ViewConfiguration.get(service).scaledTouchSlop
        private var startX = 0f; private var startY = 0f; private var x = 0; private var y = 0; private var moved = false; private var held = false
        private val hold = Runnable { held = true; mic.performLongClick() }
        override fun onTouch(v: View, e: MotionEvent): Boolean {
            when (e.actionMasked) {
                MotionEvent.ACTION_DOWN -> { startX = e.rawX; startY = e.rawY; x = params.x; y = params.y; moved = false; held = false; if (v === mic) mic.postDelayed(hold, ViewConfiguration.getLongPressTimeout().toLong()) }
                MotionEvent.ACTION_MOVE -> {
                    if (held || !moved && abs(e.rawX - startX) < slop && abs(e.rawY - startY) < slop) return true
                    mic.removeCallbacks(hold)
                    moved = true
                    params.x = x + (e.rawX - startX).toInt(); params.y = y + (e.rawY - startY).toInt()
                    runCatching { windows.updateViewLayout(box, params) }
                }
                MotionEvent.ACTION_UP -> if (held) Unit else if (!moved) { mic.removeCallbacks(hold); v.performClick() } else {
                    val screen = windows.currentWindowMetrics.bounds
                    right = params.x + box.width / 2 > screen.width() / 2
                    lift = ((keyboardTop ?: (screen.height() - 48.dp())) - params.y - 52.dp()).coerceAtLeast(0)
                    saved.edit().putBoolean("right", right).putInt("lift", lift).apply()
                    place()
                }
                MotionEvent.ACTION_CANCEL -> { mic.removeCallbacks(hold); place() }
            }
            return true
        }
    }

    private class Bars(context: Context) : View(context) {
        private val heights = FloatArray(11)
        private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.WHITE; strokeCap = Paint.Cap.ROUND }
        fun push(value: Float) { heights.copyInto(heights, 0, 1); heights[heights.size - 1] = value; invalidate() }
        fun clear() { heights.fill(0f); invalidate() }
        override fun onDraw(canvas: Canvas) {
            val step = width / heights.size.toFloat()
            paint.strokeWidth = step * .5f
            for ((i, h) in heights.withIndex()) {
                val half = (.06f + h * .3f) * height
                canvas.drawLine(step * (i + .5f), height / 2f - half, step * (i + .5f), height / 2f + half, paint)
            }
        }
    }

    private companion object { const val INDIGO = 0xFF5856D6.toInt(); const val RED = 0xFFE5383B.toInt() }
}
