package com.aiquota.remote

import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.runtime.getValue

/** Design tokens shared by every screen. The look mirrors the Mac Task Capsule: ink-black glass, brand-tinted accents. */
object Ink {
    val Bg = Color(0xFF09090D)
    val Surface = Color(0xFF121218)
    val SurfaceHi = Color(0xFF1B1B25)
    val Stroke = Color(0x1FFFFFFF)
    val StrokeStrong = Color(0x38FFFFFF)
    val Text = Color(0xFFF4F4F6)
    val TextDim = Color(0xFFA3A4B2)
    val TextFaint = Color(0xFF6D6E7C)
    val Green = Color(0xFF43DEAE)
    val Amber = Color(0xFFFFD37C)
    val Red = Color(0xFFE5555F)
    val RedDeep = Color(0xFFAE313A)
    val Violet = Color(0xFF7C7FF5)
}

fun providerColor(provider: String): Color = when (provider.lowercase()) {
    "claude" -> Color(0xFFD97757)
    "codex" -> Color(0xFF10A37F)
    "deepseek" -> Color(0xFF4D6BFE)
    "antigravity" -> Color(0xFF4285F4)
    "grok" -> Color(0xFFE5E7EB)
    else -> Ink.Violet
}

fun providerLabel(provider: String): String = when (provider.lowercase()) {
    "claude" -> "Claude"
    "codex" -> "Codex"
    "deepseek" -> "DeepSeek"
    "antigravity" -> "反重力"
    "grok" -> "Grok"
    else -> provider.replaceFirstChar { it.uppercase() }
}

/** "剛剛 / 5 分鐘前 / 3 小時前 / 昨天 / 12/08" */
fun relativeTime(epochSec: Double, nowMs: Long = System.currentTimeMillis()): String {
    if (epochSec <= 0.0) return ""
    val diff = (nowMs / 1000.0 - epochSec).toLong()
    return when {
        diff < 45 -> "剛剛"
        diff < 3600 -> "${diff / 60 + 1} 分鐘前"
        diff < 86_400 -> "${diff / 3600} 小時前"
        diff < 172_800 -> "昨天"
        else -> {
            val cal = java.util.Calendar.getInstance().apply { timeInMillis = (epochSec * 1000).toLong() }
            "${cal.get(java.util.Calendar.MONTH) + 1}/${cal.get(java.util.Calendar.DAY_OF_MONTH)}"
        }
    }
}

fun Modifier.surfaceCard(radius: Dp = 20.dp, fill: Color = Ink.Surface, stroke: Color = Ink.Stroke): Modifier =
    this
        .clip(RoundedCornerShape(radius))
        .background(fill)
        .border(1.dp, stroke, RoundedCornerShape(radius))

@Composable
fun ProviderDot(provider: String, size: Dp = 9.dp) {
    Box(Modifier.size(size).clip(CircleShape).background(providerColor(provider)))
}

/** Small tinted label, e.g. workspace name or source. */
@Composable
fun TintChip(text: String, tint: Color, modifier: Modifier = Modifier) {
    Text(
        text,
        color = tint,
        fontSize = 10.5.sp,
        fontWeight = FontWeight.SemiBold,
        maxLines = 1,
        modifier = modifier
            .clip(RoundedCornerShape(999.dp))
            .background(tint.copy(alpha = 0.14f))
            .padding(horizontal = 8.dp, vertical = 3.dp),
    )
}

/** The segmented dotted gauge from the Mac widgets – used for progress everywhere. */
@Composable
fun DotBar(filled: Int, total: Int, color: Color, modifier: Modifier = Modifier) {
    Row(modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(3.dp)) {
        repeat(total) { idx ->
            Box(
                Modifier
                    .weight(1f)
                    .height(5.dp)
                    .clip(RoundedCornerShape(2.dp))
                    .background(if (idx < filled) color else Color(0x1FFFFFFF)),
            )
        }
    }
}

@Composable
fun Skeleton(modifier: Modifier = Modifier, height: Dp = 14.dp, widthFraction: Float = 1f) {
    val transition = rememberInfiniteTransition(label = "skeleton")
    val a by transition.animateFloat(
        initialValue = 0.35f,
        targetValue = 0.85f,
        animationSpec = infiniteRepeatable(tween(850), RepeatMode.Reverse),
        label = "skeletonAlpha",
    )
    Box(
        modifier
            .fillMaxWidth(widthFraction)
            .height(height)
            .alpha(a)
            .clip(RoundedCornerShape(8.dp))
            .background(Brush.horizontalGradient(listOf(Color(0xFF1E1E28), Color(0xFF2A2A37), Color(0xFF1E1E28)))),
    )
}

@Composable
fun SectionLabel(text: String, modifier: Modifier = Modifier) {
    Text(
        text,
        color = Ink.TextFaint,
        fontSize = 11.sp,
        fontWeight = FontWeight.SemiBold,
        letterSpacing = 0.6.sp,
        modifier = modifier.padding(start = 4.dp, bottom = 6.dp),
    )
}

@Composable
fun Gap(h: Dp = 0.dp, w: Dp = 0.dp) {
    Spacer(Modifier.height(h).width(w))
}
