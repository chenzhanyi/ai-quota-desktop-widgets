package com.aiquota.remote

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay

/** Shared only while a reminder is open, across the inbox and the quick answer sheet. */
internal class TaskDraft(val questions: List<RemoteQuestion>, private val exclusiveOther: Boolean = false) {
    val choices = mutableStateMapOf<Int, Set<Int>>()
    val text = mutableStateMapOf<Int, String>()
    var submittedAt by mutableLongStateOf(0L)
    var warning by mutableStateOf<String?>(null)

    fun pick(q: Int, index: Int) {
        if (exclusiveOther) text.remove(q)
        val picked = choices[q].orEmpty()
        choices[q] = when {
            questions[q].mode != "multiple" -> { text.remove(q); setOf(index) }
            index in picked -> picked - index
            else -> picked + index
        }
    }

    fun type(q: Int, value: String) {
        if (value.codePointCount(0, value.length) > 500) return
        text[q] = value
        if ((exclusiveOther || questions[q].mode == "single") && value.isNotBlank()) choices.remove(q)
    }

    fun answers() = questions.mapIndexed { i, q -> RemoteAnswer(q.id, choices[i].orEmpty().sorted(), text[i].orEmpty().trim()) }
}

internal object TaskDrafts {
    private val drafts = mutableMapOf<String, TaskDraft>()
    fun forTask(task: RemoteTask): TaskDraft =
        drafts[task.id]?.takeIf { it.questions == task.questions }
            ?: TaskDraft(task.questions, exclusiveOther = task.provider == "grok" && task.isNativeForm).also { drafts[task.id] = it }
    fun retain(ids: Set<String>) { drafts.keys.retainAll(ids) }
    fun remove(id: String): TaskDraft? = drafts.remove(id)
    fun rejected(id: String, message: String) {
        val draft = drafts[id]?.takeIf { it.submittedAt != 0L } ?: return
        draft.submittedAt = 0L
        draft.warning = message
    }
}

internal fun RemoteTask.blockedByLock(state: RemoteUiState): Boolean {
    if (!state.macLocked) return false
    if (!canReplyWhileLocked) return true
    return if (isNativeForm) kind != "ask" || !state.allowLockedNativeForms else !state.allowLockedReplies
}

@Composable
fun TaskCard(task: RemoteTask, state: RemoteUiState, modifier: Modifier = Modifier) {
    val draft = remember(task.id, task.questions) { TaskDrafts.forTask(task) }
    val submitting = draft.submittedAt > 0L
    var expired by remember(task.expires) { mutableStateOf(false) }
    LaunchedEffect(task.expires) {
        val expires = task.expires ?: return@LaunchedEffect
        delay(((expires * 1000).toLong() - System.currentTimeMillis()).coerceAtLeast(0L))
        expired = true
    }
    LaunchedEffect(draft.submittedAt) {
        val start = draft.submittedAt
        if (start == 0L) return@LaunchedEffect
        val timeout = if (task.isNativeForm) 55_000L else 20_000L
        delay((start + timeout - System.currentTimeMillis()).coerceAtLeast(0L))
        if (draft.submittedAt == start) {
            draft.submittedAt = 0L
            draft.warning = "未收到確認，請先在 Mac 核對結果。"
        }
    }
    val online = state.socketConnected && state.macOnline
    val locked = task.blockedByLock(state)
    fun act(kind: String) {
        if (draft.submittedAt != 0L || (kind != "dismiss" && locked)) return
        val message = PhoneOutboundPayload(kind, task.id, if (kind == "submit") draft.answers() else null)
        if (RemoteStateBus.onSendAction?.invoke(message) == true) {
            draft.submittedAt = System.currentTimeMillis()
            draft.warning = null
        } else draft.warning = "未送出，請確認 Mac 的連線。"
    }
    val brand = providerColor(task.provider)
    val done = task.kind == "done"
    val approval = task.kind == "approval"
    val ask = task.kind == "ask" && task.questions.isNotEmpty()
    Column(modifier.fillMaxWidth().surfaceCard().padding(18.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            ProviderMark(task.provider, 38.dp)
            Spacer(Modifier.width(12.dp))
            Column(Modifier.weight(1f)) {
                Text(task.providerTitle.ifBlank { providerLabel(task.provider) },
                    color = Ink.Text, fontSize = 16.sp, fontWeight = FontWeight.Bold)
                if (task.session.isNotBlank()) Text(task.session, color = Ink.TextFaint, fontSize = 12.sp,
                    fontFamily = FontFamily.Monospace, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            if (done) {
                TintChip("已完成", Ink.Green)
                IconButton(onClick = { act("dismiss") }, enabled = online && !submitting) {
                    Icon(Icons.Outlined.Close, "移除已完成提醒", tint = Ink.TextDim)
                }
            } else TintChip(when { approval -> "權限請求"; ask -> "等待回覆"; else -> "需查看" },
                if (approval) Ink.Amber else brand)
        }
        if (ask) {
            val answered = draft.answers().count { it.other.isNotEmpty() || it.selected.isNotEmpty() }
            val count = task.questions.size
            if (count > 1) {
                Row(Modifier.padding(top = 18.dp), verticalAlignment = Alignment.CenterVertically) {
                    LinearProgressIndicator(progress = { answered.toFloat() / count }, modifier = Modifier.weight(1f),
                        color = Ink.Accent, trackColor = Ink.Stroke)
                    Spacer(Modifier.width(12.dp))
                    Text("已答 $answered / $count", fontSize = 13.sp, color = Ink.TextDim)
                }
            }
            task.questions.forEachIndexed { i, question ->
                Spacer(Modifier.height(18.dp))
                if (question.header.isNotBlank() || count > 1) Text(
                    listOfNotNull(if (count > 1) "第 ${i + 1} 題" else null, question.header.takeIf { it.isNotBlank() }).joinToString(" · "),
                    color = Ink.TextDim, fontSize = 13.sp, modifier = Modifier.padding(bottom = 5.dp))
                Text(question.question, color = Ink.Text, fontSize = 18.sp, lineHeight = 26.sp, fontWeight = FontWeight.SemiBold)
                val multiple = question.mode == "multiple"
                if (multiple) Text("可選多項", color = Ink.TextDim, fontSize = 13.sp)
                question.options.forEachIndexed { j, option ->
                    val checked = j in draft.choices[i].orEmpty()
                    Row(Modifier.fillMaxWidth().padding(top = 8.dp).clip(RoundedCornerShape(14.dp))
                        .background(if (checked) Ink.AccentSoft else Ink.SurfaceHi)
                        .selectable(checked, enabled = !submitting && !expired,
                            role = if (multiple) Role.Checkbox else Role.RadioButton, onClick = { draft.pick(i,j) })
                        .heightIn(min = 52.dp).padding(12.dp),
                        verticalAlignment = Alignment.CenterVertically) {
                        if (multiple) Checkbox(checked, onCheckedChange = null)
                        else RadioButton(checked, onClick = null)
                        Spacer(Modifier.width(12.dp))
                        Column(Modifier.weight(1f)) {
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Text(option.label, color = Ink.Text, fontSize = 15.sp, fontWeight = FontWeight.Medium,
                                    modifier = Modifier.weight(1f, fill = false))
                                if (option.recommended) TintChip("推薦", Ink.Green, Modifier.padding(start = 6.dp))
                            }
                            if (option.description.isNotBlank()) Text(option.description, color = Ink.TextDim,
                                fontSize = 13.sp, lineHeight = 19.sp, modifier = Modifier.padding(top = 4.dp))
                        }
                    }
                }
                if (question.allowOther || question.mode == "text") OutlinedTextField(
                    value = draft.text[i].orEmpty(), onValueChange = { draft.type(i,it) },
                    enabled = !submitting && !expired, placeholder = { Text(if (question.options.isEmpty()) "輸入回答" else "其他回答") },
                    modifier = Modifier.fillMaxWidth().padding(top = 10.dp), maxLines = 5, shape = RoundedCornerShape(14.dp))
            }
        } else if (!done) {
            Spacer(Modifier.height(16.dp))
            Text(if (approval) "要拒絕這次操作嗎？" else "請在 Mac 上查看",
                color = Ink.Text, fontSize = 18.sp, fontWeight = FontWeight.SemiBold)
            if (approval) Text("如需允許，請回到原程式確認。", color = Ink.TextDim,
                fontSize = 14.sp, modifier = Modifier.padding(top = 6.dp))
            // Read-only session records can contain questions even without Mac Accessibility access.
            if (task.kind == "notice") task.questions.forEach { question ->
                Text(question.question, color = Ink.Text, fontWeight = FontWeight.Medium,
                    modifier = Modifier.padding(top = 12.dp))
                question.options.forEach { option ->
                    Text("• " + option.label, color = Ink.TextDim, fontSize = 14.sp)
                }
            }
            if (task.detail.isNotBlank()) Text(task.detail, color = Ink.TextDim, fontSize = 14.sp, lineHeight = 21.sp,
                fontFamily = if (approval) FontFamily.Monospace else FontFamily.Default,
                modifier = Modifier.fillMaxWidth().padding(top = 10.dp).background(Ink.SurfaceHi, RoundedCornerShape(12.dp)).padding(12.dp))
        }
        val note = when {
            submitting -> "正在等待 Mac 確認…"
            expired && !done -> "此請求已逾時。"
            !online -> "Mac 離線，暫時無法送出。"
            locked && ask && task.isNativeForm -> "可先選答案。請在 Mac 開啟「鎖屏時允許提交原生問卷」，或解鎖後送出。"
            locked && ask -> "可先選答案，解鎖 Mac 後再按「送出回答」。"
            locked && approval -> "請解鎖 Mac 再送出。"
            task.isNativeForm && ask && state.macLocked && draft.warning == null -> "送出後，Mac 會在背景核對原問卷。"
            else -> draft.warning
        }
        if (note != null) Text(note, color = if (submitting) Ink.TextDim else Ink.Amber, fontSize = 14.sp,
            modifier = Modifier.padding(top = 12.dp))
        if (!done) Row(Modifier.fillMaxWidth().padding(top = 16.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            TextButton(onClick = { act("dismiss") }, enabled = online && !submitting) {
                Text(if (approval) "回 Mac 處理" else "移除提醒")
            }
            if (ask || approval) {
                val ready = approval || draft.answers().all { it.selected.isNotEmpty() || it.other.isNotBlank() }
                Button(onClick = { act(if (ask) "submit" else "decline") },
                    enabled = ready && online && !submitting && !expired && !locked,
                    modifier = Modifier.weight(1f).heightIn(min = 48.dp), shape = RoundedCornerShape(14.dp),
                    colors = if (approval) ButtonDefaults.buttonColors(containerColor = Ink.Red, contentColor = MaterialTheme.colorScheme.onError)
                        else ButtonDefaults.buttonColors()) {
                    Text(if (ask) "送出回答" else "拒絕本次操作", fontWeight = FontWeight.SemiBold)
                }
            }
        }
    }
}
