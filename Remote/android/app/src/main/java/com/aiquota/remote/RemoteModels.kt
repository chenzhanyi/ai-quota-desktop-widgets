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
data class MacInboundPayload(
    val kind: String,
    val macName: String? = null,
    val macLocked: Boolean? = null,
    val allowLockedReplies: Boolean? = null,
    val pending: List<RemoteTask>? = null,
    val task: RemoteTask? = null,
    val taskId: String? = null,
    val state: String? = null,
)

@Serializable
data class PhoneOutboundPayload(
    val kind: String, // sync | submit | decline | dismiss
    val taskId: String? = null,
    val answers: List<RemoteAnswer>? = null,
)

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
