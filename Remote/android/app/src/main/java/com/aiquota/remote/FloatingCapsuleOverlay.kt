package com.aiquota.remote

import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.util.TypedValue
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.WindowInsets
import android.view.WindowManager
import android.widget.LinearLayout
import android.widget.TextView
import kotlin.math.abs

/**
 * 1:1 Mac Task Capsule floating dark pill positioned cleanly BELOW the system status bar
 * and display cutout on OPPO / vivo phones (never overlaps status bar icons, clock, VPN, or 5G).
 * - Tap pill: opens the questionnaire / approval sheet directly.
 * - Swipe up: folds/hides the floating pill (task stays in app & notification).
 * - Done tasks auto-retract smoothly after 3.5 seconds.
 */
class FloatingCapsuleOverlay(private val context: Context) {
    private val wm = context.getSystemService(Context.WINDOW_SERVICE) as WindowManager
    private val mainHandler = Handler(Looper.getMainLooper())
    private var rootView: View? = null
    private var autoHideRunnable: Runnable? = null

    fun canDraw(): Boolean = Settings.canDrawOverlays(context)

    private fun safeTopOffsetPx(): Int {
        var topInset = 0
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            runCatching {
                val metrics = wm.currentWindowMetrics
                val insets = metrics.windowInsets
                val statusTop = insets.getInsetsIgnoringVisibility(WindowInsets.Type.statusBars()).top
                val cutoutTop = insets.displayCutout?.safeInsetTop ?: 0
                topInset = maxOf(statusTop, cutoutTop)
            }
        }
        if (topInset <= 0) {
            val resId = context.resources.getIdentifier("status_bar_height", "dimen", "android")
            if (resId > 0) {
                topInset = context.resources.getDimensionPixelSize(resId)
            }
        }
        if (topInset <= 0) topInset = dp(36)
        // Sit cleanly below the status bar + punch-hole with 8dp breathing room (just like Mac's notch landing)
        return topInset + dp(8)
    }

    fun show(task: RemoteTask, pendingCount: Int) {
        mainHandler.post {
            if (!canDraw()) return@post
            dismissInternal()

            val pill = buildPillView(task, pendingCount)
            val lp = WindowManager.LayoutParams(
                WindowManager.LayoutParams.WRAP_CONTENT,
                WindowManager.LayoutParams.WRAP_CONTENT,
                WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                    WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
                PixelFormat.TRANSLUCENT,
            ).apply {
                gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL
                y = safeTopOffsetPx()
            }

            pill.alpha = 0f
            pill.translationY = -dp(20).toFloat()
            try {
                wm.addView(pill, lp)
                rootView = pill
                pill.animate()
                    .alpha(1f)
                    .translationY(0f)
                    .setDuration(240)
                    .start()

                if (task.kind == "done") {
                    val hide = Runnable { hide() }
                    autoHideRunnable = hide
                    mainHandler.postDelayed(hide, 3500)
                }
            } catch (_: Exception) {
                // Ignore if overlay window cannot attach
            }
        }
    }

    fun hide() {
        mainHandler.post {
            autoHideRunnable?.let { mainHandler.removeCallbacks(it) }
            autoHideRunnable = null
            val view = rootView ?: return@post
            view.animate()
                .alpha(0f)
                .translationY(-dp(20).toFloat())
                .setDuration(190)
                .withEndAction { dismissInternal() }
                .start()
        }
    }

    private fun dismissInternal() {
        autoHideRunnable?.let { mainHandler.removeCallbacks(it) }
        autoHideRunnable = null
        rootView?.let {
            try { wm.removeViewImmediate(it) } catch (_: Exception) {}
        }
        rootView = null
    }

    private fun buildPillView(task: RemoteTask, pendingCount: Int): View {
        val brandColor = when (task.provider.lowercase()) {
            "claude" -> Color.parseColor("#D97757")
            "codex" -> Color.parseColor("#10A37F")
            "deepseek" -> Color.parseColor("#4D6BFE")
            "antigravity" -> Color.parseColor("#4285F4")
            "grok" -> Color.parseColor("#E5E7EB")
            else -> Color.parseColor("#6366F1")
        }
        val statusColor = if (task.kind == "done") Color.parseColor("#43DEAE") else Color.parseColor("#FFD37C")
        val statusLabel = when (task.kind) {
            "done" -> "任務已完成"
            "ask" -> "等待作答"
            "approval" -> "需要裁定"
            else -> "需要處理"
        }

        val bg = GradientDrawable(
            GradientDrawable.Orientation.TOP_BOTTOM,
            intArrayOf(Color.parseColor("#F817171D"), Color.parseColor("#FA08080B")),
        ).apply {
            shape = GradientDrawable.RECTANGLE
            cornerRadius = dp(999).toFloat()
            setStroke(dp(1), Color.parseColor("#33FFFFFF"))
        }

        val container = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            background = bg
            elevation = dp(14).toFloat()
            setPadding(dp(15), dp(10), dp(16), dp(10))
        }

        val dot = View(context).apply {
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(brandColor)
            }
            layoutParams = LinearLayout.LayoutParams(dp(9), dp(9)).apply { marginEnd = dp(8) }
        }
        container.addView(dot)

        val title = TextView(context).apply {
            text = task.providerTitle.ifEmpty { task.provider }
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13.5f)
            setTypeface(typeface, Typeface.BOLD)
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply { marginEnd = dp(10) }
        }
        container.addView(title)

        val status = TextView(context).apply {
            text = statusLabel
            setTextColor(statusColor)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
            setTypeface(typeface, Typeface.BOLD)
        }
        container.addView(status)

        if (pendingCount > 1 && task.kind != "done") {
            val badge = TextView(context).apply {
                text = "$pendingCount"
                setTextColor(Color.WHITE)
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 11f)
                setTypeface(typeface, Typeface.BOLD)
                setPadding(dp(7), dp(2), dp(7), dp(2))
                background = GradientDrawable().apply {
                    shape = GradientDrawable.RECTANGLE
                    cornerRadius = dp(999).toFloat()
                    setColor(Color.argb(56, Color.red(brandColor), Color.green(brandColor), Color.blue(brandColor)))
                }
                layoutParams = LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                ).apply { marginStart = dp(8) }
            }
            container.addView(badge)
        } else if (task.kind != "done") {
            val chevron = TextView(context).apply {
                text = "⌄"
                setTextColor(Color.parseColor("#B3FFFFFF"))
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
                layoutParams = LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                ).apply { marginStart = dp(7) }
            }
            container.addView(chevron)
        }

        // Tap to open questionnaire; swipe upward to fold cleanly
        var downY = 0f
        var swiped = false
        container.setOnTouchListener { v, event ->
            when (event.action) {
                MotionEvent.ACTION_DOWN -> {
                    downY = event.rawY
                    swiped = false
                    true
                }
                MotionEvent.ACTION_MOVE -> {
                    val dy = event.rawY - downY
                    if (dy < -dp(24)) {
                        swiped = true
                        hide()
                    }
                    true
                }
                MotionEvent.ACTION_UP -> {
                    if (!swiped && abs(event.rawY - downY) < dp(16)) {
                        v.performClick()
                        if (task.kind == "done") {
                            hide()
                        } else {
                            val intent = Intent(context, QuickAnswerActivity::class.java).apply {
                                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
                                putExtra("task_id", task.id)
                            }
                            context.startActivity(intent)
                        }
                    }
                    true
                }
                else -> false
            }
        }

        return container
    }

    private fun dp(value: Int): Int =
        TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, value.toFloat(), context.resources.displayMetrics).toInt()
}
