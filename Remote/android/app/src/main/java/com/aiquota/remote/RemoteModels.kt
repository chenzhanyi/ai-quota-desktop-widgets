package com.aiquota.remote

import android.content.Context
import androidx.security.crypto.EncryptedSharedPreferences
import androidx.security.crypto.MasterKey
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json

@Serializable
data class RemoteChoice(
    val label: String,
    val description: String = "",
    val recommended: Boolean = false,
)

@Serializable
data class RemoteQuestion(
    val id: String,
    val header: String = "",
    val question: String,
    val mode: String = "single", // single | multiple | text
    val options: List<RemoteChoice> = emptyList(),
    val allowOther: Boolean = false,
)

@Serializable
data class RemoteTask(
    val id: String,
    val provider: String,
    val providerTitle: String = "",
    val kind: String, // done | ask | approval | notice
    val source: String = "",
    val session: String = "",
    val detail: String = "",
    val questions: List<RemoteQuestion> = emptyList(),
    val expires: Double? = null,
    val isNativeForm: Boolean = false,
    val canReplyWhileLocked: Boolean = false,
)

@Serializable
data class RemoteAnswer(
    val id: String,
    val selected: List<Int>,
    val other: String = "",
)

@Serializable
data class RemoteSessionInfo(
    val provider: String,
    val id: String,
    val title: String = "",
    val workspace: String = "",
    val updatedAt: Double = 0.0,
    val running: Boolean = false,
    val readOnly: Boolean = false,
)

@Serializable
data class ChatItem(
    val i: Int,
    val role: String = "assistant", // user | assistant | tool | system
    val text: String = "",
    val ts: Double? = null,
)

@Serializable
data class ChatProviderCap(
    val id: String,
    val title: String = "",
    val canSend: Boolean = false,
)

@Serializable
data class MacInboundPayload(
    val kind: String,
    val quota: RemoteQuotaSnapshot? = null,
    val macName: String? = null,
    val macLocked: Boolean? = null,
    val allowLockedReplies: Boolean? = null,
    val allowLockedNativeForms: Boolean? = null,
    val pending: List<RemoteTask>? = null,
    val task: RemoteTask? = null,
    val taskId: String? = null,
    val state: String? = null,
    // ---- remote chat (see Remote/PROTOCOL-chat.md) ----
    val reqId: String? = null,
    val provider: String? = null,
    val sessionId: String? = null,
    val title: String? = null,
    val sessions: List<RemoteSessionInfo>? = null,
    val items: List<ChatItem>? = null,
    val from: Int? = null,
    val total: Int? = null,
    val hasMore: Boolean? = null,
    val unchanged: Boolean? = null,
    val running: Boolean? = null,
    val queued: Boolean? = null,
    val error: String? = null,
    val commandsEnabled: Boolean? = null,
    val providers: List<ChatProviderCap>? = null,
    val icons: Map<String, String>? = null,
)

@Serializable
data class PhoneOutboundPayload(
    val kind: String, // sync | submit | decline | dismiss | sessions.list | session.open | session.send
    val taskId: String? = null,
    val answers: List<RemoteAnswer>? = null,
    val reqId: String? = null,
    val provider: String? = null,
    val sessionId: String? = null,
    val before: Int? = null,
    val limit: Int? = null,
    val knownTotal: Int? = null,
    val text: String? = null,
)

/** Per-conversation state held in memory while the phone browses a Mac session. */
data class ChatState(
    val title: String = "",
    val items: List<ChatItem> = emptyList(),
    val from: Int = 0,
    val total: Int = 0,
    val loaded: Boolean = false,
    val loading: Boolean = false,
    val loadingOlder: Boolean = false,
    val running: Boolean = false,
    val sending: Boolean = false,
    val queued: Boolean = false,
    val sendError: String? = null,
    val error: String? = null,
    val requestedAtMs: Long = 0L,
    val pendingText: String? = null,
    val pendingBaseTotal: Int = 0,
    val sendRequestedAtMs: Long = 0L,
    val olderRequestedAtMs: Long = 0L,
    val sendReqId: String? = null,
    val pageReqId: String? = null,
    val olderReqId: String? = null,
) {
    val hasMore: Boolean get() = from > 0
}

@Serializable
data class PairedProfile(
    val relayUrl: String,
    val pairId: String,
    val phoneToken: String,
    val phonePrivateKeyB64u: String,
    val macPublicKeyB64u: String,
    val macName: String,
) {
    fun fingerprint(): String? = runCatching {
        val phoneKey = org.bouncycastle.crypto.params.X25519PrivateKeyParameters(Base64Url.decode(phonePrivateKeyB64u), 0)
        RemoteCrypto.fingerprint(pairId, macPublicKeyB64u, Base64Url.encode(phoneKey.generatePublicKey().encoded))
    }.getOrNull()
}

data class RemoteUiState(
    val profile: PairedProfile? = null,
    val quota: RemoteQuotaSnapshot? = null,
    val lastRelayUrl: String = "",
    val socketConnected: Boolean = false,
    val capsuleInsetDp: Int = 0,
    val macOnline: Boolean = false,
    val macLocked: Boolean = false,
    val allowLockedReplies: Boolean = false,
    val allowLockedNativeForms: Boolean = false,
    val tasks: List<RemoteTask> = emptyList(),
    val statusNote: String = "",
    val authError: String? = null,
    val vaultError: Boolean = false,
    val verifying: Boolean = false,
    // ---- remote chat ----
    val commandsEnabled: Boolean = false,
    val sendableProviders: Set<String> = emptySet(),
    val sessions: List<RemoteSessionInfo> = emptyList(),
    val sessionsLoading: Boolean = false,
    val sessionsLoaded: Boolean = false,
    val sessionsError: String? = null,
    val sessionsRequestedAtMs: Long = 0L,
    val sessionsReqId: String? = null,
    val chats: Map<String, ChatState> = emptyMap(),
) {
    fun withLockState(payload: MacInboundPayload) = copy(
        macLocked = payload.macLocked ?: macLocked,
        allowLockedReplies = payload.allowLockedReplies == true,
        allowLockedNativeForms = payload.allowLockedNativeForms == true,
    )
}

object RemoteStateBus {
    private val _state = MutableStateFlow(RemoteUiState())
    val state: StateFlow<RemoteUiState> = _state.asStateFlow()

    var onSendAction: ((PhoneOutboundPayload) -> Boolean)? = null
    var testCapsule: (() -> Unit)? = null
    var onReconnect: (() -> Unit)? = null
    var onDisconnectAndUnpair: (() -> Unit)? = null

    fun syncTasks() {
        val current = state.value
        if (current.socketConnected && current.macOnline) onSendAction?.invoke(PhoneOutboundPayload(kind = "sync"))
    }

    fun update(transform: (RemoteUiState) -> RemoteUiState) {
        _state.update(transform)
    }
}

/** Main-thread only. Reserve a block before sending so process restarts cannot reuse a sequence.
 * Gaps are valid in the v1 protocol. Incoming watermarks advance only after authentication. */
internal class EnvelopeSequence(
    private var reservedThrough: Int,
    private var lastReceived: Int,
    private val reserve: (Int) -> Boolean,
    private val received: (Int) -> Unit,
) {
    private var issued = reservedThrough

    fun next(): Int? {
        if (issued == Int.MAX_VALUE) return null
        if (issued == reservedThrough) {
            val end = issued + minOf(256, Int.MAX_VALUE - issued)
            if (!reserve(end)) return null
            reservedThrough = end
        }
        return ++issued
    }

    fun accept(value: Int): Boolean {
        if (value <= lastReceived) return false
        lastReceived = value
        received(value)
        return true
    }
}

internal object QuotaCache {
    fun load(context: Context): RemoteQuotaSnapshot? = runCatching {
        val store = PairStore(context)
        store.restoreIcons()
        store.quota()
    }.getOrNull()
}

class PairStore(private val context: Context) {
    private val vault = "aiquota_remote_vault"
    private fun storageError() {
        RemoteStateBus.update {
            RemoteUiState(lastRelayUrl = it.lastRelayUrl, authError = "無法讀取安全儲存區。請解鎖手機後重試，若仍失敗請重設配對並在 Mac 撤銷原配對。", vaultError = true)
        }
    }

    // Transient Keystore failures must not destroy the user's only copy of the keys.
    fun resetVault() {
        val reset = runCatching {
            val keys = java.security.KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
            // This app uses the default master key only for this vault.
            keys.deleteEntry(MasterKey.DEFAULT_MASTER_KEY_ALIAS)
            check(context.deleteSharedPreferences(vault))
        }
        if (reset.isFailure) {
            storageError()
            return
        }
        ProviderIcons.clear()
        RemoteStateBus.update { RemoteUiState(lastRelayUrl = it.lastRelayUrl, authError = "請在 Mac 撤銷原配對並產生新碼。") }
    }

    private val prefs by lazy {
        val master = MasterKey.Builder(context)
            .setKeyScheme(MasterKey.KeyScheme.AES256_GCM)
            .build()
        EncryptedSharedPreferences.create(
            context,
            vault,
            master,
            EncryptedSharedPreferences.PrefKeyEncryptionScheme.AES256_SIV,
            EncryptedSharedPreferences.PrefValueEncryptionScheme.AES256_GCM,
        )
    }

    fun load(): PairedProfile? = try {
        readProfile()
    } catch (_: Exception) {
        storageError()
        null
    }

    private fun readProfile(): PairedProfile? {
        val relay = prefs.getString("relayUrl", null) ?: return null
        val pairId = prefs.getString("pairId", null) ?: return null
        val token = prefs.getString("phoneToken", null) ?: return null
        val priv = prefs.getString("phonePriv", null) ?: return null
        val macPub = prefs.getString("macPub", null) ?: return null
        val macName = prefs.getString("macName", "Mac") ?: "Mac"
        return PairedProfile(relay, pairId, token, priv, macPub, macName)
    }

    fun save(p: PairedProfile) = try {
        writeProfile(p)
    } catch (_: Exception) {
        storageError()
        throw PairError("安全儲存區寫入失敗，請解鎖或重設配對後重試。")
    }

    private fun writeProfile(p: PairedProfile) {
        val edit = prefs.edit()
        if (prefs.getString("pairId", null) != p.pairId) {
            ProviderIcons.clear()
            edit.putInt("reservedThrough", 0).putInt("lastReceived", 0).remove("quota").remove("icons")
        }
        check(edit
            .putString("relayUrl", p.relayUrl)
            .putString("pairId", p.pairId)
            .putString("phoneToken", p.phoneToken)
            .putString("phonePriv", p.phonePrivateKeyB64u)
            .putString("macPub", p.macPublicKeyB64u)
            .putString("macName", p.macName)
            .commit())
    }

    internal fun restoreIcons() {
        if (ProviderIcons.loaded) return
        val icons = runCatching {
            prefs.getString("icons", null)?.let { Json.decodeFromString<Map<String, String>>(it) }
        }.getOrNull()
        ProviderIcons.replace(icons.orEmpty())
    }

    internal fun saveIcons(pairId: String, icons: Map<String, String>): Boolean = runCatching {
        if (prefs.getString("pairId", null) != pairId) return@runCatching false
        val accepted = ProviderIcons.replace(icons) ?: return@runCatching false
        prefs.edit().putString("icons", accepted.takeIf { it.isNotEmpty() }?.let { Json.encodeToString(it) }).apply()
        true
    }.getOrDefault(false)

    internal fun quota(): RemoteQuotaSnapshot? {
        return runCatching {
            if (readProfile() == null) return null
            val raw = prefs.getString("quota", null) ?: return null
            Json.decodeFromString(RemoteQuotaSnapshot.serializer(), raw)
        }.getOrNull()
    }

    internal fun saveQuota(pairId: String, snapshot: RemoteQuotaSnapshot?) = runCatching {
        if (prefs.getString("pairId", null) != pairId) return@runCatching
        prefs.edit().putString("quota", snapshot?.let {
            Json.encodeToString(RemoteQuotaSnapshot.serializer(), it)
        }).apply()
    }

    internal fun sequences(pairId: String): EnvelopeSequence? = try {
        // Older installs did not save counters. Jump beyond old low sequence values once,
        // without changing the wire format or resetting the peer's replay filter.
        EnvelopeSequence(
            reservedThrough = prefs.getInt("reservedThrough", 1 shl 28),
            lastReceived = prefs.getInt("lastReceived", 0),
            reserve = { end ->
                prefs.getString("pairId", null) == pairId &&
                    prefs.edit().putInt("reservedThrough", end).commit()
            },
            received = { seq ->
                if (prefs.getString("pairId", null) == pairId) {
                    prefs.edit().putInt("lastReceived", seq).apply()
                }
            },
        )
    } catch (_: Exception) {
        storageError()
        null
    }

    fun clear(): Boolean {
        ProviderIcons.clear()
        return runCatching { prefs.edit().clear().commit() }.getOrDefault(false)
    }
}
