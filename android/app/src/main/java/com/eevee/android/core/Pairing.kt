package com.eevee.android.core

import com.eevee.android.BuildConfig
import java.net.URI
import java.net.URLDecoder
import java.util.Base64
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import org.json.JSONObject

data class Pairing(val url: String, val access: String, val id: String, val key: String, val mac: String, val fresh: Boolean = true) {
    val secret: ByteArray get() = Base64.getUrlDecoder().decode(key)
    val name: ByteArray get() = id.chunked(2).map { it.toInt(16).toByte() }.toByteArray()

    fun said(): JSONObject = JSONObject().put("url", url).put("access", access).put("id", id).put("key", key).put("mac", mac).put("fresh", fresh)

    companion object {
        private val ID = Regex("[0-9a-f]{16}")
        private val ACCESS = Regex("[\\x21-\\x7e]{32,200}")

        fun of(code: String): Pairing? {
            val text = code.trim()
            if (!text.startsWith("eevee://pair?") || text.length > 2000) return null
            val said = text.substringAfter('?').split('&').mapNotNull { part ->
                val at = part.indexOf('=')
                if (at < 1) null else runCatching { part.take(at) to URLDecoder.decode(part.drop(at + 1).replace("+", "%2B"), "UTF-8") }.getOrNull()
            }.toMap()
            return checked(said["u"] ?: return null, said["a"] ?: return null, said["i"] ?: return null, said["k"] ?: return null, said["n"] ?: "Mac", true)
        }

        fun of(said: JSONObject): Pairing? = checked(said.optString("url"), said.optString("access"), said.optString("id"), said.optString("key"), said.optString("mac", "Mac"), said.optBoolean("fresh"))

        private fun checked(url: String, access: String, id: String, key: String, mac: String, fresh: Boolean): Pairing? {
            val there = runCatching { URI(url) }.getOrNull() ?: return null
            val safe = there.scheme == "https" && !there.host.isNullOrEmpty() && there.userInfo == null
            val test = BuildConfig.DEBUG && there.scheme == "http" && there.host == "127.0.0.1"
            val secret = runCatching { Base64.getUrlDecoder().decode(key) }.getOrNull()
            if (!(safe || test) || !ACCESS.matches(access) || url.toHttpUrlOrNull() == null || !ID.matches(id) || secret?.size != 32) return null
            return Pairing(url.trimEnd('/'), access, id, key, mac.take(60).ifBlank { "Mac" }, fresh)
        }
    }
}
