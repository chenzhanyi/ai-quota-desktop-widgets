package com.aiquota.remote

import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

class RelayForegroundService : Service() {
    companion object {
        fun start(context: Context) {
            val intent = Intent(context, RelayForegroundService::class.java)
            context.startForegroundService(intent)
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, RelayForegroundService::class.java))
        }
    }

    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true; explicitNulls = false }
    private val mainHandler = Handler(Looper.getMainLooper())
    private val outboundSeq = AtomicInteger(1)
    private var lastInboundSeq = 0

    // Tracks task IDs already buzzed/popped so reconnect/hello never re-alerts in a loop
    private val alertedTaskIds = mutableSetOf<String>()
    private var consecutiveFailures = 0

    private lateinit var store: PairStore
    private lateinit var notifier: LiveIslandNotifier
    private lateinit var overlay: FloatingCapsuleOverlay

    private val client = OkHttpClient.Builder()
        .pingInterval(25, TimeUnit.SECONDS)
        .readTimeout(0, TimeUnit.MILLISECONDS)
        .build()

    private var profile: PairedProfile? = null
    private var symmetricKey: ByteArray? = null
    private var ws: WebSocket? = null
    private var reconnectRunnable: Runnable? = null
    private var reconnectDelayMs = 2000L
    private var shuttingDown = false

    override fun onCreate() {
        super.onCreate()
        store = PairStore(this)
        notifier = LiveIslandNotifier(this)
        overlay = FloatingCapsuleOverlay(this)

        RemoteStateBus.onSendAction = { action -> sendEncrypted(action) }
        RemoteStateBus.onDisconnectAndUnpair = { revokeAndStop() }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        shuttingDown = false
        val loaded = store.load()
        if (loaded == null) {
            stopSelf()
            return START_NOT_STICKY
        }

        val sameProfileActive = (profile == loaded && ws != null)
        profile = loaded
        symmetricKey = runCatching {
            RemoteCrypto.deriveSharedKey(
                Base64Url.decode(loaded.phonePrivateKeyB64u),
                Base64Url.decode(loaded.macPublicKeyB64u),
                loaded.pairId,
            )
        }.getOrNull()

        RemoteStateBus.update { it.copy(profile = loaded, lastRelayUrl = loaded.relayUrl) }

        val notif = notifier.buildKeepaliveNotification(RemoteStateBus.state.value.macOnline, loaded.macName)
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(
                LiveIslandNotifier.NOTIF_KEEPALIVE_ID,
                notif,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC,
            )
        } else {
            startForeground(LiveIslandNotifier.NOTIF_KEEPALIVE_ID, notif)
        }

        // CRITICAL: Never tear down an already-healthy socket when MainActivity re-opens!
        if (!sameProfileActive) {
            connect()
        }
        return START_STICKY
    }

    override fun onDestroy() {
        shuttingDown = true
        cancelScheduledReconnect()
        val old = ws
        ws = null
        old?.close(1000, "stopped")
        overlay.hide()
        notifier.clearLiveTask()
        RemoteStateBus.onSendAction = null
        RemoteStateBus.onDisconnectAndUnpair = null
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun cancelScheduledReconnect() {
        reconnectRunnable?.let { mainHandler.removeCallbacks(it) }
        reconnectRunnable = null
    }

    private fun connect() {
        cancelScheduledReconnect()
        val old = ws
        ws = null
        old?.cancel()

        val p = profile ?: return
        val wsBase = when {
            p.relayUrl.startsWith("https://") -> "wss://" + p.relayUrl.removePrefix("https://")
            p.relayUrl.startsWith("http://") -> "ws://" + p.relayUrl.removePrefix("http://")
            else -> "wss://${p.relayUrl}"
        }.trimEnd('/')

        val req = Request.Builder()
            .url("$wsBase/v1/ws")
            .header("Authorization", "Bearer ${p.phoneToken}")
            .build()

        lateinit var currentSocket: WebSocket
        currentSocket = client.newWebSocket(req, object : WebSocketListener() {
            override fun onOpen(webSocket: WebSocket, response: Response) {
                if (webSocket !== ws) return
                consecutiveFailures = 0
                reconnectDelayMs = 2000L
                RemoteStateBus.update { it.copy(socketConnected = true, statusNote = "") }
                sendEncrypted(PhoneOutboundPayload(kind = "sync"))
            }

            override fun onMessage(webSocket: WebSocket, text: String) {
                if (webSocket !== ws) return
                handleServerMessage(text)
            }

            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                // Ignore callbacks from old/cancelled sockets (prevents infinite reconnect loop!)
                if (webSocket !== ws) return
                ws = null
                val code = response?.code
                if (code == 401 || code == 403) {
                    clearLocalPairAndStop("伺服器驗證失敗（HTTP $code），請重新確認伺服器資訊並配對。")
                    return
                }
                consecutiveFailures++
                val showError = if (consecutiveFailures >= 3) (t.message ?: "無法連線至伺服器") else ""
                RemoteStateBus.update {
                    it.copy(
                        socketConnected = false,
                        macOnline = false,
                        statusNote = showError,
                    )
                }
                scheduleReconnect()
            }

            override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
                if (webSocket !== ws) return
                ws = null
                RemoteStateBus.update { it.copy(socketConnected = false, macOnline = false) }
                if (code == 4001) {
                    clearLocalPairAndStop("配對已被撤銷或失效，請重新確認伺服器並配對。")
                } else {
                    scheduleReconnect()
                }
            }
        })
        ws = currentSocket
    }

    private fun scheduleReconnect() {
        if (shuttingDown || profile == null) return
        cancelScheduledReconnect()
        val delay = reconnectDelayMs
        reconnectDelayMs = (reconnectDelayMs * 1.8).toLong().coerceAtMost(15_000L)
        val task = Runnable {
            reconnectRunnable = null
            if (!shuttingDown && ws == null) connect()
        }
        reconnectRunnable = task
        mainHandler.postDelayed(task, delay)
    }

    private fun acquireBriefWakeLock() {
        runCatching {
            val pm = getSystemService(PowerManager::class.java)
            val wl = pm?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "aiquota:task_arrival")
            wl?.acquire(3000L)
        }
    }

    private fun handleServerMessage(text: String) {
        val obj = runCatching { json.decodeFromString<JsonObject>(text) }.getOrNull() ?: return
        when (obj["type"]?.jsonPrimitive?.content) {
            "presence" -> {
                val online = obj["peerOnline"]?.jsonPrimitive?.booleanOrNull ?: false
                RemoteStateBus.update { it.copy(macOnline = online) }
                profile?.let {
                    val nm = getSystemService(Context.NOTIFICATION_SERVICE) as android.app.NotificationManager
                    nm.notify(LiveIslandNotifier.NOTIF_KEEPALIVE_ID, notifier.buildKeepaliveNotification(online, it.macName))
                }
            }
            "revoked" -> clearLocalPairAndStop("配對已在 Mac 端解除，請重新配對。")
            "envelope" -> {
                val p = profile ?: return
                val key = symmetricKey ?: return
                val (from, seq, innerJson) = runCatching {
                    RemoteCrypto.decryptEnvelope(key, p.pairId, text)
                }.getOrNull() ?: return
                if (from != "mac" || seq <= lastInboundSeq) return
                lastInboundSeq = seq
                val payload = runCatching { json.decodeFromString<MacInboundPayload>(innerJson) }.getOrNull() ?: return
                applyMacPayload(payload)
            }
        }
    }

    private fun applyMacPayload(payload: MacInboundPayload) {
        when (payload.kind) {
            "hello" -> {
                val list = payload.pending ?: emptyList()
                // Clean up stale alerted IDs no longer in pending
                val activeIds = list.map { it.id }.toSet()
                alertedTaskIds.retainAll(activeIds)
                RemoteStateBus.update {
                    it.copy(
                        macLocked = payload.macLocked ?: it.macLocked,
                        allowLockedReplies = payload.allowLockedReplies ?: it.allowLockedReplies,
                        tasks = list,
                    )
                }
                val front = list.firstOrNull { it.kind != "done" }
                if (front != null) {
                    val isNewlySeen = alertedTaskIds.add(front.id)
                    if (isNewlySeen) acquireBriefWakeLock()
                    notifier.showTaskLiveIsland(front, list.size, silent = !isNewlySeen)
                    if (isNewlySeen) overlay.show(front, list.size)
                } else {
                    notifier.clearLiveTask()
                    overlay.hide()
                }
            }
            "show" -> {
                val task = payload.task ?: return
                val isNew = alertedTaskIds.add(task.id)
                var updatedList: List<RemoteTask> = emptyList()
                RemoteStateBus.update { st ->
                    updatedList = listOf(task) + st.tasks.filterNot { it.id == task.id }
                    st.copy(tasks = updatedList)
                }
                if (isNew) {
                    acquireBriefWakeLock()
                    notifier.showTaskLiveIsland(task, updatedList.size, silent = false)
                    overlay.show(task, updatedList.size)
                }
            }
            "close" -> {
                val id = payload.taskId ?: return
                alertedTaskIds.remove(id)
                var remaining: List<RemoteTask> = emptyList()
                RemoteStateBus.update { st ->
                    remaining = st.tasks.filterNot { it.id == id }
                    st.copy(tasks = remaining)
                }
                val front = remaining.firstOrNull { it.kind != "done" }
                if (front != null) {
                    notifier.showTaskLiveIsland(front, remaining.size, silent = true)
                    overlay.show(front, remaining.size)
                } else {
                    notifier.clearLiveTask()
                    overlay.hide()
                }
            }
            "lockState" -> {
                RemoteStateBus.update {
                    it.copy(
                        macLocked = payload.macLocked ?: it.macLocked,
                        allowLockedReplies = payload.allowLockedReplies ?: it.allowLockedReplies,
                    )
                }
            }
            "caps" -> {
                RemoteStateBus.update {
                    it.copy(
                        commandsEnabled = payload.commandsEnabled ?: it.commandsEnabled,
                        sendableProviders = payload.providers
                            ?.filter { c -> c.canSend }?.map { c -> c.id }?.toSet()
                            ?: it.sendableProviders,
                    )
                }
            }
            "sessions" -> {
                RemoteStateBus.update {
                    it.copy(
                        sessions = payload.sessions.orEmpty(),
                        sessionsLoading = false,
                        sessionsLoaded = true,
                        sessionsError = payload.error?.takeIf { e -> e.isNotBlank() },
                    )
                }
            }
            "messages" -> {
                val provider = payload.provider ?: return
                val sid = payload.sessionId ?: return
                val k = RemoteChat.key(provider, sid)
                RemoteStateBus.update { st ->
                    val old = st.chats[k] ?: ChatState()
                    st.copy(chats = st.chats + (k to RemoteChat.reduceMessages(old, payload)))
                }
            }
            "sendResult" -> {
                val provider = payload.provider ?: return
                val sid = payload.sessionId ?: return
                val k = RemoteChat.key(provider, sid)
                RemoteStateBus.update { st ->
                    val old = st.chats[k] ?: ChatState()
                    st.copy(chats = st.chats + (k to RemoteChat.reduceSendResult(old, payload)))
                }
                if (payload.state == "done" || payload.state == "failed") {
                    RemoteChat.refreshNewest(provider, sid)
                }
            }
        }
    }

    private fun sendEncrypted(payload: PhoneOutboundPayload) {
        val p = profile ?: return
        val key = symmetricKey ?: return
        val socket = ws ?: return
        val seq = outboundSeq.getAndIncrement()
        val innerJson = json.encodeToString(payload)
        val env = runCatching {
            RemoteCrypto.encryptEnvelope(key, p.pairId, "phone", seq, innerJson)
        }.getOrNull() ?: return
        socket.send(env)
    }

    private fun revokeAndStop() {
        val p = profile
        if (p != null) {
            val url = p.relayUrl.trimEnd('/') + "/v1/pair/revoke"
            val req = Request.Builder()
                .url(url)
                .header("Authorization", "Bearer ${p.phoneToken}")
                .post(okhttp3.RequestBody.create(null, ByteArray(0)))
                .build()
            client.newCall(req).enqueue(object : okhttp3.Callback {
                override fun onFailure(call: okhttp3.Call, e: java.io.IOException) {}
                override fun onResponse(call: okhttp3.Call, response: Response) { response.close() }
            })
        }
        clearLocalPairAndStop()
    }

    private fun clearLocalPairAndStop(errorMessage: String? = null) {
        val prevUrl = profile?.relayUrl ?: RemoteStateBus.state.value.lastRelayUrl
        cancelScheduledReconnect()
        val old = ws
        ws = null
        old?.close(1000, "cleared")
        alertedTaskIds.clear()
        store.clear()
        profile = null
        symmetricKey = null
        RemoteStateBus.update {
            RemoteUiState(
                lastRelayUrl = prevUrl,
                authError = errorMessage,
            )
        }
        stopSelf()
    }
}
