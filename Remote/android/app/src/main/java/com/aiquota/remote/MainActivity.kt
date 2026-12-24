package com.aiquota.remote

import android.Manifest
import android.content.Intent
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.*
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.google.zxing.client.android.Intents
import com.journeyapps.barcodescanner.ScanContract
import com.journeyapps.barcodescanner.ScanOptions
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import java.io.IOException

class MainActivity : ComponentActivity() {
    private var incoming by mutableStateOf<Intent?>(null)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        val savedProfile = PairStore(this).load()
        if (savedProfile == null && RemoteStateBus.state.value.vaultError) RelayForegroundService.stop(this)
        savedProfile?.let { saved ->
            RemoteStateBus.update { it.copy(profile = saved, lastRelayUrl = saved.relayUrl, vaultError = false, authError = null) }
            if (!RemoteStateBus.state.value.socketConnected) RelayForegroundService.start(this)
        }
        if (savedInstanceState == null) incoming = intent
        setContent {
            RemoteTheme {
                val state by RemoteStateBus.state.collectAsStateWithLifecycle()
                val pair = state.profile
                val initialTab = rememberSaveable { if (pair == null) Tab.Settings else Tab.Chats }
                key(pair?.pairId) {
                    if (pair == null) PairingScreen(state, incoming) { incoming = null }
                    else {
                        if (state.verifying) {
                            AlertDialog(
                                onDismissRequest = {},
                                title = { Text("請在 Mac 核對配對指紋") },
                                text = {
                                    Column {
                                        Text(pair.fingerprint().orEmpty(), fontWeight = FontWeight.Bold)
                                        Text("請逐組核對。完全相同才在 Mac 確認，否則請解除配對。")
                                    }
                                },
                                confirmButton = { TextButton(onClick = {
                                    RemoteStateBus.update { it.copy(verifying = false) }
                                }) { Text("關閉") } },
                            )
                        } else RequestNotifications()
                        RemoteHome(state, initial = initialTab, incoming = incoming, consume = { incoming = null })
                    }
                }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        incoming = intent
    }
}

@Composable
private fun PairingScreen(state: RemoteUiState, incoming: Intent?, consume: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var server by rememberSaveable { mutableStateOf(state.lastRelayUrl) }
    var code by remember { mutableStateOf("") }
    var phone by rememberSaveable { mutableStateOf("${Build.BRAND} ${Build.MODEL}".trim()) }
    var scanned by remember { mutableStateOf<PairInvite?>(null) }
    var busy by remember { mutableStateOf(false) }
    var error by remember(state.authError) { mutableStateOf(state.authError) }
    var confirming by remember { mutableStateOf<PairInvite?>(null) }
    if (state.vaultError) {
        AlertDialog(
            onDismissRequest = {},
            title = { Text("無法使用安全儲存區") },
            text = { Text(state.authError.orEmpty() + " 重設會移除本機配對與快取。") },
            confirmButton = { TextButton(onClick = {
                PairStore(context).resetVault()
            }) { Text("重設本機配對") } },
            dismissButton = { TextButton(onClick = {
                (context as? ComponentActivity)?.recreate()
            }) { Text("重試") } },
        )
    }
    fun readLink(link: String) {
        val invite = Pairing.invite(link)
        if (invite == null) {
            error = "無法辨識配對連結，請掃描 Mac 上的配對 QR Code。"
            return
        }
        confirming = null
        server = invite.relay
        code = invite.code
        scanned = invite
        error = null
    }
    var cameraDenied by rememberSaveable { mutableStateOf(false) }
    val scan = rememberLauncherForActivityResult(ScanContract()) { result ->
        cameraDenied = result.originalIntent?.getBooleanExtra(Intents.Scan.MISSING_CAMERA_PERMISSION, false) == true
        result.contents?.let { readLink(it) }
    }
    if (cameraDenied) AlertDialog(
        onDismissRequest = { cameraDenied = false },
        title = { Text("掃碼需要相機權限") },
        text = { Text("在「權限」中允許使用相機，或返回手動輸入配對碼。") },
        confirmButton = { TextButton(onClick = {
            cameraDenied = false
            context.openCameraSettings()
        }) { Text("前往設定") } },
        dismissButton = { TextButton(onClick = { cameraDenied = false }) { Text("返回") } },
    )
    LaunchedEffect(incoming) {
        incoming?.dataString?.let { readLink(it) }
        consume()
    }
    PairingCard(
        relayUrl = server, pairCode = code, phoneName = phone, error = error, busy = busy,
        onRelayUrlChange = { raw ->
            if (raw.contains("/app?") || raw.startsWith("aiquota://")) readLink(raw.trim())
            else { server = raw; scanned = null; error = null }
        },
        onPairCodeChange = { code = it.take(12).uppercase(); scanned = null; error = null },
        onPhoneNameChange = { phone = it.take(64) },
        onScanQr = {
            scan.launch(ScanOptions().apply {
                setDesiredBarcodeFormats(ScanOptions.QR_CODE)
                addExtra(Intents.Scan.SHOW_MISSING_CAMERA_PERMISSION_DIALOG, false)
                setPrompt("掃描 Mac 上的配對 QR Code")
                setBeepEnabled(false)
                setOrientationLocked(false)
            })
        },
        onPair = {
            val relay = Pairing.server(server)
            val normalized = Pairing.code(code)
            when {
                relay == null -> error = "請輸入完整的中繼伺服器網址。"
                normalized == null -> error = "請核對 Mac 上的 8 碼配對碼。"
                !busy -> confirming = scanned ?: PairInvite(relay, normalized)
            }
        },
    )
    confirming?.let { target ->
        AlertDialog(
            onDismissRequest = { confirming = null },
            title = { Text("確認中繼伺服器") },
            text = {
                Column {
                    Text("請與 Mac 上的中繼網域核對。若來源不明，請取消配對。")
                    Text(okhttp3.HttpUrl.Companion.run { target.relay.toHttpUrl().host }, fontWeight = FontWeight.Bold,
                        style = MaterialTheme.typography.titleLarge, color = MaterialTheme.colorScheme.primary)
                    Text(target.relay)
                }
            },
            dismissButton = { TextButton(onClick = { confirming = null }) { Text("取消") } },
            confirmButton = { TextButton(onClick = {
                confirming = null
                scope.launch {
                    busy = true
                    error = null
                    try {
                        val profile = Pairing.claim(target, phone)
                        PairStore(context).save(profile)
                        QuotaWidget.refresh(context)
                        RemoteStateBus.update { RemoteUiState(profile = profile, lastRelayUrl = target.relay, verifying = true) }
                        RelayForegroundService.start(context)
                    } catch (e: CancellationException) {
                        throw e
                    } catch (e: Exception) {
                        error = when (e) {
                            is PairError -> e.message
                            is IOException -> "無法連上中繼，請確認網路與伺服器網址。"
                            else -> "無法完成配對，請在 Mac 產生新碼再試。"
                        }
                    } finally { busy = false }
                }
            }) { Text("確認配對") } },
        )
    }
}

@Composable
private fun RequestNotifications() {
    val notifPerm = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) {}
    var asked by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        if (Build.VERSION.SDK_INT >= 33 && !asked) {
            asked = true
            notifPerm.launch(Manifest.permission.POST_NOTIFICATIONS)
        }
    }
}

internal enum class Tab(val label: String) { Chats("對話"), Tasks("提醒"), Quota("額度"), Settings("設定") }

@Composable
internal fun RemoteHome(state: RemoteUiState, initial: Tab = Tab.Chats, incoming: Intent? = null,
                        consume: () -> Unit = {}) {
    val context = LocalContext.current
    var tab by rememberSaveable { mutableStateOf(initial) }
    var openKey by rememberSaveable { mutableStateOf<String?>(null) }
    val holder = rememberSaveableStateHolder()
    LaunchedEffect(incoming) {
        val request = incoming?.getStringExtra(LiveIslandNotifier.ACTIVE_REQUEST)
        if (incoming?.action == "com.aiquota.remote.OPEN_QUOTA") {
            openKey = null
            tab = Tab.Quota
        } else if (request != null) {
            openKey = state.chats.entries.firstOrNull { it.value.sendReqId == request }?.key
            tab = Tab.Chats
        } else if (incoming?.hasExtra("task_id") == true) {
            openKey = null
            tab = Tab.Tasks
        }
        consume()
    }
    val pending = state.tasks.count { it.kind != "done" }
    val reconnect = { RemoteStateBus.onReconnect?.invoke() ?: RelayForegroundService.start(context) }

    Box(Modifier.fillMaxSize().background(Ink.Bg).safeDrawingPadding().padding(top = state.capsuleInsetDp.dp), contentAlignment = Alignment.TopCenter) {
        AnimatedContent(targetState = openKey, modifier = Modifier.widthIn(max = 720.dp).fillMaxSize(), transitionSpec = {
            if (targetState == null) fadeIn(tween(150)) togetherWith slideOutHorizontally(tween(220)) { it }
            else slideInHorizontally(tween(230)) { it } togetherWith fadeOut(tween(150))
        }, label = "chat") { current ->
            if (current != null) {
                val session = state.sessions.firstOrNull { RemoteChat.key(it.provider, it.id) == current }
                    ?: RemoteSessionInfo(current.substringBefore('/'), current.substringAfter('/'))
                holder.SaveableStateProvider("thread:$current") {
                    ChatScreen(session, state, onBack = { openKey = null })
                }
            } else {
                holder.SaveableStateProvider("home") {
                    HomeTabs(state, pending, tab, onTab = { tab = it }, reconnect = reconnect,
                        onOpen = { openKey = RemoteChat.key(it.provider, it.id) })
                }
            }
        }
    }
}

@Composable
private fun HomeTabs(
    state: RemoteUiState, pending: Int, tab: Tab, onTab: (Tab) -> Unit,
    reconnect: () -> Unit, onOpen: (RemoteSessionInfo) -> Unit,
) {
    val holder = rememberSaveableStateHolder()
    Column(Modifier.fillMaxSize()) {
        Row(Modifier.fillMaxWidth().padding(start = 20.dp, top = 8.dp, end = 12.dp, bottom = 12.dp),
            verticalAlignment = Alignment.CenterVertically) {
            Text(tab.label, color = Ink.Text, fontSize = 30.sp, fontWeight = FontWeight.Bold,
                modifier = Modifier.weight(1f))
            val status = when {
                !state.socketConnected -> "連線中"
                !state.macOnline -> "Mac 離線"
                state.macLocked -> "Mac 已鎖定"
                else -> state.profile?.macName?.ifBlank { null } ?: "Mac 在線"
            }
            Row(Modifier.widthIn(max = 176.dp).heightIn(min = 48.dp).clip(CircleShape)
                .clickable { onTab(Tab.Settings) }.padding(horizontal = 8.dp),
                verticalAlignment = Alignment.CenterVertically) {
                if (state.macOnline && state.macLocked) {
                    Icon(Icons.Outlined.Lock, null, tint = Ink.TextDim, modifier = Modifier.size(16.dp))
                } else {
                    Box(Modifier.size(8.dp).background(if (state.macOnline) Ink.Green else Ink.Amber, CircleShape))
                }
                Spacer(Modifier.width(7.dp))
                Text(status, color = Ink.TextDim, fontSize = 14.sp, maxLines = 1, overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f, fill = false))
            }
            if (tab == Tab.Chats) {
                IconButton(onClick = { RemoteChat.requestSessions() }, enabled = state.macOnline && !state.sessionsLoading) {
                    if (state.sessionsLoading) CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
                    else Icon(Icons.Outlined.Refresh, "重新整理", tint = if (state.macOnline) Ink.Text else Ink.TextFaint)
                }
            }
        }
        if (!state.socketConnected && state.statusNote.isNotBlank()) {
            Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp).padding(bottom = 12.dp)
                .background(Ink.Amber.copy(alpha = .09f), RoundedCornerShape(14.dp)).padding(start = 14.dp),
                verticalAlignment = Alignment.CenterVertically) {
                Text("中繼連線中斷，正在重試", color = Ink.Amber, fontSize = 14.sp, modifier = Modifier.weight(1f))
                TextButton(onClick = reconnect) { Text("立即重連") }
            }
        }
        Box(Modifier.weight(1f).fillMaxWidth().padding(horizontal = 16.dp)) {
            holder.SaveableStateProvider(tab.name) {
                when (tab) {
                    Tab.Tasks -> TasksScreen(state, onChats = { onTab(Tab.Chats) })
                    Tab.Chats -> SessionsScreen(state, onOpen = onOpen)
                    Tab.Quota -> QuotaScreen(state.quota, state.macOnline, onRefresh = {
                        RemoteStateBus.onSendAction?.invoke(PhoneOutboundPayload(kind = "sync"))
                    })
                    Tab.Settings -> SettingsScreen(state, onReconnect = reconnect)
                }
            }
        }
        HorizontalDivider(color = Ink.Stroke)
        NavigationBar(containerColor = Ink.Surface, windowInsets = WindowInsets(0,0,0,0), tonalElevation = 0.dp) {
            Tab.entries.forEach { item ->
                val selected = tab == item
                val icon = when (item) {
                    Tab.Tasks -> Icons.Outlined.Notifications
                    Tab.Chats -> Icons.Outlined.Forum
                    Tab.Quota -> Icons.Outlined.BarChart
                    Tab.Settings -> Icons.Outlined.Settings
                }
                NavigationBarItem(selected = selected, onClick = { onTab(item) },
                    icon = {
                        BadgedBox(badge = { if (item == Tab.Tasks && pending > 0) Badge { Text("$pending") } }) {
                            Icon(icon, contentDescription = null)
                        }
                    },
                    label = { Text(item.label, fontSize = 13.sp, fontWeight = if (selected) FontWeight.Bold else FontWeight.Medium) },
                    colors = NavigationBarItemDefaults.colors(
                        selectedIconColor = Ink.Accent, selectedTextColor = Ink.Accent,
                        indicatorColor = Ink.AccentSoft, unselectedIconColor = Ink.TextDim, unselectedTextColor = Ink.TextDim,
                    ))
            }
        }
    }
}
