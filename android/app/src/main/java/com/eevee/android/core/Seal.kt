package com.eevee.android.core

import java.security.MessageDigest
import java.security.SecureRandom
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec
import org.bouncycastle.crypto.agreement.X25519Agreement
import org.bouncycastle.crypto.digests.SHA256Digest
import org.bouncycastle.crypto.generators.HKDFBytesGenerator
import org.bouncycastle.crypto.modes.ChaCha20Poly1305
import org.bouncycastle.crypto.params.AEADParameters
import org.bouncycastle.crypto.params.HKDFParameters
import org.bouncycastle.crypto.params.KeyParameter
import org.bouncycastle.crypto.params.X25519PrivateKeyParameters
import org.bouncycastle.crypto.params.X25519PublicKeyParameters

class Broken : Exception("That message couldn't be opened.")

class OwnKey(private val own: X25519PrivateKeyParameters) {
    constructor() : this(X25519PrivateKeyParameters(SecureRandom()))
    constructor(own: ByteArray) : this(X25519PrivateKeyParameters(own, 0))

    val public: ByteArray = own.generatePublicKey().encoded

    fun shared(theirs: ByteArray): ByteArray {
        require(theirs.size == 32)
        val out = ByteArray(32)
        X25519Agreement().apply { init(own) }.calculateAgreement(X25519PublicKeyParameters(theirs, 0), out, 0)
        return out
    }
}

class Seal(mine: OwnKey, theirs: ByteArray, key: ByteArray, phone: ByteArray, mac: ByteArray, isPhone: Boolean = true) {
    private val out: KeyParameter
    private val into: KeyParameter
    private var sent = 0L
    private var got = 0L

    init {
        val both = ByteArray(64)
        HKDFBytesGenerator(SHA256Digest()).apply {
            init(HKDFParameters(mine.shared(theirs), key, "eevee link 1 keys".toByteArray() + phone + mac))
            generateBytes(both, 0, 64)
        }
        val up = KeyParameter(both, 0, 32)
        val down = KeyParameter(both, 32, 32)
        out = if (isPhone) up else down
        into = if (isPhone) down else up
    }

    fun seal(message: ByteArray): ByteArray {
        sent += 1
        return byteArrayOf(SEALED) + run(true, out, sent, message, 0, message.size)
    }

    fun open(sealed: ByteArray): ByteArray {
        if (sealed.size < 17) throw Broken()
        val message = run(false, into, got + 1, sealed, 1, sealed.size - 1)
        got += 1
        return message
    }

    private fun run(locks: Boolean, key: KeyParameter, n: Long, data: ByteArray, from: Int, size: Int): ByteArray {
        val box = ChaCha20Poly1305()
        box.init(locks, AEADParameters(key, 128, nonce(n)))
        val done = ByteArray(box.getOutputSize(size))
        try {
            val at = box.processBytes(data, from, size, done, 0)
            box.doFinal(done, at)
        } catch (_: Exception) {
            throw Broken()
        }
        return done
    }

    companion object {
        const val HELLO: Byte = 1
        const val REPLY: Byte = 2
        const val SEALED: Byte = 3
        const val UNKNOWN: Byte = 4

        private fun nonce(n: Long) = ByteArray(12) { if (it < 4) 0 else (n ushr (8 * (11 - it))).toByte() }

        fun prove(key: ByteArray, who: String, vararg parts: ByteArray): ByteArray =
            Mac.getInstance("HmacSHA256").run {
                init(SecretKeySpec(key, "HmacSHA256"))
                update("eevee link 1 $who".toByteArray())
                parts.forEach(::update)
                doFinal()
            }

        fun same(a: ByteArray, b: ByteArray) = MessageDigest.isEqual(a, b)
    }
}
