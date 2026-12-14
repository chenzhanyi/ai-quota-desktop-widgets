package com.aiquota.remote

import android.Manifest
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.provider.Settings
import androidx.activity.ComponentActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.QrCodeScanner
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.journeyapps.barcodescanner.ScanContract
import com.journeyapps.barcodescanner.ScanOptions
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody

private val BgDark = Color(0xFF0B0B0F)
private val CardDark = Color(0xFF15151C)
private val ElevDark = Color(0xFF1F1F2A)
private val BorderSubtle = Color(0x1FFFFFFF)
private val TextPrimary = Color(0xFFF5F5F7)
private val TextSecondary = Color(0xB3FFFFFF)
private val GreenAccent = Color(0xFF43DEAE)
private val AmberAccent = Color(0xFFFFD37C)
private val DangerRed = Color(0xFFAE313A)
private val BrandPurple = Color(0xFF6366F1)

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val store = PairStore(this)
        store.load()?.let { saved ->
            RemoteStateBus.update { it.copy(profile = saved, lastRelayUrl = saved.relayUrl) }
            if (!RemoteStateBus.state.value.socketConnected) {
                RelayForegroundService.start(this)
            }
        }

        val initialUri = intent?.data
        setContent {
            MaterialTheme(colorScheme = darkColorScheme(background = BgDark, surface = CardDark, primary = BrandPurple)) {
                AIQuotaRemoteApp(initialUri = initialUri)
            }
        }
    }
}

@Composable
private fun AIQuotaRemoteApp(initialUri: Uri?) {
    val context = LocalContext.current
    val uiState by RemoteStateBus.state.collectAsState()
    val scope = rememberCoroutineScope()

    var relayUrl by remember { mutableStateOf(initialUri?.let { "${it.scheme}://${it.host}${if (it.port > 0) ":${it.port}" else ""}" } ?: "") }
    var pairCode by remember { mutableStateOf(initialUri?.getQueryParameter("code") ?: "") }
    var phoneName by remember { mutableStateOf("${Build.BRAND} ${Build.MODEL}".trim()) }
    var pairingBusy by remember { mutableStateOf(false) }
    var pairError by remember { mutableStateOf<String?>(null) }

    // Return to Server Info screen cleanly whenever auth/login fails, preserving last server URL
    LaunchedEffect(uiState.authError, uiState.lastRelayUrl) {
        if (uiState.profile == null) {
            if (relayUrl.isBlank() && uiState.lastRelayUrl.isNotBlank()) {
                relayUrl = uiState.lastRelayUrl
            }
            if (!uiState.authError.isNullOrBlank()) {
                pairError = uiState.authError
            }
        }
    }

    val notifPermLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) {}
    val qrLauncher = rememberLauncherForActivityResult(ScanContract()) { result ->
        val raw = result.contents ?: return@rememberLauncherForActivityResult
        runCatching {
            val u = Uri.parse(raw)
            val base = "${u.scheme}://${u.host}${if (u.port > 0) ":${u.port}" else ""}"
            if (base.startsWith("http")) relayUrl = base
            u.getQueryParameter("code")?.let { pairCode = it }
        }
    }

    LaunchedEffect(Unit) {
        if (Build.VERSION.SDK_INT >= 33) {
            notifPermLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
        }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(BgDark)
            .statusBarsPadding()
            .navigationBarsPadding()
            .padding(horizontal = 16.dp, vertical = 12.dp),
    ) {
        // Top Capsule Status Pill
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(999.dp))
                .background(Color(0xFF121218))
                .border(1.dp, Color(0x2AFFFFFF), RoundedCornerShape(999.dp))
                .padding(horizontal = 16.dp, vertical = 11.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            val dotColor = when {
                uiState.profile == null -> Color.Gray
                uiState.macOnline -> GreenAccent
                else -> AmberAccent
            }
            Box(Modifier.size(9.dp).clip(CircleShape).background(dotColor))
            Spacer(Modifier.width(10.dp))
            Column(Modifier.weight(1f)) {
                Text("AI 額度 · 遠程膠囊", color = TextPrimary, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                Text(
                    when {
                        uiState.profile == null -> "尚未配對 Mac"
                        uiState.macOnline -> "已端對端加密連線 · ${uiState.profile?.macName}"
                        else -> "等待 ${uiState.profile?.macName} 上線…"
                    },
                    color = TextSecondary,
                    fontSize = 11.5.sp,
                )
            }
            if (uiState.profile != null) {
                TextButton(onClick = { RemoteStateBus.onDisconnectAndUnpair?.invoke() }) {
                    Text("更換伺服器", color = TextSecondary, fontSize = 12.sp)
                }
            }
        }

        if (uiState.profile != null && !uiState.socketConnected && uiState.statusNote.isNotBlank()) {
            Spacer(Modifier.height(10.dp))
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(14.dp))
                    .background(Color(0x22AE313A))
                    .border(1.dp, Color(0x55E04F5F), RoundedCornerShape(14.dp))
                    .padding(horizontal = 12.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    "連線失敗：${uiState.statusNote}",
                    color = AmberAccent,
                    fontSize = 12.sp,
                    modifier = Modifier.weight(1f),
                )
                TextButton(onClick = { RemoteStateBus.onDisconnectAndUnpair?.invoke() }) {
                    Text("返回填寫伺服器", color = TextPrimary, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                }
            }
        }

        Spacer(Modifier.height(14.dp))

        if (uiState.profile == null) {
            PairingCard(
                relayUrl = relayUrl,
                onRelayUrlChange = { relayUrl = it },
                pairCode = pairCode,
                onPairCodeChange = { pairCode = it },
                phoneName = phoneName,
                onPhoneNameChange = { phoneName = it },
                busy = pairingBusy,
                error = pairError,
                onScanQr = {
                    val opts = ScanOptions().apply {
                        setDesiredBarcodeFormats(ScanOptions.QR_CODE)
                        setPrompt("掃描 Mac 偏好設定中的配對 QR Code")
                        setBeepEnabled(false)
                    }
                    qrLauncher.launch(opts)
                },
                onPair = {
                    scope.launch {
                        pairingBusy = true
                        pairError = null
                        val res = claimPairing(relayUrl, pairCode, phoneName)
                        pairingBusy = false
                        res.onSuccess { prof ->
                            PairStore(context).save(prof)
                            RemoteStateBus.update { it.copy(profile = prof) }
                            RelayForegroundService.start(context)
                        }.onFailure { err ->
                            pairError = err.message ?: "配對失敗"
                        }
                    }
                },
            )
            Spacer(Modifier.height(12.dp))
            OemIslandSetupCard()
        } else {
            if (uiState.macLocked) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(14.dp))
                        .background(Color(0x22FFD37C))
                        .border(1.dp, Color(0x55FFD37C), RoundedCornerShape(14.dp))
                        .padding(12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Icon(Icons.Default.Lock, contentDescription = null, tint = AmberAccent, modifier = Modifier.size(16.dp))
                    Spacer(Modifier.width(8.dp))
                    Text(
                        "Mac 目前已鎖定：原生視窗問卷需解鎖 Mac 後才能送出，你的作答草稿會保留。",
                        color = AmberAccent,
                        fontSize = 12.sp,
                    )
                }
                Spacer(Modifier.height(12.dp))
            }

            LazyColumn(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                if (uiState.tasks.isEmpty()) {
                    item {
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(20.dp))
                                .background(CardDark)
                                .border(1.dp, BorderSubtle, RoundedCornerShape(20.dp))
                                .padding(24.dp),
                            contentAlignment = Alignment.Center,
                        ) {
                            Text(
                                "目前沒有待處理任務。\n當 Mac 上的 AI 完成工作或發起問卷時，將自動彈出至頂部靈動膠囊／原子島／流體雲。",
                                color = TextSecondary,
                                fontSize = 13.sp,
                            )
                        }
                    }
                } else {
                    items(uiState.tasks, key = { it.id }) { task ->
                        TaskCardView(
                            task = task,
                            macLocked = uiState.macLocked,
                            allowLockedReplies = uiState.allowLockedReplies,
                        )
                    }
                }
                item { OemIslandSetupCard() }
            }
        }
    }
}

@Composable
private fun PairingCard(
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
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(20.dp))
            .background(CardDark)
            .border(1.dp, BorderSubtle, RoundedCornerShape(20.dp))
            .padding(18.dp),
    ) {
        Text("配對你的 Mac", color = TextPrimary, fontSize = 17.sp, fontWeight = FontWeight.Bold)
        Spacer(Modifier.height(6.dp))
        Text(
            "打開 Mac「AI 額度 → 偏好設定 → 任務膠囊 → 手機遠程膠囊」產生 QR Code，掃碼即可建立 X25519 + AES-256-GCM 端對端加密連線。",
            color = TextSecondary,
            fontSize = 12.5.sp,
        )
        Spacer(Modifier.height(14.dp))
        Button(
            onClick = onScanQr,
            modifier = Modifier.fillMaxWidth(),
            shape = RoundedCornerShape(12.dp),
            colors = ButtonDefaults.buttonColors(containerColor = BrandPurple),
        ) {
            Icon(Icons.Default.QrCodeScanner, contentDescription = null, modifier = Modifier.size(18.dp))
            Spacer(Modifier.width(8.dp))
            Text("掃描 Mac 配對 QR Code", fontWeight = FontWeight.SemiBold)
        }
        Spacer(Modifier.height(12.dp))
        OutlinedTextField(
            value = relayUrl,
            onValueChange = onRelayUrlChange,
            label = { Text("Ubuntu 中繼伺服器網址") },
            placeholder = { Text("https://relay.yourdomain.com") },
            singleLine = true,
            modifier = Modifier.fillMaxWidth(),
        )
        Spacer(Modifier.height(8.dp))
        OutlinedTextField(
            value = pairCode,
            onValueChange = onPairCodeChange,
            label = { Text("8 碼配對碼") },
            placeholder = { Text("ABCD-2345") },
            singleLine = true,
            modifier = Modifier.fillMaxWidth(),
        )
        Spacer(Modifier.height(8.dp))
        OutlinedTextField(
            value = phoneName,
            onValueChange = onPhoneNameChange,
            label = { Text("這台手機名稱") },
            singleLine = true,
            modifier = Modifier.fillMaxWidth(),
        )
        if (!error.isNullOrEmpty()) {
            Spacer(Modifier.height(8.dp))
            Text(error, color = AmberAccent, fontSize = 12.sp)
        }
        Spacer(Modifier.height(12.dp))
        Button(
            onClick = onPair,
            enabled = !busy && relayUrl.isNotBlank() && pairCode.isNotBlank(),
            modifier = Modifier.fillMaxWidth(),
            shape = RoundedCornerShape(12.dp),
        ) {
            Text(if (busy) "正在加密配對…" else "建立端對端加密配對", fontWeight = FontWeight.SemiBold)
        }
    }
}

@Composable
private fun TaskCardView(task: RemoteTask, macLocked: Boolean, allowLockedReplies: Boolean) {
    val brand = providerComposeColor(task.provider)
    val selectedMap = remember(task.id) { mutableStateMapOf<Int, Set<Int>>() }
    val otherMap = remember(task.id) { mutableStateMapOf<Int, String>() }
    var submitting by remember(task.id) { mutableStateOf(false) }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(20.dp))
            .background(CardDark)
            .border(1.dp, BorderSubtle, RoundedCornerShape(20.dp))
            .padding(16.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(10.dp).clip(CircleShape).background(brand))
            Spacer(Modifier.width(8.dp))
            Text(task.providerTitle.ifEmpty { task.provider }, color = TextPrimary, fontSize = 15.sp, fontWeight = FontWeight.Bold)
            Spacer(Modifier.width(6.dp))
            Text(task.session, color = TextSecondary, fontSize = 11.5.sp, fontFamily = FontFamily.Monospace)
            Spacer(Modifier.weight(1f))
            Text(
                task.source.ifEmpty { task.kind },
                color = brand,
                fontSize = 11.sp,
                fontWeight = FontWeight.SemiBold,
                modifier = Modifier
                    .clip(RoundedCornerShape(999.dp))
                    .background(brand.copy(alpha = 0.16f))
                    .padding(horizontal = 8.dp, vertical = 3.dp),
            )
        }

        Spacer(Modifier.height(12.dp))

        when (task.kind) {
            "done" -> {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Default.CheckCircle, contentDescription = null, tint = GreenAccent, modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(6.dp))
                    Text("任務已完成", color = GreenAccent, fontSize = 16.sp, fontWeight = FontWeight.Bold)
                }
                Spacer(Modifier.height(12.dp))
                OutlinedButton(
                    onClick = { RemoteStateBus.onSendAction?.invoke(PhoneOutboundPayload(kind = "dismiss", taskId = task.id)) },
                    modifier = Modifier.fillMaxWidth(),
                    shape = RoundedCornerShape(12.dp),
                ) { Text("知道了") }
            }

            "approval" -> {
                Text("權限裁定（僅限單次拒絕）", color = TextPrimary, fontSize = 16.sp, fontWeight = FontWeight.Bold)
                if (task.detail.isNotEmpty()) {
                    Spacer(Modifier.height(8.dp))
                    Text(
                        task.detail,
                        color = TextPrimary,
                        fontSize = 12.5.sp,
                        fontFamily = FontFamily.Monospace,
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(12.dp))
                            .background(ElevDark)
                            .padding(11.dp),
                    )
                }
                Spacer(Modifier.height(12.dp))
                val blockedByLock = macLocked && !allowLockedReplies
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    OutlinedButton(
                        onClick = { RemoteStateBus.onSendAction?.invoke(PhoneOutboundPayload(kind = "dismiss", taskId = task.id)) },
                        modifier = Modifier.weight(1f),
                        shape = RoundedCornerShape(12.dp),
                    ) { Text("回電腦處理") }
                    Button(
                        onClick = {
                            submitting = true
                            RemoteStateBus.onSendAction?.invoke(PhoneOutboundPayload(kind = "decline", taskId = task.id))
                        },
                        enabled = !blockedByLock && !submitting,
                        modifier = Modifier.weight(1.3f),
                        shape = RoundedCornerShape(12.dp),
                        colors = ButtonDefaults.buttonColors(containerColor = DangerRed),
                    ) { Text(if (submitting) "提交中…" else if (blockedByLock) "Mac 已鎖定" else "拒絕本次操作", fontWeight = FontWeight.SemiBold) }
                }
            }

            "ask" -> {
                val answeredCount = task.questions.indices.count { qi ->
                    val picks = selectedMap[qi].orEmpty()
                    val txt = otherMap[qi].orEmpty().trim()
                    picks.isNotEmpty() || txt.isNotEmpty()
                }
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("回覆問題", color = TextPrimary, fontSize = 17.sp, fontWeight = FontWeight.Bold)
                    Spacer(Modifier.weight(1f))
                    Text("已答 $answeredCount / ${task.questions.size}", color = TextSecondary, fontSize = 12.5.sp)
                }
                Spacer(Modifier.height(8.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(3.dp), modifier = Modifier.fillMaxWidth()) {
                    val lit = if (task.questions.isEmpty()) 0 else (answeredCount * 16) / task.questions.size
                    repeat(16) { idx ->
                        Box(
                            Modifier
                                .weight(1f)
                                .height(6.dp)
                                .clip(RoundedCornerShape(2.dp))
                                .background(if (idx < lit) brand else Color(0x1FFFFFFF)),
                        )
                    }
                }
                task.questions.forEachIndexed { qi, q ->
                    Spacer(Modifier.height(12.dp))
                    Text("${String.format("%02d", qi + 1)}  ${q.header}", color = brand, fontSize = 11.5.sp, fontWeight = FontWeight.SemiBold)
                    Spacer(Modifier.height(3.dp))
                    Text(q.question, color = TextPrimary, fontSize = 14.5.sp, fontWeight = FontWeight.SemiBold)
                    Spacer(Modifier.height(8.dp))
                    val picks = selectedMap[qi].orEmpty()
                    q.options.forEachIndexed { oi, opt ->
                        val checked = picks.contains(oi)
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(bottom = 6.dp)
                                .clip(RoundedCornerShape(12.dp))
                                .background(if (checked) brand.copy(alpha = 0.16f) else ElevDark)
                                .border(1.dp, if (checked) brand else Color.Transparent, RoundedCornerShape(12.dp))
                                .clickable {
                                    if (q.mode == "multiple") {
                                        selectedMap[qi] = if (checked) picks - oi else picks + oi
                                    } else {
                                        selectedMap[qi] = setOf(oi)
                                        otherMap[qi] = ""
                                    }
                                }
                                .padding(horizontal = 12.dp, vertical = 10.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text(
                                if (q.mode == "multiple") (if (checked) "☑" else "☐") else (if (checked) "◉" else "○"),
                                color = if (checked) brand else TextSecondary,
                                fontSize = 15.sp,
                            )
                            Spacer(Modifier.width(10.dp))
                            Column(Modifier.weight(1f)) {
                                Row(verticalAlignment = Alignment.CenterVertically) {
                                    Text(opt.label, color = TextPrimary, fontSize = 13.5.sp, fontWeight = FontWeight.Medium)
                                    if (opt.recommended) {
                                        Spacer(Modifier.width(6.dp))
                                        Text(
                                            "推薦",
                                            color = brand,
                                            fontSize = 10.5.sp,
                                            fontWeight = FontWeight.SemiBold,
                                            modifier = Modifier
                                                .clip(RoundedCornerShape(999.dp))
                                                .background(brand.copy(alpha = 0.18f))
                                                .padding(horizontal = 6.dp, vertical = 2.dp),
                                        )
                                    }
                                }
                                if (opt.description.isNotEmpty()) {
                                    Text(opt.description, color = TextSecondary, fontSize = 11.5.sp)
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
                        )
                    }
                }

                Spacer(Modifier.height(12.dp))
                val blockedByLock = macLocked && (task.isNativeForm || !allowLockedReplies)
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    OutlinedButton(
                        onClick = { RemoteStateBus.onSendAction?.invoke(PhoneOutboundPayload(kind = "dismiss", taskId = task.id)) },
                        modifier = Modifier.weight(0.9f),
                        shape = RoundedCornerShape(12.dp),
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
                            RemoteStateBus.onSendAction?.invoke(
                                PhoneOutboundPayload(kind = "submit", taskId = task.id, answers = ans),
                            )
                        },
                        enabled = answeredCount == task.questions.size && !blockedByLock && !submitting,
                        modifier = Modifier.weight(1.5f),
                        shape = RoundedCornerShape(12.dp),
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
                Text("請在原程式確認", color = TextPrimary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                if (task.detail.isNotEmpty()) {
                    Spacer(Modifier.height(6.dp))
                    Text(task.detail, color = TextSecondary, fontSize = 12.5.sp)
                }
                Spacer(Modifier.height(10.dp))
                OutlinedButton(
                    onClick = { RemoteStateBus.onSendAction?.invoke(PhoneOutboundPayload(kind = "dismiss", taskId = task.id)) },
                    modifier = Modifier.fillMaxWidth(),
                    shape = RoundedCornerShape(12.dp),
                ) { Text("移除提醒") }
            }
        }
    }
}

@Composable
private fun OemIslandSetupCard() {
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

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(18.dp))
            .background(CardDark)
            .border(1.dp, BorderSubtle, RoundedCornerShape(18.dp))
            .padding(14.dp),
    ) {
        Text("OPPO 17 / vivo OriginOS 7 / 小米 靈動島與保活設定", color = TextPrimary, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
        Spacer(Modifier.height(4.dp))
        Text(diagText, color = GreenAccent, fontSize = 11.sp, fontFamily = FontFamily.Monospace)
        Spacer(Modifier.height(6.dp))
        Text(
            "Android 16/17 需在系統開啟「即時更新 / 實時活動」權限才能進原生原子島／流體雲；若系統未對個人 App 開放上島，下方「懸浮膠囊」＋「高優先級橫幅通知」會即時彈出於狀態列正下方。",
            color = TextSecondary,
            fontSize = 11.5.sp,
        )
        Spacer(Modifier.height(10.dp))
        if (Build.VERSION.SDK_INT >= 36) {
            OutlinedButton(
                onClick = {
                    // Official Android 16/17 Settings.ACTION_MANAGE_APP_PROMOTED_NOTIFICATIONS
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
                shape = RoundedCornerShape(10.dp),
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
                    val i = Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:${context.packageName}"))
                    context.startActivity(i)
                },
                modifier = Modifier.weight(1f),
                shape = RoundedCornerShape(10.dp),
            ) { Text(if (canOverlay) "懸浮膠囊 ✓" else "開啟懸浮膠囊", fontSize = 12.sp) }

            OutlinedButton(
                onClick = {
                    val i = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:${context.packageName}"))
                    context.startActivity(i)
                },
                modifier = Modifier.weight(1f),
                shape = RoundedCornerShape(10.dp),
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
            shape = RoundedCornerShape(10.dp),
        ) {
            Text("本機測試上島 / 橫幅 / 懸浮膠囊", fontSize = 12.sp)
        }
    }
}

private fun providerComposeColor(provider: String): Color = when (provider.lowercase()) {
    "claude" -> Color(0xFFD97757)
    "codex" -> Color(0xFF10A37F)
    "deepseek" -> Color(0xFF4D6BFE)
    "antigravity" -> Color(0xFF4285F4)
    "grok" -> Color(0xFFE5E7EB)
    else -> BrandPurple
}

private suspend fun claimPairing(rawUrl: String, rawCode: String, rawPhoneName: String): Result<PairedProfile> =
    withContext(Dispatchers.IO) {
        runCatching {
            val cleanUrl = rawUrl.trim().trimEnd('/').let {
                if (it.startsWith("http://") || it.startsWith("https://")) it else "https://$it"
            }
            val kp = RemoteCrypto.generateKeypair()
            val bodyJson = """{"pair_code":"${rawCode.trim().uppercase()}","phone_pub":"${kp.publicKeyBase64Url}","phone_name":"${rawPhoneName.replace("\"", "")}"}"""
            val req = Request.Builder()
                .url("$cleanUrl/v1/pair/claim")
                .post(bodyJson.toRequestBody("application/json; charset=utf-8".toMediaType()))
                .build()
            val resp = OkHttpClient().newCall(req).execute()
            val text = resp.body?.string().orEmpty()
            if (!resp.isSuccessful) {
                throw IllegalStateException("伺服器回應 ${resp.code}: $text")
            }
            val obj = Json { ignoreUnknownKeys = true }.decodeFromString<JsonObject>(text)
            PairedProfile(
                relayUrl = cleanUrl,
                pairId = obj["pair_id"]!!.jsonPrimitive.content,
                phoneToken = obj["phone_token"]!!.jsonPrimitive.content,
                phonePrivateKeyB64u = kp.privateKeyBase64Url,
                macPublicKeyB64u = obj["mac_pub"]!!.jsonPrimitive.content,
                macName = obj["mac_name"]?.jsonPrimitive?.content ?: "Mac",
            )
        }
    }
