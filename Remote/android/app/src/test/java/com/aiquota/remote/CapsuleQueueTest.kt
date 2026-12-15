package com.aiquota.remote

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class CapsuleQueueTest {
    private val queue = CapsuleQueue()
    private val ask = RemoteTask("question", "codex", kind = "ask")
    private val approval = RemoteTask("permission", "claude", kind = "approval")
    private val done = RemoteTask("finished", "antigravity", kind = "done")

    @Test fun pendingWinsOverCompletionAndRunningWithoutReplayingSuppressedCompletion() {
        queue.start("job", "codex", 10_000)
        queue.sync(listOf(done, ask), done, 100)
        assertEquals(ask.id, queue.current(100)?.id)
        queue.sync(listOf(done), null, 200)
        assertEquals("job", queue.current(200)?.id)
    }

    @Test fun delayedFoldTargetsTheOriginalTaskEvenWhenAnotherTaskMovesToFront() {
        queue.sync(listOf(ask), null, 0)
        val original = requireNotNull(queue.current(0))
        queue.sync(listOf(approval, ask, approval), null, 1)
        queue.fold(original)
        assertEquals(CapsuleItem(approval.id, "claude", "approval", count = 2), queue.current(1))
        queue.sync(listOf(ask, approval), null, 2)
        assertEquals(approval.id, queue.current(2)?.id)
        queue.sync(listOf(ask), null, 3)
        assertNull(queue.current(3))
        queue.sync(emptyList(), null, 4)
        queue.sync(listOf(ask), null, 5)
        assertEquals(ask.id, queue.current(5)?.id)
    }

    @Test fun expiredQuestionsStopCountingAndRevealTheNextTaskAtTheDeadline() {
        queue.sync(listOf(ask.copy(expires = 1.5), approval.copy(expires = 2.0)), null, 0)
        assertEquals(2, queue.current(1_499)?.count)
        assertEquals(CapsuleItem(approval.id, "claude", "approval", until = 2_000), queue.current(1_500))
        assertNull(queue.current(2_000))
    }

    @Test fun completionBrieflyReplacesRunningAndCanBeFoldedEarly() {
        queue.start("job", "codex", 10_000)
        queue.sync(listOf(done), done, 100)
        assertEquals(done.id, queue.current(3_599)?.id)
        assertEquals("job", queue.current(3_600)?.id)
        queue.sync(listOf(done), done, 4_000)
        queue.fold(requireNotNull(queue.current(4_000)))
        queue.sync(listOf(done), null, 4_001)
        assertEquals("job", queue.current(4_001)?.id)
    }

    @Test fun runningJobsAreDeduplicatedAndStopIndependently() {
        queue.start("first", "codex", 5_000)
        queue.start("second", "claude", 2_000)
        queue.start("second", "claude", 9_000)
        val newest = requireNotNull(queue.current(200))
        assertEquals(CapsuleItem("second", "claude", "running", 2_000, 2), newest)
        queue.fold(newest)
        queue.sync(emptyList(), null, 300)
        assertEquals("first", queue.current(300)?.id)
        queue.stop("first")
        assertNull(queue.current(301))
        queue.start("third", "codex", 3_000)
        assertEquals(1, queue.current(2_000)?.count)
        assertNull(queue.current(3_000))
    }

    @Test fun testCapsuleExpiresAndCannotCoverOrOutlivePendingWork() {
        queue.test(0)
        assertEquals("test", queue.current(3_499)?.kind)
        assertNull(queue.current(3_500))
        queue.test(4_000)
        queue.sync(listOf(ask), null, 4_001)
        queue.test(4_002)
        assertEquals(ask.id, queue.current(4_002)?.id)
        queue.sync(emptyList(), null, 4_003)
        assertNull(queue.current(4_003))
    }

    @Test fun disconnectClearsRunningPendingTransientAndFoldedState() {
        queue.start("job", "codex", 5_000)
        queue.sync(listOf(ask, approval), null, 0)
        queue.fold(requireNotNull(queue.current(0)))
        queue.clear()
        assertNull(queue.current(1))
        queue.test(2)
        queue.clear()
        assertNull(queue.current(3))
        queue.sync(listOf(ask), null, 4)
        assertEquals(ask.id, queue.current(4)?.id)
    }
}
