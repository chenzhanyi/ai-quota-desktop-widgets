package com.aiquota.remote

import org.junit.After
import org.junit.Assert.*
import org.junit.Test

class TaskDraftTest {
    private val options = listOf(RemoteChoice("A"), RemoteChoice("B"))
    private val task = RemoteTask("q", "codex", kind = "ask", questions = listOf(
        RemoteQuestion("first", question = "請選一項", options = options, allowOther = true),
        RemoteQuestion("second", question = "多選", mode = "multiple", options = options, allowOther = true),
        RemoteQuestion("third", question = "其他意見", mode = "text")
    ))

    @After fun reset() = TaskDrafts.retain(emptySet())

    @Test fun singleChoiceAndTextAreExclusiveButMultipleAllowsBoth() {
        val draft = TaskDraft(task.questions)
        draft.pick(0, 0)
        draft.type(0, "  自訂  ")
        assertEquals(RemoteAnswer("first", emptyList(), "自訂"), draft.answers()[0])
        draft.pick(0, 1)
        draft.pick(1, 1)
        draft.pick(1, 0)
        draft.type(1, "C")
        assertEquals(RemoteAnswer("first", listOf(1)), draft.answers()[0])
        assertEquals(RemoteAnswer("second", listOf(0, 1), "C"), draft.answers()[1])
        draft.pick(1, 0)
        assertEquals(listOf(1), draft.answers()[1].selected)
    }

    @Test fun draftsSurviveOpeningTheSameQuestionButNeverTransferToChangedOnes() {
        val draft = TaskDrafts.forTask(task)
        draft.pick(0, 1)
        assertSame(draft, TaskDrafts.forTask(task.copy()))
        assertNotSame(draft, TaskDrafts.forTask(task.copy(id = "other")))
        val changed = task.copy(questions = task.questions.drop(1))
        val newDraft = TaskDrafts.forTask(changed)
        assertTrue(newDraft.choices.isEmpty())
        TaskDrafts.retain(setOf("other"))
        assertNotSame(newDraft, TaskDrafts.forTask(changed))
    }

    @Test fun grokNativeMultipleAcceptsOptionsOrCustomText() {
        val draft = TaskDrafts.forTask(task.copy(provider = "grok", isNativeForm = true))
        draft.pick(1, 0)
        draft.pick(1, 1)
        assertEquals(listOf(0, 1), draft.answers()[1].selected)
        draft.type(1, "C")
        assertEquals(RemoteAnswer("second", emptyList(), "C"), draft.answers()[1])
        draft.pick(1, 1)
        assertEquals(RemoteAnswer("second", listOf(1)), draft.answers()[1])
    }

    @Test fun answerLimitCountsUnicodeCodePoints() {
        val draft = TaskDraft(task.questions)
        val full = "🌱".repeat(500)
        draft.type(2, full)
        draft.type(2, full + "!")
        assertEquals(full, draft.answers()[2].other)
    }

    @Test fun lockRequiresBothMacAndTaskConsentAndRejectsNativeForms() {
        val locked = RemoteUiState(macLocked = true, allowLockedReplies = true)
        val compatible = task.copy(canReplyWhileLocked = true)
        assertFalse(compatible.blockedByLock(locked))
        assertTrue(task.blockedByLock(locked))
        assertTrue(compatible.blockedByLock(locked.copy(allowLockedReplies = false)))
        assertTrue(compatible.copy(isNativeForm = true).blockedByLock(locked))
        assertFalse(task.blockedByLock(RemoteUiState()))
    }
}
