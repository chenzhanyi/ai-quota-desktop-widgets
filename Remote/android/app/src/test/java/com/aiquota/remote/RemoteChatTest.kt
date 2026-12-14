package com.aiquota.remote

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class RemoteChatTest {
    @Test
    fun reduceMessagesInitialAndLoadOlderAndUnchanged() {
        val first = RemoteChat.reduceMessages(
            ChatState(loading = true),
            MacInboundPayload(
                kind = "messages",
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
            first.copy(loadingOlder = true),
            MacInboundPayload(
                kind = "messages",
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
            older,
            MacInboundPayload(
                kind = "messages",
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
        val started = RemoteChat.reduceSendResult(ChatState(), MacInboundPayload(kind = "sendResult", state = "started"))
        assertTrue(started.sending)
        assertTrue(started.running)
        assertNull(started.sendError)

        val disabled = RemoteChat.reduceSendResult(started, MacInboundPayload(kind = "sendResult", state = "disabled"))
        assertFalse(disabled.sending)
        assertTrue(disabled.sendError!!.contains("允許手機傳送文字指令"))

        val done = RemoteChat.reduceSendResult(started, MacInboundPayload(kind = "sendResult", state = "done"))
        assertFalse(done.sending)
        assertFalse(done.running)
        assertNull(done.sendError)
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
