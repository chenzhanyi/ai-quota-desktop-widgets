package com.aiquota.remote

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import androidx.compose.foundation.background
import androidx.compose.foundation.border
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
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.QrCodeScanner
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner

// ------------------------------------------------------------------ 提醒 tab

@Composable
fun TasksScreen(state: RemoteUiState, modifier: Modifier = Modifier) {
    val pending = state.tasks.count { it.kind != "done" }
    LazyColumn(
        modifier.fillMaxSize(),
        contentPadding = PaddingValues(bottom = 16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        item {
            Column(Modifier.padding(start = 4.dp, end = 4.dp, bottom = 2.dp)) {
                Text("提醒", color = Ink.Text, fontSize = 24.sp, fontWeight = FontWeight.Bold)
                Text(
                    if (state.tasks.isEmpty()) "目前沒有待處理" else if (pending > 0) "$pending 項待你處理" else "${state.tasks.size} 項已完成通知",
                    color = Ink.TextDim, fontSize = 12.sp,
                )
                Spacer(Modifier.height(10.dp))
                DotBar(minOf(state.tasks.size, 16), 16, if (pending > 0) Ink.Amber else Ink.Green)
            }
        }
        if (state.macLocked) {
            item {
                Row(
                    Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(16.dp))
                        .background(Ink.Amber.copy(alpha = 0.10f))
                        .border(1.dp, Ink.Amber.copy(alpha = 0.35f), RoundedCornerShape(16.dp))
                        .padding(12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Icon(Icons.Default.Lock, contentDescription = null, tint = Ink.Amber, modifier = Modifier.size(16.dp))
                    Spacer(Modifier.width(8.dp))
                    Text(
                        "Mac 目前已鎖定：原生視窗問卷需解鎖 Mac 後才能送出，你的作答草稿會保留。",
                        color = Ink.Amber, fontSize = 12.sp, lineHeight = 17.sp,
                    )
                }
            }
        }
        if (state.tasks.isEmpty()) {
            item { EmptyTasks() }
        } else {
            items(state.tasks, key = { it.id }) { task ->
                TaskCard(task = task, macLocked = state.macLocked, allowLockedReplies = state.allowLockedReplies)
            }
        }
    }
}

@Composable
private fun EmptyTasks() {
    Column(Modifier.fillMaxWidth().surfaceCard(24.dp).padding(22.dp)) {
        Row(
            Modifier
                .clip(RoundedCornerShape(999.dp))
                .background(Color(0xFF0B0B10))
                .border(1.dp, Ink.StrokeStrong, RoundedCornerShape(999.dp))
                .padding(horizontal = 14.dp, vertical = 9.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Box(Modifier.size(9.dp).clip(CircleShape).background(Ink.Green))
            Spacer(Modifier.width(9.dp))
            Text("一切就緒", color = Ink.Text, fontSize = 13.5.sp, fontWeight = FontWeight.SemiBold)
        }
        Spacer(Modifier.height(14.dp))
        Text(
            "當 Mac 上的 AI 完成工作、提問或需要裁定時，會以橫幅、靈動島與懸浮膠囊即時通知你。",
            color = Ink.TextDim, fontSize = 13.sp, lineHeight = 19.sp,
        )
        Spacer(Modifier.height(8.dp))
        Text(
            "點一下膠囊就能在任何畫面上直接作答，不用切換 App。",
            color = Ink.TextFaint, fontSize = 12.sp, lineHeight = 18.sp,
        )
    }
}

// ------------------------------------------------------------------ 設定 tab

@Composable
fun SettingsScreen(state: RemoteUiState, modifier: Modifier = Modifier) {
    val profile = state.profile
    LazyColumn(
        modifier.fillMaxSize(),
        contentPadding = PaddingValues(bottom = 24.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        item {
            Text("設定", color = Ink.Text, fontSize = 24.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(start = 4.dp))
        }
        item {
            Column(Modifier.fillMaxWidth().surfaceCard(20.dp).padding(16.dp)) {
                SectionLabel("連線", Modifier.padding(start = 0.dp))
                SettingLine("Mac", profile?.macName ?: "—")
                SettingLine("狀態", if (state.macOnline) "已端對端加密連線" else if (state.socketConnected) "等待 Mac 上線" else "未連上伺服器")
                SettingLine("伺服器", profile?.relayUrl?.removePrefix("https://")?.removePrefix("http://") ?: "—")
                Spacer(Modifier.height(10.dp))
                OutlinedButton(
                    onClick = { RemoteStateBus.onDisconnectAndUnpair?.invoke() },
                    modifier = Modifier.fillMaxWidth(),
                    shape = RoundedCornerShape(14.dp),
                ) { Text("更換伺服器 / 解除配對", fontSize = 13.sp) }
            }
        }
        item {
            Column(Modifier.fillMaxWidth().surfaceCard(20.dp).padding(16.dp)) {
                SectionLabel("手機傳送指令", Modifier.padding(start = 0.dp))
                SettingLine("Mac 端開關", if (state.commandsEnabled) "已開啟" else "未開啟")
                SettingLine(
                    "可傳送的工具",
                    if (state.sendableProviders.isEmpty()) "—" else state.sendableProviders.sorted().joinToString("、") { providerLabel(it) },
                )
                Spacer(Modifier.height(6.dp))
                Text(
                    "在 Mac「AI 額度 → 偏好設定 → 任務膠囊 → 手機遠程膠囊」開啟「允許手機傳送文字指令」後，才能從「對話」頁對指定對話下指令。",
                    color = Ink.TextFaint, fontSize = 11.5.sp, lineHeight = 17.sp,
                )
            }
        }
        item { OemIslandSetupCard() }
        item {
            Text(
                "AI 額度 · 遠程膠囊 · 端對端加密（X25519 + AES-256-GCM）",
                color = Ink.TextFaint, fontSize = 11.sp,
                modifier = Modifier.fillMaxWidth().padding(top = 4.dp),
            )
        }
    }
}

@Composable
private fun SettingLine(label: String, value: String) {
    Row(Modifier.fillMaxWidth().padding(vertical = 5.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(label, color = Ink.TextDim, fontSize = 13.sp, modifier = Modifier.width(92.dp))
        Text(value, color = Ink.Text, fontSize = 13.sp, fontWeight = FontWeight.Medium, modifier = Modifier.weight(1f))
    }
}

@Composable
fun OemIslandSetupCard() {
    val context = LocalContext.current
    val lifecycleOwner = LocalLifecycleOwner.current
    var refreshTick by remember { mutableIntStateOf(0) }

    DisposableEffect(lifecycleOwner) {
        val obs = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_RESUME) refreshTick++
        }
        lifecycleOwner.lifecycle.addObserver(obs)
        onDispose { lifecycleOwner.lifecycle.removeObserver(obs) }
    }

    val notifier = remember { LiveIslandNotifier(context) }
    val overlay = remember { FloatingCapsuleOverlay(context) }
    val canOverlay = remember(refreshTick) { Settings.canDrawOverlays(context) }
    val ignoringBattery = remember(refreshTick) {
        context.getSystemService(PowerManager::class.java)?.isIgnoringBatteryOptimizations(context.packageName) == true
    }
    val canPromoted = remember(refreshTick) { notifier.canPostLiveIsland() }
    val diagText = remember(refreshTick) { notifier.diagnosticSummary() }

    Column(Modifier.fillMaxWidth().surfaceCard(20.dp).padding(16.dp)) {
        SectionLabel("彈出與保活", Modifier.padding(start = 0.dp))
        Text(diagText, color = Ink.Green, fontSize = 11.sp, fontFamily = FontFamily.Monospace, lineHeight = 16.sp)
        Spacer(Modifier.height(8.dp))
        Text(
            "提醒會依序嘗試：原生即時更新（原子島／流體雲）→ 高優先級橫幅 → 狀態列下方的懸浮膠囊。點膠囊或通知會在當前畫面上方彈出作答面板。",
            color = Ink.TextDim, fontSize = 11.5.sp, lineHeight = 17.sp,
        )
        Spacer(Modifier.height(12.dp))
        if (Build.VERSION.SDK_INT >= 36) {
            OutlinedButton(
                onClick = {
                    val officialIntent = Intent("android.settings.MANAGE_APP_PROMOTED_NOTIFICATIONS").apply {
                        putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
                    }
                    val fallbackIntent = Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
                        putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
                    }
                    runCatching { context.startActivity(officialIntent) }
                        .onFailure { runCatching { context.startActivity(fallbackIntent) } }
                },
                modifier = Modifier.fillMaxWidth(),
                shape = RoundedCornerShape(12.dp),
            ) {
                Text(
                    if (canPromoted) "原生即時更新 / 原子島 / 流體雲權限 ✓" else "前往開啟原生即時更新（原子島 / 流體雲）",
                    fontSize = 12.sp,
                )
            }
            Spacer(Modifier.height(8.dp))
        }
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            OutlinedButton(
                onClick = {
                    context.startActivity(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:${context.packageName}")))
                },
                modifier = Modifier.weight(1f),
                shape = RoundedCornerShape(12.dp),
            ) { Text(if (canOverlay) "懸浮膠囊 ✓" else "開啟懸浮膠囊", fontSize = 12.sp) }

            OutlinedButton(
                onClick = {
                    context.startActivity(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:${context.packageName}")))
                },
                modifier = Modifier.weight(1f),
                shape = RoundedCornerShape(12.dp),
            ) { Text(if (ignoringBattery) "後台保活 ✓" else "允許後台保活", fontSize = 12.sp) }
        }
        Spacer(Modifier.height(8.dp))
        OutlinedButton(
            onClick = {
                val sample = RemoteTask(
                    id = "local-test-${System.currentTimeMillis()}",
                    provider = "claude",
                    providerTitle = "Claude",
                    kind = "ask",
                    source = "本機測試",
                    session = "TEST",
                    questions = listOf(RemoteQuestion(id = "q1", question = "確認橫幅、原子島與懸浮膠囊顯示正常嗎？")),
                )
                notifier.showTaskLiveIsland(sample, 1, silent = false)
                overlay.show(sample, 1)
            },
            modifier = Modifier.fillMaxWidth(),
            shape = RoundedCornerShape(12.dp),
        ) { Text("測試彈出效果（橫幅 / 原子島 / 膠囊）", fontSize = 12.sp) }
    }
}

// ------------------------------------------------------------------ pairing

@Composable
fun PairingCard(
    relayUrl: String,
    onRelayUrlChange: (String) -> Unit,
    pairCode: String,
    onPairCodeChange: (String) -> Unit,
    phoneName: String,
    onPhoneNameChange: (String) -> Unit,
    busy: Boolean,
    error: String?,
    onScanQr: () -> Unit,
    onPair: () -> Unit,
) {
    val fieldColors = OutlinedTextFieldDefaults.colors(
        focusedBorderColor = Ink.Violet,
        unfocusedBorderColor = Ink.Stroke,
        focusedContainerColor = Ink.SurfaceHi,
        unfocusedContainerColor = Ink.SurfaceHi,
    )
    Column(Modifier.fillMaxWidth().surfaceCard(24.dp).padding(18.dp)) {
        Text("配對你的 Mac", color = Ink.Text, fontSize = 19.sp, fontWeight = FontWeight.Bold)
        Spacer(Modifier.height(6.dp))
        Text(
            "在 Mac「AI 額度 → 偏好設定 → 任務膠囊 → 手機遠程膠囊」產生 QR Code，掃碼即可建立 X25519 + AES-256-GCM 端對端加密連線。",
            color = Ink.TextDim, fontSize = 12.5.sp, lineHeight = 18.sp,
        )
        Spacer(Modifier.height(16.dp))
        Button(
            onClick = onScanQr,
            modifier = Modifier.fillMaxWidth().height(50.dp),
            shape = RoundedCornerShape(16.dp),
            colors = ButtonDefaults.buttonColors(containerColor = Ink.Violet),
        ) {
            Icon(Icons.Default.QrCodeScanner, contentDescription = null, modifier = Modifier.size(20.dp))
            Spacer(Modifier.width(8.dp))
            Text("掃描 Mac 配對 QR Code", fontWeight = FontWeight.SemiBold)
        }
        Spacer(Modifier.height(16.dp))
        Text("或手動填寫", color = Ink.TextFaint, fontSize = 11.sp, fontWeight = FontWeight.SemiBold)
        Spacer(Modifier.height(8.dp))
        OutlinedTextField(
            value = relayUrl,
            onValueChange = onRelayUrlChange,
            label = { Text("中繼伺服器網址") },
            placeholder = { Text("https://relay.example.com") },
            singleLine = true,
            modifier = Modifier.fillMaxWidth(),
            shape = RoundedCornerShape(14.dp),
            colors = fieldColors,
        )
        Spacer(Modifier.height(8.dp))
        OutlinedTextField(
            value = pairCode,
            onValueChange = onPairCodeChange,
            label = { Text("8 碼配對碼") },
            placeholder = { Text("ABCD-2345") },
            singleLine = true,
            modifier = Modifier.fillMaxWidth(),
            shape = RoundedCornerShape(14.dp),
            colors = fieldColors,
        )
        Spacer(Modifier.height(8.dp))
        OutlinedTextField(
            value = phoneName,
            onValueChange = onPhoneNameChange,
            label = { Text("這台手機名稱") },
            singleLine = true,
            modifier = Modifier.fillMaxWidth(),
            shape = RoundedCornerShape(14.dp),
            colors = fieldColors,
        )
        if (!error.isNullOrEmpty()) {
            Spacer(Modifier.height(10.dp))
            Text(
                error,
                color = Ink.Amber, fontSize = 12.sp, lineHeight = 17.sp,
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(12.dp))
                    .background(Ink.Amber.copy(alpha = 0.10f))
                    .padding(10.dp),
            )
        }
        Spacer(Modifier.height(14.dp))
        Button(
            onClick = onPair,
            enabled = !busy && relayUrl.isNotBlank() && pairCode.isNotBlank(),
            modifier = Modifier.fillMaxWidth().height(50.dp),
            shape = RoundedCornerShape(16.dp),
        ) {
            Text(if (busy) "正在加密配對…" else "建立端對端加密配對", fontWeight = FontWeight.SemiBold)
        }
    }
}
