package com.aiquota.remote

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.*
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.io.IOException
import java.util.concurrent.TimeUnit

data class PairInvite(val relay: String, val code: String, val pair: String? = null, val publicKey: String? = null)

object Pairing {
    private val alphabet = Regex("[A-HJ-NP-Z2-9]{8}")
    private val client = OkHttpClient.Builder().followRedirects(false).retryOnConnectionFailure(false)
        .callTimeout(15, TimeUnit.SECONDS).build()

    fun code(raw: String): String? {
        val compact = raw.trim().uppercase().filterNot { it == '-' || it.isWhitespace() }
        if (!compact.matches(alphabet)) return null
        return compact.chunked(4).joinToString("-")
    }

    fun server(raw: String): String? {
        val clean = raw.trim()
        if (clean.isEmpty() || clean.any { it.isWhitespace() || it.isISOControl() } ||
            '\\' in clean || clean.startsWith("/") || clean.startsWith("http:", true) && !clean.startsWith("http://", true) ||
            clean.startsWith("https:", true) && !clean.startsWith("https://", true)) return null
        val url = (if ("://" in clean) clean else "https://$clean").toHttpUrlOrNull() ?: return null
        if (!url.isHttps && url.host !in setOf("127.0.0.1", "localhost", "::1")) return null
        if (url.username.isNotEmpty() || url.password.isNotEmpty() || url.query != null || url.fragment != null) return null
        return url.toString().trimEnd('/')
    }

    fun invite(raw: String): PairInvite? {
        val custom = raw.startsWith("aiquota://pair?")
        val url = (if (custom) raw.replaceFirst("aiquota://", "https://") else raw).toHttpUrlOrNull() ?: return null
        if (url.fragment != null || url.username.isNotEmpty() || url.password.isNotEmpty()) return null
        if (listOf("code", "pair", "pub", "relay").any { url.queryParameterValues(it).size > 1 }) return null
        val relay = if (custom) {
            server(url.queryParameter("relay") ?: return null)
        } else {
            if (!url.encodedPath.endsWith("/app")) return null
            server(url.newBuilder().query(null).build().toString().removeSuffix("/app"))
        } ?: return null
        val normalized = code(url.queryParameter("code") ?: return null) ?: return null
        val pub = url.queryParameter("pub")
        if (pub != null && !pub.matches(Regex("[A-Za-z0-9_-]{43}"))) return null
        val pair = url.queryParameter("pair")
        if (pair != null && !pair.matches(Regex("[A-Za-z0-9_-]{1,128}"))) return null
        return PairInvite(relay, normalized, pair, pub)
    }

    suspend fun claim(invite: PairInvite, name: String): PairedProfile = withContext(Dispatchers.IO) {
        val kp = RemoteCrypto.generateKeypair()
        val body = Json.encodeToString(mapOf("pair_code" to invite.code, "phone_pub" to kp.publicKeyBase64Url,
            "phone_name" to name.trim().take(64).ifBlank { "Android" }))
        val req = Request.Builder().url("${invite.relay}/v1/pair/claim")
            .post(body.toRequestBody("application/json; charset=utf-8".toMediaType())).build()
        client.newCall(req).execute().use { response ->
            if (!response.isSuccessful) throw PairError(when (response.code) {
                404, 409 -> "配對碼已過期或已使用，請在 Mac 產生新碼。"
                429 -> "嘗試次數過多，請稍後再試。"
                else -> "中繼連線失敗（${response.code}），請確認伺服器網址。"
            })
            val obj = Json.parseToJsonElement(response.body?.string().orEmpty()).jsonObject
            val pair = obj.getValue("pair_id").jsonPrimitive.content
            val pub = obj.getValue("mac_pub").jsonPrimitive.content
            val token = obj.getValue("phone_token").jsonPrimitive.content
            if ((invite.pair != null && pair != invite.pair) || (invite.publicKey != null && pub != invite.publicKey)) {
                throw PairError("配對資料和 Mac 的 QR Code 不符，請重新掃描。")
            }
            require(pair.isNotBlank() && token.isNotBlank())
            RemoteCrypto.deriveSharedKey(kp.privateKeyRaw, Base64Url.decode(pub), pair)
            PairedProfile(invite.relay, pair, token, kp.privateKeyBase64Url, pub, obj["mac_name"]?.jsonPrimitive?.content ?: "Mac")
        }
    }
}

class PairError(message: String) : IOException(message)
