package com.aiquota.remote

import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.After
import org.junit.Test

class RemoteChatTest {
    private val k = RemoteChat.key("codex", "thread")
    private val sent = mutableListOf<PhoneOutboundPayload>()
    private val chat get() = RemoteStateBus.state.value.chats.getValue(k)

    private fun connect(initial: ChatState = ChatState(), accepted: Boolean = true) {
        RemoteStateBus.update {
            RemoteUiState(socketConnected = true, macOnline = true, commandsEnabled = true,
                sendableProviders = setOf("codex"), chats = mapOf(k to initial))
        }
        RemoteStateBus.onSendAction = { sent.add(it); accepted }
    }

    @After
    fun reset() {
        RemoteStateBus.onSendAction = null
        RemoteStateBus.update { RemoteUiState() }
    }

    @Test
    fun reduceMessagesInitialAndLoadOlderAndUnchanged() {
        val first = RemoteChat.reduceMessages(
            ChatState(loading = true, pageReqId = "newest"),
            MacInboundPayload(
                kind = "messages",
                reqId = "newest",
                provider = "antigravity",
                sessionId = "s1",
                title = "測試對話",
                items = listOf(
                    ChatItem(i = 2, role = "user", text = "hi"),
                    ChatItem(i = 3, role = "assistant", text = "hello"),
                ),
                from = 2,
                total = 4,
                hasMore = true,
                running = false,
            ),
        )
        assertTrue(first.loaded)
        assertFalse(first.loading)
        assertEquals(2, first.from)
        assertEquals(4, first.total)
        assertTrue(first.hasMore)
        assertEquals(listOf(2, 3), first.items.map { it.i })

        val older = RemoteChat.reduceMessages(
            first.copy(loadingOlder = true, olderReqId = "older"),
            MacInboundPayload(
                kind = "messages",
                reqId = "older",
                provider = "antigravity",
                sessionId = "s1",
                items = listOf(
                    ChatItem(i = 0, role = "user", text = "first"),
                    ChatItem(i = 1, role = "assistant", text = "second"),
                ),
                from = 0,
                total = 4,
                hasMore = false,
            ),
        )
        assertFalse(older.loadingOlder)
        assertEquals(0, older.from)
        assertFalse(older.hasMore)
        assertEquals(listOf(0, 1, 2, 3), older.items.map { it.i })

        val poll = RemoteChat.reduceMessages(
            older.copy(pageReqId = "poll"),
            MacInboundPayload(
                kind = "messages",
                reqId = "poll",
                provider = "antigravity",
                sessionId = "s1",
                total = 4,
                unchanged = true,
                running = true,
            ),
        )
        assertEquals(4, poll.items.size)
        assertTrue(poll.running)
        assertNull(poll.error)
    }

    @Test
    fun reduceSendResultStates() {
        val request = ChatState(sending = true, sendReqId = "send", pendingText = "hello")
        fun result(state: String) = MacInboundPayload(kind = "sendResult", reqId = "send", state = state)
        val started = RemoteChat.reduceSendResult(request.copy(pageReqId = "pre-send"), result("started"))
        assertTrue(started.sending)
        assertTrue(started.running)
        assertNull(started.sendError)
        val stale = MacInboundPayload("messages", reqId = "pre-send", running = false, unchanged = true)
        assertEquals(started, RemoteChat.reduceMessages(started, stale))

        val disabled = RemoteChat.reduceSendResult(request, result("disabled"))
        assertFalse(disabled.sending)
        assertTrue(disabled.sendError!!.contains("允許手機傳送文字指令"))
        assertEquals("hello", disabled.pendingText)

        val done = RemoteChat.reduceSendResult(started, result("done"))
        assertFalse(done.sending)
        assertFalse(done.running)
        assertNull(done.sendError)
        assertNull(done.pendingText)
        assertEquals(done, RemoteChat.reduceSendResult(done, result("started")))
        for (state in listOf("busy", "failed")) {
            val failed = RemoteChat.reduceSendResult(request, result(state))
            assertFalse(failed.sending)
            assertEquals("hello", failed.pendingText)
            assertFalse(failed.sendError.isNullOrBlank())
        }
    }

    @Test
    fun requestsOwnTheirReceiptsAndNeverSpinOnRejectedQueue() {
        connect()
        RemoteChat.requestSessions()
        assertEquals(sent.single().reqId, RemoteStateBus.state.value.sessionsReqId)
        assertTrue(RemoteStateBus.state.value.sessionsLoading)
        connect(ChatState(from = 3, loaded = true), accepted = false)
        RemoteChat.requestSessions()
        assertFalse(RemoteStateBus.state.value.sessionsLoading)
        assertNull(RemoteStateBus.state.value.sessionsReqId)
        assertFalse(RemoteStateBus.state.value.sessionsError.isNullOrBlank())
        RemoteChat.openChat("codex", "thread", force = true)
        RemoteChat.loadOlder("codex", "thread")
        assertFalse(chat.loading || chat.loadingOlder)
        assertNull(chat.pageReqId)
        assertNull(chat.olderReqId)
        assertFalse(chat.error.isNullOrBlank())
        assertFalse(RemoteChat.sendText("codex", "thread", "保留草稿"))
        assertFalse(chat.sending)
        assertEquals("保留草稿", chat.pendingText)
        assertFalse(chat.sendError.isNullOrBlank())
    }

    @Test
    fun duplicateOpenAndLateOrUnmatchedPages() {
        connect()
        RemoteChat.openChat("codex", "thread")
        RemoteChat.openChat("codex", "thread")
        val initial = sent.single().reqId!!
        assertNull(sent.single().knownTotal)
        RemoteChat.openChat("codex", "thread", force = true)
        val fresh = sent.last().reqId!!
        assertTrue(initial != fresh)
        val response = MacInboundPayload(kind = "messages", reqId = fresh, items = listOf(ChatItem(0, text = "new")), total = 1)
        assertEquals(chat, RemoteChat.reduceMessages(chat, response.copy(reqId = null)))
        assertEquals(chat, RemoteChat.reduceMessages(chat, response.copy(reqId = initial)))
        val loaded = RemoteChat.reduceMessages(chat, response)
        assertFalse(loaded.loading)
        assertEquals(loaded, RemoteChat.reduceMessages(loaded, response.copy(reqId = initial, total = 0)))
        connect(loaded)
        RemoteChat.openChat("codex", "thread")
        assertEquals(1, sent.last().knownTotal)
        assertFalse(chat.loading)
        RemoteChat.refreshNewest("codex", "thread")
        assertNull(sent.last().knownTotal)
    }

    @Test
    fun olderAndNewestResponsesMergeInEitherOrderAndResetsDropStalePages() {
        val old = ChatState(loaded = true, items = listOf(ChatItem(2), ChatItem(3)), from = 2, total = 4,
            loadingOlder = true, pageReqId = "poll", olderReqId = "before")
        val older = MacInboundPayload("messages", reqId = "before", items = listOf(ChatItem(1), ChatItem(0)),
            total = 4, title = "old", running = false)
        val newer = MacInboundPayload("messages", reqId = "poll", items = listOf(ChatItem(3), ChatItem(4)),
            total = 5, title = "new", running = true)
        val fresh = RemoteChat.reduceMessages(old, newer)
        assertTrue(fresh.loadingOlder)
        assertTrue(RemoteChat.reduceMessages(old, newer.copy(items = emptyList(), unchanged = true, total = 4)).loadingOlder)
        val merged = RemoteChat.reduceMessages(fresh, older)
        assertEquals(merged, RemoteChat.reduceMessages(RemoteChat.reduceMessages(old, older), newer))
        assertEquals((0..4).toList(), merged.items.map { it.i })
        assertEquals("new", merged.title)
        assertTrue(merged.running)
        assertEquals(5, merged.total)
        val reset = RemoteChat.reduceMessages(old, newer.copy(total = 1, items = listOf(ChatItem(0, text = "replacement"))))
        assertFalse(reset.hasMore || reset.loadingOlder)
        assertEquals(listOf("replacement"), reset.items.map { it.text })
        assertEquals(reset, RemoteChat.reduceMessages(reset, older))
        val gap = RemoteChat.reduceMessages(old, newer.copy(total = 11, items = listOf(ChatItem(10))))
        assertEquals(listOf(10), gap.items.map { it.i })
        assertEquals(10, gap.from)
    }

    @Test
    fun noWritesWhileOfflineDisabledUnsupportedOrBusy() {
        connect()
        RemoteStateBus.update { it.copy(macOnline = false) }
        assertFalse(RemoteChat.sendText("codex", "thread", "offline"))
        RemoteStateBus.update { it.copy(macOnline = true, commandsEnabled = false) }
        assertFalse(RemoteChat.sendText("codex", "thread", "disabled"))
        connect(ChatState(running = true))
        assertFalse(RemoteChat.sendText("codex", "thread", "busy"))
        assertFalse(RemoteChat.sendText("claude", "thread", "unsupported"))
        connect()
        RemoteStateBus.update { it.copy(sessions = listOf(RemoteSessionInfo("codex", "thread", running = true))) }
        assertFalse(RemoteChat.sendText("codex", "thread", "busy before first page"))
        connect()
        assertFalse(RemoteChat.sendText("codex", "thread", "   "))
        assertFalse(RemoteChat.sendText("codex", "thread", "x".repeat(4001)))
        assertTrue(sent.isEmpty())
        assertTrue(RemoteChat.sendText("codex", "thread", " first "))
        assertFalse(RemoteChat.sendText("codex", "thread", "second"))
        assertEquals("first", sent.single().text)
        assertEquals(sent.single().reqId, chat.sendReqId)
        assertEquals("first", chat.pendingText)
    }

    @Test
    fun readOnlyIsPerSessionAndDefaultsToWritableForOlderMacs() {
        val sessions = Json.decodeFromString<MacInboundPayload>(
            """{"kind":"sessions","sessions":[
                {"provider":"antigravity","id":"desktop","readOnly":true},
                {"provider":"antigravity","id":"cli"},
                {"provider":"codex","id":"desktop","readOnly":false}
            ]}"""
        ).sessions!!
        connect()
        val desktop = RemoteChat.key("antigravity", "desktop")
        RemoteStateBus.update { it.copy(sessions = sessions, sendableProviders = setOf("antigravity", "codex"),
            chats = mapOf(desktop to ChatState(loaded = true))) }
        assertFalse(RemoteChat.sendText("antigravity", "desktop", "blocked"))
        assertTrue(sent.isEmpty())
        assertFalse(RemoteStateBus.state.value.chats.getValue(desktop).sending)
        assertTrue(RemoteChat.sendText("antigravity", "cli", "send"))
        assertTrue(RemoteChat.sendText("codex", "desktop", "send"))
    }

    @Test
    fun silentRefreshIsLimitedToUpdatedQuestionsForTheSameTask() {
        val old = RemoteTask("one", "grok", kind = "ask", questions = listOf(RemoteQuestion("q", question = "A")))
        val changed = old.copy(questions = listOf(RemoteQuestion("q", question = "B")))
        assertTrue(changed.hasUpdatedQuestions(old))
        assertFalse(changed.hasUpdatedQuestions(null))
        assertFalse(changed.hasUpdatedQuestions(changed))
        assertFalse(changed.hasUpdatedQuestions(old.copy(id = "other")))
        assertFalse(changed.copy(kind = "done").hasUpdatedQuestions(old))
        assertFalse(changed.copy(kind = "approval").hasUpdatedQuestions(old))
    }

    @Test
    fun onlyNewMatchingUserTextConfirmsPendingMessage() {
        connect(ChatState(total = 2, loaded = true))
        assertTrue(RemoteChat.sendText("codex", "thread", "hello"))
        RemoteChat.refresh("codex", "thread")
        val page = MacInboundPayload("messages", reqId = chat.pageReqId, total = 3,
            items = listOf(ChatItem(1, "user", "hello"), ChatItem(2, "assistant", "hello")))
        assertEquals("hello", RemoteChat.reduceMessages(chat, page).pendingText)
        val confirmed = RemoteChat.reduceMessages(chat, page.copy(items = listOf(ChatItem(2, "user", "hello"))))
        assertNull(confirmed.pendingText)
        assertFalse(confirmed.sending)
    }

    @Test
    fun disconnectedReadsRestartAndPendingSendTimeoutNeverReplays() {
        connect(ChatState(from = 1, total = 2, loaded = true, items = listOf(ChatItem(1))))
        RemoteChat.refresh("codex", "thread")
        RemoteChat.loadOlder("codex", "thread")
        val offline = RemoteChat.onDisconnected(chat)
        assertNull(offline.pageReqId)
        assertNull(offline.olderReqId)
        assertFalse(offline.loadingOlder)
        assertEquals(chat.items, offline.items)
        assertTrue(RemoteChat.sendText("codex", "thread", "first"))
        val firstId = chat.sendReqId!!
        RemoteChat.expireRequests("codex", "thread", chat.sendRequestedAtMs + 15_000L)
        assertNull(chat.pageReqId)
        assertNull(chat.olderReqId)
        assertFalse(chat.sending || chat.loadingOlder)
        assertFalse(chat.sendError.isNullOrBlank())
        assertEquals("first", chat.pendingText)
        assertEquals(1, sent.count { it.kind == "session.send" })
        assertTrue(RemoteChat.sendText("codex", "thread", "second"))
        val stale = MacInboundPayload("sendResult", reqId = firstId, state = "done")
        assertEquals(chat, RemoteChat.reduceSendResult(chat, stale))
        connect(RemoteChat.reduceSendResult(chat, stale.copy(reqId = chat.sendReqId, state = "started")))
        RemoteChat.expireRequests("codex", "thread", chat.sendRequestedAtMs + 15_000L)
        assertTrue(chat.sending)
        RemoteChat.expireRequests("codex", "thread", chat.sendRequestedAtMs + 640_000L)
        assertFalse(chat.sending || chat.running)
        assertEquals("second", chat.pendingText)
        assertEquals(2, sent.count { it.kind == "session.send" })
    }

    @Test
    fun queuedReceiptIsNotATurnOrAnInvitationToRetry() {
        val pending = ChatState(loaded = true, running = true, sending = true, sendReqId = "x",
            pendingText = "推送", total = 2, pendingBaseTotal = 2)
        val result = Json.decodeFromString<MacInboundPayload>(
            """{"kind":"sendResult","provider":"codex","state":"done","reqId":"x","queued":true}"""
        )
        val queued = RemoteChat.reduceSendResult(pending, result)
        assertFalse(queued.running || queued.sending)
        assertTrue(queued.queued)
        assertNull(queued.sendError)
        assertNull(queued.sendReqId)
        assertEquals("推送", queued.pendingText)
        val page = MacInboundPayload("messages", reqId = "p", items = listOf(ChatItem(1, "user", "推送")))
        val waiting = RemoteChat.reduceMessages(queued.copy(pageReqId = "p"), page)
        assertTrue(waiting.queued)
        val landed = RemoteChat.reduceMessages(waiting.copy(pageReqId = "p"),
            page.copy(total = 3, items = listOf(ChatItem(2, "user", "推送"))))
        assertFalse(landed.queued)
        assertNull(landed.pendingText)
        assertFalse(RemoteChat.reduceSendResult(pending.copy(pendingText = null), result).queued)
        assertTrue(sent.isEmpty())
    }

    @Test
    fun legacyCodexResumeErrorsAreShortAndPreserveTheUnsentDraft() {
        val old = ChatState(sending = true, sendReqId = "s", pendingText = "推送")
        val result = MacInboundPayload("sendResult", provider = "codex", reqId = "s", state = "failed",
            error = "Error: thread/resume: thread/resume failed: thread PRIVATE already has an active writer (code -32600)")
        val failed = RemoteChat.reduceSendResult(old, result)
        assertEquals("推送", failed.pendingText)
        assertTrue(failed.sendError!!.contains("Codex"))
        assertFalse(failed.sendError.contains("PRIVATE"))
        assertFalse(failed.running || failed.sending || failed.queued)
        assertTrue(sent.isEmpty())
    }

    @Test
    fun refreshingTasksRequestsASnapshotOnlyWhileOnline() {
        RemoteStateBus.syncTasks()
        connect()
        RemoteStateBus.syncTasks()
        RemoteStateBus.update { it.copy(macOnline = false) }
        RemoteStateBus.syncTasks()
        assertEquals(listOf("sync"), sent.map { it.kind })
    }

    @Test
    fun legacyCodexIconWarningsDoNotFillTheComposerOrDiscardTheDraft() {
        val old = ChatState(sending = true, sendReqId = "send", pendingText = "測試")
        val result = MacInboundPayload("sendResult", reqId = "send", provider = "codex", state = "failed",
            error = "WARN codex__skills::interface: ignoring interface.icon_small: icon path with '..' ".repeat(4))
        val failed = RemoteChat.reduceSendResult(old, result)
        assertEquals("測試", failed.pendingText)
        assertFalse(failed.sending)
        assertTrue(failed.sendError!!.startsWith("Codex 執行失敗"))
        assertFalse(failed.sendError.contains("WARN"))
        assertEquals("請重新登入", RemoteChat.reduceSendResult(old, result.copy(error = "請重新登入")).sendError)
    }

    @Test
    fun repeatedClaudeIdsUseOneListKeyAcrossProjectsAndStatusGroups() {
        val latest = RemoteSessionInfo("claude", "same", "最新", "A", updatedAt = 20.0)
        val older = latest.copy(title = "舊紀錄", workspace = "B", updatedAt = 10.0, running = true)
        val codex = latest.copy(provider = "codex")
        val sessions = listOf(latest, codex, older, latest)
        assertEquals(listOf(latest, codex), visibleSessions(sessions, "", null))
        assertEquals(listOf(latest), visibleSessions(sessions, "", "claude"))
        assertTrue(visibleSessions(sessions, "舊紀錄", "claude").isEmpty())
    }

    @Test
    fun sessionsMatchAllTermsAcrossTitleWorkspaceAndPlatform() {
        val c = RemoteSessionInfo("codex", "1", "驗收手冊", "Capsule", updatedAt = 90.0)
        val a = RemoteSessionInfo("antigravity", "2", "驗收結果", "Capsule", updatedAt = 10.0, running = true)
        val b = RemoteSessionInfo("codex", "3", "待辦清單", "Other", updatedAt = 95.0)
        val sessions = listOf(c, a, b)
        assertEquals(listOf(a, b, c), visibleSessions(sessions, "", null))
        assertEquals(listOf(a, c), visibleSessions(sessions, "  驗收  capsule ", null))
        assertEquals(listOf(c), visibleSessions(sessions, "驗收 CODEX", null))
        assertEquals(listOf(c), visibleSessions(sessions, "capsule", "codex"))
        assertEquals(listOf(a), visibleSessions(sessions, "反重力", null))
        assertTrue(visibleSessions(sessions, "Other", "antigravity").isEmpty())
    }

    @Test
    fun relativeTimeCountsWholeMinutes() {
        val now = 10_000_000L
        assertEquals("剛剛", relativeTime(9_941.0, now))
        assertEquals("1 分鐘前", relativeTime(9_940.0, now))
        assertEquals("1 分鐘前", relativeTime(9_881.0, now))
        assertEquals("2 分鐘前", relativeTime(9_880.0, now))
        assertEquals("59 分鐘前", relativeTime(6_401.0, now))
        assertEquals("1 小時前", relativeTime(6_400.0, now))
    }

    @Test
    fun parseBlocksSplitsCodeAndParagraphs() {
        val src = "Hello **world**\n```kotlin\nval x = 1\n```\nAfter"
        val blocks = parseBlocks(src)
        assertEquals(3, blocks.size)
        assertTrue(blocks[0] is MdBlock.Para)
        assertTrue(blocks[1] is MdBlock.Code)
        assertEquals("val x = 1", (blocks[1] as MdBlock.Code).code)
        assertTrue(blocks[2] is MdBlock.Para)
    }
}
