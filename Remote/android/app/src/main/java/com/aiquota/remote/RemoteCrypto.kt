package com.aiquota.remote

import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import org.bouncycastle.crypto.params.X25519PrivateKeyParameters
import org.bouncycastle.crypto.params.X25519PublicKeyParameters
import java.security.SecureRandom
import java.util.Base64
import java.util.UUID
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

@Serializable
data class WireEnvelope(
    val type: String = "envelope",
    val id: String,
    val from: String,
    val seq: Int,
    val expires: Long? = null,
    val nonce: String,
    val ct: String,
)

data class X25519Keypair(
    val privateKeyRaw: ByteArray,
    val publicKeyRaw: ByteArray,
) {
    val publicKeyBase64Url: String get() = Base64Url.encode(publicKeyRaw)
    val privateKeyBase64Url: String get() = Base64Url.encode(privateKeyRaw)
}

object Base64Url {
    private val encoder = Base64.getUrlEncoder().withoutPadding()
    private val decoder = Base64.getUrlDecoder()

    fun encode(bytes: ByteArray): String = encoder.encodeToString(bytes)
    fun decode(str: String): ByteArray = decoder.decode(str)
}

/**
 * X25519 + HKDF-SHA256 + AES-256-GCM E2EE engine.
 * Byte-for-byte compatible with Mac Swift CryptoKit (CapsuleRemoteCrypto.swift)
 * and Node.js relay test suite (Remote/server/crypto-e2ee.mjs).
 */
object RemoteCrypto {
    private val rng = SecureRandom()
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }

    fun fingerprint(pairId: String, mac: String, phone: String): String {
        val text = "AIQuota-verify-v1|$pairId|$mac|$phone"
        val hash = java.security.MessageDigest.getInstance("SHA-256").digest(text.toByteArray(Charsets.UTF_8))
        return hash.take(10).joinToString("") { "%02X".format(it) }.chunked(4).joinToString(" ")
    }

    fun generateKeypair(): X25519Keypair {
        val priv = X25519PrivateKeyParameters(rng)
        val pub = priv.generatePublicKey()
        return X25519Keypair(priv.encoded, pub.encoded)
    }

    fun deriveSharedKey(myPrivateRaw: ByteArray, peerPublicRaw: ByteArray, pairId: String): ByteArray {
        require(myPrivateRaw.size == 32 && peerPublicRaw.size == 32) { "Invalid X25519 key length" }
        val priv = X25519PrivateKeyParameters(myPrivateRaw, 0)
        val pub = X25519PublicKeyParameters(peerPublicRaw, 0)
        val shared = ByteArray(32)
        priv.generateSecret(pub, shared, 0)
        val salt = "AIQuota-Remote-v1:$pairId".toByteArray(Charsets.UTF_8)
        val info = "capsule-e2ee-v1".toByteArray(Charsets.UTF_8)
        return hkdfSha256(shared, salt, info, 32)
    }

    fun encryptEnvelope(
        symmetricKey: ByteArray,
        pairId: String,
        senderRole: String,
        seq: Int,
        payloadJson: String,
        expires: Long? = null,
    ): String {
        require(seq > 0)
        val nonce = ByteArray(12).also { rng.nextBytes(it) }
        val aad = "$pairId|$senderRole|$seq".toByteArray(Charsets.UTF_8)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, SecretKeySpec(symmetricKey, "AES"), GCMParameterSpec(128, nonce))
        cipher.updateAAD(aad)
        val combined = cipher.doFinal(payloadJson.toByteArray(Charsets.UTF_8))
        val env = WireEnvelope(
            type = "envelope",
            id = UUID.randomUUID().toString(),
            from = senderRole,
            seq = seq,
            expires = expires,
            nonce = Base64Url.encode(nonce),
            ct = Base64Url.encode(combined),
        )
        return json.encodeToString(env)
    }

    fun decryptEnvelope(
        symmetricKey: ByteArray,
        pairId: String,
        envelopeJson: String,
    ): Triple<String, Int, String> {
        val env = json.decodeFromString<WireEnvelope>(envelopeJson)
        require(env.type == "envelope" && (env.from == "mac" || env.from == "phone") && env.seq > 0) {
            "Invalid envelope metadata"
        }
        val nonce = Base64Url.decode(env.nonce)
        val combined = Base64Url.decode(env.ct)
        require(nonce.size == 12 && combined.size >= 16) { "Invalid ciphertext" }
        val aad = "$pairId|${env.from}|${env.seq}".toByteArray(Charsets.UTF_8)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, SecretKeySpec(symmetricKey, "AES"), GCMParameterSpec(128, nonce))
        cipher.updateAAD(aad)
        val plaintext = cipher.doFinal(combined)
        return Triple(env.from, env.seq, String(plaintext, Charsets.UTF_8))
    }

    private fun hkdfSha256(ikm: ByteArray, salt: ByteArray, info: ByteArray, outLen: Int): ByteArray {
        val prk = hmacSha256(salt, ikm)
        val result = ByteArray(outLen)
        var t = ByteArray(0)
        var offset = 0
        var counter = 1
        while (offset < outLen) {
            val input = ByteArray(t.size + info.size + 1)
            System.arraycopy(t, 0, input, 0, t.size)
            System.arraycopy(info, 0, input, t.size, info.size)
            input[input.size - 1] = counter.toByte()
            t = hmacSha256(prk, input)
            val take = minOf(t.size, outLen - offset)
            System.arraycopy(t, 0, result, offset, take)
            offset += take
            counter++
        }
        return result
    }

    private fun hmacSha256(key: ByteArray, data: ByteArray): ByteArray {
        val mac = Mac.getInstance("HmacSHA256")
        mac.init(SecretKeySpec(key, "HmacSHA256"))
        return mac.doFinal(data)
    }
}
