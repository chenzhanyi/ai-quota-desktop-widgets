package com.aiquota.remote

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.os.Bundle
import android.util.TypedValue
import android.view.View
import android.widget.RemoteViews
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

internal fun String.shortCurrency() = replace("CNY ", "¥").replace("USD ", "$")

// OriginOS includes the launcher's title and gutters in the reported widget bounds.
// On its 4-column grid each visible cell adds 74 dp on both axes, with 27 dp of outer spacing.
internal fun widgetSizeDp(width: Int, height: Int, vivo: Boolean): Pair<Int, Int> {
    if (!vivo || width !in 128..272 || (width + 16) % 72 != 0 ||
        height !in 155..585 || (height + 17) % 86 != 0) return width to height
    return ((width + 16) / 72 * 74 - 27) to ((height + 17) / 86 * 74 - 27)
}

internal fun Bundle.widgetSize(context: Context, wide: Boolean = true): Pair<Int, Int> {
    val portrait = context.resources.configuration.orientation != Configuration.ORIENTATION_LANDSCAPE
    val width = getInt(if (portrait) AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH else AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH)
        .takeIf { it > 0 } ?: if (wide) 300 else 145
    val height = getInt(if (portrait) AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT else AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT)
        .takeIf { it > 0 } ?: getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 145).coerceAtLeast(80)
    return widgetSizeDp(width, height, portrait && vivo)
}

class CodexWidget : QuotaWidget()
class ClaudeWidget : QuotaWidget()
class AntigravityWidget : QuotaWidget()
class DeepSeekWidget : QuotaWidget()
class EsimWidget : QuotaWidget()
class GrokWidget : QuotaWidget()
class TokensWidget : QuotaWidget()

open class QuotaWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) =
        update(context, manager, ids.map { it to sources[javaClass] })

    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, options: Bundle) =
        update(context, manager, listOf(id to sources[javaClass]), options)

    companion object {
        private val sources = mapOf<Class<out QuotaWidget>, String?>(
            QuotaWidget::class.java to null,
            CodexWidget::class.java to "codex",
            ClaudeWidget::class.java to "claude",
            AntigravityWidget::class.java to "antigravity",
            DeepSeekWidget::class.java to "deepseek",
            EsimWidget::class.java to "esim",
            GrokWidget::class.java to "grok",
            TokensWidget::class.java to "tokens"
        )

        private val names = mapOf("codex" to "Codex", "claude" to "Claude", "antigravity" to "Antigravity",
            "deepseek" to "DeepSeek", "grok" to "Grok", "esim" to "eSIM", "tokens" to "Token")
        // Only show known sources and amounts, never free-form Mac messages or identifiers.
        private val amount = Regex("""(?:(?:CNY|USD) )?-?[0-9]+(?:\.[0-9]+)?(?:%|[KMB]| [GM]B)?""")

        fun refresh(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val widgets = sources.flatMap { (type, source) ->
                manager.getAppWidgetIds(ComponentName(context, type)).map { it to source }
            }
            update(context, manager, widgets)
        }

        private fun update(context: Context, manager: AppWidgetManager,
                           widgets: List<Pair<Int, String?>>, options: Bundle? = null) {
            if (widgets.isEmpty()) return
            val snapshot = QuotaCache.load(context)
            val intent = Intent(context, MainActivity::class.java)
                .setAction("com.aiquota.remote.OPEN_QUOTA")
                .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            val open = PendingIntent.getActivity(context, 0, intent, PendingIntent.FLAG_IMMUTABLE)
            for ((id, source) in widgets) {
                val size = options ?: manager.getAppWidgetOptions(id)
                val view = if (source == null) render(context, snapshot, size)
                    else QuotaCardRenderer.render(context, source, snapshot, size)
                view.setOnClickPendingIntent(android.R.id.background, open)
                manager.updateAppWidget(id, view)
            }
        }

        private fun render(context: Context, snapshot: RemoteQuotaSnapshot?, size: Bundle): RemoteViews {
            val scale = context.resources.configuration.fontScale.coerceAtLeast(1f)
            val (widthDp, heightDp) = size.widgetSize(context)
            val width = widthDp / scale
            val height = heightDp / scale
            val compact = width < 165
            val cards = snapshot?.cards.orEmpty()
            val denied = cards.filter { it.status == QUOTA_DENIED }.map { it.id }.toSet()
            val rows = names.mapNotNull { (id, name) ->
                if (id in denied) return@mapNotNull null
                val card = cards.firstOrNull { it.id == id } ?: return@mapNotNull null
                val row = card.rows.firstOrNull {
                    it.value.length <= 20 && amount.matches(it.value)
                } ?: return@mapNotNull null
                val title = when {
                    compact -> if (id == "antigravity") "AG" else name
                    id == "antigravity" -> {
                        val group = if (row.label.startsWith("Gemini")) "Gemini" else "C/GPT"
                        group + if ("每週" in row.label) " 每週" else " 5h"
                    }
                    row.label.startsWith("5 小時") -> "$name 5h"
                    row.label.startsWith("每週") -> "$name 每週"
                    id == "tokens" -> "Token 7日"
                    else -> name
                }
                Triple(id, if (card.status == "舊紀錄") "舊 · $title" else title, row)
            }
            val note = when {
                denied.isNotEmpty() -> {
                    val sources = denied.mapNotNull(names::get)
                    val label = if (sources.size > 2 || width < 210) sources.firstOrNull().orEmpty() +
                        (if (sources.size > 1) " 等 " + sources.size + " 項" else "") else sources.joinToString("、")
                    label + "\n" + QUOTA_DENIED
                }
                snapshot == null -> "開啟 App 配對並同步額度"
                rows.isEmpty() -> "Mac 尚無可顯示的額度"
                else -> ""
            }
            val footer = if (note.isEmpty()) 0 else if (width < 215) 48 else 30
            val count = ((height - 35 - footer) / 21).toInt().coerceAtLeast(if (note.isEmpty()) 1 else 0)
            val widget = RemoteViews(context.packageName, R.layout.quota_widget)
            widget.removeAllViews(R.id.quota_rows)
            widget.setViewVisibility(R.id.quota_logo, if (compact) View.GONE else View.VISIBLE)
            widget.setTextViewTextSize(R.id.quota_sync, TypedValue.COMPLEX_UNIT_SP, if (compact) 10f else 11f)
            widget.setTextViewTextSize(R.id.quota_note, TypedValue.COMPLEX_UNIT_SP, if (compact) 11f else 12f)
            widget.setTextViewText(R.id.quota_sync, syncText(snapshot?.updatedAt, width < 215))
            widget.setTextViewText(R.id.quota_note, note)
            widget.setViewVisibility(R.id.quota_note, if (note.isEmpty()) View.GONE else View.VISIBLE)
            widget.setViewVisibility(R.id.quota_rows, if (rows.isEmpty() || count == 0) View.GONE else View.VISIBLE)
            for ((id, name, row) in rows.take(count)) {
                val line = RemoteViews(context.packageName, R.layout.quota_widget_row)
                if (width >= 240) ProviderIcons.get(id)?.let {
                    line.setViewVisibility(R.id.quota_icon, View.VISIBLE)
                    line.setImageViewBitmap(R.id.quota_icon, it)
                }
                line.setTextViewText(R.id.quota_source, name)
                val prefix = when {
                    row.label.endsWith("剩餘") -> "剩 "
                    row.label.endsWith("已用") -> "已用 "
                    else -> ""
                }
                if (compact) {
                    line.setTextViewTextSize(R.id.quota_source, TypedValue.COMPLEX_UNIT_SP, 10f)
                    line.setTextViewTextSize(R.id.quota_value, TypedValue.COMPLEX_UNIT_SP, 10f)
                }
                line.setTextViewText(R.id.quota_value, if (compact) prefix.trim() + row.value.shortCurrency() else prefix + row.value)
                val percent = row.percent
                if (percent != null && percent.isFinite() && width >= 245 && row.value.length <= 8) {
                    line.setProgressBar(R.id.quota_gauge, 100, percent.coerceIn(0.0, 100.0).toInt(), false)
                } else line.setViewVisibility(R.id.quota_gauge, View.GONE)
                widget.addView(R.id.quota_rows, line)
            }
            return widget
        }

        private fun syncText(time: Long?, narrow: Boolean): String {
            if (time == null || time <= 0) return ""
            if (narrow && !RemoteStateBus.state.value.macOnline) return "離線"
            val stale = System.currentTimeMillis() / 1000 - time >= 1800
            val pattern = if (stale && !narrow) "M/d HH:mm" else "HH:mm"
            val prefix = when {
                !RemoteStateBus.state.value.macOnline -> "離線 "
                stale -> if (narrow) "舊 " else "舊資料 · "
                narrow -> ""
                else -> "同步 "
            }
            return prefix + SimpleDateFormat(pattern, Locale.getDefault()).format(Date(time * 1000))
        }
    }
}
