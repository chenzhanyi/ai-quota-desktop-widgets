package com.aiquota.remote

import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.widget.LinearLayout
import android.widget.TextView

/**
 * 1:1 Mac Task Capsule floating black pill anchored around the top punch-hole camera
 * of OPPO / vivo phones (works on all ColorOS / OriginOS versions when overlay permission is granted).
 * - Done tasks slide in and auto-retract after 3.5s.
 * - Ask / Approval tasks stay visible as a compact pill; tapping immediately opens the dark questionnaire sheet.
 */
class FloatingCapsuleOverlay(private val context: Context) {
    private val wm = context.getSystemService(Context.WINDOW_SERVICE) as WindowManager
    private val mainHandler = Handler(Looper.getMainLooper())
    private var rootView: View? = null
    private var autoHideRunnable: Runnable? = null

    fun canDraw(): Boolean = Settings.canDrawOverlays(context)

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
                    WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or
                    WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
                PixelFormat.TRANSLUCENT,
            ).apply {
                gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL
                y = dp(10)
            }

            pill.alpha = 0f
            pill.translationY = -dp(24).toFloat()
            try {
                wm.addView(pill, lp)
                rootView = pill
                pill.animate()
                    .alpha(1f)
                    .translationY(0f)
                    .setDuration(260)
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
                .translationY(-dp(24).toFloat())
                .setDuration(200)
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

        val bg = GradientDrawable().apply {
            shape = GradientDrawable.RECTANGLE
            cornerRadius = dp(999).toFloat()
            setColor(Color.parseColor("#F50A0A0D"))
            setStroke(dp(1), Color.parseColor("#38FFFFFF"))
        }

        val container = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            background = bg
            elevation = dp(12).toFloat()
            setPadding(dp(16), dp(9), dp(16), dp(9))
        }

        val dot = View(context).apply {
            val dotBg = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(brandColor)
            }
            background = dotBg
            layoutParams = LinearLayout.LayoutParams(dp(9), dp(9)).apply { marginEnd = dp(8) }
        }
        container.addView(dot)

        val title = TextView(context).apply {
            text = task.providerTitle.ifEmpty { task.provider }
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
            setTypeface(typeface, Typeface.BOLD)
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply { marginEnd = dp(10) }
        }
        container.addView(title)

        val status = TextView(context).apply {
            text = if (pendingCount > 1 && task.kind != "done") "$statusLabel · $pendingCount" else statusLabel
            setTextColor(statusColor)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f)
            setTypeface(typeface, Typeface.BOLD)
        }
        container.addView(status)

        container.setOnClickListener {
            if (task.kind == "done") {
                hide()
            } else {
                val intent = Intent(context, MainActivity::class.java).apply {
                    flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
                    putExtra("task_id", task.id)
                }
                context.startActivity(intent)
            }
        }

        return container
    }

    private fun dp(value: Int): Int =
        TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, value.toFloat(), context.resources.displayMetrics).toInt()
}
