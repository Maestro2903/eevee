package com.eevee.android.alone

import java.io.IOException
import java.net.URI
import java.util.Base64
import java.util.TimeZone
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener

class CloudBrowser(private val scope: CoroutineScope, private val key: String, private val client: OkHttpClient = Straight.client, private val base: String = HOME) {
    sealed interface Decision {
        data object Go : Decision
        data class Secure(val to: String) : Decision
        data class No(val why: String) : Decision
    }

    private val http = client.within(25.0)
    private var socket: WebSocket? = null
    private val waiting = HashMap<Long, CompletableDeferred<Doc>>()
    private var next = 0L
    private var id = ""
    private var target = ""
    private var page = ""
    private var frame = ""
    private var world: Long? = null
    private val frames = HashSet<String>()
    private val closing = HashSet<String>()
    var loading = false; private set
    var latest: ByteArray? = null; private set
    var live: String? = null; private set
    var address = ""; private set
    var userActs = false
    var moved: (String) -> Unit = {}
    var says: (String) -> Unit = {}
    var fails: (String) -> Unit = {}
    var ended: () -> Unit = {}

    fun trusts(text: String?, schemes: Set<String>): String? {
        val url = runCatching { URI(text ?: return null) }.getOrNull() ?: return null
        val host = url.host?.lowercase() ?: return null
        if (url.scheme?.lowercase() !in schemes || url.rawUserInfo != null) return null
        return text.takeIf { host == "browserbase.com" || host.endsWith(".browserbase.com") || base != HOME && host == URI(base).host }
    }

    private suspend fun rest(method: String, path: String, body: Doc? = null): Any? {
        val request = asking("$base/$path", method, body?.body(), mapOf("X-BB-API-Key" to key)) ?: throw Trouble("Browserbase couldn’t be reached. Check your connection.")
        val (status, text) = try { http.open(request) { it.code to it.text() } } catch (_: IOException) {
            currentCoroutineContext().ensureActive()
            throw Trouble("Browserbase couldn’t be reached. Check your connection.")
        }
        throw when (status) {
            in 200..299 -> return doc(text) ?: list(text)
            401, 403 -> Trouble("Browserbase didn’t accept its key. Check it in Settings, under Connectors, on your Mac.")
            402 -> Trouble("There’s no browser time left on your Browserbase plan.")
            404 -> Trouble("Browserbase couldn’t find that.")
            429 -> Trouble("Too many browsers are open at Browserbase. Try again in a minute.")
            else -> Trouble("Browserbase isn’t working right now. Try again in a moment.")
        }
    }

    suspend fun begin(context: String? = null) {
        withContext(NonCancellable) { open(context) }
        if (currentCoroutineContext()[kotlinx.coroutines.Job]?.isActive == false) close()
        currentCoroutineContext().ensureActive()
    }

    private suspend fun open(context: String?) {
        val settings = mapOf("viewport" to mapOf("width" to 1280, "height" to 800), "blockAds" to true, "solveCaptchas" to false, "recordSession" to false, "logSession" to false) +
            if (context == null) emptyMap() else mapOf("context" to mapOf("id" to context, "persist" to true))
        val made = asDoc(rest("POST", "v1/sessions", mapOf("browserSettings" to settings, "timeout" to STAYS, "keepAlive" to false, "region" to region())))
        id = made?.text("id")?.takeIf { it.isNotEmpty() && it.all { c -> c.isLetterOrDigit() || c == '-' } } ?: throw Trouble("Browserbase couldn’t open a browser.")
        try {
            val at = trusts(made.text("connectUrl"), if (base == HOME) setOf("wss") else setOf("ws", "wss")) ?: throw Trouble("Browserbase couldn’t open a browser.")
            connect(at)
            attach()
            val views = try { asDoc(rest("GET", "v1/sessions/$id/debug")) } catch (_: Trouble) { null }
            live = trusts(views?.text("debuggerFullscreenUrl"), if (base == HOME) setOf("https") else setOf("http", "https"))
        } catch (e: Trouble) {
            close()
            throw e
        }
    }

    private fun connect(at: String) {
        val came = Channel<Doc>(Channel.UNLIMITED)
        val request = runCatching { Request.Builder().url(at.replaceFirst("ws", "http")).build() }.getOrNull() ?: throw Trouble("Browserbase couldn’t open a browser.")
        val line = client.newWebSocket(request, object : WebSocketListener() {
            override fun onMessage(webSocket: WebSocket, text: String) { doc(text)?.let(came::trySend) }
            override fun onClosing(webSocket: WebSocket, code: Int, reason: String) { webSocket.close(1000, null); came.close() }
            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) { came.close() }
        })
        socket = line
        scope.launch {
            for (said in came) {
                if (socket !== line) return@launch
                came(said)
            }
            if (socket !== line) return@launch
            close()
            ended()
        }
    }

    private suspend fun attach() {
        target = call("Target.getTargets", whole = true).docs("targetInfos").firstOrNull { it.text("type") == "page" }?.text("targetId") ?: call("Target.createTarget", mapOf("url" to "about:blank"), whole = true).text("targetId")
        page = call("Target.attachToTarget", mapOf("targetId" to target, "flatten" to true), whole = true).text("sessionId")
        if (page.isEmpty()) throw Trouble("Browserbase’s browser didn’t answer.")
        call("Page.enable")
        frame = call("Page.getFrameTree").doc("frameTree")?.doc("frame")?.text("id")?.ifEmpty { null } ?: target
        call("Fetch.enable", mapOf("patterns" to listOf(mapOf("resourceType" to "Document"))))
        call("Page.addScriptToEvaluateOnNewDocument", mapOf("source" to Script.WATCH, "worldName" to "eevee"))
        quietly { call("Browser.setDownloadBehavior", mapOf("behavior" to "deny"), whole = true) }
        call("Target.setAutoAttach", AUTO)
        call("Target.setDiscoverTargets", mapOf("discover" to true), whole = true)
        quietly { call("Page.startScreencast", mapOf("format" to "jpeg", "quality" to 50, "maxWidth" to 960, "maxHeight" to 600)) }
    }

    suspend fun close() {
        val line = socket
        val was = id
        socket = null
        id = ""
        page = ""
        world = null
        live = null
        latest = null
        loading = false
        address = ""
        frames.clear()
        closing.clear()
        val all = waiting.values.toList()
        waiting.clear()
        all.forEach { it.completeExceptionally(Trouble("The browser was closed.")) }
        line?.close(1000, null)
        if (was.isNotEmpty()) withContext(NonCancellable) { quietly { rest("POST", "v1/sessions/$was", mapOf("status" to "REQUEST_RELEASE")) } }
    }

    private suspend fun quietly(what: suspend () -> Unit) { try { what() } catch (_: Trouble) {} }

    private suspend fun call(method: String, given: Doc = emptyMap(), whole: Boolean = false, on: String? = null, wait: Double = 20.0): Doc {
        val line = socket ?: throw Trouble("The browser was closed.")
        next += 1
        val n = next
        val answer = CompletableDeferred<Doc>()
        waiting[n] = answer
        try {
            val all = mapOf("id" to n, "method" to method, "params" to given) + if (whole) emptyMap() else mapOf("sessionId" to (on ?: page))
            if (!line.send(all.json().toString())) throw Trouble("The connection to Browserbase was lost.")
            return withTimeoutOrNull((wait * 1000).toLong()) { answer.await() } ?: throw Trouble("The page didn’t answer in time.")
        } finally { waiting.remove(n) }
    }

    private fun tell(method: String, given: Doc = emptyMap(), whole: Boolean = false, on: String? = null) { scope.launch { quietly { call(method, given, whole, on) } } }

    private fun came(said: Doc) {
        said.long("id")?.let { n ->
            val one = waiting.remove(n) ?: return
            said.doc("error")?.let { one.completeExceptionally(Trouble(it.text("message").ifEmpty { "That didn’t work." })) } ?: one.complete(said.doc("result").orEmpty())
            return
        }
        val p = said.doc("params").orEmpty()
        val name = said.text("method")
        if (name == "Target.targetCreated" || name == "Target.targetInfoChanged") return popped(p.doc("targetInfo").orEmpty())
        val from = said.text("sessionId")
        if (name == "Target.attachedToTarget" && from.isNotEmpty() && (from == page || from in frames)) return met(p.text("sessionId").ifEmpty { return }, p.doc("targetInfo").orEmpty())
        if (from in frames) {
            if (name == "Fetch.requestPaused") stopped(p, from)
            return
        }
        if (from != page) return
        when (name) {
            "Page.frameNavigated" -> {
                val f = p.doc("frame") ?: return
                if (f["parentId"] != null) return
                frame = f.text("id").ifEmpty { frame }
                world = null
                address = f.text("url")
                moved(address)
            }
            "Page.navigatedWithinDocument" -> if (p.text("frameId") == frame) {
                address = p.text("url").ifEmpty { address }
                moved(address)
            }
            "Page.frameStartedLoading" -> if (p.text("frameId") == frame) loading = true
            "Page.frameStoppedLoading" -> if (p.text("frameId") == frame) loading = false
            "Page.javascriptDialogOpening" -> {
                says(p.text("message").cut(300))
                val harmless = p.text("type") in setOf("alert", "beforeunload")
                if (harmless || !userActs) tell("Page.handleJavaScriptDialog", mapOf("accept" to harmless))
            }
            "Page.screencastFrame" -> {
                latest = runCatching { Base64.getDecoder().decode(p.text("data")) }.getOrNull()?.takeIf { it.isNotEmpty() }
                val n = p["sessionId"] ?: 0
                scope.launch {
                    delay(400)
                    tell("Page.screencastFrameAck", mapOf("sessionId" to n))
                }
            }
            "Fetch.requestPaused" -> stopped(p)
        }
    }

    private fun met(new: String, about: Doc) {
        frames += new
        scope.launch {
            if (about.text("type") == "iframe") {
                try { call("Fetch.enable", mapOf("patterns" to listOf(mapOf("resourceType" to "Document"))), on = new) } catch (_: Trouble) { return@launch }
                quietly { call("Target.setAutoAttach", AUTO, on = new) }
            }
            quietly { call("Runtime.runIfWaitingForDebugger", on = new) }
        }
    }

    private fun stopped(p: Doc, other: String? = null) {
        val request = p.doc("request").orEmpty()
        val n = p.text("requestId")
        val main = other == null && p.text("frameId") == frame
        val url = request.text("url")
        val block = mapOf("requestId" to n, "errorReason" to "BlockedByClient")
        when (val said = decide(url, request.text("method").ifEmpty { "GET" }, main)) {
            Decision.Go -> scope.launch {
                val host = if ("://" in url) url.substringAfter("://").takeWhile { it !in "/?#" }.substringBeforeLast(':').lowercase() else ""
                if (host.isNotEmpty() && Rules.leadsInside(host)) {
                    if (main) fails("That address can’t be opened here.")
                    quietly { call("Fetch.failRequest", block, on = other) }
                } else quietly { call("Fetch.continueRequest", mapOf("requestId" to n), on = other) }
            }
            is Decision.Secure -> tell("Fetch.fulfillRequest", mapOf("requestId" to n, "responseCode" to 307, "responseHeaders" to listOf(mapOf("name" to "Location", "value" to said.to))), on = other)
            is Decision.No -> {
                if (main) fails(said.why)
                tell("Fetch.failRequest", block, on = other)
            }
        }
    }

    private fun popped(t: Doc) {
        val one = t.text("targetId")
        val url = t.text("url")
        if (t.text("type") != "page" || one.isEmpty() || one == target || one in closing || url.isEmpty() || url == "about:blank") return
        closing += one
        tell("Target.closeTarget", mapOf("targetId" to one), whole = true)
        if (Rules.openable(url)) scope.launch { go(url) }
    }

    suspend fun go(url: String) {
        try {
            val why = call("Page.navigate", mapOf("url" to url), wait = 30.0).text("errorText")
            if (why.isNotEmpty() && why != "net::ERR_ABORTED" && why != "net::ERR_BLOCKED_BY_CLIENT") fails("The page didn’t load: ${why.replace("net::ERR_", "").replace('_', ' ').lowercase()}")
        } catch (e: Trouble) { fails(e.words) }
    }

    suspend fun back() = quietly {
        val past = call("Page.getNavigationHistory")
        val at = past.int("currentIndex") ?: return@quietly
        val entry = past.docs("entries").getOrNull(at - 1)?.get("id") ?: return@quietly
        call("Page.navigateToHistoryEntry", mapOf("entryId" to entry))
    }

    suspend fun js(body: String, given: Doc): Any? {
        val names = given.keys.sorted()
        repeat(2) {
            try {
                val here = world ?: call("Page.createIsolatedWorld", mapOf("frameId" to frame, "worldName" to "eevee")).long("executionContextId").also { world = it } ?: return null
                val reply = call("Runtime.callFunctionOn", mapOf(
                    "functionDeclaration" to "async function(${names.joinToString(", ")}) {$body\n}", "executionContextId" to here, "arguments" to names.map { mapOf("value" to given[it]) }, "returnByValue" to true, "awaitPromise" to true,
                ))
                return if (reply["exceptionDetails"] != null) null else reply.doc("result")?.get("value")
            } catch (_: Trouble) { world = null }
        }
        return null
    }

    suspend fun picture(): String? = try { call("Page.captureScreenshot", mapOf("format" to "jpeg", "quality" to 60)).text("data").ifEmpty { null } } catch (_: Trouble) { null }

    companion object {
        const val HOME = "https://api.browserbase.com"
        private const val STAYS = 1800
        private val AUTO = mapOf("autoAttach" to true, "waitForDebuggerOnStart" to true, "flatten" to true)

        fun region(east: Double = TimeZone.getDefault().getOffset(System.currentTimeMillis()) / 3_600_000.0) = if (east < -6.5) "us-west-2" else if (east < -1.5) "us-east-1" else if (east < 4.6) "eu-central-1" else "ap-southeast-1"

        fun decide(url: String, method: String, main: Boolean): Decision {
            val scheme = url.substringBefore(':').lowercase()
            if (!main) return if (scheme in setOf("about", "data", "blob") || Rules.openable(url)) Decision.Go else Decision.No("")
            if (url == "about:blank") return Decision.Go
            if (!Rules.openable(url)) return Decision.No("That address can’t be opened here.")
            if (scheme != "http") return Decision.Go
            val rest = url.substringAfter("://")
            val place = rest.takeWhile { it !in "/?#" }
            if (method == "GET" && (':' !in place || place.endsWith(":80"))) return Decision.Secure("https://" + place.removeSuffix(":80") + rest.drop(place.length))
            return Decision.No("That page isn’t encrypted, so it can’t be opened here.")
        }
    }
}
