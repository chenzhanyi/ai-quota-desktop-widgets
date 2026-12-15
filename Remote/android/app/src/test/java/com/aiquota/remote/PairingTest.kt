package com.aiquota.remote

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class PairingTest {
    @Test fun codeMatchesTheRelayAlphabetAndFormat() {
        assertEquals("ABCD-2345", Pairing.code(" abcd 2345 "))
        assertEquals("WXYZ-HJKN", Pairing.code("wxyz-hjkn"))
        listOf("ABCD-0O1I", "ABCD-1234", "a", "ABCDEFGHI", "ABCD+EFGH").forEach {
            assertNull(it, Pairing.code(it))
        }
    }

    @Test fun redirectAndCredentialLikeInputIsNotAHost() {
        assertEquals("https://relay.example/path", Pairing.server("relay.example/path/"))
        assertEquals("http://127.0.0.1:8787", Pairing.server("http://127.0.0.1:8787/"))
        listOf("", "file:///app", "http:/a", "http://relay.example", "/app", "a b", "https://name:secret@example.com",
            "https://example.com#part", "https://example.com/app?code=ABCD-EFGH").forEach {
            assertNull(it, Pairing.server(it))
        }
    }

    @Test fun macQrPreservesIdentityAndSubpath() {
        val pub = "a".repeat(43)
        val url = "https://relay.example/v2/app?pub=$pub&pair=pair-1&code=abcd2345"
        assertEquals(PairInvite("https://relay.example/v2", "ABCD-2345", "pair-1", pub), Pairing.invite(url))
        assertNull(Pairing.invite("$url&code=WXYZ-2345"))
        assertNull(Pairing.invite(url.replace(pub, "bad")))
        assertNull(Pairing.invite(url.replace("pair-1", "")))
        assertNull(Pairing.invite(url.replace("/app?", "/wrong?")))
        assertNull(Pairing.invite(url.replace("relay.example", "user@relay.example")))
    }

    @Test fun legacyDeepLinkRequiresAValidDestinationAndCode() {
        val url = "aiquota://pair?relay=https%3A%2F%2Frelay.example&code=ABCD-2345"
        assertEquals(PairInvite("https://relay.example", "ABCD-2345"), Pairing.invite(url))
        assertNull(Pairing.invite(url.replace("://pair", "://other")))
        assertNull(Pairing.invite(url.replace("ABCD", "BAD")))
        assertNull(Pairing.invite("aiquota://pair?code=ABCD-2345"))
    }
}
