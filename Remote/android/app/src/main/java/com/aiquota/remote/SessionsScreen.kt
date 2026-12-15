package com.aiquota.remote

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay

internal fun visibleSessions(sessions: List<RemoteSessionInfo>, query: String, filter: String?): List<RemoteSessionInfo> {
    val terms = query.trim().split(Regex("\\s+"))
    // Older Macs may list a Claude session under several projects. Keep the same
    // first entry used when opening a chat, before search or grouping by status.
    return sessions.distinctBy { RemoteChat.key(it.provider, it.id) }.filter { session ->
        (filter == null || session.provider == filter) && terms.all { term ->
            session.title.contains(term, true) || session.workspace.contains(term, true) ||
                session.provider.contains(term, true) || (session.provider == "antigravity" && "反重力".contains(term))
        }
    }.sortedWith(compareByDescending<RemoteSessionInfo> { it.running }.thenByDescending { it.updatedAt })
}

@Composable
fun SessionsScreen(state: RemoteUiState, onOpen: (RemoteSessionInfo) -> Unit, modifier: Modifier = Modifier) {
    var filter by rememberSaveable { mutableStateOf<String?>(null) }
    var query by rememberSaveable { mutableStateOf("") }
    val focus = LocalFocusManager.current
    LaunchedEffect(state.macOnline) {
        if (state.macOnline && !state.sessionsLoading) RemoteChat.requestSessions()
    }
    LaunchedEffect(state.sessionsReqId) {
        if (state.sessionsLoading) {
            val id = state.sessionsReqId
            delay((state.sessionsRequestedAtMs + 14_000 - System.currentTimeMillis()).coerceAtLeast(0L))
            RemoteStateBus.update {
                if (it.sessionsLoading && id == it.sessionsReqId)
                    it.copy(sessionsLoading = false, sessionsReqId = null, sessionsError = "Mac 沒有回應，請確認連線後再試。")
                else it
            }
        }
    }
    val providers = remember(state.sessions) { state.sessions.map { it.provider }.distinct().sortedBy { providerLabel(it) } }
    LaunchedEffect(providers) { if (state.sessionsLoaded && filter !in providers) filter = null }
    val visible = remember(state.sessions, query, filter) { visibleSessions(state.sessions, query, filter) }
    val list = rememberLazyListState()
    var previous by remember { mutableStateOf(filter to query) }
    LaunchedEffect(filter, query) {
        if (previous != (filter to query)) list.scrollToItem(0)
        previous = filter to query
    }
    Column(modifier.fillMaxSize()) {
        BasicTextField(value = query, onValueChange = { query = it.take(128) }, singleLine = true,
            textStyle = TextStyle(color = Ink.Text, fontSize = 16.sp), cursorBrush = SolidColor(Ink.Accent),
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
            keyboardActions = KeyboardActions(onSearch = { focus.clearFocus() }),
            modifier = Modifier.fillMaxWidth().surfaceCard(16.dp),
            decorationBox = { inner ->
                Row(Modifier.heightIn(min = 50.dp).padding(start = 14.dp), verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Outlined.Search, "搜尋", tint = Ink.TextFaint)
                    Box(Modifier.weight(1f).padding(horizontal = 10.dp)) {
                        if (query.isEmpty()) Text("搜尋對話、專案或平台", color = Ink.TextFaint, fontSize = 15.sp)
                        inner()
                    }
                    if (query.isNotEmpty()) IconButton(onClick = { query = "" }) {
                        Icon(Icons.Outlined.Close, "清除搜尋", tint = Ink.TextDim)
                    }
                }
            })
        if (providers.size > 1) {
            Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(top = 9.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                (listOf(null) + providers).forEach { p ->
                    FilterChip(selected = filter == p, onClick = { filter = p; focus.clearFocus() },
                        label = { Text(if (p == null) "全部" else providerLabel(p), fontSize = 14.sp) },
                        shape = RoundedCornerShape(24.dp), border = null,
                        colors = FilterChipDefaults.filterChipColors(containerColor = Ink.SurfaceHi, labelColor = Ink.TextDim,
                            selectedContainerColor = Ink.Accent, selectedLabelColor = Ink.OnAccent))
                }
            }
        }
        Spacer(Modifier.height(12.dp))
        if (!state.macOnline && state.sessionsLoaded) StatusNote("Mac 離線，顯示上次同步的對話。")
        if (state.sessionsLoaded && state.sessionsError != null) StatusNote(state.sessionsError)
        when {
            !state.macOnline && !state.sessionsLoaded -> EmptyNote(Icons.Outlined.CloudOff,
                "正在等候 Mac", "確認 Mac 已喚醒，並在「任務膠囊」開啟遠端同步。")
            state.sessionsLoading && !state.sessionsLoaded -> repeat(5) {
                Row(Modifier.padding(14.dp), verticalAlignment = Alignment.CenterVertically) {
                    Skeleton(Modifier.size(42.dp), height = 42.dp)
                    Column(Modifier.weight(1f).padding(start = 12.dp), verticalArrangement = Arrangement.spacedBy(9.dp)) {
                        Skeleton(widthFraction = .8f)
                        Skeleton(height = 11.dp, widthFraction = .5f)
                    }
                }
            }
            state.sessionsError != null && !state.sessionsLoaded -> EmptyNote(Icons.Outlined.CloudOff,
                "無法取得對話", state.sessionsError, "重試") { RemoteChat.requestSessions() }
            state.sessionsLoaded && visible.isEmpty() -> {
                if (query.isNotBlank() || filter != null) EmptyNote(Icons.Outlined.SearchOff, "找不到符合的對話",
                    "試試其他關鍵字，或清除篩選條件。", "清除篩選") { query = ""; filter = null; focus.clearFocus() }
                else EmptyNote(Icons.Outlined.Forum, "還沒有對話", "在 Mac 上開始一段 AI 對話，再回到這裡重新整理。")
            }
            else -> LazyColumn(Modifier.fillMaxSize(), state = list, contentPadding = PaddingValues(bottom = 20.dp)) {
                val groups = visible.groupBy { it.running }
                groups.forEach { (running, sessions) ->
                    item(key = "section:$running") {
                        SectionLabel(if (running) "執行中 · ${sessions.size}" else if (query.isBlank()) "最近對話" else "搜尋結果 · ${sessions.size}",
                            Modifier.padding(top = if (running || groups.size == 1) 2.dp else 20.dp, bottom = 4.dp))
                    }
                    items(sessions, key = { RemoteChat.key(it.provider, it.id) }) { s ->
                        val first = s == sessions.first()
                        val last = s == sessions.last()
                        val radius = RoundedCornerShape(if (first) 20.dp else 0.dp, if (first) 20.dp else 0.dp,
                            if (last) 20.dp else 0.dp, if (last) 20.dp else 0.dp)
                        Column(Modifier.fillMaxWidth().clip(radius).background(Ink.Surface)
                            .clickable { focus.clearFocus(); onOpen(s) }) {
                            Row(Modifier.padding(horizontal = 16.dp, vertical = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                                ProviderMark(s.provider)
                                Spacer(Modifier.width(12.dp))
                                Column(Modifier.weight(1f)) {
                                    Text(s.title.ifBlank { "未命名對話" }, color = Ink.Text,
                                        fontSize = 16.sp, lineHeight = 23.sp, fontWeight = FontWeight.SemiBold,
                                        maxLines = 2, overflow = TextOverflow.Ellipsis)
                                    Spacer(Modifier.height(5.dp))
                                    Row(verticalAlignment = Alignment.CenterVertically) {
                                        Text(providerLabel(s.provider), color = providerColor(s.provider), fontSize = 13.sp,
                                            fontWeight = FontWeight.Medium)
                                        if (s.workspace.isNotBlank()) Text("  ·  ${s.workspace}", color = Ink.TextDim,
                                            fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis,
                                            modifier = Modifier.weight(1f))
                                    }
                                }
                                Spacer(Modifier.width(9.dp))
                                if (s.running) CircularProgressIndicator(modifier = Modifier.size(18.dp), strokeWidth = 2.dp)
                                else Text(relativeTime(s.updatedAt), color = Ink.TextFaint, fontSize = 12.sp)
                            }
                            if (!last) HorizontalDivider(Modifier.padding(start = 70.dp), color = Ink.Stroke)
                        }
                    }
                }
            }
        }
    }
}
