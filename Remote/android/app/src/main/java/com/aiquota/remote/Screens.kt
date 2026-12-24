package com.aiquota.remote

import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.*
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect

@Composable
fun TasksScreen(state: RemoteUiState, modifier: Modifier = Modifier, onChats: () -> Unit = {}) {
    val (done, pending) = state.tasks.partition { it.kind == "done" }
    // The socket can stay alive while Android suspends the activity. Reconcile
    // pending tasks and lock state when the inbox returns to the foreground.
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { RemoteStateBus.syncTasks() }
    LazyColumn(modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 24.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)) {
        if (!state.macOnline) item {
            StatusNote("Mac 離線，連線恢復後才能送出回覆。", icon = Icons.Outlined.CloudOff)
        }
        if (state.tasks.isEmpty()) item {
            EmptyNote(Icons.Outlined.NotificationsNone, "沒有待處理的提醒",
                "Mac 上有新問題或任務完成時，會顯示在這裡。", "查看對話", onChats)
        }
        if (pending.isNotEmpty()) item { SectionLabel("待處理 · ${pending.size}") }
        items(pending, key = { it.id }) { task -> TaskCard(task, state) }
        if (done.isNotEmpty()) item { SectionLabel("已完成", Modifier.padding(top = 6.dp)) }
        items(done, key = { it.id }) { task -> TaskCard(task, state) }
    }
}

@Composable
private fun Setting(icon: ImageVector, label: String, value: String, hint: String? = null, action: (() -> Unit)? = null) {
    Row(Modifier.fillMaxWidth().then(if (action != null) Modifier.clickable(onClick = action) else Modifier)
        .heightIn(min = 56.dp).padding(horizontal = 16.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Icon(icon, null, tint = Ink.Accent, modifier = Modifier.size(21.dp))
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(label, color = Ink.Text, fontSize = 15.sp)
            if (hint != null) Text(hint, color = Ink.TextDim, fontSize = 12.sp, lineHeight = 18.sp)
        }
        Text(value, color = if (action != null) Ink.Accent else Ink.TextDim, fontSize = 14.sp,
            textAlign = TextAlign.End, modifier = if (action == null) Modifier.weight(1.25f) else Modifier.padding(start = 8.dp))
        if (action != null) Icon(Icons.AutoMirrored.Outlined.KeyboardArrowRight, null, tint = Ink.TextFaint)
    }
}

@Composable
fun SettingsScreen(state: RemoteUiState, onReconnect: () -> Unit) {
    var confirm by rememberSaveable { mutableStateOf(false) }
    val profile = state.profile ?: return
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 24.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp)) {
        item { NotificationSettings(hasPending = state.tasks.any { it.kind != "done" }) }
        item {
            Column(Modifier.fillMaxWidth().surfaceCard()) {
                Row(Modifier.fillMaxWidth().padding(18.dp), verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.size(48.dp).background(Ink.AccentSoft, CircleShape), contentAlignment = Alignment.Center) {
                        Icon(Icons.Outlined.LaptopMac, null, tint = Ink.Accent)
                    }
                    Column(Modifier.padding(start = 14.dp).weight(1f)) {
                        Text(profile.macName, color = Ink.Text, fontSize = 18.sp, fontWeight = FontWeight.SemiBold)
                        Text(if (state.macOnline) "已加密連線" else if (state.socketConnected) "等待 Mac 上線" else "未連上中繼",
                            color = if (state.macOnline) Ink.Green else Ink.Amber, fontSize = 14.sp)
                    }
                    if (!state.socketConnected) TextButton(onClick = onReconnect) { Text("重試") }
                }
                HorizontalDivider(color = Ink.Stroke)
                Setting(Icons.Outlined.Dns, "中繼伺服器", profile.relayUrl.substringAfter("://"))
                remember(profile) { profile.fingerprint() }?.let {
                    Setting(Icons.Outlined.Lock, "配對指紋", it)
                }
                Setting(Icons.Outlined.Lock, "鎖定時回覆", when {
                    !state.macOnline -> "等待 Mac 上線"
                    state.allowLockedNativeForms && state.allowLockedReplies -> "原生問卷、MCP、Hook"
                    state.allowLockedNativeForms -> "僅原生問卷"
                    state.allowLockedReplies -> "僅 MCP / Hook"
                    else -> "不允許"
                })
                Setting(Icons.Outlined.Terminal, "傳送指令", when {
                    !state.commandsEnabled -> "僅供閱讀"
                    state.sendableProviders.isEmpty() -> "未偵測到工具"
                    else -> state.sendableProviders.sorted().joinToString("、") { providerLabel(it) }
                })
            }
            if (!state.commandsEnabled) Text("如需從手機傳送文字指令，請到 Mac「任務膠囊」開啟此功能。",
                color = Ink.TextDim, fontSize = 13.sp, lineHeight = 20.sp, modifier = Modifier.padding(horizontal = 8.dp, vertical = 10.dp))
        }
        item {
            TextButton(onClick = { confirm = true }, modifier = Modifier.fillMaxWidth()) {
                Text("解除配對", color = Ink.Red)
            }
        }
    }
    if (confirm) AlertDialog(onDismissRequest = { confirm = false },
        title = { Text("解除與 ${profile.macName} 的配對？") },
        text = { Text("手機將停止接收提醒並清除這台 Mac 的對話快取。再次連線需要新的配對碼。") },
        confirmButton = { TextButton(onClick = { confirm = false; RemoteStateBus.onDisconnectAndUnpair?.invoke() }) {
            Text("解除配對", color = Ink.Red)
        } },
        dismissButton = { TextButton(onClick = { confirm = false }) { Text("取消") } })
}

private val xiaomi = Build.MANUFACTURER.equals("xiaomi", true)
internal val vivo = Build.MANUFACTURER.equals("vivo", true)

private fun Context.miuiPermissionPage() = Intent("miui.intent.action.APP_PERM_EDITOR")
    .setPackage("com.miui.securitycenter").putExtra("extra_pkgname", packageName)

internal fun Context.openCameraSettings() {
    if (xiaomi) openAppSettings(miuiPermissionPage()) else openAppSettings()
}

internal fun Context.openOverlaySettings() {
    val overlay = Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:$packageName"))
    if (xiaomi) openAppSettings(miuiPermissionPage(), overlay)
    else openAppSettings(overlay, Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION))
}

// Vendor shortcuts vary by OS version. Keep the standard settings page as the fallback.
internal fun Context.openAppSettings(vararg targets: Intent) {
    val info = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName"))
    for (target in targets.asList() + info) if (runCatching { startActivity(target) }.isSuccess) return
}

@Composable
private fun NotificationSettings(hasPending: Boolean) {
    val context = LocalContext.current
    var refresh by remember { mutableIntStateOf(0) }
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { refresh++ }
    val notifier = remember { LiveIslandNotifier(context) }
    val uri = Uri.parse("package:${context.packageName}")
    val notif = Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
    val manager = context.getSystemService(NotificationManager::class.java)
    val allowed = remember(refresh) { manager?.areNotificationsEnabled() == true }
    val muted = remember(refresh) {
        manager?.getNotificationChannel(LiveIslandNotifier.CHANNEL_TASKS)?.importance == NotificationManager.IMPORTANCE_NONE
    }
    val floating = remember(refresh) { Settings.canDrawOverlays(context) }
    val battery = remember(refresh) {
        context.getSystemService(PowerManager::class.java)?.isIgnoringBatteryOptimizations(context.packageName) == true
    }
    val live = remember(refresh) { notifier.canPostLiveIsland() }
    fun status(ok: Boolean) = if (ok) "已開啟" else "未開啟"
    SectionLabel("權限快捷設定")
    Column(Modifier.fillMaxWidth().surfaceCard()) {
        Setting(Icons.Outlined.Notifications, "系統通知", status(allowed && !muted),
            if (vivo) "可另選懸浮通知與提示音" else "接收問題和完成提醒") {
            if (allowed && muted) context.openAppSettings(Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
                .putExtra(Settings.EXTRA_CHANNEL_ID, LiveIslandNotifier.CHANNEL_TASKS), notif)
            else context.openAppSettings(notif)
        }
        Setting(Icons.Outlined.Layers, "懸浮膠囊", status(floating),
            when {
                floating -> "點一下回覆，上滑收起"
                xiaomi -> "其他權限 → 顯示懸浮窗"
                vivo -> "在「懸浮窗」中開啟「AI 額度膠囊」"
                else -> "選擇「AI 額度膠囊」並允許顯示"
            }) {
            context.openOverlaySettings()
        }
        Setting(Icons.Outlined.BatteryChargingFull, "背景執行",
            if (xiaomi) "前往設定" else if (battery) "不受限制" else "系統管理",
            when {
                xiaomi -> "若背景斷線，選擇「無限制」"
                vivo -> "點「允許後台使用」文字，選「無限制」"
                else -> "減少省電模式造成的斷線"
            }) {
            val batteryPage = Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
            if (xiaomi) context.openAppSettings(Intent("miui.intent.action.HIDDEN_APPS_CONFIG_ACTIVITY")
                .setPackage("com.miui.powerkeeper").putExtra("package_name", context.packageName)
                .putExtra("package_label", context.applicationInfo.loadLabel(context.packageManager).toString()), batteryPage)
            else if (vivo) context.openAppSettings(Intent("android.settings.VIEW_ADVANCED_POWER_USAGE_DETAIL", uri)
                .setPackage("com.android.settings"), batteryPage)
            else if (battery) context.openAppSettings(batteryPage)
            else context.openAppSettings(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, uri), batteryPage)
        }
        // OriginOS can freeze an app even when Android battery optimization is off.
        // Only the system battery page is available to third-party apps.
        if (vivo) Setting(Icons.Outlined.BatterySaver, "後台耗電管理", "前往電池",
            "捲到底部，為「AI 額度膠囊」選「允許後台耗電」") {
            context.openAppSettings(Intent(Intent.ACTION_POWER_USAGE_SUMMARY))
        }
        if (xiaomi) Setting(Icons.Outlined.PowerSettingsNew, "自啟動", "應用資訊", "需要背景重啟時開啟") {
            context.openAppSettings()
        }
        if (vivo) Setting(Icons.Outlined.PowerSettingsNew, "自啟動", "權限設定", "需要背景重啟時開啟") {
            // On OriginOS 7 this entry opens auto-start settings.
            context.openAppSettings(Intent("permission.intent.action.softPermissionDetail")
                .setPackage("com.vivo.permissionmanager").putExtra("packagename", context.packageName))
        }
        // On OriginOS 7 the promotion intent opens ordinary notification settings.
        if (Build.VERSION.SDK_INT >= 36 && (!vivo || live)) {
            Setting(Icons.Outlined.NotificationsActive, "即時更新", status(live)) {
                context.openAppSettings(Intent(Settings.ACTION_APP_NOTIFICATION_PROMOTION_SETTINGS)
                    .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName), notif)
            }
        }
        HorizontalDivider(color = Ink.Stroke)
        TextButton(onClick = {
            val sample = RemoteTask(id = "local-test", provider = "codex", providerTitle = "Codex",
                kind = "notice", detail = "這是本機通知測試，沒有送出任何回覆。")
            notifier.showTaskLiveIsland(sample, 1)
            if (!hasPending) RemoteStateBus.testCapsule?.invoke()
        }, enabled = allowed || (floating && !hasPending), modifier = Modifier.fillMaxWidth()) { Text("測試提醒") }
    }
    var details by rememberSaveable { mutableStateOf(false) }
    TextButton(onClick = { details = !details }) { Text(if (details) "收起診斷" else "查看通知診斷") }
    if (details) Text(remember(refresh) { notifier.diagnosticSummary() }, fontSize = 13.sp, color = Ink.TextDim)
}

@Composable
fun PairingCard(
    relayUrl: String, onRelayUrlChange: (String) -> Unit, pairCode: String, onPairCodeChange: (String) -> Unit,
    phoneName: String, onPhoneNameChange: (String) -> Unit, busy: Boolean, error: String?,
    onScanQr: () -> Unit, onPair: () -> Unit,
) {
    var manual by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(pairCode, error) { if (pairCode.isNotBlank() || error != null) manual = true }
    val shape = RoundedCornerShape(14.dp)
    BoxWithConstraints(Modifier.fillMaxSize().background(Ink.Bg).safeDrawingPadding(),
        contentAlignment = if (manual) Alignment.Center else Alignment.TopCenter) {
        val largeText = androidx.compose.ui.platform.LocalDensity.current.fontScale > 1.2f
        val compact = maxWidth < 360.dp || maxHeight < 740.dp || largeText
        val formOnly = manual && (maxHeight < 500.dp || largeText)
        Column(Modifier.widthIn(max = 520.dp).fillMaxWidth()
            .then(if (manual) Modifier else Modifier.verticalScroll(rememberScrollState()))
            .padding(if (compact) 12.dp else 24.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            if (!formOnly) {
                if (!manual) {
                    Text("AI 額度  /  遠端膠囊", color = Ink.TextDim, fontSize = 14.sp, fontWeight = FontWeight.Medium)
                    Spacer(Modifier.height(if (compact) 24.dp else 54.dp))
                }
                LinkIllustration(Modifier.fillMaxWidth().height(when {
                    manual -> if (compact) 68.dp else 100.dp
                    compact -> 124.dp
                    else -> 168.dp
                }))
                Spacer(Modifier.height(if (manual) 10.dp else 24.dp))
                Text("連接你的 Mac", color = Ink.Text, fontSize = if (compact) 24.sp else 30.sp, fontWeight = FontWeight.Bold)
                if (!manual) {
                    Spacer(Modifier.height(12.dp))
                    Text("在 Mac 上開啟「AI 額度」偏好設定，\n到「任務膠囊」產生配對 QR Code。", textAlign = TextAlign.Center,
                        color = Ink.TextDim, fontSize = 16.sp, lineHeight = 25.sp)
                }
                Spacer(Modifier.height(if (compact) 12.dp else 24.dp))
            }
            if (!manual) {
                Button(onClick = onScanQr, modifier = Modifier.fillMaxWidth().heightIn(min = 56.dp), shape = shape) {
                    Icon(Icons.Outlined.QrCodeScanner, null)
                    Spacer(Modifier.width(10.dp))
                    Text("掃描 QR Code", fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
                }
                Spacer(Modifier.height(6.dp))
                TextButton(onClick = { manual = true }) { Text("手動輸入配對碼", fontSize = 15.sp) }
            } else {
                Column(Modifier.fillMaxWidth().weight(1f, fill = false).surfaceCard().padding(if (compact) 12.dp else 16.dp)) {
                    // Let fields scroll above the keyboard without scrolling the confirmation button away.
                    Column(Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState()),
                        verticalArrangement = Arrangement.spacedBy(if (compact) 6.dp else 10.dp)) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text("配對資料", color = Ink.Text, fontWeight = FontWeight.SemiBold, fontSize = 18.sp, modifier = Modifier.weight(1f))
                            TextButton(onClick = onScanQr, enabled = !busy) { Text("重新掃碼") }
                        }
                        OutlinedTextField(relayUrl, onRelayUrlChange, Modifier.fillMaxWidth(), enabled = !busy, singleLine = true,
                            shape = shape, label = { Text("中繼網址或配對連結") }, placeholder = { Text("https://relay.example.com") },
                            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri))
                        OutlinedTextField(pairCode, onPairCodeChange, Modifier.fillMaxWidth(), enabled = !busy, singleLine = true,
                            shape = shape, label = { Text("8 碼配對碼") }, placeholder = { Text("ABCD-2345") },
                            keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Characters, keyboardType = KeyboardType.Ascii))
                        OutlinedTextField(phoneName, onPhoneNameChange, Modifier.fillMaxWidth(), enabled = !busy, singleLine = true,
                            shape = shape, label = { Text("手機名稱") })
                        if (error != null) StatusNote(error, Ink.Red)
                    }
                    Spacer(Modifier.height(if (compact) 12.dp else 18.dp))
                    Button(onClick = onPair, enabled = !busy && relayUrl.isNotBlank() && pairCode.isNotBlank(),
                        shape = shape, modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp)) {
                        Text(if (busy) "正在連線…" else "確認配對", fontSize = 16.sp)
                    }
                }
            }
            if (!formOnly) Row(Modifier.padding(top = if (compact) 14.dp else 28.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Outlined.Lock, null, tint = Ink.TextDim, modifier = Modifier.size(15.dp))
                Spacer(Modifier.width(6.dp))
                Text("對話與回覆皆採用端對端加密", color = Ink.TextDim, fontSize = 13.sp)
            }
        }
    }
}
