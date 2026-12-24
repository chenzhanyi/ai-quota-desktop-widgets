package com.aiquota.remote

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test

class RemoteCryptoTest {
    @Test fun fingerprintMatchesMacAndWeb() {
        assertEquals("3CA2 7A42 403B 60E7 D316", RemoteCrypto.fingerprint("pair", "mac", "phone"))
    }

    @Test
    fun x25519HkdfAesGcmRoundTripAndTamperRejection() {
        val mac = RemoteCrypto.generateKeypair()
        val phone = RemoteCrypto.generateKeypair()
        val pairId = "11111111-2222-3333-4444-555555555555"

        val macKey = RemoteCrypto.deriveSharedKey(mac.privateKeyRaw, phone.publicKeyRaw, pairId)
        val phoneKey = RemoteCrypto.deriveSharedKey(phone.privateKeyRaw, mac.publicKeyRaw, pairId)
        assertArrayEquals(macKey, phoneKey)

        val payload = """{"kind":"submit","taskId":"t1","answers":[{"id":"q1","selected":[1],"other":"vivo"}]}"""
        assertThrows(IllegalArgumentException::class.java) {
            RemoteCrypto.encryptEnvelope(phoneKey, pairId, "phone", 0, payload)
        }
        val env = RemoteCrypto.encryptEnvelope(phoneKey, pairId, "phone", 7, payload)
        val (from, seq, decrypted) = RemoteCrypto.decryptEnvelope(macKey, pairId, env)
        assertEquals("phone", from)
        assertEquals(7, seq)
        assertEquals(payload, decrypted)

        // Modifying seq breaks GCM AAD authentication
        val tampered = env.replace("\"seq\":7", "\"seq\":8")
        assertThrows(Exception::class.java) {
            RemoteCrypto.decryptEnvelope(macKey, pairId, tampered)
        }
    }
}
