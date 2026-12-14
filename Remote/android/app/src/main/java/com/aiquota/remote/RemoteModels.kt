package com.aiquota.remote

import android.content.Context
import androidx.security.crypto.EncryptedSharedPreferences
import androidx.security.crypto.MasterKey
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.Serializable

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
    val macName: String? = null,
    val macLocked: Boolean? = null,
    val allowLockedReplies: Boolean? = null,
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
    val error: String? = null,
    val commandsEnabled: Boolean? = null,
    val providers: List<ChatProviderCap>? = null,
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
    val sendError: String? = null,
    val error: String? = null,
    val requestedAtMs: Long = 0L,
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
)

data class RemoteUiState(
    val profile: PairedProfile? = null,
    val lastRelayUrl: String = "",
    val socketConnected: Boolean = false,
    val macOnline: Boolean = false,
    val macLocked: Boolean = false,
    val allowLockedReplies: Boolean = false,
    val tasks: List<RemoteTask> = emptyList(),
    val statusNote: String = "",
    val authError: String? = null,
    // ---- remote chat ----
    val commandsEnabled: Boolean = false,
    val sendableProviders: Set<String> = emptySet(),
    val sessions: List<RemoteSessionInfo> = emptyList(),
    val sessionsLoading: Boolean = false,
    val sessionsLoaded: Boolean = false,
    val sessionsError: String? = null,
    val sessionsRequestedAtMs: Long = 0L,
    val chats: Map<String, ChatState> = emptyMap(),
)

object RemoteStateBus {
    private val _state = MutableStateFlow(RemoteUiState())
    val state: StateFlow<RemoteUiState> = _state.asStateFlow()

    var onSendAction: ((PhoneOutboundPayload) -> Unit)? = null
    var onDisconnectAndUnpair: (() -> Unit)? = null

    fun update(transform: (RemoteUiState) -> RemoteUiState) {
        _state.value = transform(_state.value)
    }
}

class PairStore(context: Context) {
    private val prefs by lazy {
        val master = MasterKey.Builder(context)
            .setKeyScheme(MasterKey.KeyScheme.AES256_GCM)
            .build()
        EncryptedSharedPreferences.create(
            context,
            "aiquota_remote_vault",
            master,
            EncryptedSharedPreferences.PrefKeyEncryptionScheme.AES256_SIV,
            EncryptedSharedPreferences.PrefValueEncryptionScheme.AES256_GCM,
        )
    }

    fun load(): PairedProfile? {
        val relay = prefs.getString("relayUrl", null) ?: return null
        val pairId = prefs.getString("pairId", null) ?: return null
        val token = prefs.getString("phoneToken", null) ?: return null
        val priv = prefs.getString("phonePriv", null) ?: return null
        val macPub = prefs.getString("macPub", null) ?: return null
        val macName = prefs.getString("macName", "Mac") ?: "Mac"
        return PairedProfile(relay, pairId, token, priv, macPub, macName)
    }

    fun save(p: PairedProfile) {
        prefs.edit()
            .putString("relayUrl", p.relayUrl)
            .putString("pairId", p.pairId)
            .putString("phoneToken", p.phoneToken)
            .putString("phonePriv", p.phonePrivateKeyB64u)
            .putString("macPub", p.macPublicKeyB64u)
            .putString("macName", p.macName)
            .apply()
    }

    fun clear() {
        prefs.edit().clear().apply()
    }
}
