package com.aiquota.remote

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class EnvelopeSequenceTest {
    @Test
    fun restartedServiceSkipsReservedNumbersAndRejectsReplays() {
        var reserved = 0
        var received = 0
        fun open() = EnvelopeSequence(reserved, received, { reserved = it; true }, { received = it })
        val first = open()
        assertEquals(1, first.next())
        assertEquals(2, first.next())
        assertTrue(first.accept(42))
        assertFalse(first.accept(42))
        val resumed = open()
        assertTrue(resumed.next()!! > 2)
        assertFalse(resumed.accept(12))
        assertFalse(resumed.accept(42))
        assertTrue(resumed.accept(43))
        assertEquals(43, received)
    }

    @Test
    fun exhaustedOrUnreservableNumbersDoNotWrapOrSend() {
        val last = EnvelopeSequence(Int.MAX_VALUE - 1, 0, { it == Int.MAX_VALUE }, {})
        assertEquals(Int.MAX_VALUE, last.next())
        assertNull(last.next())
        val failed = EnvelopeSequence(0, 0, { false }, {})
        assertNull(failed.next())
        assertNull(failed.next())
    }
}
