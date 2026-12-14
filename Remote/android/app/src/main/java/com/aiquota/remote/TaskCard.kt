package com.aiquota.remote

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/**
 * One pending Mac task: done / approval (deny-only) / questionnaire. Same wire behaviour as before,
 * restyled with the shared Ink tokens. Used by the 提醒 tab and by the pop-over sheet.
 */
@Composable
fun TaskCard(
    task: RemoteTask,
    macLocked: Boolean,
    allowLockedReplies: Boolean,
    modifier: Modifier = Modifier,
    onFinished: (() -> Unit)? = null,
) {
    val brand = providerColor(task.provider)
    val selectedMap = remember(task.id) { mutableStateMapOf<Int, Set<Int>>() }
    val otherMap = remember(task.id) { mutableStateMapOf<Int, String>() }
    var submitting by remember(task.id) { mutableStateOf(false) }

    fun act(p: PhoneOutboundPayload) {
        RemoteStateBus.onSendAction?.invoke(p)
        onFinished?.invoke()
    }

    Column(
        modifier = modifier
            .fillMaxWidth()
            .surfaceCard(22.dp)
            .padding(16.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Box(
                Modifier
                    .size(30.dp)
                    .clip(RoundedCornerShape(10.dp))
                    .background(brand.copy(alpha = 0.18f)),
                contentAlignment = Alignment.Center,
            ) { ProviderDot(task.provider, 10.dp) }
            Spacer(Modifier.width(10.dp))
            Column(Modifier.weight(1f)) {
                Text(
                    task.providerTitle.ifEmpty { providerLabel(task.provider) },
                    color = Ink.Text, fontSize = 15.sp, fontWeight = FontWeight.Bold,
                )
                if (task.session.isNotEmpty()) {
                    Text(task.session, color = Ink.TextFaint, fontSize = 11.sp, fontFamily = FontFamily.Monospace)
                }
            }
            TintChip(task.source.ifEmpty { task.kind }, brand)
        }

        Spacer(Modifier.height(14.dp))

        when (task.kind) {
            "done" -> {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Default.CheckCircle, contentDescription = null, tint = Ink.Green, modifier = Modifier.size(20.dp))
                    Spacer(Modifier.width(8.dp))
                    Text("任務已完成", color = Ink.Green, fontSize = 17.sp, fontWeight = FontWeight.Bold)
                }
                Spacer(Modifier.height(14.dp))
                OutlinedButton(
                    onClick = { act(PhoneOutboundPayload(kind = "dismiss", taskId = task.id)) },
                    modifier = Modifier.fillMaxWidth(),
                    shape = RoundedCornerShape(14.dp),
                ) { Text("知道了") }
            }

            "approval" -> {
                Text("權限裁定", color = Ink.Text, fontSize = 17.sp, fontWeight = FontWeight.Bold)
                Text("僅能拒絕本次操作；允許請回到電腦", color = Ink.TextDim, fontSize = 11.5.sp)
                if (task.detail.isNotEmpty()) {
                    Spacer(Modifier.height(10.dp))
                    Text(
                        task.detail,
                        color = Ink.Text,
                        fontSize = 12.5.sp,
                        fontFamily = FontFamily.Monospace,
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(12.dp))
                            .background(Ink.SurfaceHi)
                            .padding(12.dp),
                    )
                }
                Spacer(Modifier.height(14.dp))
                val blockedByLock = macLocked && !allowLockedReplies
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    OutlinedButton(
                        onClick = { act(PhoneOutboundPayload(kind = "dismiss", taskId = task.id)) },
                        modifier = Modifier.weight(1f),
                        shape = RoundedCornerShape(14.dp),
                    ) { Text("回電腦處理") }
                    Button(
                        onClick = {
                            submitting = true
                            act(PhoneOutboundPayload(kind = "decline", taskId = task.id))
                        },
                        enabled = !blockedByLock && !submitting,
                        modifier = Modifier.weight(1.3f),
                        shape = RoundedCornerShape(14.dp),
                        colors = ButtonDefaults.buttonColors(containerColor = Ink.RedDeep),
                    ) {
                        Text(
                            if (submitting) "提交中…" else if (blockedByLock) "Mac 已鎖定" else "拒絕本次操作",
                            fontWeight = FontWeight.SemiBold,
                        )
                    }
                }
            }

            "ask" -> {
                val answeredCount = task.questions.indices.count { qi ->
                    selectedMap[qi].orEmpty().isNotEmpty() || otherMap[qi].orEmpty().trim().isNotEmpty()
                }
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("回覆問題", color = Ink.Text, fontSize = 17.sp, fontWeight = FontWeight.Bold)
                    Spacer(Modifier.weight(1f))
                    Text("已答 $answeredCount / ${task.questions.size}", color = Ink.TextDim, fontSize = 12.sp)
                }
                Spacer(Modifier.height(8.dp))
                val lit = if (task.questions.isEmpty()) 0 else (answeredCount * 16) / task.questions.size
                DotBar(lit, 16, brand)

                task.questions.forEachIndexed { qi, q ->
                    Spacer(Modifier.height(16.dp))
                    if (q.header.isNotEmpty()) {
                        Text(
                            "${String.format("%02d", qi + 1)}  ${q.header}",
                            color = brand, fontSize = 11.5.sp, fontWeight = FontWeight.SemiBold,
                        )
                        Spacer(Modifier.height(3.dp))
                    }
                    Text(q.question, color = Ink.Text, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                    Spacer(Modifier.height(8.dp))
                    val picks = selectedMap[qi].orEmpty()
                    q.options.forEachIndexed { oi, opt ->
                        val checked = picks.contains(oi)
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(bottom = 6.dp)
                                .clip(RoundedCornerShape(14.dp))
                                .background(if (checked) brand.copy(alpha = 0.16f) else Ink.SurfaceHi)
                                .border(1.dp, if (checked) brand else Color.Transparent, RoundedCornerShape(14.dp))
                                .clickable {
                                    if (q.mode == "multiple") {
                                        selectedMap[qi] = if (checked) picks - oi else picks + oi
                                    } else {
                                        selectedMap[qi] = setOf(oi)
                                        otherMap[qi] = ""
                                    }
                                }
                                .padding(horizontal = 12.dp, vertical = 11.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text(
                                if (q.mode == "multiple") (if (checked) "☑" else "☐") else (if (checked) "◉" else "○"),
                                color = if (checked) brand else Ink.TextDim,
                                fontSize = 15.sp,
                            )
                            Spacer(Modifier.width(10.dp))
                            Column(Modifier.weight(1f)) {
                                Row(verticalAlignment = Alignment.CenterVertically) {
                                    Text(opt.label, color = Ink.Text, fontSize = 13.5.sp, fontWeight = FontWeight.Medium)
                                    if (opt.recommended) {
                                        Spacer(Modifier.width(6.dp))
                                        TintChip("推薦", brand)
                                    }
                                }
                                if (opt.description.isNotEmpty()) {
                                    Text(opt.description, color = Ink.TextDim, fontSize = 11.5.sp)
                                }
                            }
                        }
                    }
                    if (q.allowOther || q.mode == "text") {
                        OutlinedTextField(
                            value = otherMap[qi].orEmpty(),
                            onValueChange = {
                                otherMap[qi] = it
                                if (q.mode == "single" && it.isNotBlank()) selectedMap[qi] = emptySet()
                            },
                            placeholder = { Text("輸入你的回答…") },
                            modifier = Modifier.fillMaxWidth(),
                            maxLines = 4,
                            shape = RoundedCornerShape(14.dp),
                            colors = OutlinedTextFieldDefaults.colors(
                                focusedBorderColor = brand,
                                unfocusedBorderColor = Ink.Stroke,
                            ),
                        )
                    }
                }

                Spacer(Modifier.height(14.dp))
                val blockedByLock = macLocked && (task.isNativeForm || !allowLockedReplies)
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    OutlinedButton(
                        onClick = { act(PhoneOutboundPayload(kind = "dismiss", taskId = task.id)) },
                        modifier = Modifier.weight(0.9f),
                        shape = RoundedCornerShape(14.dp),
                    ) { Text("忽略") }
                    Button(
                        onClick = {
                            submitting = true
                            val ans = task.questions.mapIndexed { qi, q ->
                                RemoteAnswer(
                                    id = q.id,
                                    selected = selectedMap[qi].orEmpty().sorted(),
                                    other = otherMap[qi].orEmpty().trim(),
                                )
                            }
                            act(PhoneOutboundPayload(kind = "submit", taskId = task.id, answers = ans))
                        },
                        enabled = answeredCount == task.questions.size && !blockedByLock && !submitting,
                        modifier = Modifier.weight(1.5f),
                        shape = RoundedCornerShape(14.dp),
                        colors = ButtonDefaults.buttonColors(containerColor = brand),
                    ) {
                        Text(
                            if (submitting) "正在提交至 Mac…"
                            else if (blockedByLock) "Mac 已鎖定"
                            else if (task.questions.size > 1) "提交全部回答"
                            else "提交回答",
                            fontWeight = FontWeight.SemiBold,
                        )
                    }
                }
            }

            else -> {
                Text("請在原程式確認", color = Ink.Text, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
                if (task.detail.isNotEmpty()) {
                    Spacer(Modifier.height(6.dp))
                    Text(task.detail, color = Ink.TextDim, fontSize = 12.5.sp)
                }
                Spacer(Modifier.height(12.dp))
                OutlinedButton(
                    onClick = { act(PhoneOutboundPayload(kind = "dismiss", taskId = task.id)) },
                    modifier = Modifier.fillMaxWidth(),
                    shape = RoundedCornerShape(14.dp),
                ) { Text("移除提醒") }
            }
        }
    }
}
