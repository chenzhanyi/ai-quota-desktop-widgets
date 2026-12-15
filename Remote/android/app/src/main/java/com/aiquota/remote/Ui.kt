package com.aiquota.remote

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import java.util.Calendar

private val day = lightColorScheme(
    background = Color(0xFFF3F6FB), surface = Color.White, surfaceVariant = Color(0xFFEDF1F8),
    primary = Color(0xFF2055C9), onPrimary = Color.White, primaryContainer = Color(0xFFDDE8FF),
    onSurface = Color(0xFF16243A), onBackground = Color(0xFF16243A),
    onSurfaceVariant = Color(0xFF50617A), outline = Color(0xFF626F84), outlineVariant = Color(0xFFDDE4EF),
    error = Color(0xFFB5263C),
)
private val night = darkColorScheme(
    background = Color(0xFF0F141F), surface = Color(0xFF1A2230), surfaceVariant = Color(0xFF242F40),
    primary = Color(0xFFA7C6FF), onPrimary = Color(0xFF082C6F), primaryContainer = Color(0xFF253F68),
    onSurface = Color(0xFFEDF3FF), onBackground = Color(0xFFEDF3FF),
    onSurfaceVariant = Color(0xFFB9C6DA), outline = Color(0xFF9CAAC2), outlineVariant = Color(0xFF303C50),
    error = Color(0xFFFFA9B4),
)

@Composable
fun RemoteTheme(dark: Boolean = isSystemInDarkTheme(), content: @Composable () -> Unit) {
    MaterialTheme(colorScheme = if (dark) night else day, content = content)
}

object Ink {
    val Bg @Composable get() = MaterialTheme.colorScheme.background
    val Surface @Composable get() = MaterialTheme.colorScheme.surface
    val SurfaceHi @Composable get() = MaterialTheme.colorScheme.surfaceVariant
    val Stroke @Composable get() = MaterialTheme.colorScheme.outlineVariant
    val StrokeStrong @Composable get() = MaterialTheme.colorScheme.outline.copy(alpha = .46f)
    val Text @Composable get() = MaterialTheme.colorScheme.onSurface
    val TextDim @Composable get() = MaterialTheme.colorScheme.onSurfaceVariant
    val TextFaint @Composable get() = MaterialTheme.colorScheme.outline
    val Accent @Composable get() = MaterialTheme.colorScheme.primary
    val AccentSoft @Composable get() = MaterialTheme.colorScheme.primaryContainer
    val OnAccent @Composable get() = MaterialTheme.colorScheme.onPrimary
    val Dark @Composable get() = Bg.luminance() < .5f
    val Green @Composable get() = if (Dark) Color(0xFF66DFBD) else Color(0xFF007354)
    val Amber @Composable get() = if (Dark) Color(0xFFFFD184) else Color(0xFF8E5000)
    val Red @Composable get() = MaterialTheme.colorScheme.error
}

@Composable
fun providerColor(provider: String) = when (provider.lowercase()) {
    "claude" -> if (Ink.Dark) Color(0xFFFFAD8D) else Color(0xFFAC4725)
    "codex" -> Ink.Green
    "deepseek" -> Ink.Accent
    "antigravity" -> if (Ink.Dark) Color(0xFFC2B2FF) else Color(0xFF6D48BE)
    "grok" -> Ink.Text
    else -> Ink.Accent
}

fun providerLabel(provider: String): String = when (provider.lowercase()) {
    "claude" -> "Claude"
    "codex" -> "Codex"
    "deepseek" -> "DeepSeek"
    "antigravity" -> "Antigravity"
    "grok" -> "Grok Bot"
    else -> provider.replaceFirstChar { it.uppercase() }
}

fun relativeTime(epochSec: Double, nowMs: Long = System.currentTimeMillis()): String {
    if (epochSec <= 0.0) return ""
    val diff = (nowMs / 1000.0 - epochSec).toLong()
    return when {
        diff < 60 -> "剛剛"
        diff < 3600 -> "${diff / 60} 分鐘前"
        diff < 86_400 -> "${diff / 3600} 小時前"
        else -> {
            val cal = Calendar.getInstance().apply { timeInMillis = (epochSec * 1000).toLong() }
            "${cal.get(Calendar.MONTH) + 1}/${cal.get(Calendar.DAY_OF_MONTH)}"
        }
    }
}

@Composable
fun Modifier.surfaceCard(radius: Dp = 22.dp): Modifier = this
    .clip(RoundedCornerShape(radius)).background(Ink.Surface).border(1.dp, Ink.Stroke, RoundedCornerShape(radius))

@Composable
fun ProviderMark(provider: String, size: Dp = 42.dp) {
    val image = ProviderIcons.get(provider)
    if (image != null) {
        Image(image.asImageBitmap(), contentDescription = null, modifier = Modifier.size(size))
        return
    }
    val tint = providerColor(provider)
    val symbol = when (provider.lowercase()) {
        "codex" -> Icons.Default.Code
        "claude" -> Icons.Default.Flare
        "antigravity" -> Icons.Default.AutoAwesome
        "deepseek" -> Icons.Default.Waves
        "grok" -> Icons.Default.Bolt
        else -> Icons.Default.Forum
    }
    Box(Modifier.size(size).clip(RoundedCornerShape(size * .34f)).background(tint.copy(alpha = .11f)),
        contentAlignment = Alignment.Center) {
        Icon(symbol, null, tint = tint, modifier = Modifier.size(size * .57f))
    }
}

@Composable
fun TintChip(text: String, tint: Color, modifier: Modifier = Modifier) {
    Text(text, color = tint, fontSize = 12.sp, fontWeight = FontWeight.Medium,
        maxLines = 1, overflow = TextOverflow.Ellipsis,
        modifier = modifier.clip(RoundedCornerShape(7.dp)).background(tint.copy(alpha = .1f))
            .padding(horizontal = 8.dp, vertical = 3.dp))
}

@Composable
fun SectionLabel(text: String, modifier: Modifier = Modifier) {
    Text(text, color = Ink.TextDim, fontSize = 14.sp, fontWeight = FontWeight.SemiBold,
        modifier = modifier.padding(start = 4.dp, bottom = 6.dp))
}

@Composable
fun Skeleton(modifier: Modifier = Modifier, height: Dp = 14.dp, widthFraction: Float = 1f) {
    Box(modifier.fillMaxWidth(widthFraction).height(height).clip(RoundedCornerShape(8.dp)).background(Ink.Stroke))
}

@Composable
fun StatusNote(message: String, color: Color = Ink.Amber, icon: ImageVector = Icons.Default.Info) {
    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(color.copy(alpha = .09f))
        .padding(14.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(icon, null, tint = color, modifier = Modifier.size(19.dp))
        Spacer(Modifier.width(10.dp))
        Text(message, color = color, fontSize = 14.sp, lineHeight = 21.sp)
    }
}

@Composable
fun EmptyNote(icon: ImageVector, title: String, description: String, action: String? = null, onAction: () -> Unit = {}) {
    Column(Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 40.dp),
        horizontalAlignment = Alignment.CenterHorizontally) {
        Box(Modifier.size(72.dp).background(Ink.AccentSoft, CircleShape), contentAlignment = Alignment.Center) {
            Icon(icon, null, tint = Ink.Accent, modifier = Modifier.size(34.dp))
        }
        Spacer(Modifier.height(20.dp))
        Text(title, color = Ink.Text, fontSize = 21.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
        Spacer(Modifier.height(8.dp))
        Text(description, color = Ink.TextDim, fontSize = 15.sp, lineHeight = 23.sp, textAlign = TextAlign.Center)
        if (action != null) {
            Spacer(Modifier.height(12.dp))
            TextButton(onClick = onAction) { Text(action) }
        }
    }
}

// The Mac's notch becomes a small signal capsule on the phone.
@Composable
fun LinkIllustration(modifier: Modifier = Modifier) {
    val blue = Ink.Accent
    val line = Ink.AccentSoft
    val face = Ink.Surface
    val ink = Ink.Text
    val mint = Ink.Green
    Canvas(modifier) {
        val scale = minOf(size.width / 300f, size.height / 146f)
        val origin = Offset((size.width - 300 * scale) / 2, (size.height - 146 * scale) / 2)
        fun point(x: Float, y: Float) = origin + Offset(x * scale, y * scale)
        fun rect(x: Float, y: Float, w: Float, h: Float, r: Float, color: Color) =
            drawRoundRect(color, point(x,y), Size(w*scale,h*scale), CornerRadius(r*scale))
        fun dot(x: Float, y: Float, r: Float, color: Color) = drawCircle(color, r*scale, point(x,y))
        rect(14f, 27f, 271f, 98f, 49f, line.copy(alpha=.65f))
        rect(32f, 30f, 130f, 85f, 10f, ink)
        rect(36f, 34f, 122f, 79f, 7f, face)
        rect(80f, 32f, 34f, 8f, 4f, ink)
        rect(21f, 112f, 152f, 7f, 4f, ink)
        rect(73f, 112f, 48f, 3f, 2f, face.copy(alpha=.5f))
        rect(58f, 53f, 78f, 16f, 8f, blue)
        for (i in 0..2) dot(71f + i*7f, 61f, 2.1f, face)
        rect(92f, 59f, 32f, 4f, 2f, face)
        rect(58f, 80f, 78f, 5f, 3f, line)
        rect(58f, 90f, 47f, 5f, 3f, line)
        for (i in 0..3) dot(172f + i * 9f, 66f, 2.4f, blue)
        rect(209f, 14f, 62f, 117f, 14f, ink)
        rect(213f, 18f, 54f, 109f, 11f, face)
        rect(232f, 22f, 16f, 5f, 3f, ink)
        rect(224f, 85f, 32f, 5f, 3f, line)
        rect(229f, 95f, 22f, 5f, 3f, line)
        rect(222f, 120f, 36f, 3f, 2f, ink)
        rect(205f, 43f, 78f, 30f, 15f, blue)
        dot(221f,58f,7.5f, face)
        dot(221f,58f,4.5f, mint)
        rect(234f, 52f, 35f, 4f, 2f, face)
        rect(234f, 60f, 23f, 4f, 2f, face.copy(alpha=.65f))
    }
}
