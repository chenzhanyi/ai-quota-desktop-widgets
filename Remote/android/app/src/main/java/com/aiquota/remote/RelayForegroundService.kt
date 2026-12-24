package com.aiquota.remote

import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.content.res.Configuration
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.widget.Toast
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import java.util.concurrent.TimeUnit

internal fun RemoteTask.hasUpdatedQuestions(previous: RemoteTask?) =
    kind == "ask" && previous?.id == id && previous.questions != questions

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
    private var sequences: EnvelopeSequence? = null

    // Tracks task IDs already buzzed/popped so reconnect/hello never re-alerts in a loop
    private val alertedTaskIds = mutableSetOf<String>()
    private var consecutiveFailures = 0

    private lateinit var store: PairStore
    private lateinit var notifier: LiveIslandNotifier
    private lateinit var overlay: FloatingCapsuleOverlay

    private val client = OkHttpClient.Builder()
        .followRedirects(false)
        .pingInterval(25, TimeUnit.SECONDS)
        .readTimeout(0, TimeUnit.MILLISECONDS)
        .build()

    private var profile: PairedProfile? = null
    private var symmetricKey: ByteArray? = null
    private var ws: WebSocket? = null
    private var reconnectRunnable: Runnable? = null
    private var reconnectDelayMs = 2000L
    private var shuttingDown = false

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        QuotaWidget.refresh(this)
    }

    override fun onCreate() {
        super.onCreate()
        store = PairStore(this)
        notifier = LiveIslandNotifier(this)
        overlay = FloatingCapsuleOverlay(this)
        RemoteStateBus.testCapsule = { overlay.test() }

        RemoteStateBus.onSendAction = { action -> sendEncrypted(action) }
        RemoteStateBus.onReconnect = {
            if (!shuttingDown && profile != null) {
                consecutiveFailures = 0
                reconnectDelayMs = 2000L
                connect()
            }
        }
        RemoteStateBus.onDisconnectAndUnpair = { revokeAndStop() }

        // A sticky restart after removing the task can recreate the service without
        // redelivering the activity's original start request on some Xiaomi builds.
        store.load()?.let { startRelay(it) }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val loaded = store.load() ?: run {
            stopSelf()
            return START_NOT_STICKY
        }
        if (profile != loaded || ws == null) startRelay(loaded)
        if (shuttingDown) return START_NOT_STICKY
        return START_STICKY
    }

    private fun startRelay(loaded: PairedProfile) {
        if (shuttingDown) return
        if (profile?.pairId != loaded.pairId) {
            sequences = store.sequences(loaded.pairId) ?: run {
                shuttingDown = true
                stopSelf()
                return
            }
            alertedTaskIds.clear()
        }
        profile = loaded
        symmetricKey = runCatching {
            RemoteCrypto.deriveSharedKey(
                Base64Url.decode(loaded.phonePrivateKeyB64u),
                Base64Url.decode(loaded.macPublicKeyB64u),
                loaded.pairId,
            )
        }.getOrElse {
            clearLocalPairAndStop("無法建立加密連線，請在 Mac 撤銷舊配對後重新配對。")
            return
        }

        val quota = store.quota()
        RemoteStateBus.update { it.copy(profile = loaded, lastRelayUrl = loaded.relayUrl, quota = quota) }

        val notif = notifier.buildKeepaliveNotification(RemoteStateBus.state.value.macOnline, loaded.macName)
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(
                LiveIslandNotifier.NOTIF_KEEPALIVE_ID,
                notif,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_REMOTE_MESSAGING,
            )
        } else {
            startForeground(LiveIslandNotifier.NOTIF_KEEPALIVE_ID, notif)
        }

        store.restoreIcons()
        connect()
    }

    override fun onDestroy() {
        shuttingDown = true
        cancelScheduledReconnect()
        val old = ws
        ws = null
        old?.cancel()
        client.connectionPool.evictAll()
        client.dispatcher.executorService.shutdown()
        overlay.close()
        RemoteStateBus.testCapsule = null
        notifier.clearLiveTask()
        notifier.clearCompletion()
        RemoteStateBus.onSendAction = null
        RemoteStateBus.onReconnect = null
        RemoteStateBus.onDisconnectAndUnpair = null
        markDisconnected()
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun cancelScheduledReconnect() {
        reconnectRunnable?.let { mainHandler.removeCallbacks(it) }
        reconnectRunnable = null
    }

    private fun markDisconnected(note: String = "", relayConnected: Boolean = false) {
        val wasOnline = RemoteStateBus.state.value.macOnline
        RemoteStateBus.update {
            it.copy(
                socketConnected = relayConnected,
                macOnline = false,
                allowLockedReplies = false,
                allowLockedNativeForms = false,
                commandsEnabled = false,
                sendableProviders = emptySet(),
                statusNote = note,
                sessionsLoading = false,
                sessionsReqId = null,
                chats = it.chats.mapValues { (_, chat) -> RemoteChat.onDisconnected(chat) },
            )
        }
        if (wasOnline) QuotaWidget.refresh(this)
        notifier.clearAllRunning()
        if (!shuttingDown) {
            overlay.clear()
            updateKeepalive(false)
        }
    }

    private fun updateKeepalive(online: Boolean) {
        val current = profile ?: return
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as android.app.NotificationManager
        nm.notify(LiveIslandNotifier.NOTIF_KEEPALIVE_ID, notifier.buildKeepaliveNotification(online, current.macName))
    }

    // OkHttp delivers callbacks on worker threads. Check identity *after* dispatch,
    // since reconnect or unpair can replace the active socket while a callback waits.
    private fun onActiveSocket(socket: WebSocket, block: () -> Unit) {
        mainHandler.post {
            if (!shuttingDown && socket === ws) block()
        }
    }

    private fun connect() {
        if (shuttingDown) return
        cancelScheduledReconnect()
        val old = ws
        ws = null
        old?.cancel()
        markDisconnected()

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

        ws = client.newWebSocket(req, object : WebSocketListener() {
            override fun onOpen(webSocket: WebSocket, response: Response) = onActiveSocket(webSocket) {
                consecutiveFailures = 0
                reconnectDelayMs = 2000L
                RemoteStateBus.update { it.copy(socketConnected = true, statusNote = "") }
                sendEncrypted(PhoneOutboundPayload(kind = "sync"))
            }

            override fun onMessage(webSocket: WebSocket, text: String) = onActiveSocket(webSocket) {
                handleServerMessage(text)
            }

            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) = onActiveSocket(webSocket) {
                ws = null
                val code = response?.code
                if (code == 401 || code == 403) {
                    clearLocalPairAndStop("伺服器驗證失敗（HTTP $code），請重新確認伺服器資訊並配對。")
                    return@onActiveSocket
                }
                consecutiveFailures++
                val showError = if (consecutiveFailures >= 3) (t.message ?: "無法連線至伺服器") else ""
                markDisconnected(showError)
                scheduleReconnect()
            }

            override fun onClosing(webSocket: WebSocket, code: Int, reason: String) = onActiveSocket(webSocket) {
                webSocket.close(1000, null)
            }

            override fun onClosed(webSocket: WebSocket, code: Int, reason: String) = onActiveSocket(webSocket) {
                ws = null
                markDisconnected()
                if (code == 4001) {
                    clearLocalPairAndStop("配對已被撤銷或失效，請重新確認伺服器並配對。")
                } else {
                    scheduleReconnect()
                }
            }
        })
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
                if (online) {
                    val wasOffline = !RemoteStateBus.state.value.macOnline
                    RemoteStateBus.update { it.copy(macOnline = true) }
                    if (wasOffline) QuotaWidget.refresh(this)
                    updateKeepalive(true)
                } else {
                    markDisconnected(relayConnected = true)
                }
            }
            "revoked" -> clearLocalPairAndStop("配對已在 Mac 端解除，請重新配對。")
            "envelope" -> {
                val p = profile ?: return
                val key = symmetricKey ?: return
                val (from, seq, innerJson) = runCatching {
                    RemoteCrypto.decryptEnvelope(key, p.pairId, text)
                }.getOrNull() ?: return
                if (from != "mac") return
                val accepted = runCatching { sequences?.accept(seq) }.getOrElse {
                    clearLocalPairAndStop("無法儲存連線狀態，請在 Mac 撤銷舊配對後重新配對。")
                    return
                }
                if (accepted != true) return
                val payload = runCatching { json.decodeFromString<MacInboundPayload>(innerJson) }.getOrNull() ?: return
                applyMacPayload(payload)
            }
        }
    }

    private fun applyMacPayload(payload: MacInboundPayload) {
        when (payload.kind) {
            "quota" -> {
                val id = profile?.pairId ?: return
                val snapshot = payload.quota?.redacted()
                store.saveQuota(id, snapshot)
                RemoteStateBus.update { it.copy(quota = snapshot) }
                QuotaWidget.refresh(this)
            }
            "hello" -> {
                val list = payload.pending ?: emptyList()
                // Clean up stale alerted IDs no longer in pending
                val activeIds = list.map { it.id }.toSet()
                alertedTaskIds.retainAll(activeIds)
                TaskDrafts.retain(activeIds)
                RemoteStateBus.update { it.withLockState(payload).copy(tasks = list) }
                if (list.none { it.kind == "done" }) notifier.clearCompletion()
                val front = list.firstOrNull { it.kind != "done" }
                if (front != null) {
                    val isNewlySeen = alertedTaskIds.add(front.id)
                    if (isNewlySeen) acquireBriefWakeLock()
                    notifier.showTaskLiveIsland(front, list.count { it.kind != "done" }, silent = !isNewlySeen)
                } else {
                    notifier.clearLiveTask()
                }
                overlay.sync(list)
            }
            "show" -> {
                val task = payload.task ?: return
                val isNew = alertedTaskIds.add(task.id)
                val updated = task.hasUpdatedQuestions(RemoteStateBus.state.value.tasks.firstOrNull { it.id == task.id })
                RemoteStateBus.update { st ->
                    st.copy(tasks = listOf(task) + st.tasks.filterNot { it.id == task.id })
                }
                if (isNew || updated) {
                    val pending = RemoteStateBus.state.value.tasks.count { it.kind != "done" }
                    if (!updated) acquireBriefWakeLock()
                    notifier.showTaskLiveIsland(task, pending, silent = updated)
                }
                overlay.sync(RemoteStateBus.state.value.tasks, task.takeIf { isNew && it.kind == "done" })
            }
            "close" -> {
                val id = payload.taskId ?: return
                val closed = RemoteStateBus.state.value.tasks.firstOrNull { it.id == id }
                alertedTaskIds.remove(id)
                val draft = TaskDrafts.remove(id)
                if (closed?.isNativeForm == true && payload.state == "uncertain" && (draft?.submittedAt ?: 0L) > 0L) {
                    Toast.makeText(this, "未確認原問卷是否收到答案，請先在 Mac 核對，避免重送。", Toast.LENGTH_LONG).show()
                }
                RemoteStateBus.update { st ->
                    st.copy(tasks = st.tasks.filterNot { it.id == id })
                }
                val remaining = RemoteStateBus.state.value.tasks
                overlay.sync(remaining)
                if (remaining.none { it.kind == "done" }) notifier.clearCompletion()
                if (closed == null || closed.kind == "done") return
                val front = remaining.firstOrNull { it.kind != "done" }
                if (front != null) {
                    notifier.showTaskLiveIsland(front, remaining.count { it.kind != "done" }, silent = true)
                } else {
                    notifier.clearLiveTask()
                }
            }
            "lockState" -> RemoteStateBus.update { it.withLockState(payload) }
            "submitError" -> {
                val id = payload.taskId ?: return
                TaskDrafts.rejected(id, payload.error ?: "未送出，請核對 Mac 上的問卷。")
            }
            "caps" -> {
                val id = profile?.pairId ?: return
                if (store.saveIcons(id, payload.icons.orEmpty())) {
                    overlay.refreshIcon()
                    QuotaWidget.refresh(this)
                }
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
                    if (payload.reqId.isNullOrBlank() || payload.reqId != it.sessionsReqId) return@update it
                    it.copy(
                        sessionsReqId = null,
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
                val old = RemoteStateBus.state.value.chats[k] ?: return
                val next = RemoteChat.reduceMessages(old, payload)
                RemoteStateBus.update { it.copy(chats = it.chats + (k to next)) }
                if (old.sending && !next.sending) old.sendReqId?.let { stopTracking(it) }
            }
            "sendResult" -> {
                val provider = payload.provider ?: return
                val sid = payload.sessionId ?: return
                val k = RemoteChat.key(provider, sid)
                val request = payload.reqId ?: return
                val old = RemoteStateBus.state.value.chats[k]?.takeIf { it.sendReqId == request } ?: return
                val next = RemoteChat.reduceSendResult(old, payload)
                RemoteStateBus.update { it.copy(chats = it.chats + (k to next)) }
                if (payload.state == "started" && next.sending && !old.running) {
                    val until = old.sendRequestedAtMs + RemoteChat.COMMAND_TIMEOUT_MS
                    if (overlay.canDraw()) overlay.start(request, provider, until)
                    else notifier.showRunning(request, provider, until - System.currentTimeMillis())
                } else if (!next.sending) stopTracking(request)
                if (payload.state == "done" || payload.state == "failed") {
                    RemoteChat.refreshNewest(provider, sid)
                }
            }
        }
    }

    private fun stopTracking(request: String) {
        overlay.stop(request)
        notifier.clearRunning(request)
    }

    private fun sendEncrypted(payload: PhoneOutboundPayload): Boolean {
        if (shuttingDown || Looper.myLooper() !== Looper.getMainLooper()) return false
        val state = RemoteStateBus.state.value
        if (!state.socketConnected || (!state.macOnline && payload.kind != "sync")) return false
        val p = profile ?: return false
        val key = symmetricKey ?: return false
        val socket = ws ?: return false
        return runCatching {
            val seq = sequences?.next() ?: return false
            val env = RemoteCrypto.encryptEnvelope(key, p.pairId, "phone", seq, json.encodeToString(payload))
            socket.send(env)
        }.getOrDefault(false)
    }

    private fun revokeAndStop() {
        val p = profile
        if (p != null) {
            val url = p.relayUrl.trimEnd('/') + "/v1/pair/revoke"
            val req = Request.Builder()
                .url(url)
                .header("Authorization", "Bearer ${p.phoneToken}")
                .post(ByteArray(0).toRequestBody())
                .build()
            // Let the in-flight revocation finish even after the service stops.
            val call = client.newCall(req)
            call.timeout().timeout(15, TimeUnit.SECONDS)
            call.enqueue(object : okhttp3.Callback {
                private fun finish(success: Boolean) {
                    client.connectionPool.evictAll()
                    if (!success) mainHandler.post {
                        Toast.makeText(applicationContext, "未確認遠端撤銷，請在 Mac 解除配對。", Toast.LENGTH_LONG).show()
                    }
                }
                override fun onFailure(call: okhttp3.Call, e: java.io.IOException) = finish(false)
                override fun onResponse(call: okhttp3.Call, response: Response) = finish(response.use { it.isSuccessful })
            })
        }
        clearLocalPairAndStop()
    }

    private fun clearLocalPairAndStop(errorMessage: String? = null) {
        shuttingDown = true
        val prevUrl = profile?.relayUrl ?: RemoteStateBus.state.value.lastRelayUrl
        cancelScheduledReconnect()
        val old = ws
        ws = null
        old?.close(1000, "cleared")
        alertedTaskIds.clear()
        TaskDrafts.retain(emptySet())
        val cleared = store.clear()
        QuotaWidget.refresh(this)
        profile = null
        symmetricKey = null
        sequences = null
        RemoteStateBus.update {
            RemoteUiState(
                lastRelayUrl = prevUrl,
                authError = if (cleared) errorMessage else "無法清除安全儲存區。請重設配對並在 Mac 解除配對。",
                vaultError = !cleared,
            )
        }
        stopSelf()
    }
}
