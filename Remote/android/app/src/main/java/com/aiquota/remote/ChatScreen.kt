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
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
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
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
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

    LaunchedEffect(key) { RemoteChat.openChat(provider, sid) }

    // Re-open when the Mac comes back online while this screen is visible.
    LaunchedEffect(state.macOnline) {
        if (state.macOnline) RemoteChat.openChat(provider, sid)
    }

    // Silent polling – Mac answers "unchanged" when nothing new was written, so this stays cheap.
    val runningNow by rememberUpdatedState(chat.running)
    val macOnlineNow by rememberUpdatedState(state.macOnline)
    LaunchedEffect(key) {
        while (true) {
            delay(if (runningNow) 3000L else 8000L)
            if (macOnlineNow) RemoteChat.refresh(provider, sid)
        }
    }

    // A request that never gets answered becomes a readable error instead of an endless spinner.
    LaunchedEffect(chat.loading, chat.requestedAtMs) {
        if (chat.loading && !chat.loaded) {
            delay(14_000L)
            RemoteStateBus.update { st ->
                val cur = st.chats[key] ?: return@update st
                if (cur.loading && !cur.loaded) {
                    st.copy(chats = st.chats + (key to cur.copy(loading = false, error = "Mac 沒有回應，可能已離線或睡眠。")))
                } else st
            }
        }
    }

    val listState = rememberLazyListState()
    var initialScrolled by remember(key) { mutableStateOf(false) }
    var pendingText by remember(key) { mutableStateOf<String?>(null) }
    var pendingBaseTotal by remember(key) { mutableIntStateOf(0) }

    val itemCount = 1 + chat.items.size + (if (chat.running || pendingText != null) 1 else 0)
    LaunchedEffect(chat.items.lastOrNull()?.i, chat.loaded, chat.running, pendingText) {
        if (chat.items.isEmpty() && pendingText == null) return@LaunchedEffect
        val last = itemCount - 1
        if (!initialScrolled) {
            listState.scrollToItem(last)
            initialScrolled = true
        } else {
            val visibleLast = listState.layoutInfo.visibleItemsInfo.lastOrNull()?.index ?: 0
            if (visibleLast >= last - 3) listState.animateScrollToItem(last)
        }
    }

    // Drop the optimistic bubble once the real user message lands in the transcript (or sending failed).
    LaunchedEffect(chat.items.size, chat.sendError, chat.running, chat.total) {
        val p = pendingText ?: return@LaunchedEffect
        val landed = chat.items.any { it.role == "user" && it.i >= pendingBaseTotal && it.text.trim() == p.trim() }
        if (landed || chat.sendError != null || (!chat.running && !chat.sending && chat.total > pendingBaseTotal)) {
            pendingText = null
        }
    }

    Column(
        Modifier
            .fillMaxSize()
            .background(Ink.Bg)
            .statusBarsPadding()
            .imePadding()
            .navigationBarsPadding(),
    ) {
        // ----- header
        Row(
            Modifier
                .fillMaxWidth()
                .padding(horizontal = 6.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Box(
                Modifier.size(42.dp).clip(CircleShape).clickable(onClick = onBack),
                contentAlignment = Alignment.Center,
            ) { Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "返回", tint = Ink.Text) }
            Spacer(Modifier.width(2.dp))
            Column(Modifier.weight(1f)) {
                Text(
                    chat.title.ifBlank { session.title.ifBlank { "未命名對話" } },
                    color = Ink.Text, fontSize = 15.5.sp, fontWeight = FontWeight.Bold,
                    maxLines = 1, overflow = TextOverflow.Ellipsis,
                )
                Row(verticalAlignment = Alignment.CenterVertically) {
                    ProviderDot(provider, 7.dp)
                    Spacer(Modifier.width(6.dp))
                    Text(
                        buildString {
                            append(providerLabel(provider))
                            if (session.workspace.isNotBlank()) append(" · ").append(session.workspace)
                            if (chat.total > 0) append(" · ").append(chat.total).append(" 則")
                        },
                        color = Ink.TextDim, fontSize = 11.5.sp, maxLines = 1, overflow = TextOverflow.Ellipsis,
                    )
                }
            }
            Box(
                Modifier.size(42.dp).clip(CircleShape).clickable { RemoteChat.openChat(provider, sid, force = true) },
                contentAlignment = Alignment.Center,
            ) {
                if (chat.loading) {
                    CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp, color = brand)
                } else {
                    Icon(Icons.Default.Refresh, contentDescription = "重新載入", tint = Ink.TextDim)
                }
            }
        }

        if (!state.macOnline) {
            Banner("Mac 目前離線，內容可能不是最新。", Ink.Amber)
        }

        // ----- transcript
        Box(Modifier.weight(1f).fillMaxWidth()) {
            when {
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
                    contentPadding = androidx.compose.foundation.layout.PaddingValues(horizontal = 14.dp, vertical = 10.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    item(key = "top") {
                        Box(Modifier.fillMaxWidth().padding(vertical = 4.dp), contentAlignment = Alignment.Center) {
                            when {
                                chat.loadingOlder -> CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp, color = brand)
                                chat.hasMore -> Text(
                                    "載入更早的 ${minOf(chat.from, RemoteChat.PAGE)} 則",
                                    color = brand, fontSize = 12.sp, fontWeight = FontWeight.SemiBold,
                                    modifier = Modifier
                                        .clip(RoundedCornerShape(999.dp))
                                        .background(brand.copy(alpha = 0.12f))
                                        .clickable { RemoteChat.loadOlder(provider, sid) }
                                        .padding(horizontal = 14.dp, vertical = 7.dp),
                                )
                                else -> Text("— 對話開頭 —", color = Ink.TextFaint, fontSize = 11.sp)
                            }
                        }
                    }
                    items(chat.items, key = { it.i }) { item -> MessageRow(item, brand) }
                    if (pendingText != null) {
                        item(key = "pending") { UserBubble(pendingText.orEmpty(), brand, faded = true) }
                    }
                    if (chat.running || pendingText != null) {
                        item(key = "typing") { TypingRow(brand) }
                    }
                }
            }
        }

        // ----- composer
        val canSendProvider = provider in state.sendableProviders
        val blockedReason: String? = when {
            !state.macOnline -> "Mac 離線中，無法傳送"
            !state.commandsEnabled -> "Mac 端未開啟「允許手機傳送文字指令」，目前僅能查看"
            !canSendProvider -> "${providerLabel(provider)} 暫不支援從手機傳送"
            else -> null
        }
        Composer(
            brand = brand,
            blockedReason = blockedReason,
            busy = chat.running || chat.sending,
            error = chat.sendError,
            onSend = { text ->
                pendingBaseTotal = chat.total
                pendingText = text
                RemoteChat.sendText(provider, sid, text)
            },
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
        "user" -> UserBubble(item.text, brand)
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
private fun UserBubble(text: String, brand: Color, faded: Boolean = false) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
        SelectionContainer {
            Text(
                text,
                color = Ink.Text,
                fontSize = 14.5.sp,
                lineHeight = 21.sp,
                modifier = Modifier
                    .widthIn(max = 300.dp)
                    .alpha(if (faded) 0.55f else 1f)
                    .clip(RoundedCornerShape(topStart = 18.dp, topEnd = 18.dp, bottomStart = 18.dp, bottomEnd = 5.dp))
                    .background(brand.copy(alpha = 0.20f))
                    .border(1.dp, brand.copy(alpha = 0.38f), RoundedCornerShape(topStart = 18.dp, topEnd = 18.dp, bottomStart = 18.dp, bottomEnd = 5.dp))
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
            .background(Color(0x0FFFFFFF))
            .padding(horizontal = 10.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text("›", color = Ink.TextFaint, fontSize = 12.sp, fontFamily = FontFamily.Monospace)
        Spacer(Modifier.width(8.dp))
        Text(
            text,
            color = Ink.TextDim,
            fontSize = 11.5.sp,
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
                                .background(Color(0xFF0F0F15))
                                .border(1.dp, Ink.Stroke, RoundedCornerShape(12.dp))
                                .horizontalScroll(rememberScrollState())
                                .padding(12.dp),
                        ) {
                            Text(b.code, color = Color(0xFFD7D8E4), fontSize = 12.sp, fontFamily = FontFamily.Monospace, lineHeight = 17.sp)
                        }
                        is MdBlock.Para -> Text(
                            remember(b.text) { inlineMarkdown(b.text, brand) },
                            color = Ink.Text,
                            fontSize = 14.5.sp,
                            lineHeight = 22.sp,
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
        Text("Mac 正在處理…", color = Ink.TextDim, fontSize = 11.5.sp)
    }
}

@Composable
private fun Composer(
    brand: Color,
    blockedReason: String?,
    busy: Boolean,
    error: String?,
    onSend: (String) -> Unit,
    draftKey: String,
) {
    var draft by rememberSaveable(draftKey) { mutableStateOf("") }
    val enabled = blockedReason == null && !busy
    Column(
        Modifier
            .fillMaxWidth()
            .background(Ink.Surface)
            .border(1.dp, Ink.Stroke)
            .padding(horizontal = 12.dp, vertical = 10.dp),
    ) {
        if (blockedReason != null) {
            Text(blockedReason, color = Ink.Amber, fontSize = 11.5.sp, modifier = Modifier.padding(bottom = 8.dp, start = 4.dp))
        } else if (error != null) {
            Text(error, color = Ink.Red, fontSize = 11.5.sp, modifier = Modifier.padding(bottom = 8.dp, start = 4.dp))
        }
        Row(verticalAlignment = Alignment.Bottom) {
            OutlinedTextField(
                value = draft,
                onValueChange = { draft = it.take(4000) },
                enabled = enabled,
                placeholder = { Text(if (busy) "Mac 正在執行…" else "傳送文字指令到這個對話", fontSize = 14.sp) },
                modifier = Modifier.weight(1f),
                maxLines = 5,
                shape = RoundedCornerShape(22.dp),
                colors = OutlinedTextFieldDefaults.colors(
                    focusedBorderColor = brand,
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
                    .background(if (ready) brand else Ink.SurfaceHi)
                    .clickable(enabled = ready) {
                        val text = draft.trim()
                        draft = ""
                        onSend(text)
                    },
                contentAlignment = Alignment.Center,
            ) {
                if (busy) {
                    CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp, color = brand)
                } else {
                    Icon(
                        Icons.AutoMirrored.Filled.Send,
                        contentDescription = "傳送",
                        tint = if (ready) Color.White else Ink.TextFaint,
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
    val codeBg = Color(0x24FFFFFF)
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
        val base = if (headingLevel > 0) SpanStyle(fontWeight = FontWeight.Bold, fontSize = (17 - headingLevel).sp) else SpanStyle()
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
