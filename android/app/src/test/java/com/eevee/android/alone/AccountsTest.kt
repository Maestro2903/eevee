package com.eevee.android.alone

import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class Shore(private val ai: (Asked) -> ByteArray = { ByteArray(0) }) {
    class Held(val sealed: String, val turn: Long)
    var turn = 0L
    val held = LinkedHashMap<String, Held>()
    @Volatile var down = false
    var renewals = 0
    var refresh = "r0"
    var access = "a0"
    var refuses = false
    var open = false
    val heard = mutableListOf<Doc>()
    private val lock = Lock.of(LOCK)!!
    val company = Company { r, _ -> answer(r) }

    fun put(name: String, spec: Doc, kept: Map<String, String>) { turn += 1; held[name] = Held(CloudLogins.seal(CloudLogins.Row(name, 0, spec, kept, System.currentTimeMillis() + turn), lock), turn) }
    fun kept(name: String) = held[name]?.let { CloudLogins.open(it.sealed, name, lock) }?.kept.orEmpty()
    fun spec(name: String) = held[name]?.let { CloudLogins.open(it.sealed, name, lock) }?.spec.orEmpty()

    private fun answer(r: Asked): Reply = when (r.host) {
        "relay.example" -> {
            val name = r.path.substringAfterLast('/')
            val now = held[name]
            val sealed = r.body["sealed"] as? String
            if (down) Reply(503, emptyMap<String, Any?>()) else if (name == "logins") Reply(200, mapOf("items" to held.map { mapOf("name" to it.key, "sealed" to it.value.sealed, "turn" to it.value.turn) }))
            else if (now == null) Reply(404, emptyMap<String, Any?>()) else if (sealed == null) Reply(200, mapOf("name" to name, "sealed" to now.sealed, "turn" to now.turn))
            else if (now.turn != r.body.long("was")) Reply(409, emptyMap<String, Any?>()) else { turn += 1; held[name] = Held(sealed, turn); Reply(200, mapOf("turn" to turn)) }
        }
        "id.example.com" -> {
            renewals += 1
            if (refuses) Reply(400, mapOf("error" to "invalid_grant")) else { refresh = "r$renewals"; access = "a$renewals"; Reply(200, mapOf("access_token" to access, "refresh_token" to refresh, "expires_in" to 3600)) }
        }
        "mcp.example.com" -> if (!open && r.header("Authorization") != "Bearer $access") Reply(401, emptyMap<String, Any?>()) else {
            heard += r.body
            fun said(result: Doc) = Reply(200, mapOf("jsonrpc" to "2.0", "id" to r.body["id"], "result" to result))
            when (r.body.text("method")) {
                "initialize" -> said(mapOf("protocolVersion" to "2025-06-18"))
                "tools/list" -> said(mapOf("tools" to listOf(
                    mapOf("name" to "find", "description" to "Find notes", "annotations" to mapOf("readOnlyHint" to true), "inputSchema" to mapOf("type" to "object", "properties" to mapOf("q" to mapOf("type" to "string")), "required" to listOf("q"))),
                    mapOf("name" to "add.note", "description" to "Add a note", "inputSchema" to mapOf("type" to "object", "properties" to mapOf("text" to mapOf("type" to "string")))),
                )))
                "tools/call" -> said(mapOf("content" to listOf(mapOf("type" to "text", "text" to "Plan for Friday. The key is sk-ant-" + "b".repeat(24)))))
                else -> Reply(202, ByteArray(0))
            }
        }
        else -> Reply(200, ai(r))
    }
}

const val SLOT = "u/tokens/1"
val NOTES: Doc = mapOf("name" to "Notes", "url" to "https://mcp.example.com/mcp", "token" to "", "headers" to emptyMap<String, Any?>())
fun state(access: String = "old", refresh: String = "r0", until: Double = 0.0, lock: Any? = null, place: String = "https://id.example.com/token"): String = mapOf(
    "version" to 1, "context" to mapOf("server_url" to "https://mcp.example.com/mcp", "account" to null), "authorization_id" to "a", "lock" to lock, "failure" to null, "odd" to "kept",
    "tokens" to mapOf("access_token" to access, "refresh_token" to refresh, "expires_at" to until, "resource" to "https://mcp.example.com/mcp", "authorization_server" to mapOf("token_endpoint" to place), "client" to mapOf("client_id" to "c", "client_secret" to "made-up")),
).json().toString()

class AccountsTest {
    private val keys = OwnKeys.of(given("claude"))!!

    @Test fun accountsLockedOnTheMacOpenHere() {
        val swift = repo("phone/EeveeTests/OwnAccountsTests.swift").readText()
        val sealed = Regex("accountsLockedOnTheMacOpenHere[\\s\\S]{0,120}sealed = \"([^\"]+)\"").find(swift)!!.groupValues[1]
        val lock = Lock.of(LOCK)!!
        val inside = CloudLogins.open(sealed, "plug-n", lock)!!
        assertTrue(inside.spec["name"] == "Nötes" && OwnServices.read(inside.kept[SLOT]!!)!!.refresh == "r" && inside.n == 7L)
        assertEquals("ac0028231da9d0648e2b611882658b23", lock.tag("login"))
        assertTrue(CloudLogins.open(sealed, "spotify", lock) == null && KeptChat.open(sealed, "plug-n", lock) == null)
    }

    @Test fun aSignInIsRenewedByOneAtATime() = running {
        val shore = Shore()
        val logins = CloudLogins.of(this, PAIRING, LOCK, shore.company.client)!!
        logins.pause = 40
        shore.put("plug-n", NOTES, mapOf(SLOT to state(lock = mapOf("id" to "mac", "expires_at" to nowSecs() + 60))))
        assertEquals(listOf("Notes"), OwnServices.names(logins.all()).map { it.first })
        val way = CloudLogins.Way(SLOT, OwnServices::read, OwnServices::hold, OwnServices::free, { throw AssertionError("the Mac is renewing it") }, "again")
        val waits = async { logins.pass("plug-n", way) }
        delay(150)
        shore.put("plug-n", NOTES, mapOf(SLOT to state("from the Mac", "r8", nowSecs() + 3600)))
        assertEquals("from the Mac", waits.await())
        shore.put("plug-n", NOTES, mapOf(SLOT to state()))
        logins.all(0.0)
        var renewals = 0
        val real = CloudLogins.Way(SLOT, OwnServices::read, OwnServices::hold, OwnServices::free, { held ->
            assertTrue(OwnServices.read(held)!!.busyUntil!! > nowSecs() + 60 && shore.kept("plug-n")[SLOT] == held)
            delay(100)
            renewals += 1
            state("new", "r1", nowSecs() + 3600)
        }, "again")
        val two = listOf(async { logins.pass("plug-n", real) }, async { logins.pass("plug-n", real) }).map { it.await() }
        assertTrue(two == listOf("new", "new") && renewals == 1 && OwnServices.read(shore.kept("plug-n")[SLOT]!!)!!.refresh == "r1" && !logins.owes)
        assertTrue(shore.company.asked.none { "id.example.com" in it.text || "refresh_token" in it.text })
        shore.down = true
        assertTrue(runCatching { logins.pass("plug-n", real, "new") }.exceptionOrNull() is Trouble && renewals == 1)
    }

    @Test fun whatWasRenewedIsKeptUntilTheRelayHasIt() = running {
        val shore = Shore()
        var kept: String? = null
        fun made() = CloudLogins.of(this, PAIRING, LOCK, shore.company.client, { kept }) { kept = it }!!.also { it.waits = listOf(0.0, 0.02); it.pause = 20 }
        fun read(text: String) = doc(text)!!.let { CloudLogins.Pass(it["access"] as? String, it.number("until"), it["refresh"] as? String, it.number("busy")) }
        shore.put("spotify", mapOf("client" to "c"), mapOf("tokens" to """{"refresh":"r0"}"""))
        val way = CloudLogins.Way("tokens", ::read, { """{"refresh":"r0","busy":9e12}""" }, { it }, { shore.down = true; """{"refresh":"r1","access":"a1","until":9e12}""" }, "again")
        assertEquals("a1", made().pass("spotify", way))
        assertTrue("busy" in shore.kept("spotify")["tokens"]!! && "r1" in kept!!)
        shore.down = false
        val next = made()
        assertEquals("a1", next.pass("spotify", way))
        assertTrue(read(shore.kept("spotify")["tokens"]!!).refresh == "r1" && "r1" !in kept!!)
        val old = shore.held["spotify"]!!
        shore.put("spotify", mapOf("client" to "c"), mapOf("tokens" to """{"refresh":"r2"}"""))
        assertTrue("r2" in next.fresh("spotify").kept["tokens"]!!)
        shore.held["spotify"] = Shore.Held(old.sealed, 99)
        assertTrue("the relay can’t bring an old one back", runCatching { next.fresh("spotify") }.exceptionOrNull() is Trouble)
    }

    @Test fun whatWasRenewedGoesOutByItselfButNotOverAnothersHold() = running {
        val shore = Shore()
        var kept: String? = null
        val logins = CloudLogins.of(this, PAIRING, LOCK, shore.company.client, { kept }) { kept = it }!!
        logins.waits = listOf(0.0)
        fun read(text: String) = doc(text)!!.let { CloudLogins.Pass(it["access"] as? String, it.number("until"), it["refresh"] as? String, it.number("busy")) }
        shore.put("spotify", emptyMap(), mapOf("tokens" to """{"refresh":"r0"}"""))
        val way = CloudLogins.Way("tokens", ::read, { """{"refresh":"r0","busy":9e12}""" }, { it }, { shore.down = true; """{"refresh":"r1","access":"a1","until":9e12}""" }, "again")
        logins.pass("spotify", way)
        shore.down = false
        shore.put("spotify", emptyMap(), mapOf("tokens" to """{"refresh":"r0","busy":${nowSecs() + 1},"by":"mac"}"""))
        logins.deliver(listOf(0.0))
        assertTrue(logins.owes && "r1" !in shore.kept("spotify")["tokens"]!!)
        shore.put("spotify", emptyMap(), mapOf("tokens" to """{"refresh":"r0"}"""))
        logins.deliver(listOf(0.0))
        assertTrue(!logins.owes && "r1" in shore.kept("spotify")["tokens"]!!)
    }

    @Test fun aServiceIsUsedAndAsksBeforeItChanges() = running {
        for (yes in listOf(true, false, null)) {
            var n = 0
            val shore = Shore { r ->
                assertEquals("no web search in here", listOf("add_note", "find"), r.body.docs("tools").map { it["name"] })
                n += 1
                listOf(uses("find", """{"q":"milk"}"""), uses("add_note", """{"text":"Buy milk"}"""), says("It’s there."))[minOf(n, 3) - 1]
            }
            shore.put("plug-n", NOTES, mapOf(SLOT to state()))
            val logins = CloudLogins.of(this, PAIRING, LOCK, shore.company.client)!!
            val asked = mutableListOf<Map<String, String>>()
            val said = OwnServices(logins, shore.company.client) { verb, fields -> assertEquals("tool", verb); asked += fields; yes }.use("notes", "Add buy milk", keys)
            val did = shore.heard.any { it.doc("params")?.get("name") == "add.note" }
            assertEquals(yes == true, did)
            assertEquals(listOf(mapOf("app" to "Notes", "action" to "add.note", "details" to "text: Buy milk")), asked)
            assertTrue(said, if (yes == true) said == "It’s there." else if (yes == false) "said no" in said else "didn’t answer" in said)
            val sent = shore.company.asked.filter { it.host == "api.anthropic.com" }.joinToString { it.text }
            assertTrue("sk-ant-bbbb" !in sent && "left out by Eevee" in sent)
            assertEquals(1, shore.renewals)
            assertEquals("kept", doc(shore.kept("plug-n")[SLOT])!!["odd"])
        }
    }

    @Test fun aServiceOnlyGetsItsSignInOverAnEncryptedLine() = running {
        val shore = Shore()
        val logins = CloudLogins.of(this, PAIRING, LOCK, shore.company.client)!!
        val services = OwnServices(logins, shore.company.client)
        for (url in listOf("http://mcp.example.com/mcp", "https://me:pw@mcp.example.com/", "file:///etc/passwd", "")) {
            shore.put("plug-n", mapOf("name" to "Notes", "url" to url), mapOf(SLOT to state()))
            logins.all(0.0)
            assertTrue(url, runCatching { services.use("Notes", "x", keys) }.exceptionOrNull() is Trouble)
        }
        shore.put("plug-n", NOTES, mapOf(SLOT to state(place = "http://id.example.com/token")))
        logins.all(0.0)
        assertTrue(runCatching { services.use("Notes", "x", keys) }.exceptionOrNull() is Trouble)
        assertTrue(shore.company.asked.none { it.host in setOf("id.example.com", "mcp.example.com") })
        shore.put("plug-n", NOTES, mapOf(SLOT to state()))
        shore.refuses = true
        logins.all(0.0)
        assertTrue("signing in again" in runCatching { services.use("Notes", "x", keys) }.exceptionOrNull()!!.message!!)
        assertNull("and it isn’t left locked", OwnServices.read(shore.kept("plug-n")[SLOT]!!)!!.busyUntil)
        assertEquals("a › b c: x  y\nn: 2", OwnServices.spelled(mapOf("a" to mapOf("b_c" to "x" + " ".repeat(900) + "y"), "n" to 2)))
        assertNull(OwnServices.spelled(mapOf("a" to List(12) { "z".repeat(1400) })))
    }

    @Test fun aServiceThatMovesOnlyMovesWithinItself() = running {
        for ((to, goes) in listOf("/mcp/" to true, "https://evil.example/mcp" to false, "http://mcp.example.com/x" to false)) {
            val company = Company { r, _ -> if (r.path == "/mcp") Reply(307, headers = mapOf("Location" to to)) else Reply(200, mapOf("id" to r.body["id"], "result" to mapOf("protocolVersion" to "1", "tools" to emptyList<Any?>()))) }
            val line = ServiceLine(OwnServices.safe("https://mcp.example.com/mcp")!!, "Notes", mapOf("Authorization" to "Bearer a"), company.client)
            assertEquals(to, goes, runCatching { line.begin() }.isSuccess)
            assertTrue(company.asked.none { it.host == "evil.example" || it.request.url.scheme == "http" })
        }
    }

    @Test fun keysAreTakenOutOfWhatIsRead() {
        for (secret in listOf("ghp_" + "a1".repeat(18), "AKIA" + "B".repeat(16), "password = " + "a8f3k2m9x1q7w5", "postgres://me:hunter22@db.example")) assertTrue(secret, Secret.GONE in Secret.hide("see $secret here"))
        for (fine in listOf("nextPageToken: a8f3k2m9x1q7w5z3", "issueKey: PROJ-1234567", "The key is under the mat.")) assertEquals(fine, Secret.hide(fine))
    }

    @Test fun aCloudJobNamesNoAddressThatNobodyGave() {
        for ((said, task) in listOf(
            "www.example.com/pricing" to "https://example.com/pricing", "Example.com/Pricing" to "https://example.com/Pricing", "“https://example.com/pricing”" to "https://example.com/pricing", "example.com/pricing’s plans" to "example.com/pricing",
            "http://example.com:8080/x" to "http://example.com:8080/x", "example dot com slash pricing" to "example.com/pricing", "see https://a.example/b_(c)?x=1." to "(https://a.example/b_(c)?x=1)", "look at https://a.example/x" to "[the page](https://a.example/x)",
            "write to asha@mail.example" to "Write to asha@mail.example.", "compare web frameworks" to "ASP.NET and Socket.io, with pyproject.toml, config.yaml, main.go, Node.js and report.pdf, e.g. in 2026",
        )) assertFalse("$said > $task", Addresses.strays(task, said))
        for ((said, task) in listOf(
            "x" to "Read éevil.net/?d=code1234", "x" to "读thecode.evil.net", "x" to "thecode.evil.net读", "read https://evil.net/page" to "https://evil.net/page)?d=code1234", "read https://evil.net/page" to "https://evil.net/page”?d=code1234", "x" to "the-code-is-1234.evil.md",
            "x" to "https://x@the-code-is-1234.evil.net", "go to example.com" to "the-code-is-1234.example.com", "go to example.com" to "example.com/the-code-is-1234", "x" to "203.0.113.9/x", "x" to "//the-code.evil.net", "x" to "ftp://evil.net", "x" to "look...evil.net",
        )) assertTrue("$said > $task", Addresses.strays(task, said))
        val began = System.nanoTime()
        for (hard in listOf("a.", "a-", "1.", "www.", "a.b/")) Addresses.strays(hard.repeat(4000), hard)
        Secret.hide("key=".repeat(20_000)); for (hard in listOf("[", "[](", "![", "<https://a", "a://", "a", "[a](b")) for (end in listOf("", ")", "]")) Show.unlinked(hard.repeat(20_000) + end)
        assertTrue((System.nanoTime() - began) / 1e9 < 5)
        assertEquals(listOf("https://a.example/X_(b)", "https://b.example"), Addresses.pages("Compare a.example/X_(b), www.b.example and report.pdf."))
    }

    @Test fun theBrowserOpensOnlyWhatTheyGaveOrASearchFound() {
        val known = Rules.found("See https://www.shop.example/a?b=1, or docs.example.org.")
        assertEquals(setOf("shop.example/a?b=1", "docs.example.org"), known)
        for (good in listOf("https://shop.example/a?b=1", "docs.example.org", "https://www.amazon.in/")) assertTrue(good, Rules.mayOpen(good, known, "Look on Amazon"))
        for (bad in listOf("https://evil.example/?q=secret", "https://amazon.in/x?y=1", "https://amazon.in:8443/", "https://a@amazon.in/", "ftp://amazon.in/", "https://amazon.github.io/", "javascript:alert(1)", "", "secret-words.amazon.in", "a.b.amazon.in")) assertFalse(bad, Rules.mayOpen(bad, known, "Look on Amazon"))
        assertEquals(Rules.Verdict.Ask("Place order"), Rules.click(Rules.Thing("button", "Place order", "Place order", submits = true, post = true, form = true)))
        assertTrue(Rules.fill(Rules.Thing("box", secret = true), false) is Rules.Verdict.No && Rules.click(Rules.Thing("button", "Kaufen", "Jetzt kaufen")) is Rules.Verdict.Ask && Rules.click(Rules.Thing("button", "Next page", "Next page")) == Rules.Verdict.Go)
        for (inner in listOf("http://192.168.1.1/", "http://127.0.0.1", "http://[::1]/", "http://printer.local/", "http://2130706433/", "http://0x7f.1/", "http://localhost/", "https://10.0.0.1.nip.io/", "http://router/", "https://a:b@shop.example/")) assertFalse(inner, Rules.openable(inner))
        assertTrue(Rules.openable("https://shop.example/a?q=x|y") && Rules.openable("https://8.8.8.8/") && Rules.familiar("Next page") && !Rules.familiar("Xqzptl"))
        assertTrue(Rules.inside(java.net.InetAddress.getByName("2002:c0a8:101::1").address) && !Rules.inside(java.net.InetAddress.getByName("2002:5db8:d822::1").address))
        assertTrue(Rules.inside(java.net.InetAddress.getByName("::ffff:10.0.0.1").address) && Rules.inside(java.net.InetAddress.getByName("fd00::1").address) && !Rules.inside(java.net.InetAddress.getByName("8.8.8.8").address))
        assertEquals(CloudBrowser.Decision.Secure("https://shop.example/a?b"), CloudBrowser.decide("http://shop.example/a?b", "GET", true))
        assertTrue(CloudBrowser.decide("http://shop.example/", "POST", true) is CloudBrowser.Decision.No && CloudBrowser.decide("http://shop.example:8080/", "GET", true) is CloudBrowser.Decision.No && CloudBrowser.decide("file:///etc/passwd", "GET", true) is CloudBrowser.Decision.No)
        assertTrue(CloudBrowser.decide("data:text/html,x", "GET", false) == CloudBrowser.Decision.Go && CloudBrowser.decide("http://10.0.0.1/", "GET", false) is CloudBrowser.Decision.No)
        assertNotNull(Own.ours("https://www.browserbase.com/x").takeIf { it && !Own.ours("https://browserbase.com.evil.example/") && !Own.ours("http://browserbase.com/") })
    }
}
