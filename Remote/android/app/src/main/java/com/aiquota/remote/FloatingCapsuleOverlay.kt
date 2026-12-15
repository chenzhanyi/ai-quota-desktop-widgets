package com.aiquota.remote

import android.app.KeyguardManager
import android.content.*
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import android.text.TextUtils
import android.view.*
import android.widget.*
import androidx.core.content.ContextCompat
import androidx.core.view.doOnLayout
import kotlin.math.abs
import kotlin.math.roundToInt

/** A single non-focusable application window, owned by the relay service. */
internal class FloatingCapsuleOverlay(private val context: Context) {
    private val wm = context.getSystemService(Context.WINDOW_SERVICE) as WindowManager
    private val handler = Handler(Looper.getMainLooper())
    private val queue = CapsuleQueue()
    private var view: View? = null
    private var shown: CapsuleItem? = null
    private val refresh = Runnable { render() }
    private val screen = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.action == Intent.ACTION_SCREEN_OFF) detach() else render()
        }
    }

    init {
        val filter = IntentFilter(Intent.ACTION_SCREEN_OFF).apply { addAction(Intent.ACTION_USER_PRESENT) }
        ContextCompat.registerReceiver(context, screen, filter, ContextCompat.RECEIVER_NOT_EXPORTED)
    }

    fun canDraw() = Settings.canDrawOverlays(context)

    fun sync(tasks: List<RemoteTask>, completed: RemoteTask? = null) {
        queue.sync(tasks, completed, System.currentTimeMillis())
        render()
    }

    fun start(request: String, provider: String, until: Long) {
        queue.start(request, provider, until)
        render()
    }

    fun stop(request: String) {
        queue.stop(request)
        render()
    }

    fun test() {
        queue.test(System.currentTimeMillis())
        render()
    }

    fun clear() {
        queue.clear()
        detach()
    }

    fun close() {
        context.unregisterReceiver(screen)
        clear()
    }

    private fun detach() {
        handler.removeCallbacks(refresh)
        view?.let { runCatching { wm.removeViewImmediate(it) } }
        if (view != null) RemoteStateBus.update { it.copy(capsuleInsetDp = 0) }
        view = null
        shown = null
    }

    private fun render() {
        val now = System.currentTimeMillis()
        val item = queue.current(now) ?: return detach()
        if (!canDraw() || context.getSystemService(KeyguardManager::class.java)?.isKeyguardLocked != false ||
            context.getSystemService(PowerManager::class.java)?.isInteractive != true) return detach()
        if (shown != item) detach()
        // A Handler uses uptime while task deadlines use wall time. Recheck after early callbacks.
        handler.removeCallbacks(refresh)
        if (item.until != Long.MAX_VALUE) handler.postDelayed(refresh, item.until - now)
        if (shown == item) return
        val pill = pill(item)
        val params = WindowManager.LayoutParams(
            WindowManager.LayoutParams.WRAP_CONTENT, WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY, WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL
            layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_NEVER
            y = dp(6)
        }
        // Permission or window availability can change between the check and addView.
        if (runCatching { wm.addView(pill, params) }.isFailure) return
        shown = item
        view = pill
        // Leave space above our own toolbar, including when the user increases the font size.
        pill.doOnLayout {
            if (view === it) RemoteStateBus.update { state ->
                state.copy(capsuleInsetDp = (it.height / context.resources.displayMetrics.density).roundToInt() + 12)
            }
        }
        pill.alpha = 0f
        pill.translationY = -dp(10).toFloat()
        pill.animate().alpha(1f).translationY(0f).setDuration(180).start()
    }

    private fun open(item: CapsuleItem) {
        val intent = when (item.kind) {
            "test" -> null
            "running" -> Intent(context, MainActivity::class.java).putExtra(LiveIslandNotifier.ACTIVE_REQUEST, item.id)
            "done" -> Intent(context, MainActivity::class.java).putExtra("task_id", item.id)
            else -> Intent(context, QuickAnswerActivity::class.java).putExtra("task_id", item.id)
        }
        if (intent != null) {
            intent.flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            if (runCatching { context.startActivity(intent) }.isFailure) return
        }
        queue.fold(item)
        render()
    }

    fun refreshIcon() {
        val item = shown ?: return
        view?.findViewById<ImageView>(android.R.id.icon)?.bindIcon(item)
    }

    private val CapsuleItem.tint get() = when (kind) {
        "done" -> 0xFF6AE2BC.toInt()
        "running", "test" -> 0xFFA7C7FF.toInt()
        else -> 0xFFFFCF88.toInt()
    }

    private fun ImageView.bindIcon(item: CapsuleItem) {
        val bitmap = ProviderIcons.get(item.provider)
        if (bitmap == null) {
            setImageResource(R.drawable.ic_stat_capsule)
            setColorFilter(item.tint)
        } else {
            clearColorFilter()
            setImageBitmap(bitmap)
        }
    }

    private fun pill(item: CapsuleItem) = LinearLayout(context).apply {
        gravity = Gravity.CENTER
        minimumHeight = dp(46)
        elevation = dp(8).toFloat()
        setPadding(dp(16), dp(8), dp(16), dp(8))
        background = GradientDrawable().apply {
            setColor(0xFF111722.toInt())
            cornerRadius = dp(36).toFloat()
            setStroke(dp(1), 0xFF334156.toInt())
        }
        addView(ImageView(context).apply {
            id = android.R.id.icon
            bindIcon(item)
        }, dp(22), dp(22))
        fun label(value: String, tint: Int) = TextView(context).apply {
            text = value
            textSize = 14f
            setTextColor(tint)
            setTypeface(typeface, Typeface.BOLD)
            setPadding(dp(9), 0, 0, 0)
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
            maxWidth = dp(130)
        }
        addView(label(providerLabel(item.provider), android.graphics.Color.WHITE))
        addView(label(item.label + if (item.count > 1) " · ${item.count}" else "", item.tint))
        contentDescription = "${providerLabel(item.provider)}，${item.label}"
        setOnClickListener { if (shown == item) open(item) }
        var down = 0f
        setOnTouchListener { v, event ->
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> down = event.rawY
                MotionEvent.ACTION_UP -> {
                    if (down - event.rawY > dp(20)) {
                        queue.fold(item)
                        render()
                    } else if (abs(down - event.rawY) < dp(12)) v.performClick()
                }
            }
            true
        }
    }

    private fun dp(value: Int) = (value * context.resources.displayMetrics.density).roundToInt()
}
