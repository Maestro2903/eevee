package com.eevee.android

import com.eevee.android.core.Release
import com.eevee.android.core.Update
import com.eevee.android.core.Updates
import java.io.File
import java.security.MessageDigest
import kotlinx.coroutines.runBlocking
import okhttp3.OkHttpClient
import mockwebserver3.Dispatcher
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import mockwebserver3.RecordedRequest
import okio.Buffer
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class UpdatesTest {
    @get:Rule val place = TemporaryFolder()
    private val apk = ByteArray(200_000) { it.toByte() }
    private val sha = MessageDigest.getInstance("SHA-256").digest(apk).joinToString("") { "%02x".format(it) }
    private val asked = mutableListOf<String>()
    private var sent = apk
    private var tag = "v0.9.0"
    private var away = false
    private var now = 1_000_000_000_000L
    private val put = mutableListOf<Pair<File, Boolean>>()
    private val github = MockWebServer().apply {
        dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                asked += request.url.encodedPath
                val path = request.url.encodedPath
                return when {
                    away -> MockResponse(code = 503)
                    path.endsWith("/releases/latest") -> MockResponse(body = release().toString())
                    path.startsWith("/Maestro2903/") -> MockResponse.Builder().code(302).setHeader("Location", "/held/file").build()
                    else -> MockResponse.Builder().body(Buffer().write(sent)).build()
                }
            }
        }
        start()
    }
    private val memory = object : Updates.Memory {
        val all = mutableMapOf<String, String>()
        override var itself = true
        override fun read(name: String) = all[name]
        override fun write(name: String, value: String) { all[name] = value }
    }

    private fun release(version: String = tag) = JSONObject().put("tag_name", version).put("assets", JSONArray().put(JSONObject().put("name", "Eevee-${version.drop(1)}-Android.apk").put("digest", "sha256:$sha").put("browser_download_url", "${Release.PLACE}$version/Eevee-${version.drop(1)}-Android.apk")))
    private fun made(version: String = "0.8.0") = Updates(version, File(place.root, "update"), OkHttpClient.Builder().addInterceptor { chain -> chain.proceed(chain.request().newBuilder().url(chain.request().url.newBuilder().scheme("http").host(github.hostName).port(github.port).build()).build()) }.build(), memory, { now }) { file, now -> if (now.free()) { now.sent = true; put += file to now.byUser } }

    @After fun ends() = github.close()

    @Test fun onlyAWholeReleaseFromTheRightPlaceCounts() {
        assertEquals("0.9.0", Release.of(release())?.version)
        assertNull(Release.of(release().put("draft", true)))
        assertNull(Release.of(release().put("prerelease", true)))
        assertNull(Release.of(release("v0.9.0/../../evil")))
        assertNull(Release.of(release("nightly")))
        fun changed(name: String, value: String) = release().apply { getJSONArray("assets").getJSONObject(0).put(name, value) }
        assertNull(Release.of(changed("browser_download_url", "https://github.com.evil.example/Eevee-0.9.0-Android.apk")))
        assertNull(Release.of(changed("digest", "")))
        assertNull(Release.of(changed("name", "Eevee-0.9.0-arm64.zip")))
        assertTrue(Release.newer("0.10.0", "0.9.9") && Release.newer("1.0", "0.99.9") && Release.newer("0.9.0.1", "0.9"))
        assertFalse(Release.newer("0.9.0", "0.9") || Release.newer("0.8.9", "0.9.0") || Release.newer("", "0.1"))
    }

    @Test fun itUpdatesItselfWhileNobodyUsesIt() = runBlocking {
        val u = made()
        u.tick(true) { true }
        assertEquals(1, put.size)
        assertArrayEquals(apk, put[0].first.readBytes())
        assertFalse(put[0].second)
        assertEquals(Update.Getting("0.9.0"), u.state)
        u.tick(true) { true }
        assertEquals("one at a time", 1, put.size)
    }

    @Test fun itWaitsForWiFiForYouAndForItsSwitch() = runBlocking {
        val u = made()
        u.tick(false) { true }
        assertEquals(1, asked.size)
        u.tick(true) { false }
        assertTrue("it was in use again after the download", put.isEmpty() && u.state is Update.Found)
        var times = 0
        u.tick(true) { times++ == 0 }
        assertTrue("it came back at the last moment", put.isEmpty() && u.state is Update.Found)
        memory.write("updateTried", "")
        val before = asked.size
        memory.itself = false
        u.tick(true) { true }
        assertTrue(put.isEmpty())
        memory.itself = true
        u.tick(true) { true }
        assertTrue("what was downloaded is used", put.size == 1 && asked.size == before)
        now += Updates.AN_HOUR
        val next = made()
        next.tick(true) { true }
        assertTrue("found before a restart, it's found again soon", next.state is Update.Found)
    }

    @Test fun itAsksGitHubTwiceADay() = runBlocking {
        tag = "v0.8.0"
        val u = made()
        u.tick(true) { true }
        assertEquals(Update.Newest, u.state)
        u.tick(true) { true }
        made().tick(true) { true }
        assertEquals("a restart doesn't ask again", 1, asked.size)
        now += Updates.HALF_A_DAY
        u.tick(true) { true }
        assertEquals(2, asked.size)
        now -= 90 * Updates.HALF_A_DAY
        u.tick(true) { true }
        assertEquals("a clock put back doesn't stop it", 3, asked.size)
    }

    @Test fun whenAndroidAsksFirstYouAreToldOnceADay() = runBlocking {
        val told = mutableListOf<String>()
        val u = made().apply { onAsks = { told += it } }
        u.tick(true) { true }
        u.ended(1, Updates.End.Asks, false)
        assertEquals(listOf("0.9.0"), told)
        assertTrue(u.state is Update.Found)
        u.tick(true) { true }
        assertEquals(1, put.size)
        u.install(true)
        assertTrue(put.size == 2 && put[1].second)
        u.ended(2, Updates.End.Asks, true)
        assertTrue("it can be asked for again while Android's question is open", u.state is Update.Found && told.size == 1)
        u.install(true)
        u.ended(2, Updates.End.Dropped, true)
        assertEquals("an old question's end doesn't stop a new one", Update.Getting("0.9.0"), u.state)
        u.ended(3, Updates.End.Asks, true)
        u.ended(3, Updates.End.NoRoom, true)
        assertTrue((u.state as Update.Failed).why.contains("space"))
        u.check()
        now += 2 * Updates.HALF_A_DAY
        u.tick(true) { true }
        assertEquals(4, put.size)
    }

    @Test fun aDamagedOrForeignUpdateIsNotUsed() = runBlocking {
        sent = apk.copyOf().apply { this[7] = 9 }
        val u = made()
        u.check()
        u.install(true)
        assertTrue(put.isEmpty() && (u.state as Update.Failed).why.contains("damaged"))
        assertTrue(File(place.root, "update").listFiles().orEmpty().isEmpty())
        sent = apk
        u.check()
        u.install(true)
        u.ended(2, Updates.End.NotOurs, true)
        assertTrue((u.state as Update.Failed).why.contains("signed"))
        away = true
        u.check()
        assertTrue((u.state as Update.Failed).why.contains("GitHub"))
    }

    @Test fun itSaysThatItWasUpdated() {
        assertNull("a first start isn't an update", made().welcome())
        File(place.root, "update").mkdirs()
        made().welcome()
        assertTrue("opening it again leaves a download alone", File(place.root, "update").exists())
        assertEquals("Eevee was updated to 0.9.0.", made("0.9.0").welcome())
        assertFalse(File(place.root, "update").exists())
        assertNull(made("0.9.0").welcome())
    }
}
