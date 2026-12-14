package com.aiquota.remote

import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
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
        profile = loaded
        symmetricKey = runCatching {
            RemoteCrypto.deriveSharedKey(
                Base64Url.decode(loaded.phonePrivateKeyB64u),
                Base64Url.decode(loaded.macPublicKeyB64u),
                loaded.pairId,
            )
        }.getOrNull()

        RemoteStateBus.update { it.copy(profile = loaded) }

        val notif = notifier.buildKeepaliveNotification(false, loaded.macName)
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(
                LiveIslandNotifier.NOTIF_KEEPALIVE_ID,
                notif,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC,
            )
        } else {
            startForeground(LiveIslandNotifier.NOTIF_KEEPALIVE_ID, notif)
        }

        connect()
        return START_STICKY
    }

    override fun onDestroy() {
        shuttingDown = true
        mainHandler.removeCallbacksAndMessages(null)
        ws?.close(1000, "stopped")
        ws = null
        overlay.hide()
        notifier.clearLiveTask()
        RemoteStateBus.onSendAction = null
        RemoteStateBus.onDisconnectAndUnpair = null
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun connect() {
        ws?.cancel()
        ws = null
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
            override fun onOpen(webSocket: WebSocket, response: Response) {
                reconnectDelayMs = 2000L
                RemoteStateBus.update { it.copy(socketConnected = true, statusNote = "") }
                sendEncrypted(PhoneOutboundPayload(kind = "sync"))
            }

            override fun onMessage(webSocket: WebSocket, text: String) {
                handleServerMessage(text)
            }

            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                val code = response?.code
                if (code == 401 || code == 403) {
                    clearLocalPairAndStop("伺服器驗證失敗（HTTP $code），請重新確認伺服器資訊並配對。")
                    return
                }
                RemoteStateBus.update {
                    it.copy(
                        socketConnected = false,
                        macOnline = false,
                        statusNote = t.message ?: "無法連線至伺服器",
                    )
                }
                scheduleReconnect()
            }

            override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
                RemoteStateBus.update { it.copy(socketConnected = false, macOnline = false) }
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
        val delay = reconnectDelayMs
        reconnectDelayMs = (reconnectDelayMs * 1.8).toLong().coerceAtMost(15_000L)
        mainHandler.postDelayed({ if (!shuttingDown) connect() }, delay)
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
                RemoteStateBus.update {
                    it.copy(
                        macLocked = payload.macLocked ?: it.macLocked,
                        allowLockedReplies = payload.allowLockedReplies ?: it.allowLockedReplies,
                        tasks = list,
                    )
                }
                syncActiveIsland(list)
            }
            "show" -> {
                val task = payload.task ?: return
                var updatedList: List<RemoteTask> = emptyList()
                RemoteStateBus.update { st ->
                    updatedList = listOf(task) + st.tasks.filterNot { it.id == task.id }
                    st.copy(tasks = updatedList)
                }
                notifier.showTaskLiveIsland(task, updatedList.size)
                overlay.show(task, updatedList.size)
            }
            "close" -> {
                val id = payload.taskId ?: return
                var remaining: List<RemoteTask> = emptyList()
                RemoteStateBus.update { st ->
                    remaining = st.tasks.filterNot { it.id == id }
                    st.copy(tasks = remaining)
                }
                syncActiveIsland(remaining)
            }
            "lockState" -> {
                RemoteStateBus.update {
                    it.copy(
                        macLocked = payload.macLocked ?: it.macLocked,
                        allowLockedReplies = payload.allowLockedReplies ?: it.allowLockedReplies,
                    )
                }
            }
        }
    }

    private fun syncActiveIsland(tasks: List<RemoteTask>) {
        val front = tasks.firstOrNull { it.kind != "done" }
        if (front != null) {
            notifier.showTaskLiveIsland(front, tasks.size)
            overlay.show(front, tasks.size)
        } else {
            notifier.clearLiveTask()
            overlay.hide()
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
