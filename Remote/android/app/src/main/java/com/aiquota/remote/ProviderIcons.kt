package com.aiquota.remote

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import java.util.Base64

/** Shared by Compose and the service. Only validated icons from the current pairing are cached. */
internal object ProviderIcons {
    private val ids = listOf("codex", "claude", "antigravity", "deepseek", "grok")
    private var encoded: Map<String, String>? = null
    private var images by mutableStateOf<Map<String, Bitmap>>(emptyMap())

    val loaded get() = encoded != null

    fun get(id: String): Bitmap? = images[id.lowercase()]

    fun clear() {
        encoded = null
        images = emptyMap()
    }

    /** Return the validated set to persist, or null when unchanged. */
    fun replace(icons: Map<String, String>): Map<String, String>? {
        if (icons == encoded) return null
        val decoded = ids.mapNotNull { id ->
            val data = icons[id] ?: return@mapNotNull null
            val bitmap = if (encoded?.get(id) == data) images[id] else decode(data)
            bitmap?.let { id to it }
        }.toMap()
        val accepted = decoded.keys.associateWith { icons.getValue(it) }
        if (accepted == encoded) return null
        encoded = accepted
        images = decoded
        return accepted
    }

    private fun decode(data: String): Bitmap? {
        if (data.length !in 1..12_000) return null
        return runCatching {
            val bytes = Base64.getDecoder().decode(data)
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
            if (bounds.outMimeType != "image/png" || bounds.outWidth != 64 || bounds.outHeight != 64) return null
            BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
        }.getOrNull()
    }
}
