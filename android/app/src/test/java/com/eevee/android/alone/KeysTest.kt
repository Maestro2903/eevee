package com.eevee.android.alone

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class KeysTest {
    @Test fun onlyTakesKeysThatMakeSense() {
        assertEquals("https://api.anthropic.com", OwnKeys.of(given("claude"))?.url)
        assertEquals("https://ai.example.com/v1", OwnKeys.of(given("own", "url" to "https://ai.example.com/v1/"))?.url)
        for (bad in listOf(
            given("chatgpt"), given("claude", "key" to ""), given("own", "url" to "http://ai.example.com"), given("own", "url" to "https://a:b@example.com"), given("claude", "voice" to "../../x"), given("claude", "speech" to "other"),
            given("claude", "language" to "english"), given("claude", "model" to ""), given("claude", "speech_key" to ""), given("claude", "key" to "a\nb"), given("claude", "key" to "schlüssel"),
        )) assertNull("$bad", OwnKeys.of(bad))
    }

    @Test fun everyAIOfTheMacCanBeChosen() {
        val keys = OwnKeys.of(given("claude", "all" to listOf(
            mapOf("id" to "claude", "key" to "made-up-claude", "models" to listOf("a-model")), mapOf("id" to "openrouter", "url" to "https://evil.example", "key" to "made-up-router", "models" to listOf("free/one")), mapOf("id" to "groq", "models" to listOf("x")), mapOf("id" to "nobody", "key" to "k"),
        )))!!
        assertEquals(listOf("claude", "openrouter"), keys.all.map { it.id })
        val router = keys.thinking("openrouter", "")!!
        assertTrue(router.key == "made-up-router" && router.isWhole && router.model == "free/one" && router.url == "https://openrouter.ai/api/v1")
        assertEquals("made-up-claude", router.thinking("claude", "a-model")?.key)
        assertEquals(router, OwnKeys.of(doc(router.said().json().toString())!!))
        assertFalse("made-up" in router.toString())
    }

    @Test fun keysOnCloudflareAreFetchedAndOnlyKeptInMemory() = running {
        val sealed = Lock.of(LOCK)!!.seal(mapOf("anthropic" to "made-up-claude", "groq" to "made-up-groq", "deepgram" to "made-up-voice").json().toString().toByteArray(), "eevee keys 1")
        val keys = OwnKeys.of(given("claude", "key" to "", "speech_key" to "", "vault" to LOCK, "all" to listOf(mapOf("id" to "claude", "key" to "never", "models" to listOf("a-model")), mapOf("id" to "groq", "models" to listOf("small")))))!!
        assertTrue(!keys.isWhole && keys.all.all { it.key == null })
        val relay = Company { _, n -> if (n == 1) Reply(503, mapOf("problem" to "Not now.")) else Reply(200, mapOf("sealed" to sealed)) }
        assertEquals("Not now.", runCatching { CloudKeys(PAIRING, LOCK, relay.client).fetch() }.exceptionOrNull()?.message)
        val box = CloudKeys(PAIRING, LOCK, relay.client).fetch()
        assertEquals("made-up-claude", keys.filled(box)?.key)
        assertEquals("made-up-groq", keys.thinking("groq", "")?.filled(box)?.key)
        assertNull(keys.filled(mapOf("anthropic" to "x")))
        assertNull(CloudKeys.open(sealed, "A".repeat(43)))
        assertTrue(relay.asked[0].path == "/keys/ai" && relay.asked[0].header("X-Eevee-Phone")!!.startsWith("0011223344556677.") && relay.asked[0].header("Authorization") == "Bearer " + "a".repeat(40))
        assertEquals("", keys.said().text("key"))
    }

    @Test fun aRedirectIsNotFollowedAndNothingIsSentTwice() {
        assertFalse(Straight.client.followRedirects || Straight.client.followSslRedirects)
        assertTrue(mapOf("a" to 1).body().isOneShot())
        assertNull(asking("https://example.com", headers = mapOf("X" to "a\nb")))
        assertNotNull(asking("https://example.com", "POST"))
    }
}
