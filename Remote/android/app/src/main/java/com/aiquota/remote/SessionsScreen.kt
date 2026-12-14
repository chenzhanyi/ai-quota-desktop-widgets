package com.aiquota.remote

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay

private val providerOrder = listOf("antigravity", "claude", "codex", "deepseek")

/** 「對話」tab: recent sessions of every AI tool on the Mac, filtered by provider chips. */
@Composable
fun SessionsScreen(state: RemoteUiState, onOpen: (RemoteSessionInfo) -> Unit, modifier: Modifier = Modifier) {
    var filter by rememberSaveable { mutableStateOf("all") }

    LaunchedEffect(state.macOnline) {
        if (state.macOnline) RemoteChat.requestSessions()
    }
    // Unanswered list request → readable error instead of an endless skeleton.
    LaunchedEffect(state.sessionsLoading, state.sessionsRequestedAtMs) {
        if (state.sessionsLoading) {
            delay(14_000L)
            RemoteStateBus.update {
                if (it.sessionsLoading) it.copy(sessionsLoading = false, sessionsError = "Mac 沒有回應，可能已離線或睡眠。") else it
            }
        }
    }

    val providersPresent = remember(state.sessions) {
        providerOrder.filter { p -> state.sessions.any { it.provider == p } } +
            state.sessions.map { it.provider }.distinct().filter { it !in providerOrder }
    }
    val visible = remember(state.sessions, filter) {
        if (filter == "all") state.sessions else state.sessions.filter { it.provider == filter }
    }

    Column(modifier.fillMaxSize()) {
        Row(
            Modifier.fillMaxWidth().padding(start = 4.dp, end = 4.dp, bottom = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Column(Modifier.weight(1f)) {
                Text("對話", color = Ink.Text, fontSize = 24.sp, fontWeight = FontWeight.Bold)
                Text(
                    if (state.sessionsLoaded) "Mac 上最近的 ${state.sessions.size} 個對話" else "同步 Mac 上的 AI 對話",
                    color = Ink.TextDim, fontSize = 12.sp,
                )
            }
            Box(
                Modifier.size(42.dp).clip(CircleShape).background(Ink.Surface).border(1.dp, Ink.Stroke, CircleShape)
                    .clickable(enabled = state.macOnline) { RemoteChat.requestSessions() },
                contentAlignment = Alignment.Center,
            ) {
                if (state.sessionsLoading) {
                    CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp, color = Ink.Violet)
                } else {
                    Icon(Icons.Default.Refresh, contentDescription = "重新整理", tint = Ink.TextDim)
                }
            }
        }

        if (providersPresent.size > 1) {
            Row(
                Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(bottom = 10.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                FilterChipPill("全部", state.sessions.size, "all" == filter, Ink.Violet) { filter = "all" }
                providersPresent.forEach { p ->
                    FilterChipPill(providerLabel(p), state.sessions.count { it.provider == p }, filter == p, providerColor(p)) { filter = p }
                }
            }
        }

        when {
            !state.macOnline && !state.sessionsLoaded -> EmptyNote(
                "Mac 目前離線",
                "Mac 上線後，這裡會列出你在反重力、Claude、Codex 等工具裡的對話。",
            )
            state.sessionsLoading && !state.sessionsLoaded -> Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                repeat(5) { SessionSkeleton() }
            }
            state.sessionsError != null && !state.sessionsLoaded -> EmptyNote(
                "無法取得對話列表",
                state.sessionsError,
                "重試",
            ) { RemoteChat.requestSessions() }
            state.sessionsLoaded && visible.isEmpty() -> EmptyNote(
                "還沒有對話",
                "在 Mac 上用反重力、Claude 或 Codex 開始一段對話後，會出現在這裡。",
            )
            else -> LazyColumn(
                Modifier.fillMaxSize(),
                contentPadding = PaddingValues(bottom = 16.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                items(visible, key = { it.provider + "/" + it.id }) { s -> SessionRow(s) { onOpen(s) } }
            }
        }
    }
}

@Composable
private fun FilterChipPill(label: String, count: Int, selected: Boolean, tint: androidx.compose.ui.graphics.Color, onClick: () -> Unit) {
    Row(
        Modifier
            .clip(RoundedCornerShape(999.dp))
            .background(if (selected) tint.copy(alpha = 0.18f) else Ink.Surface)
            .border(1.dp, if (selected) tint.copy(alpha = 0.7f) else Ink.Stroke, RoundedCornerShape(999.dp))
            .clickable(onClick = onClick)
            .padding(horizontal = 13.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(label, color = if (selected) Ink.Text else Ink.TextDim, fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold)
        Spacer(Modifier.width(6.dp))
        Text("$count", color = if (selected) tint else Ink.TextFaint, fontSize = 11.5.sp, fontWeight = FontWeight.Bold)
    }
}

@Composable
private fun SessionRow(s: RemoteSessionInfo, onClick: () -> Unit) {
    val brand = providerColor(s.provider)
    Row(
        Modifier
            .fillMaxWidth()
            .surfaceCard(18.dp)
            .clickable(onClick = onClick)
            .padding(14.dp),
        verticalAlignment = Alignment.Top,
    ) {
        Box(
            Modifier.size(36.dp).clip(RoundedCornerShape(12.dp)).background(brand.copy(alpha = 0.16f)),
            contentAlignment = Alignment.Center,
        ) { ProviderDot(s.provider, 11.dp) }
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(
                s.title.ifBlank { "未命名對話" },
                color = Ink.Text, fontSize = 14.5.sp, fontWeight = FontWeight.SemiBold,
                maxLines = 2, overflow = TextOverflow.Ellipsis,
            )
            Spacer(Modifier.height(6.dp))
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                TintChip(providerLabel(s.provider), brand)
                if (s.workspace.isNotBlank()) {
                    Text(
                        s.workspace, color = Ink.TextDim, fontSize = 11.5.sp,
                        maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false),
                    )
                }
                if (s.running) TintChip("執行中", Ink.Green)
            }
        }
        Spacer(Modifier.width(8.dp))
        Text(relativeTime(s.updatedAt), color = Ink.TextFaint, fontSize = 11.sp)
    }
}

@Composable
private fun SessionSkeleton() {
    Row(Modifier.fillMaxWidth().surfaceCard(18.dp).padding(14.dp), verticalAlignment = Alignment.CenterVertically) {
        Skeleton(Modifier.size(36.dp), height = 36.dp, widthFraction = 1f)
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Skeleton(height = 14.dp, widthFraction = 0.8f)
            Skeleton(height = 11.dp, widthFraction = 0.4f)
        }
    }
}

@Composable
private fun EmptyNote(title: String, body: String?, action: String? = null, onAction: (() -> Unit)? = null) {
    Column(
        Modifier.fillMaxWidth().surfaceCard(20.dp).padding(22.dp),
        horizontalAlignment = Alignment.Start,
    ) {
        Text(title, color = Ink.Text, fontSize = 15.5.sp, fontWeight = FontWeight.Bold)
        if (!body.isNullOrBlank()) {
            Spacer(Modifier.height(6.dp))
            Text(body, color = Ink.TextDim, fontSize = 12.5.sp, lineHeight = 18.sp)
        }
        if (action != null && onAction != null) {
            Spacer(Modifier.height(14.dp))
            Text(
                action,
                color = Ink.Text, fontSize = 13.sp, fontWeight = FontWeight.SemiBold,
                modifier = Modifier
                    .clip(RoundedCornerShape(999.dp))
                    .background(Ink.SurfaceHi)
                    .clickable(onClick = onAction)
                    .padding(horizontal = 18.dp, vertical = 8.dp),
            )
        }
    }
}
