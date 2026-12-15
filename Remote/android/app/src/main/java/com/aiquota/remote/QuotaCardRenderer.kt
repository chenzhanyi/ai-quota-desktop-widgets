package com.aiquota.remote

import android.content.Context
import android.graphics.*
import android.os.Bundle
import android.view.View
import android.widget.RemoteViews
import java.text.SimpleDateFormat
import java.util.*
import kotlin.math.*

/** Draw content only. The host-sized background owns the rounded corners. Keep an equivalent text description for TalkBack. */
internal object QuotaCardRenderer {
    private val titles = mapOf("codex" to "Codex", "claude" to "Claude", "antigravity" to "Antigravity",
        "deepseek" to "DeepSeek", "tokens" to "Token 總覽", "esim" to "eSIM", "grok" to "Grok Bot")

    fun render(context: Context, id: String, snapshot: RemoteQuotaSnapshot?, size: Bundle): RemoteViews {
        val wide = id !in setOf("esim", "tokens", "grok")
        val (width, height) = size.widgetSize(context, wide)
        val card = snapshot?.cards?.firstOrNull { it.id == id }
        val title = titles.getValue(id)
        val note = when {
            card == null -> "開啟 App 配對並同步額度"
            card.status.startsWith("權限不足") -> QUOTA_DENIED
            card.rows.isEmpty() -> card.status.ifEmpty { "尚無紀錄" }
            else -> ""
        }
        // Bound memory even for tablets and tall resizes. Work in the Mac card's logical units.
        val scale = min(context.resources.displayMetrics.density, 960f / max(width, height))
        val bitmap = Bitmap.createBitmap((width * scale).roundToInt(), (height * scale).roundToInt(), Bitmap.Config.ARGB_8888)
        val w = if ((wide && width >= 205) || width > height * 1.3f) 344f else 164f
        val h = (w * height / width).coerceAtLeast(if (w > 200) 142f else 148f)
        val canvas = Canvas(bitmap).apply { scale(bitmap.width / w, bitmap.height / h) }
        val painter = Card(canvas, w, h, id)
        painter.draw(title, card, note, snapshot?.updatedAt)
        val description = note.ifEmpty { card?.rows?.joinToString("，") { it.label + " " + it.value }.orEmpty() }
        return RemoteViews(context.packageName, R.layout.quota_single).apply {
            setViewVisibility(R.id.quota_placeholder, View.GONE)
            setImageViewBitmap(R.id.quota_canvas, bitmap)
            setContentDescription(R.id.quota_canvas, "$title，$description")
        }
    }

    private class Card(val c: Canvas, val w: Float, val h: Float, val id: String) {
        val ink = 0xfff7f7fa.toInt()
        val sub = 0xffb5b5be.toInt()
        val track = 0xff39393e.toInt()
        val warn = 0xffff555b.toInt()
        val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
        val pad = 15f
        val end = w - pad
        val span = end - pad
        val wide = w > 200
        val accent = brand(id)
        fun brand(key: String) = when (key.lowercase()) {
            "codex" -> 0xff14b797
            "claude" -> 0xffe67850
            "esim" -> 0xff13bed7
            "grok" -> 0xffe3e9ee
            "tokens" -> 0xff9b76ff
            "deepseek" -> 0xff607cff
            else -> 0xff508ffa
        }.toInt()

        fun rect(x: Float, y: Float, width: Float, height: Float, radius: Float, color: Int) {
            paint.color = color
            c.drawRoundRect(x, y, x + width, y + height, radius, radius, paint)
        }

        fun text(s: String, x: Float, y: Float, size: Float = 11f, color: Int = ink,
                 limit: Float = span, right: Boolean = false): Float {
            if (s.isEmpty() || limit < 5) return 0f
            paint.color = color
            paint.typeface = if (color == sub) Typeface.DEFAULT else Typeface.DEFAULT_BOLD
            paint.textSize = size
            val label = if (paint.measureText(s) <= limit) s else
                s.take(paint.breakText(s, true, (limit - paint.measureText("…")).coerceAtLeast(0f), null)) + "…"
            val width = paint.measureText(label)
            c.drawText(label, if (right) x - width else x, y, paint)
            return width
        }

        fun segments(x: Float, y: Float, width: Float, percent: Double?, color: Int, distribution: List<RemoteQuotaRow> = emptyList()) {
            val count = if (width > 200f) 28 else 14
            val step = (width + 2.5f) / count
            val fraction = (percent ?: 0.0).coerceIn(0.0, 100.0) / 100
            for (i in 0 until count) {
                var fill = if (i < (fraction * count).roundToInt()) color else track
                if (distribution.isNotEmpty()) {
                    var value = (i + .5) * 100 / count
                    distribution.firstOrNull { value -= it.percent ?: 0.0; value <= 0 }?.let { fill = brand(it.label) }
                }
                rect(x + i * step, y, step - 2.5f, 6f, 2f, fill)
            }
        }

        fun chart(a: RemoteQuotaCard, x: Float, y: Float, width: Float, height: Float, dayLabels: Boolean = false) {
            val peak = a.trend.maxOrNull()?.takeIf { it > 0 } ?: return
            val step = (width + 4f) / a.trend.size
            val date = Calendar.getInstance().apply {
                timeInMillis = (a.updatedAt ?: 0) * 1000
                add(Calendar.DATE, 1 - a.trend.size)
            }
            a.trend.forEachIndexed { i, n ->
                val bar = max(2f, (n / peak).toFloat() * height)
                rect(x + i * step, y - bar, step - 4f, bar, 2f, if (n > 0) accent else track)
                if (dayLabels) {
                    text(date.get(Calendar.DATE).toString(), x + (i + .5f) * step - 8, y + 12, 9f, sub)
                    date.add(Calendar.DATE, 1)
                }
            }
        }

        fun draw(title: String, a: RemoteQuotaCard?, note: String, synced: Long?) {
            val icon = ProviderIcons.get(id)
            if (icon != null) c.drawBitmap(icon, null, RectF(14f, 14f, 35f, 35f), paint)
            else {
                rect(pad, 15f, 19f, 19f, 5f, (accent and 0xffffff) or 0x27000000)
                if (id == "tokens") repeat(4) { i ->
                    val bar = listOf(7f, 12f, 9f, 5f)[i]
                    rect(18f + i * 3.5f, 30 - bar, 2.5f, bar, 1f, accent)
                } else if (id == "esim") {
                    rect(24f, 24f, 1.4f, 7f, .7f, accent)
                    rect(23f, 21f, 3.4f, 3.4f, 2f, accent)
                    paint.style = Paint.Style.STROKE
                    paint.strokeWidth = 1.2f
                    for (r in listOf(4.1f, 7f)) for (start in listOf(-42f, 138f))
                        c.drawArc(24.7f-r, 23-r, 24.7f+r, 23+r, start, 84f, false, paint)
                    paint.style = Paint.Style.FILL
                } else text(title.take(1), 19f, 29f, 13f, accent)
            }
            val titleWidth = text(title, 41f, 29f, 13.5f, limit = w - 52)
            val old = synced != null && System.currentTimeMillis() / 1000 - synced >= 1800
            val offline = !RemoteStateBus.state.value.macOnline
            val stamp = a?.updatedAt ?: synced
            if (wide && stamp != null && note.isEmpty()) {
                val time = SimpleDateFormat("HH:mm", Locale.getDefault()).format(Date(stamp * 1000))
                text(if (offline) "離線 $time" else if (old) "上次 $time" else time, end, 28f, 10f, sub, right = true)
            }
            if (a == null || note.isNotEmpty()) {
                if (note == QUOTA_DENIED || a == null) {
                    val denied = note == QUOTA_DENIED
                    text(if (denied) "權限不足" else "尚未同步額度", pad, h / 2 + 3, 14f)
                    text(if (denied) "請前往 Mac 取得權限" else "點一下開啟 App 配對", pad, h / 2 + 23, 11f, sub)
                } else text(note, pad, h / 2 + 15, if (wide) 13f else 11f, sub)
                return
            }
            val badge = a.status.ifEmpty { if (id == "antigravity") "剩餘額度" else a.badge }
            if (wide && badge.isNotBlank()) {
                val x = 48f + titleWidth
                val color = if (a.status == "餘額偏低") warn else accent
                paint.textSize = 10f
                paint.typeface = Typeface.DEFAULT_BOLD
                rect(x, 16f, min(105f, paint.measureText(badge) + 13f), 17f, 8.5f, (color and 0xffffff) or 0x24000000)
                text(badge, x + 6, 28f, 10f, color, 93f)
            }
            if (!wide && id in listOf("antigravity", "codex", "claude") && a.rows.size > 1)
                compactLimits(a, offline, old)
            else if (!wide || id in listOf("tokens", "esim", "grok")) compact(a, old, offline)
            else if (id == "deepseek") balance(a) else limits(a)
        }

        fun compactLimits(a: RemoteQuotaCard, offline: Boolean, old: Boolean) {
            val rows = a.rows.take(4)
            val status = when {
                offline -> "離線"
                old -> "舊紀錄"
                else -> a.status
            }
            if (status.isNotEmpty()) text(status, end, 28f, 9f, sub, 32f, true)
            val step = min(43f, (h - 54f) / rows.size)
            rows.forEachIndexed { i, row ->
                val y = (if (rows.size == 2) 59f else 51f) + i * step
                val label = row.label.replace("Claude & GPT", "C/GPT").replace("5 小時", "5h").replace("每週", "週")
                val low = label.endsWith("剩餘") && (row.percent ?: 100.0) <= 10
                text(label, pad, y, 10.5f, limit = span - 38)
                text(row.value, end, y, 11f, if (low) warn else ink, 37f, true)
                if (row.percent != null) segments(pad, y + 5, span, row.percent, if (low) warn else accent)
            }
            if (rows.size == 2) a.stats.firstOrNull()?.let {
                text("近 7 天 ${it.value} Token", pad, h - 20, 10.5f, sub)
            }
            if (h > 214) chart(a, pad, h - 43f, span, h - 96 - step * rows.size)
        }

        fun compact(a: RemoteQuotaCard, old: Boolean, offline: Boolean) {
            val r = a.rows.first()
            val p = r.percent
            val tokens = id == "tokens"
            val extra = a.rows.drop(1)
            val label = when {
                tokens -> "近 7 天合計"
                id == "esim" -> "已用流量"
                else -> r.label
            }
            val status = when {
                offline -> "離線"
                old -> "舊紀錄"
                else -> a.status
            }
            text(if (!wide && status.isNotEmpty()) "$label · $status" else label, pad, 54f, 10.5f, sub)
            val value = r.value.shortCurrency()
            text(value, pad, 83f, if (value.length > 8) 19f else 23f)
            segments(pad, 95f, if (wide) 134f else span, p, accent, if (tokens) extra else emptyList())
            if (wide && a.trend.any { it > 0 }) {
                text(when(id) { "esim" -> "近 7 天流量 · GB"; "grok" -> "近 7 天互動"; else -> "近 7 天 Token" }, 174f, 54f, 10f, sub)
                chart(a, 174f, h - 31, end - 174, h - 99, true)
            }
            if (tokens) extra.take(4).forEachIndexed { i, item ->
                val x = pad + (i % 2) * 69f
                val y = 122 + (i / 2) * 19f
                val name = when (item.label) { "Antigravity" -> "AG"; "DeepSeek" -> "DS"; else -> item.label }
                rect(x, y - 7, 5f, 5f, 3f, brand(item.label))
                text("$name ${item.percent?.roundToInt()}%", x + 8, y, 9.5f, sub, 60f)
            } else {
                val second = extra.firstOrNull()
                if (id == "esim") {
                    text(second?.detail.orEmpty(), pad, 122f, 10.5f, sub, 95f)
                    p?.let { text("${it.roundToInt()}%", 149f, 122f, 11f, right = true) }
                    text(second?.let { "剩餘 ${it.value}" }.orEmpty(), pad, 141f, 10.5f, sub)
                } else {
                    text(second?.label.orEmpty(), pad, 122f, 10f, sub, 64f)
                    text(second?.value.orEmpty().shortCurrency(), 149f, 122f, 11f, right = true)
                    val detail = if (id == "deepseek" && extra.size > 1) "近 7 天 " + extra[1].value.shortCurrency()
                        else r.detail.ifEmpty { a.footnote }
                    text(detail, pad, 141f, 10f, sub, 134f)
                }
            }
            if (!wide && h > 200) chart(a, pad, h - 28f, span, h - 185f, true)
        }

        fun balance(a: RemoteQuotaCard) {
            val row = a.rows.first()
            text(row.label, pad, 66f, 11f, sub)
            val amount = row.value.shortCurrency()
            text(amount, pad, 91f, 20f, if (a.status == "餘額偏低") warn else ink, 130f)
            if (h < 225) chart(a, 153f, 80f, end - 153f, 34f)
            if (row.percent != null) segments(153f, 88f, end - 153f, row.percent, accent)
            text(row.detail.shortCurrency(), pad, 111f, 10.5f, sub)
            text(a.rows.drop(1).take(3).joinToString("   ") {
                it.label.removeSuffix("花費") + " " + it.value.shortCurrency()
            }, pad, 134f, 10.5f, sub)
            if (h >= 225f) {
                text(a.footnote, pad, 169f, 11f, sub)
                chart(a, pad, h - 27, span, h - 207f, true)
            }
        }

        fun limits(a: RemoteQuotaCard) {
            val large = h >= 235f
            val grid = !large && a.rows.size > 2
            val rows = a.rows.take(4).let { list ->
                if (id != "antigravity") list else list.sortedBy {
                    val group = if (it.label.startsWith("Gemini")) 0 else 1
                    val period = if ("每週" in it.label) 0 else 1
                    if (grid) period * 2 + group else group * 2 + period
                }
            }
            val step = if (large) 35f else (h - 70) / 2
            rows.forEachIndexed { i, r ->
                val x = pad + (if (grid && i % 2 == 1) 165f else 0f)
                val y = (if (large) 55f else 60f) + step * (if (grid) i / 2 else i)
                val width = if (grid) 149f else span
                val low = r.label.endsWith("剩餘") && (r.percent ?: 100.0) <= 10
                val color = if (low) warn else accent
                val label = when {
                    !grid -> r.label
                    id == "antigravity" -> r.label.replace("Claude & GPT", "C/GPT")
                        .replace("每週", "週").replace("5 小時", "5h").removeSuffix("剩餘")
                    else -> r.label.replace("5 小時", "5h")
                }
                val used = text(label, x, y, if (grid) 10.5f else 11.5f, limit = width - 46)
                val detail = when {
                    !grid -> r.detail
                    "5 小時" in r.label -> r.detail.substringAfterLast(" ")
                    else -> r.detail.removePrefix("重置 ").substringBefore(" ")
                }
                if (used + 75 < width) text(detail, x + used + 6, y, 10f, sub, width - used - 49)
                text(r.value, x + width, y, 11.5f, if (low) warn else ink, 42f, true)
                if (r.percent != null) segments(x, y + 8, width, r.percent, color)
            }
            val stats = a.stats
            val summary = stats.firstOrNull()?.value
            if (!large) {
                if (rows.size == 1 && a.trend.isNotEmpty()) {
                    text("近 7 天 Token 趨勢", pad, 58 + step, 10.5f, sub)
                    chart(a, 201f, 62 + step, end - 201, 22f)
                }
                text(stats.getOrNull(1)?.let { "今日 ${it.value}  ·  ${stats.getOrNull(2)?.value ?: "—"} 會話" }
                    ?: a.footnote, pad, h - 15, 10f, sub, if (summary == null) span else 195f)
                if (summary != null) text("近 7 天 $summary", end, h - 15, 10.5f, sub, right = true)
                return
            }
            var y = 57f + rows.size * step
            if (stats.isNotEmpty() && h - y >= 53) {
                val block = (span - 18) / 3
                stats.take(3).forEachIndexed { i, r ->
                    val x = pad + i * (block + 9)
                    rect(x, y, block, 44f, 10f, 0xff303034.toInt())
                    text(r.label, x + 9, y + 16, 10f, sub, block - 16)
                    text(r.value, x + 9, y + 36, 15f, limit = block - 16)
                }
                y += 50
            }
            if (a.trend.isNotEmpty() && h - y >= 70) {
                val space = (h - y - 12 - if (a.models.isEmpty()) 0 else 30 + 30 * a.models.size).coerceIn(65f, 112f)
                text("每日 Token 趨勢", pad, y + 15, 11f, sub)
                chart(a, pad, y + space - 18, span, space - 43, true)
                y += space + 6
            }
            if (a.models.isEmpty() || h - y < 64) return
            rect(pad, y, span, .7f, .3f, track)
            text("模型分布（近 7 天）", pad, y + 22, 11f, sub)
            y += 43
            for (r in a.models.take(4)) {
                if (y > h - 15) break
                val p = r.percent ?: continue
                text(r.label, pad, y, 10.5f, limit = 198f)
                val percent = if (p < 10) String.format(Locale.ROOT, "%.1f", p) else p.roundToInt().toString()
                text("${r.value} · $percent%", end, y, 10.5f, sub, right = true)
                rect(pad, y + 6, span, 4f, 2f, track)
                rect(pad, y + 6, span * p.coerceIn(0.0, 100.0).toFloat() / 100, 4f, 2f, accent)
                y += 30
            }
        }
    }
}
