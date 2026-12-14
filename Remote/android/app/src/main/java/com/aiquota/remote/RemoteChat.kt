package com.aiquota.remote

import java.util.UUID

/**
 * Phone-side helpers for the remote chat feature (see Remote/PROTOCOL-chat.md).
 * Requests go out through [RemoteStateBus.onSendAction] (E2EE envelope); replies are folded into
 * [RemoteUiState] by the reducers below, which are pure so they can be unit tested.
 */
object RemoteChat {
    const val PAGE = 30

    fun key(provider: String, id: String) = "$provider/$id"

    private fun newReq() = UUID.randomUUID().toString().take(8)
    private fun send(p: PhoneOutboundPayload) { RemoteStateBus.onSendAction?.invoke(p) }

    fun requestSessions() {
        RemoteStateBus.update {
            it.copy(sessionsLoading = true, sessionsError = null, sessionsRequestedAtMs = System.currentTimeMillis())
        }
        send(PhoneOutboundPayload(kind = "sessions.list", reqId = newReq(), limit = PAGE))
    }

    /** First open (or forced reload): shows the skeleton and asks for the newest page. */
    fun openChat(provider: String, id: String, force: Boolean = false) {
        val k = key(provider, id)
        val old = RemoteStateBus.state.value.chats[k]
        if (old?.loaded == true && !force) {
            refresh(provider, id)
            return
        }
        RemoteStateBus.update {
            val base = it.chats[k] ?: ChatState()
            it.copy(chats = it.chats + (k to base.copy(loading = true, error = null, requestedAtMs = System.currentTimeMillis())))
        }
        send(PhoneOutboundPayload(kind = "session.open", reqId = newReq(), provider = provider, sessionId = id, limit = PAGE))
    }

    /** Silent poll: Mac answers `unchanged` when nothing new was written. */
    fun refresh(provider: String, id: String) {
        val total = RemoteStateBus.state.value.chats[key(provider, id)]?.total ?: 0
        send(PhoneOutboundPayload(kind = "session.open", reqId = newReq(), provider = provider, sessionId = id, limit = PAGE, knownTotal = total))
    }

    fun refreshNewest(provider: String, id: String) {
        send(PhoneOutboundPayload(kind = "session.open", reqId = newReq(), provider = provider, sessionId = id, limit = PAGE))
    }

    fun loadOlder(provider: String, id: String) {
        val k = key(provider, id)
        val st = RemoteStateBus.state.value.chats[k] ?: return
        if (!st.hasMore || st.loadingOlder) return
        RemoteStateBus.update {
            val cur = it.chats[k] ?: return@update it
            it.copy(chats = it.chats + (k to cur.copy(loadingOlder = true)))
        }
        send(PhoneOutboundPayload(kind = "session.open", reqId = newReq(), provider = provider, sessionId = id, before = st.from, limit = PAGE))
    }

    fun sendText(provider: String, id: String, text: String) {
        val clean = text.trim().take(4000)
        if (clean.isEmpty()) return
        val k = key(provider, id)
        RemoteStateBus.update {
            val cur = it.chats[k] ?: ChatState()
            it.copy(chats = it.chats + (k to cur.copy(sending = true, sendError = null)))
        }
        send(PhoneOutboundPayload(kind = "session.send", reqId = newReq(), provider = provider, sessionId = id, text = clean))
    }

    // ---------------------------------------------------------------- reducers

    fun reduceMessages(old: ChatState, p: MacInboundPayload): ChatState {
        val total = p.total ?: old.total
        val running = p.running ?: old.running
        val title = p.title?.takeIf { it.isNotBlank() } ?: old.title
        if (!p.error.isNullOrBlank()) {
            return old.copy(loading = false, loadingOlder = false, error = p.error, running = running, title = title)
        }
        if (p.unchanged == true) {
            return old.copy(loading = false, loadingOlder = false, running = running, title = title, loaded = true, error = null)
        }
        val page = p.items.orEmpty()
        val pageFrom = p.from ?: page.firstOrNull()?.i ?: old.from
        val replace = !old.loaded || old.items.isEmpty() || total < old.total ||
            pageFrom > (old.items.last().i + 1)
        val merged: List<ChatItem> = if (replace) {
            page.sortedBy { it.i }
        } else {
            val byIndex = LinkedHashMap<Int, ChatItem>()
            old.items.forEach { byIndex[it.i] = it }
            page.forEach { byIndex[it.i] = it }
            byIndex.values.sortedBy { it.i }
        }
        return old.copy(
            title = title,
            items = merged,
            from = merged.firstOrNull()?.i ?: 0,
            total = total,
            loaded = true,
            loading = false,
            loadingOlder = false,
            running = running,
            error = null,
        )
    }

    fun reduceSendResult(old: ChatState, p: MacInboundPayload): ChatState = when (p.state) {
        "started" -> old.copy(sending = true, running = true, sendError = null)
        "done" -> old.copy(sending = false, running = false, sendError = null)
        "failed" -> old.copy(sending = false, running = false, sendError = p.error?.takeIf { it.isNotBlank() } ?: "指令執行失敗")
        "disabled" -> old.copy(sending = false, sendError = "Mac 端尚未開啟「允許手機傳送文字指令」")
        "busy" -> old.copy(sending = false, sendError = "這個對話已有指令正在執行，請稍候")
        else -> old
    }
}
