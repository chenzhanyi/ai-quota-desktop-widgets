package com.aiquota.remote

import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.Send
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.IconButton
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material.icons.filled.ArrowDownward
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.rememberCoroutineScope
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.launch
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay

/** Full-screen transcript viewer for one Mac session, with an async-loaded history and a command composer. */
@Composable
fun ChatScreen(session: RemoteSessionInfo, state: RemoteUiState, onBack: () -> Unit) {
    val provider = session.provider
    val sid = session.id
    val key = RemoteChat.key(provider, sid)
    val chat = state.chats[key] ?: ChatState()
    val brand = providerColor(provider)

    BackHandler(onBack = onBack)

    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val runningNow by rememberUpdatedState(chat.running || chat.sending)
    LaunchedEffect(lifecycle, key, state.macOnline) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            if (state.macOnline) RemoteChat.openChat(provider, sid)
            var elapsed = 0
            while (true) {
                delay(1000L)
                RemoteChat.expireRequests(provider, sid)
                if (state.macOnline && ++elapsed >= (if (runningNow) 3 else 8)) {
                    elapsed = 0
                    RemoteChat.refresh(provider, sid)
                }
            }
        }
    }
    val listState = rememberLazyListState()
    val scope = rememberCoroutineScope()
    var initialScrolled by rememberSaveable(key) { mutableStateOf(false) }
    val pendingText = chat.pendingText?.takeIf { chat.sendError == null }
    val showTyping = chat.running || (pendingText != null && !chat.queued)
    val last = chat.items.size + (if (pendingText != null) 1 else 0) + (if (showTyping) 1 else 0)
    val showJump by remember { derivedStateOf { listState.canScrollForward } }
    LaunchedEffect(chat.items.lastOrNull()?.i, chat.loaded, showTyping, pendingText) {
        if (chat.items.isEmpty() && pendingText == null) return@LaunchedEffect
        if (!initialScrolled) {
            listState.scrollToItem(last)
            initialScrolled = true
        } else if (pendingText != null || (listState.layoutInfo.visibleItemsInfo.lastOrNull()?.index ?: 0) >= last - 2) {
            listState.animateScrollToItem(last)
        }
    }

    Column(
        Modifier
            .fillMaxSize()
            .background(Ink.Surface),
    ) {
        // ----- header
        Row(
            Modifier
                .fillMaxWidth()
                .padding(horizontal = 6.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Box(
                Modifier.size(48.dp).clip(CircleShape).clickable(onClick = onBack),
                contentAlignment = Alignment.Center,
            ) { Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "返回", tint = Ink.Text) }
            ProviderMark(provider, 38.dp)
            Spacer(Modifier.width(10.dp))
            Column(Modifier.weight(1f)) {
                Text(
                    chat.title.ifBlank { session.title.ifBlank { "未命名對話" } },
                    color = Ink.Text, fontSize = 17.sp, fontWeight = FontWeight.Bold,
                    maxLines = 1, overflow = TextOverflow.Ellipsis,
                )
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(
                        buildString {
                            append(providerLabel(provider))
                            if (session.workspace.isNotBlank()) append(" · ").append(session.workspace)
                            if (chat.total > 0) append(" · ").append(chat.total).append(" 則")
                        },
                        color = Ink.TextDim, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis,
                    )
                }
            }
            Box(
                Modifier.size(48.dp).clip(CircleShape).clickable(enabled = state.macOnline && !chat.loading) { RemoteChat.openChat(provider, sid, force = true) },
                contentAlignment = Alignment.Center,
            ) {
                if (chat.loading) {
                    CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp, color = brand)
                } else {
                    Icon(Icons.Default.Refresh, contentDescription = "重新載入", tint = Ink.TextDim)
                }
            }
        }

        HorizontalDivider(color = Ink.Stroke)
        if (!state.macOnline) Banner("Mac 離線，顯示上次同步的訊息。", Ink.Amber)
        else if (chat.loaded && chat.error != null) Banner(chat.error, Ink.Amber)

        // ----- transcript
        Box(Modifier.weight(1f).fillMaxWidth()) {
            when {
                !state.macOnline && !chat.loaded -> CenterNote("Mac 離線", "重新連線後會自動載入對話。")
                !chat.loaded && chat.loading -> ChatSkeleton()
                !chat.loaded && chat.error != null -> CenterNote(
                    title = "無法載入對話",
                    body = chat.error ?: "",
                    action = "重試",
                    onAction = { RemoteChat.openChat(provider, sid, force = true) },
                )
                chat.loaded && chat.items.isEmpty() && pendingText == null -> CenterNote(
                    title = "這個對話還沒有可顯示的訊息",
                    body = "只會顯示文字內容；工具輸出與思考過程不會傳到手機。",
                )
                else -> LazyColumn(
                    state = listState,
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = androidx.compose.foundation.layout.PaddingValues(horizontal = 20.dp, vertical = 14.dp),
                    verticalArrangement = Arrangement.spacedBy(16.dp),
                ) {
                    item(key = "top") {
                        Box(Modifier.fillMaxWidth().padding(vertical = 4.dp), contentAlignment = Alignment.Center) {
                            when {
                                chat.loadingOlder -> CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp, color = brand)
                                chat.hasMore && state.macOnline -> Text(
                                    "載入更早的 ${minOf(chat.from, RemoteChat.PAGE)} 則",
                                    color = brand, fontSize = 12.sp, fontWeight = FontWeight.SemiBold,
                                    modifier = Modifier
                                        .clip(RoundedCornerShape(999.dp))
                                        .background(brand.copy(alpha = 0.12f))
                                        .clickable { RemoteChat.loadOlder(provider, sid) }
                                        .padding(horizontal = 14.dp, vertical = 7.dp),
                                )
                                !chat.hasMore -> Spacer(Modifier.height(2.dp))
                                else -> Unit
                            }
                        }
                    }
                    items(chat.items, key = { it.i }) { item -> MessageRow(item, brand) }
                    if (pendingText != null) {
                        item(key = "pending") {
                            Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.End) {
                                UserBubble(pendingText, faded = true)
                                if (chat.queued) Text("已排入 Codex 佇列，等待原對話接收。", color = Ink.TextDim,
                                    fontSize = 13.sp, modifier = Modifier.padding(top = 4.dp))
                            }
                        }
                    }
                    if (showTyping) {
                        item(key = "typing") { TypingRow(brand) }
                    }
                }
            }
            if (showJump && chat.loaded) IconButton(
                onClick = { scope.launch { listState.animateScrollToItem(last) } },
                modifier = Modifier.align(Alignment.BottomCenter).padding(bottom = 10.dp).size(48.dp)
                    .background(Ink.AccentSoft, CircleShape),
            ) { Icon(Icons.Default.ArrowDownward, "跳到最新訊息", tint = Ink.Accent) }
        }

        // ----- composer
        val canSendProvider = provider in state.sendableProviders
        val blockedReason: String? = when {
            session.readOnly -> "此對話僅供查看"
            !state.macOnline -> "Mac 離線中，無法傳送"
            !state.commandsEnabled -> "唯讀模式 · 可在 Mac 的任務膠囊開啟傳送指令"
            !canSendProvider && provider == "deepseek" -> "請開啟 DeepSeek Harness 並允許 Mac 輔助使用"
            !canSendProvider -> "${providerLabel(provider)} 暫不支援從手機傳送"
            else -> null
        }
        if (provider == "deepseek" && blockedReason == null && chat.sendError == null) {
            Text("請先在 Mac 的 DeepSeek Harness 開啟此對話", color = Ink.TextDim,
                fontSize = 12.sp, modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp))
        }
        Composer(
            blockedReason = blockedReason,
            busy = chat.running || chat.sending,
            error = chat.sendError,
            restoreText = if (chat.sendError != null) chat.pendingText else null,
            onSend = { text -> RemoteChat.sendText(provider, sid, text) },
            draftKey = key,
        )
    }
}

@Composable
private fun Banner(text: String, tint: Color) {
    Text(
        text,
        color = tint,
        fontSize = 12.sp,
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 14.dp, vertical = 2.dp)
            .clip(RoundedCornerShape(12.dp))
            .background(tint.copy(alpha = 0.12f))
            .padding(horizontal = 12.dp, vertical = 8.dp),
    )
}

@Composable
private fun CenterNote(title: String, body: String, action: String? = null, onAction: (() -> Unit)? = null) {
    Column(
        Modifier.fillMaxSize().padding(32.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
    ) {
        Text(title, color = Ink.Text, fontSize = 16.sp, fontWeight = FontWeight.Bold)
        Spacer(Modifier.height(6.dp))
        Text(body, color = Ink.TextDim, fontSize = 12.5.sp, lineHeight = 18.sp)
        if (action != null && onAction != null) {
            Spacer(Modifier.height(14.dp))
            Text(
                action,
                color = Ink.Text, fontSize = 13.sp, fontWeight = FontWeight.SemiBold,
                modifier = Modifier
                    .clip(RoundedCornerShape(999.dp))
                    .background(Ink.SurfaceHi)
                    .border(1.dp, Ink.Stroke, RoundedCornerShape(999.dp))
                    .clickable(onClick = onAction)
                    .padding(horizontal = 20.dp, vertical = 9.dp),
            )
        }
    }
}

@Composable
private fun ChatSkeleton() {
    Column(Modifier.fillMaxSize().padding(14.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
            Skeleton(Modifier.widthIn(max = 220.dp), height = 44.dp, widthFraction = 0.7f)
        }
        Skeleton(height = 16.dp, widthFraction = 0.92f)
        Skeleton(height = 16.dp, widthFraction = 0.78f)
        Skeleton(height = 16.dp, widthFraction = 0.55f)
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
            Skeleton(height = 36.dp, widthFraction = 0.5f)
        }
        Skeleton(height = 16.dp, widthFraction = 0.88f)
        Skeleton(height = 16.dp, widthFraction = 0.64f)
    }
}

@Composable
private fun MessageRow(item: ChatItem, brand: Color) {
    when (item.role) {
        "user" -> UserBubble(item.text)
        "tool" -> ToolLine(item.text)
        "system" -> Text(
            item.text,
            color = Ink.TextFaint, fontSize = 11.sp,
            modifier = Modifier.fillMaxWidth().padding(vertical = 2.dp),
        )
        else -> AssistantBlock(item.text, brand)
    }
}

@Composable
private fun UserBubble(text: String, faded: Boolean = false) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
        SelectionContainer {
            Text(
                text,
                color = Ink.Text,
                fontSize = 16.sp,
                lineHeight = 24.sp,
                modifier = Modifier
                    .widthIn(max = 300.dp)
                    .alpha(if (faded) 0.55f else 1f)
                    .clip(RoundedCornerShape(topStart = 18.dp, topEnd = 18.dp, bottomStart = 18.dp, bottomEnd = 5.dp))
                    .background(Ink.AccentSoft)
                    .padding(horizontal = 14.dp, vertical = 10.dp),
            )
        }
    }
}

@Composable
private fun ToolLine(text: String) {
    Row(
        Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(10.dp))
            .background(Ink.SurfaceHi)
            .padding(horizontal = 10.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text("›", color = Ink.TextFaint, fontSize = 12.sp, fontFamily = FontFamily.Monospace)
        Spacer(Modifier.width(8.dp))
        Text(
            text,
            color = Ink.TextDim,
            fontSize = 13.sp,
            fontFamily = FontFamily.Monospace,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
private fun AssistantBlock(text: String, brand: Color) {
    val blocks = remember(text) { parseBlocks(text) }
    Row(Modifier.fillMaxWidth()) {
        Box(
            Modifier
                .width(2.dp)
                .height(18.dp)
                .clip(RoundedCornerShape(2.dp))
                .background(brand.copy(alpha = 0.7f)),
        )
        Spacer(Modifier.width(10.dp))
        SelectionContainer(Modifier.weight(1f)) {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                blocks.forEach { b ->
                    when (b) {
                        is MdBlock.Code -> Box(
                            Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(12.dp))
                                .background(Ink.SurfaceHi)
                                .border(1.dp, Ink.Stroke, RoundedCornerShape(12.dp))
                                .horizontalScroll(rememberScrollState())
                                .padding(12.dp),
                        ) {
                            Text(b.code, color = Ink.Text, fontSize = 12.sp, fontFamily = FontFamily.Monospace, lineHeight = 17.sp)
                        }
                        is MdBlock.Para -> Text(
                            remember(b.text,brand) { inlineMarkdown(b.text, brand) },
                            color = Ink.Text,
                            fontSize = 16.sp,
                            lineHeight = 25.sp,
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun TypingRow(brand: Color) {
    val t = rememberInfiniteTransition(label = "typing")
    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.padding(start = 12.dp, top = 2.dp)) {
        repeat(3) { n ->
            val a by t.animateFloat(
                initialValue = 0.25f, targetValue = 1f,
                animationSpec = infiniteRepeatable(tween(520, delayMillis = n * 140), RepeatMode.Reverse),
                label = "dot$n",
            )
            Box(Modifier.size(7.dp).alpha(a).clip(CircleShape).background(brand))
            Spacer(Modifier.width(5.dp))
        }
        Spacer(Modifier.width(4.dp))
        Text("Mac 正在處理…", color = Ink.TextDim, fontSize = 13.sp)
    }
}

@Composable
private fun Composer(
    restoreText: String?,
    blockedReason: String?,
    busy: Boolean,
    error: String?,
    onSend: (String) -> Boolean,
    draftKey: String,
) {
    var draft by rememberSaveable(draftKey) { mutableStateOf("") }
    LaunchedEffect(restoreText) { if (draft.isBlank() && restoreText != null) draft = restoreText }
    val enabled = blockedReason == null && !busy
    HorizontalDivider(color = Ink.Stroke)
    Column(
        Modifier
            .fillMaxWidth()
            .background(Ink.Surface)
            .padding(horizontal = 12.dp, vertical = 10.dp),
    ) {
        if (blockedReason != null) {
            Text(blockedReason, color = Ink.Amber, fontSize = 13.sp, modifier = Modifier.padding(bottom = 8.dp, start = 4.dp))
        } else if (error != null) {
            Text(error, color = Ink.Red, fontSize = 13.sp, maxLines = 3, overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(bottom = 8.dp, start = 4.dp))
        }
        if (blockedReason != null && draft.isBlank()) return@Column
        Row(verticalAlignment = Alignment.Bottom) {
            OutlinedTextField(
                value = draft,
                onValueChange = { if (it.length <= 4000) draft = it },
                enabled = true,
                placeholder = { Text(if (busy) "Mac 正在處理…" else "輸入訊息", fontSize = 14.sp) },
                modifier = Modifier.weight(1f),
                maxLines = 5,
                shape = RoundedCornerShape(22.dp),
                colors = OutlinedTextFieldDefaults.colors(
                    focusedBorderColor = Ink.Accent,
                    unfocusedBorderColor = Ink.Stroke,
                    disabledBorderColor = Ink.Stroke,
                    focusedContainerColor = Ink.SurfaceHi,
                    unfocusedContainerColor = Ink.SurfaceHi,
                    disabledContainerColor = Ink.SurfaceHi,
                ),
            )
            Spacer(Modifier.width(8.dp))
            val ready = enabled && draft.isNotBlank()
            Box(
                Modifier
                    .size(52.dp)
                    .clip(CircleShape)
                    .background(if (ready) Ink.Accent else Ink.SurfaceHi)
                    .clickable(enabled = ready) {
                        val text = draft.trim()
                        if (onSend(text)) draft = ""
                    },
                contentAlignment = Alignment.Center,
            ) {
                if (busy) {
                    CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp, color = Ink.Accent)
                } else {
                    Icon(
                        Icons.AutoMirrored.Filled.Send,
                        contentDescription = "傳送",
                        tint = if (ready) Ink.OnAccent else Ink.TextFaint,
                    )
                }
            }
        }
    }
}

// ------------------------------------------------------------------ light markdown

internal sealed interface MdBlock {
    data class Para(val text: String) : MdBlock
    data class Code(val lang: String, val code: String) : MdBlock
}

internal fun parseBlocks(src: String): List<MdBlock> {
    val out = mutableListOf<MdBlock>()
    val lines = src.lines()
    val buf = StringBuilder()
    fun flush() {
        if (buf.isNotBlank()) out += MdBlock.Para(buf.toString().trimEnd())
        buf.clear()
    }
    var i = 0
    while (i < lines.size) {
        val l = lines[i]
        if (l.trimStart().startsWith("```")) {
            flush()
            val lang = l.trim().removePrefix("```").trim()
            val code = StringBuilder()
            i++
            while (i < lines.size && !lines[i].trimStart().startsWith("```")) {
                code.appendLine(lines[i])
                i++
            }
            out += MdBlock.Code(lang, code.toString().trimEnd())
            i++
            continue
        }
        buf.appendLine(l)
        i++
    }
    flush()
    if (out.isEmpty()) out += MdBlock.Para(src)
    return out
}

internal fun inlineMarkdown(text: String, accent: Color): AnnotatedString = buildAnnotatedString {
    val codeBg = accent.copy(alpha = 0.1f)
    val lines = text.lines()
    lines.forEachIndexed { idx, raw ->
        var line = raw
        var headingLevel = 0
        val trimmed = line.trimStart()
        if (trimmed.startsWith("#")) {
            val hashes = trimmed.takeWhile { it == '#' }.length
            if (hashes in 1..4 && trimmed.length > hashes && trimmed[hashes] == ' ') {
                headingLevel = hashes
                line = trimmed.substring(hashes + 1)
            }
        } else if (trimmed.startsWith("- ") || trimmed.startsWith("* ")) {
            val indent = line.length - trimmed.length
            line = " ".repeat(indent) + "• " + trimmed.substring(2)
        }
        val base = if (headingLevel > 0) SpanStyle(fontWeight = FontWeight.Bold, fontSize = (21 - headingLevel).sp) else SpanStyle()
        withStyle(base) {
            var i = 0
            while (i < line.length) {
                if (line.startsWith("**", i)) {
                    val end = line.indexOf("**", i + 2)
                    if (end > i + 2) {
                        withStyle(SpanStyle(fontWeight = FontWeight.Bold)) { append(line.substring(i + 2, end)) }
                        i = end + 2
                        continue
                    }
                }
                if (line[i] == '`') {
                    val end = line.indexOf('`', i + 1)
                    if (end > i + 1) {
                        withStyle(SpanStyle(fontFamily = FontFamily.Monospace, background = codeBg, color = accent)) {
                            append(line.substring(i + 1, end))
                        }
                        i = end + 1
                        continue
                    }
                }
                append(line[i])
                i++
            }
        }
        if (idx < lines.lastIndex) append("\n")
    }
}
