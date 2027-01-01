package com.eevee.android

import com.eevee.android.core.Broken
import com.eevee.android.core.OwnKey
import com.eevee.android.core.Pairing
import com.eevee.android.core.Seal
import java.io.File
import org.json.JSONObject
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Test

private fun String.bytes() = chunked(2).map { it.toInt(16).toByte() }.toByteArray()
private fun ByteArray.hex() = joinToString("") { "%02x".format(it) }

class SealTest {
    private val said = JSONObject(File("../../brain/tests/alike/link.json").readText())
    private fun all(name: String) = said.getJSONArray(name).let { a -> (0 until a.length()).map { a.getString(it).bytes() } }

    @Test fun sealsAsTheMacDoes() {
        val key = said.getString("key").bytes()
        val phone = OwnKey(said.getJSONObject("phone").getString("own").bytes())
        val mac = OwnKey(said.getJSONObject("mac").getString("own").bytes())
        assertEquals(said.getJSONObject("phone").getString("public"), phone.public.hex())
        assertEquals(said.getString("phoneProof"), Seal.prove(key, "phone", said.getString("id").bytes(), phone.public).hex())
        assertEquals(said.getString("macProof"), Seal.prove(key, "mac", phone.public, mac.public).hex())
        val own = Seal(phone, mac.public, key, phone.public, mac.public)
        all("says").zip(all("up")).forEach { (plain, sealed) -> assertEquals(sealed.hex(), own.seal(plain).hex()) }
        all("says").zip(all("down")).forEach { (plain, sealed) -> assertArrayEquals(plain, own.open(sealed)) }
    }

    @Test fun refusesWhatWasChangedRepeatedOrCut() {
        val key = ByteArray(32) { 5 }
        val (phone, mac) = OwnKey() to OwnKey()
        val one = Seal(phone, mac.public, key, phone.public, mac.public)
        val other = Seal(mac, phone.public, key, phone.public, mac.public, isPhone = false)
        val first = one.seal("one".toByteArray())
        val second = one.seal("two".toByteArray())
        assertThrows(Broken::class.java) { other.open(second) }
        assertThrows(Broken::class.java) { other.open(first.copyOf().also { it[3] = (it[3] + 1).toByte() }) }
        assertThrows(Broken::class.java) { other.open(first.copyOf(9)) }
        assertEquals("one", String(other.open(first)))
        assertThrows(Broken::class.java) { other.open(first) }
        assertEquals("two", String(other.open(second)))
    }

    @Test fun onlyEeveesCodeIsTaken() {
        val good = "eevee://pair?u=https%3A%2F%2Feevee.example.dev&a=${"a".repeat(40)}&i=0011223344556677&k=${"A".repeat(43)}&n=My%20Mac"
        val one = Pairing.of(good)
        assertNotNull(one)
        assertEquals("My Mac", one!!.mac)
        assertEquals(one, Pairing.of(one.said()))
        for (bad in listOf("", "https://example.com", good.replace("https%3A", "http%3A"), good.replace("0011223344556677", "00112233"), good.replace("a".repeat(40), "short"), good.replace("A".repeat(43), "AAAA"), good.replace("eevee.example.dev", "me%40evil.dev"), good.replace("&k=", "&x="), good.replace("example.dev", "example.dev%3A99999"), good.replace("example.dev", "example.dev%3A0"), good.replace("a".repeat(40), "a".repeat(40) + "%0A"), good.replace("a".repeat(40), "é".repeat(40)))) assertNull(bad, Pairing.of(bad))
    }
}
