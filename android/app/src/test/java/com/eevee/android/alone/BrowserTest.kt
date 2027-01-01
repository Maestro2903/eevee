package com.eevee.android.alone

import java.util.Collections
import kotlinx.coroutines.delay
import mockwebserver3.Dispatcher
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import mockwebserver3.RecordedRequest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test

class BrowserTest {
    private val asked: MutableList<Pair<String, Doc>> = Collections.synchronizedList(mutableListOf())

    private fun hire(socket: String) = MockWebServer().apply {
        dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                val path = request.url.encodedPath
                asked += "${request.method} $path" to doc(request.body?.utf8().orEmpty()).orEmpty()
                val said = if (path.endsWith("/debug")) mapOf("debuggerFullscreenUrl" to url("/view").toString()) else mapOf("id" to "s-1", "connectUrl" to socket)
                return MockResponse.Builder().body(said.json().toString()).build()
            }
        }
        start()
    }

    @Test fun aRealBrowserIsReadAndUsed() = running(90) {
        val socket = System.getenv("EEVEE_CHROMIUM")
        assumeTrue(socket != null)
        val there = hire(socket!!)
        val base = "http://127.0.0.1:${there.port}"
        val seen = mutableListOf<String>()
        val company = Company { r, _ ->
            val last = r.body.docs("messages").last { m -> m.docs("content").any { it["type"] == "tool_result" } || m == r.body.docs("messages").first() }.toString()
            seen += last
            if (r.body.docs("messages").last().toString().contains("type=image")) seen += "picture"
            val n = Regex("\\[(\\d+) box: [^]]*[Ss]earch").find(last)?.groupValues?.get(1) ?: "0"
            Reply(200, when (seen.count { it != "picture" }) {
                1 -> uses("open", """{"address":"http://example.com/"}""")
                2 -> uses("open", """{"address":"http://169.254.169.254/"}""")
                3 -> uses("open", """{"address":"https://en.wikipedia.org/wiki/Special:Search"}""")
                4 -> uses("fill", """{"n":$n,"text":"Pokémon Eevee","enter":true}""")
                5 -> uses("look", """{"any":1}""")
                6 -> uses("back", """{"any":1}""")
                else -> says("Found it.")
            })
        }
        val client = company.client.newBuilder().apply { interceptors().clear() }.addInterceptor { chain -> if (chain.request().url.host == "api.anthropic.com") company.intercept(chain) else chain.proceed(chain.request()) }.build()
        val place = CloudBrowser(this, "made-up-key", client, base)
        val one = Browser("Find Pokémon Eevee", "Look at example.com and https://en.wikipedia.org/wiki/Special:Search for Pokémon Eevee", OwnKeys.of(given("claude"))!!, place, null, client)
        val cards = mutableListOf<Doc>()
        var pictures = 0
        one.shows = { cards += it; if (place.latest != null) pictures += 1 }
        assertEquals("Found it.", one.work())
        assertTrue(seen[1], "documentation examples" in seen[1])
        assertTrue(seen[2], "Only addresses the user gave" in seen[2])
        assertTrue(seen.any { "search" in it && "Eevee" in it } && "picture" in seen && pictures > 0)
        assertTrue("${cards.map { it["step"] }}", cards.last()["status"] == "done" && cards.any { it.text("step").startsWith("Typing in") })
        val settings = asked.first { it.first == "POST /v1/sessions" }.second.doc("browserSettings")!!
        assertTrue(settings["recordSession"] == false && settings["logSession"] == false && settings["solveCaptchas"] == false && "context" !in settings)
        assertEquals("REQUEST_RELEASE", asked.last().second["status"])

        val direct = CloudBrowser(this, "made-up-key", client, base)
        direct.begin()
        direct.go("https://example.com/")
        until { direct.address.startsWith("https://example.com") && !direct.loading }
        direct.js("document.body.innerHTML = '<form method=post action=/buy><button>Buy now</button></form><input type=password>'; return 1", emptyMap())
        val page = asDoc(direct.js(Script.TOOLS + "\n" + Script.READ, mapOf("from" to 0)))!!.text("text")
        val buy = Regex("\\[(\\d+) button: Buy now").find(page)!!.groupValues[1].toInt()
        assertEquals(Rules.Verdict.Ask("Buy now"), Rules.click(Rules.thing(asDoc(direct.js(Script.TOOLS + "\n" + Script.ABOUT, mapOf("n" to buy))))))
        direct.js("setTimeout(() => location.href = 'http://169.254.169.254/latest', 0); return 1", emptyMap())
        delay(700)
        assertFalse(direct.address, "169.254" in direct.address)
        assertNotNull(direct.picture())
        direct.close()
        there.close()
    }
}
