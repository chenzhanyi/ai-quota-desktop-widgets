package com.aiquota.remote

import android.Manifest
import android.net.Uri
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.Crossfade
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Forum
import androidx.compose.material.icons.filled.Notifications
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material3.Badge
import androidx.compose.material3.BadgedBox
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.NavigationBarItemDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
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
            MaterialTheme(
                colorScheme = darkColorScheme(
                    background = Ink.Bg,
                    surface = Ink.Surface,
                    primary = Ink.Violet,
                    onSurface = Ink.Text,
                    onBackground = Ink.Text,
                ),
            ) {
                AIQuotaRemoteApp(initialUri = initialUri)
            }
        }
    }
}

private enum class Tab(val label: String) { Tasks("提醒"), Chats("對話"), Settings("設定") }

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
    var tabName by rememberSaveable { mutableStateOf(Tab.Tasks.name) }
    var openKey by rememberSaveable { mutableStateOf<String?>(null) }
    val tab = Tab.valueOf(tabName)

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

    // Chat overlay (slides over the tabs). Keep the last session around so the exit animation has content.
    val openSession: RemoteSessionInfo? = openKey?.let { k ->
        uiState.sessions.firstOrNull { RemoteChat.key(it.provider, it.id) == k }
            ?: k.indexOf('/').takeIf { it > 0 }?.let { idx -> RemoteSessionInfo(provider = k.substring(0, idx), id = k.substring(idx + 1)) }
    }
    var shownSession by remember { mutableStateOf<RemoteSessionInfo?>(null) }
    SideEffect { if (openSession != null) shownSession = openSession }

    Box(Modifier.fillMaxSize().background(Ink.Bg)) {
        Column(Modifier.fillMaxSize().statusBarsPadding()) {
            Column(Modifier.padding(horizontal = 16.dp).padding(top = 8.dp)) {
                ConnectionPill(uiState)
                if (uiState.profile != null && !uiState.socketConnected && uiState.statusNote.isNotBlank()) {
                    Spacer(Modifier.height(10.dp))
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(14.dp))
                            .background(Ink.RedDeep.copy(alpha = 0.16f))
                            .border(1.dp, Ink.Red.copy(alpha = 0.35f), RoundedCornerShape(14.dp))
                            .padding(horizontal = 12.dp, vertical = 8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text("連線失敗：${uiState.statusNote}", color = Ink.Amber, fontSize = 12.sp, modifier = Modifier.weight(1f))
                        TextButton(onClick = { RemoteStateBus.onDisconnectAndUnpair?.invoke() }) {
                            Text("返回填寫伺服器", color = Ink.Text, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                        }
                    }
                }
                Spacer(Modifier.height(14.dp))
            }

            if (uiState.profile == null) {
                Column(
                    Modifier
                        .weight(1f)
                        .verticalScroll(rememberScrollState())
                        .padding(horizontal = 16.dp)
                        .navigationBarsPadding(),
                    verticalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(12.dp),
                ) {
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
                    OemIslandSetupCard()
                    Spacer(Modifier.height(12.dp))
                }
            } else {
                Box(Modifier.weight(1f).fillMaxWidth().padding(horizontal = 16.dp)) {
                    Crossfade(targetState = tab, animationSpec = tween(180), label = "tabs") { t ->
                        when (t) {
                            Tab.Tasks -> TasksScreen(uiState)
                            Tab.Chats -> SessionsScreen(uiState, onOpen = { s -> openKey = RemoteChat.key(s.provider, s.id) })
                            Tab.Settings -> SettingsScreen(uiState)
                        }
                    }
                }
                NavigationBar(containerColor = Ink.Surface, contentColor = Ink.Text) {
                    Tab.values().forEach { t ->
                        val pending = if (t == Tab.Tasks) uiState.tasks.count { it.kind != "done" } else 0
                        NavigationBarItem(
                            selected = tab == t,
                            onClick = { tabName = t.name },
                            icon = {
                                BadgedBox(badge = {
                                    if (pending > 0) Badge(containerColor = Ink.Amber, contentColor = Color.Black) { Text("$pending") }
                                }) {
                                    Icon(
                                        when (t) {
                                            Tab.Tasks -> Icons.Default.Notifications
                                            Tab.Chats -> Icons.Default.Forum
                                            Tab.Settings -> Icons.Default.Settings
                                        },
                                        contentDescription = t.label,
                                    )
                                }
                            },
                            label = { Text(t.label, fontSize = 11.sp) },
                            colors = NavigationBarItemDefaults.colors(
                                selectedIconColor = Ink.Text,
                                selectedTextColor = Ink.Text,
                                indicatorColor = Ink.SurfaceHi,
                                unselectedIconColor = Ink.TextFaint,
                                unselectedTextColor = Ink.TextFaint,
                            ),
                        )
                    }
                }
            }
        }

        AnimatedVisibility(
            visible = openSession != null && uiState.profile != null,
            enter = slideInHorizontally(tween(260)) { it } + fadeIn(tween(200)),
            exit = slideOutHorizontally(tween(220)) { it } + fadeOut(tween(160)),
        ) {
            shownSession?.let { s -> ChatScreen(session = s, state = uiState, onBack = { openKey = null }) }
        }
    }
}

@Composable
private fun ConnectionPill(uiState: RemoteUiState) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(999.dp))
            .background(Color(0xFF0F0F15))
            .border(1.dp, Ink.StrokeStrong, RoundedCornerShape(999.dp))
            .padding(horizontal = 16.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        val dotColor = when {
            uiState.profile == null -> Ink.TextFaint
            uiState.macOnline -> Ink.Green
            else -> Ink.Amber
        }
        Box(Modifier.size(9.dp).clip(CircleShape).background(dotColor))
        Spacer(Modifier.width(10.dp))
        Column(Modifier.weight(1f)) {
            Text("AI 額度 · 遠程膠囊", color = Ink.Text, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
            Text(
                when {
                    uiState.profile == null -> "尚未配對 Mac"
                    uiState.macOnline -> "已端對端加密連線 · ${uiState.profile?.macName}"
                    else -> "等待 ${uiState.profile?.macName} 上線…"
                },
                color = Ink.TextDim,
                fontSize = 11.5.sp,
            )
        }
    }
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
