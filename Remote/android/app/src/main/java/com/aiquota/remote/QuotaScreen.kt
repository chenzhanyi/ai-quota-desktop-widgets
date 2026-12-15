package com.aiquota.remote

import android.content.Intent
import android.widget.Toast
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.progressSemantics
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.serialization.Serializable
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

@Serializable
data class RemoteQuotaSnapshot(val updatedAt: Long, val cards: List<RemoteQuotaCard> = emptyList())

internal const val QUOTA_DENIED = "權限不足，請前往 Mac 取得權限"

// A denial wins over any duplicate reading, regardless of the order in the snapshot.
internal fun RemoteQuotaSnapshot.redacted() = copy(cards = cards.groupBy { it.id }.values.map { group ->
    val denied = group.firstOrNull { it.status.startsWith("權限不足") }
    if (denied == null) group.first()
    else RemoteQuotaCard(denied.id, denied.title, status = QUOTA_DENIED)
})

@Serializable
data class RemoteQuotaCard(
    val id: String,
    val title: String = "",
    val badge: String = "",
    val updatedAt: Long? = null,
    val status: String = "",
    val rows: List<RemoteQuotaRow> = emptyList(),
    val footnote: String = "",
    val trend: List<Double> = emptyList(),
    val stats: List<RemoteQuotaRow> = emptyList(),
    val models: List<RemoteQuotaRow> = emptyList(),
)

@Serializable
data class RemoteQuotaRow(
    val label: String = "",
    val value: String = "",
    val percent: Double? = null,
    val detail: String = "",
)

private fun quotaTime(seconds: Long) =
    SimpleDateFormat("M/d HH:mm", Locale.getDefault()).format(Date(seconds * 1000))

@Composable
fun QuotaScreen(snapshot: RemoteQuotaSnapshot?, online: Boolean, onRefresh: () -> Unit, modifier: Modifier = Modifier) {
    val cards = snapshot?.cards.orEmpty()
    var showGuide by rememberSaveable { mutableStateOf(false) }
    if (showGuide) VivoWidgetGuide { showGuide = false }
    LazyColumn(modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 24.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)) {
        if (vivo || cards.isNotEmpty()) item {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                val prefix = if (online) "同步於" else "離線 · 上次同步"
                Text(snapshot?.let { "$prefix ${quotaTime(it.updatedAt)}" }.orEmpty(),
                    Modifier.weight(1f).padding(start = 4.dp),
                    color = if (online) Ink.TextDim else Ink.Amber, fontSize = 14.sp)
                if (vivo) TextButton(onClick = { showGuide = true }) { Text("桌面掛件") }
                if (cards.isNotEmpty()) IconButton(onClick = onRefresh, enabled = online) {
                    Icon(Icons.Outlined.Refresh, "重新整理額度", tint = if (online) Ink.Text else Ink.TextFaint)
                }
            }
        }
        if (cards.isEmpty()) {
            item {
                if (online) EmptyNote(Icons.Outlined.BarChart, "尚無額度資料",
                    "請在 Mac 的「AI 額度」確認資料來源。", "重新整理", onRefresh)
                else EmptyNote(Icons.Outlined.CloudOff, "正在等候 Mac", "重新連線後會同步額度。")
            }
        } else {
            items(cards) { QuotaCard(it) }
        }
    }
}

@Composable
private fun VivoWidgetGuide(onDismiss: () -> Unit) {
    val context = LocalContext.current
    val appName = context.applicationInfo.loadLabel(context.packageManager)
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("桌面掛件") },
        text = { Text("長按桌面空白處，選「添加」→「原子组件」，滑到底部的「应用挂件」，找到「$appName」。\n\n" +
            "要隱藏卡片下方的名稱，請到「桌面设置」→「桌面组件」，關閉「优化三方组件显示效果」。\n\n" +
            "其他第三方掛件的大小和間距也可能改變。重新開啟即可恢復。",
            Modifier.verticalScroll(rememberScrollState())) },
        confirmButton = {
            TextButton(onClick = {
                val page = Intent().setClassName("com.bbk.launcher2", "com.bbk.launcher2.settings.LauncherWidgetPreference")
                runCatching { context.startActivity(page) }.onFailure {
                    Toast.makeText(context, "請長按桌面空白處，選「桌面设置」→「桌面组件」", Toast.LENGTH_LONG).show()
                }
            }) { Text("開啟桌面設定") }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text("關閉") } }
    )
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun QuotaCard(card: RemoteQuotaCard) {
    val usage = card.id == "esim" || card.id == "tokens"
    val tint = if (card.id == "esim") Ink.Green else providerColor(card.id)
    val denied = card.status == QUOTA_DENIED
    Column(Modifier.fillMaxWidth().surfaceCard().padding(16.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            if (usage) {
                Box(Modifier.size(40.dp).background(tint.copy(alpha = .11f), RoundedCornerShape(14.dp)),
                    contentAlignment = Alignment.Center) {
                    Icon(if (card.id == "esim") Icons.Outlined.SimCard else Icons.Outlined.BarChart, null, tint = tint)
                }
            } else ProviderMark(card.id, 40.dp)
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(card.title.ifBlank { providerLabel(card.id) }, color = Ink.Text,
                        fontSize = 18.sp, fontWeight = FontWeight.SemiBold)
                    if (!denied && card.badge.isNotBlank()) TintChip(card.badge, tint)
                }
                if (!denied && card.updatedAt != null) {
                    Text("更新於 ${quotaTime(card.updatedAt)}", color = Ink.TextDim, fontSize = 12.sp)
                }
            }
        }
        if (denied) {
            StatusNote(card.status, icon = Icons.Outlined.Lock)
            return@Column
        }
        if (card.status.isNotBlank()) Text(card.status, color = Ink.TextDim, fontSize = 14.sp)
        card.rows.forEach { row ->
            Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
                FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                    Text(row.label, Modifier.padding(end = 8.dp), color = Ink.TextDim, fontSize = 14.sp)
                    Text(row.value, color = Ink.Text, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
                }
                row.percent?.takeIf { it.isFinite() }?.let { QuotaBar(it, tint) }
                if (row.detail.isNotBlank()) Text(row.detail, color = Ink.TextDim, fontSize = 12.sp)
            }
        }
        val peak = card.trend.maxOrNull() ?: 0.0
        if (peak > 0 && peak.isFinite() && card.trend.size > 1) {
            Canvas(Modifier.fillMaxWidth().height(34.dp)) {
                val step = size.width / card.trend.size
                card.trend.forEachIndexed { i, value ->
                    val ratio = if (value.isFinite() && value > 0) (value / peak).toFloat() else 0f
                    val height = (ratio * size.height).coerceAtLeast(3.dp.toPx())
                    drawRoundRect(if (ratio > 0) tint else tint.copy(alpha = .13f),
                        Offset((i + .12f) * step, size.height - height),
                        Size(step * .76f, height), CornerRadius(3.dp.toPx()))
                }
            }
        }
        if (card.footnote.isNotBlank()) Text(card.footnote, color = Ink.TextDim, fontSize = 13.sp)
    }
}

@Composable
private fun QuotaBar(percent: Double, tint: Color) {
    val progress = (percent / 100).coerceIn(0.0, 1.0).toFloat()
    val track = tint.copy(alpha = .13f)
    Canvas(Modifier.fillMaxWidth().height(7.dp).progressSemantics(progress)) {
        val step = size.width / 28
        repeat(28) { i ->
            val origin = Offset(i * step, 0f)
            val width = step * .78f
            val radius = CornerRadius(2.dp.toPx())
            drawRoundRect(track, origin, Size(width, size.height), radius)
            val fill = (progress * 28 - i).coerceIn(0f, 1f)
            if (fill > 0f) drawRoundRect(tint, origin, Size(width * fill, size.height), radius)
        }
    }
}
