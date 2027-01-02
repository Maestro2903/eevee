package com.eevee.android.core

import android.content.Context
import android.content.SharedPreferences
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.edit
import com.eevee.android.alone.Own
import java.security.KeyStore
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import kotlin.properties.ReadWriteProperty
import kotlin.reflect.KProperty
import org.json.JSONObject

class Keep(context: Context) {
    private val place = context.getSharedPreferences("kept", Context.MODE_PRIVATE)

    private fun key(): SecretKey {
        val store = KeyStore.getInstance(STORE).apply { load(null) }
        (store.getKey(NAME, null) as? SecretKey)?.let { return it }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, STORE).run {
            init(
                KeyGenParameterSpec.Builder(NAME, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).setKeySize(256).build(),
            )
            generateKey()
        }
    }

    fun read(name: String): String? = runCatching {
        val kept = Base64.getDecoder().decode(place.getString(name, null) ?: return null)
        val cipher = Cipher.getInstance(WAY).apply { init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, kept, 0, 12)) }
        cipher.updateAAD(name.toByteArray())
        String(cipher.doFinal(kept, 12, kept.size - 12))
    }.getOrNull()

    @Synchronized
    fun write(name: String, value: String?): Boolean = runCatching {
        if (value == null) return@runCatching place.edit().remove(name).commit()
        val cipher = Cipher.getInstance(WAY).apply { init(Cipher.ENCRYPT_MODE, key()) }
        cipher.updateAAD(name.toByteArray())
        val kept = cipher.iv + cipher.doFinal(value.toByteArray())
        place.edit().putString(name, Base64.getEncoder().encodeToString(kept)).commit()
    }.getOrDefault(false)

    fun pairing(): Pairing? = read("pairing")?.let { runCatching { JSONObject(it) }.getOrNull() }?.let(Pairing::of)
    fun keep(pairing: Pairing?): Boolean = write("pairing", pairing?.said()?.toString())

    private companion object {
        const val STORE = "AndroidKeyStore"
        const val NAME = "eevee"
        const val WAY = "AES/GCM/NoPadding"
    }
}

class Prefs(private val place: SharedPreferences) : Own.Choices, Updates.Memory {
    enum class Look { System, Light, Dark }
    enum class Check(val title: String) { Never("Never"), Commands("For commands"), Always("Always");
        fun covers(verb: String) = this == Always || this == Commands && verb in setOf("run", "control", "press", "tool")
    }

    private var _look by mutableStateOf(runCatching { Look.valueOf(place.getString("look", "")!!) }.getOrDefault(Look.System))
    private var _wallpaper by mutableStateOf(place.getBoolean("wallpaper", false))
    private var _standalone by mutableStateOf(place.getBoolean("standalone", false))
    private var _effort by mutableStateOf(place.getString("effort", "low") ?: "low")
    private var _staysOn by mutableStateOf(place.getBoolean("staysOn", true))

    var look: Look
        get() = _look
        set(value) { _look = value; place.edit { putString("look", value.name) } }
    var wallpaper: Boolean
        get() = _wallpaper
        set(value) { _wallpaper = value; place.edit { putBoolean("wallpaper", value) } }
    var playsHere by kept("playsHere", true)
    var answersToName by kept("answersToName", true)
    var readsAloud by kept("readsAloud", false)
    var startsListening by kept("startsListening", false)
    var staysTalking by kept("staysTalking", false)
    override var itself by kept("updatesItself", true)
    override fun read(name: String) = place.getString(name, null)
    override fun write(name: String, value: String) = place.edit { putString(name, value) }
    private var _check by mutableStateOf(runCatching { Check.valueOf(place.getString("check", "")!!) }.getOrDefault(Check.Commands))
    var check: Check
        get() = _check
        set(value) { _check = value; place.edit { putString("check", value.name) } }

    private fun kept(key: String, usual: Boolean) = object : ReadWriteProperty<Prefs, Boolean> {
        private var now by mutableStateOf(place.getBoolean(key, usual))
        override fun getValue(thisRef: Prefs, property: KProperty<*>) = now
        override fun setValue(thisRef: Prefs, property: KProperty<*>, value: Boolean) { now = value; place.edit { putBoolean(key, value) } }
    }

    override var standalone: Boolean
        get() = _standalone
        set(value) { _standalone = value; place.edit { putBoolean("standalone", value) } }
    override var effort: String
        get() = _effort
        set(value) { _effort = value; place.edit { putString("effort", value) } }
    var staysOn: Boolean
        get() = _staysOn
        set(value) { _staysOn = value; place.edit { putBoolean("staysOn", value) } }
}
