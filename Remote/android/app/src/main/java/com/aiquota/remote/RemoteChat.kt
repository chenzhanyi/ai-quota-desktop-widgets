package com.aiquota.remote

import java.util.UUID

/** Main-thread requests, with independent receipts for newest page, older page and send. */
object RemoteChat {
    const val PAGE = 30
    private const val REQUEST_TIMEOUT_MS = 14_000L
    // The Mac stops its CLI after ten minutes. Do not time out an acknowledged job like a page request.
    internal const val COMMAND_TIMEOUT_MS = 630_000L
    private const val OFFLINE = "無法連上 Mac，請確認連線後再試。"
    private const val READ_TIMEOUT = "Mac 沒有回應，請重新載入。"

    fun key(provider: String, id: String) = "$provider/$id"

    private fun newReq() = UUID.randomUUID().toString()
    private fun RemoteUiState.online() = socketConnected && macOnline
    private fun send(p: PhoneOutboundPayload) = RemoteStateBus.state.value.online() &&
        RemoteStateBus.onSendAction?.invoke(p) == true

    private fun updateChat(k: String, transform: (ChatState) -> ChatState) {
        RemoteStateBus.update { state ->
            val old = state.chats[k] ?: ChatState()
            val next = transform(old)
            if (next === old) state else state.copy(chats = state.chats + (k to next))
        }
    }

    fun requestSessions() {
        val req = newReq()
        RemoteStateBus.update {
            it.copy(sessionsReqId = req, sessionsLoading = true, sessionsError = null,
                sessionsRequestedAtMs = System.currentTimeMillis())
        }
        if (!send(PhoneOutboundPayload(kind = "sessions.list", reqId = req, limit = PAGE))) {
            RemoteStateBus.update {
                if (it.sessionsReqId != req) it
                else it.copy(sessionsReqId = null, sessionsLoading = false, sessionsError = OFFLINE)
            }
        }
    }

    fun openChat(provider: String, id: String, force: Boolean = false) {
        requestPage(provider, id, force = force, showLoading = true)
    }

    fun refresh(provider: String, id: String) {
        requestPage(provider, id)
    }

    fun refreshNewest(provider: String, id: String) {
        requestPage(provider, id, force = true)
    }

    fun loadOlder(provider: String, id: String) {
        requestPage(provider, id, older = true)
    }

    private fun requestPage(provider: String, id: String, older: Boolean = false,
                            force: Boolean = false, showLoading: Boolean = false) {
        val k = key(provider, id)
        expireRequests(provider, id)
        val cur = RemoteStateBus.state.value.chats[k] ?: ChatState()
        if (older && (!cur.hasMore || cur.olderReqId != null)) return
        if (!older && !force && cur.pageReqId != null) return
        val req = newReq()
        val payload = PhoneOutboundPayload(
            kind = "session.open", reqId = req, provider = provider, sessionId = id, limit = PAGE,
            before = if (older) cur.from else null,
            knownTotal = if (!older && !force && cur.loaded) cur.total else null,
        )
        val now = System.currentTimeMillis()
        updateChat(k) {
            if (older) it.copy(loadingOlder = true, olderReqId = req, olderRequestedAtMs = now, error = null)
            else it.copy(loading = !it.loaded || (showLoading && force), pageReqId = req,
                requestedAtMs = now, error = if (showLoading || !it.loaded) null else it.error)
        }
        if (!send(payload)) {
            updateChat(k) {
                if (it.pageReqId != req && it.olderReqId != req) it
                else it.finishRead(older).copy(error = OFFLINE)
            }
        }
    }

    /** True means the socket accepted the message. Delivery still needs a matching Mac receipt. */
    fun sendText(provider: String, id: String, text: String): Boolean {
        val clean = text.trim()
        val k = key(provider, id)
        val state = RemoteStateBus.state.value
        val cur = state.chats[k] ?: ChatState()
        if (!state.online() || !state.commandsEnabled || provider !in state.sendableProviders ||
            cur.sending || cur.running || clean.isEmpty() || clean.length > 4000) return false
        val session = state.sessions.firstOrNull { it.provider == provider && it.id == id }
        if (session?.readOnly == true || (!cur.loaded && session?.running == true)) return false

        val req = newReq()
        val now = System.currentTimeMillis()
        updateChat(k) {
            it.copy(sending = true, queued = false, sendError = null, pendingText = clean, pendingBaseTotal = it.total,
                sendReqId = req, sendRequestedAtMs = now)
        }
        if (send(PhoneOutboundPayload(kind = "session.send", reqId = req, provider = provider, sessionId = id, text = clean))) {
            return true
        }
        updateChat(k) {
            if (it.sendReqId != req) it
            else it.copy(sending = false, sendReqId = null, sendError = "訊息未送出，請確認連線後再試。")
        }
        return false
    }

    private fun ChatState.finishRead(older: Boolean): ChatState =
        if (older) copy(loadingOlder = false, olderReqId = null, olderRequestedAtMs = 0L)
        else copy(loading = false, pageReqId = null, requestedAtMs = 0L)

    fun onDisconnected(chat: ChatState): ChatState =
        chat.finishRead(true).finishRead(false).copy(error = if (!chat.loaded) OFFLINE else chat.error)

    fun expireRequests(provider: String, id: String, nowMs: Long = System.currentTimeMillis()) {
        updateChat(key(provider, id)) { old ->
            var chat = old
            if (chat.pageReqId != null && nowMs - chat.requestedAtMs >= REQUEST_TIMEOUT_MS) {
                chat = chat.finishRead(false).copy(error = READ_TIMEOUT)
            }
            if (chat.olderReqId != null && nowMs - chat.olderRequestedAtMs >= REQUEST_TIMEOUT_MS) {
                chat = chat.finishRead(true).copy(error = READ_TIMEOUT)
            }
            val timeout = if (chat.running) COMMAND_TIMEOUT_MS else REQUEST_TIMEOUT_MS
            if (chat.sending && nowMs - chat.sendRequestedAtMs >= timeout) {
                // A late completion can still confirm this exact request. Never enqueue a retry.
                chat = chat.copy(sending = false, running = false, sendError = "未收到傳送結果，請先確認對話內容再決定是否重送。")
            }
            chat
        }
    }

    fun reduceMessages(old: ChatState, p: MacInboundPayload): ChatState {
        val req = p.reqId ?: return old
        val older = req == old.olderReqId
        if (!older && req != old.pageReqId) return old
        val base = old.finishRead(older)
        if (!p.error.isNullOrBlank()) return base.copy(error = p.error)

        val page = p.items.orEmpty().distinctBy { it.i }.sortedBy { it.i }
        if (older) {
            // An older page may arrive after a refresh. Only prepend contiguous history.
            // Its total, title and running flag describe an outdated snapshot.
            val prefix = page.takeWhile { it.i < old.from }
            if (prefix.isEmpty() || prefix.last().i != old.from - 1) return base
            return base.copy(items = prefix + old.items, from = prefix.first().i)
        }

        val title = p.title?.takeIf { it.isNotBlank() } ?: old.title
        val running = p.running ?: old.running
        val total = p.total ?: old.total
        val replace = !old.loaded || total < old.total || total == 0 ||
            (page.isNotEmpty() && page.first().i > old.total)
        val merged = when {
            p.unchanged == true -> old.items
            replace -> page
            page.isEmpty() -> old.items
            else -> old.items.takeWhile { it.i < page.first().i } + page
        }
        val landed = old.pendingText != null && page.any {
            it.role == "user" && it.i >= old.pendingBaseTotal && it.text.trim() == old.pendingText
        }
        val pending = if (landed) null else old.pendingText
        val settled = !running && pending == null && (old.running || landed)
        return (if (replace) base.finishRead(true) else base).copy(
            title = title, items = merged, from = merged.firstOrNull()?.i ?: 0, total = total,
            loaded = true, running = running, error = null, pendingText = pending,
            queued = old.queued && !landed,
            sending = old.sending && !settled,
            sendError = if (landed) null else old.sendError,
        )
    }

    fun reduceSendResult(old: ChatState, p: MacInboundPayload): ChatState {
        if (p.reqId == null || p.reqId != old.sendReqId) return old
        if (p.state == "started") {
            // A poll queued before the Mac launched the command may still report an idle session.
            return if (old.sending) old.finishRead(false).copy(running = true, sendError = null) else old
        }
        val finished = old.copy(sending = false, running = false, sendReqId = null, sendRequestedAtMs = 0L)
        return when (p.state) {
            "done" -> {
                // A queue receipt confirms acceptance only. Keep the bubble until
                // the original thread shows the user message, without a typing indicator.
                val queued = p.queued == true && old.pendingText != null
                finished.copy(queued = queued, pendingText = old.pendingText.takeIf { queued }, sendError = null)
            }
            "failed" -> finished.copy(sendError = when {
                p.error.isNullOrBlank() -> "指令執行失敗"
                p.provider == "codex" && "thread/resume" in p.error -> when {
                    "active writer" in p.error -> "Codex 正在使用這段對話。請在 Mac 查看原對話，或更新 AI 額度後再試。"
                    "not found" in p.error || "no rollout" in p.error -> "找不到這段 Codex 對話，請重新整理對話清單。"
                    else -> "無法接續 Codex 對話，請在 Mac 開啟原對話查看。"
                }
                p.provider == "codex" && "WARN" in p.error && "interface.icon_" in p.error ->
                    "Codex 執行失敗。請先在 Mac 檢查對話，避免重複傳送。"
                else -> p.error
            })
            "disabled" -> finished.copy(sendError = "Mac 端尚未開啟「允許手機傳送文字指令」")
            "busy" -> finished.copy(sendError = "這個對話已有指令正在執行，請稍候")
            else -> old
        }
    }
}
