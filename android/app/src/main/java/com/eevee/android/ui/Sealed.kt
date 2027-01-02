package com.eevee.android.ui

import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.os.Handler
import android.os.Looper
import android.view.View
import android.view.ViewGroup
import android.webkit.PermissionRequest
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.webkit.ProxyConfig
import androidx.webkit.ProxyController
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import java.io.ByteArrayInputStream
import java.util.UUID
import com.eevee.android.core.isLive
import org.json.JSONObject

object Sealed {
    const val RULES = "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data: blob:; font-src data:; media-src data: blob:; connect-src 'none'; frame-src 'none'; child-src 'none'; worker-src 'none'; object-src 'none'; form-action 'none'; base-uri 'none'; frame-ancestors 'none'; webrtc 'block'; require-trusted-types-for 'script'; trusted-types default; sandbox allow-scripts"
    const val MOST = 200_000
    val works get() = WebViewFeature.isFeatureSupported(WebViewFeature.PROXY_OVERRIDE) && WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER) && WebViewFeature.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT)

    val bridge = """
        (() => {
          const port = window.card, send = m => { try { port?.postMessage(JSON.stringify(m)) } catch {} };
          for (const n of ["RTCPeerConnection", "webkitRTCPeerConnection", "WebTransport", "WebSocket", "EventSource", "open"]) { try { Object.defineProperty(window, n, { value: undefined, configurable: false, writable: false }) } catch {} }
          const apart = Function.prototype.call.bind.bind(Function.prototype.call), lower = apart(String.prototype.toLowerCase), cut = apart(String.prototype.slice), find = apart(String.prototype.indexOf), last = apart(String.prototype.lastIndexOf), code = apart(String.prototype.charCodeAt);
          const shut = { __proto__: null, link: 1, iframe: 1, frame: 1, frameset: 1, object: 1, embed: 1, base: 1, meta: 1, portal: 1, fencedframe: 1 };
          const plain = n => { const l = lower(n); return cut(l, last(l, ":") + 1) };
          const named = n => { const s = `${'$'}{n}`; return shut[plain(s)] ? "x-" + plain(s) : s };
          const clean = all => {
            const s = `${'$'}{all}`;
            let out = "", at = 0;
            for (;;) {
              const open = find(s, "<", at);
              if (open < 0) return out + cut(s, at);
              const from = code(s, open + 1) === 47 ? open + 2 : open + 1;
              let end = from;
              for (let c = code(s, end); c === c && c > 32 && c !== 47 && c !== 62 && c !== 60; c = code(s, end)) end++;
              const name = cut(s, from, end);
              out += cut(s, at, from) + (shut[plain(name)] ? "x-" + plain(name) : name);
              at = end;
            }
          };
          const fix = (o, k, value) => { try { Object.defineProperty(o, k, { value, configurable: false, writable: false }) } catch {} };
          for (const o of [Element, ShadowRoot, Document, DocumentFragment, Range]) for (const at of [o, o.prototype]) for (const k of Object.getOwnPropertyNames(at)) if (/html/i.test(k) && !["innerHTML", "outerHTML", "insertAdjacentHTML"].includes(k)) fix(at, k, undefined);
          window.trustedTypes?.createPolicy("default", { createHTML: clean, createScript: s => s, createScriptURL: () => null });
          const D = Document.prototype, one = apart(D.createElement), other = apart(D.createElementNS);
          fix(D, "createElement", function createElement(n) { return one(this, named(n)) });
          fix(D, "createElementNS", function createElementNS(s, n) { return other(this, s, named(n)) });
          fix(D, "write", undefined);
          fix(D, "writeln", undefined);
          fix(DOMImplementation.prototype, "createDocument", undefined);
          fix(CustomElementRegistry.prototype, "define", undefined);
          for (const n of ["DOMParser", "XSLTProcessor", "Sanitizer"]) fix(window, n, undefined);
          if (window.top !== window) return;
          Object.defineProperty(window, "eevee", { value: Object.freeze({ ask: t => send({ ask: String(t).slice(0, 400) }) }) });
          addEventListener("error", e => send({ error: `${'$'}{e.message || "error"}${'$'}{e.lineno ? " (line " + e.lineno + ")" : ""}` }));
          addEventListener("unhandledrejection", e => send({ error: String(e.reason).slice(0, 300) }));
          const begin = () => {
            const card = document.getElementById("card");
            if (!card) return setTimeout(begin, 20);
            const tell = () => send({ height: Math.ceil(card.getBoundingClientRect().height) });
            new ResizeObserver(tell).observe(card);
            tell();
          };
          begin();
        })();
    """.trimIndent()

    private val look = """
        :root{color-scheme:light dark;--text:#211F26;--muted:#65636D;--page:#FEFDFF;--soft:rgba(33,31,38,.055);--line:rgba(33,31,38,.13);--marker:#6E4FC6;--on-marker:#FFFFFF;--good:#2A7F9E;--bad:#B3316B;--c1:#6E4FC6;--c2:#2A9BC9;--c3:#C2408F;--c4:#4A6FD8;--c5:#B98A00;--c6:#8E8C99;}
        @media (prefers-color-scheme:dark){:root{--text:#EEEEF0;--muted:#B5B2BC;--page:#121116;--soft:rgba(255,255,255,.07);--line:rgba(255,255,255,.15);--marker:#CDB4F2;--on-marker:#1A1326;--good:#6FC3E2;--bad:#EE8DBA;--c1:#8B68E6;--c2:#38A8DE;--c3:#D9569B;--c4:#4C78E8;--c5:#B39128;--c6:#8E8C99;}}
        *{box-sizing:border-box}html,body{margin:0;background:transparent;color:var(--text);font:400 15px/1.5 system-ui,sans-serif;-webkit-text-size-adjust:100%;overflow-x:hidden}
        #card{padding:10px 16px 16px;overflow-wrap:anywhere}#card>*:first-child{margin-top:0}#card>*:last-child{margin-bottom:0}
        h1,h2,h3{font-weight:600;line-height:1.3;margin:16px 0 8px}h1{font-size:19px}h2{font-size:17px}h3{font-size:15px}p{margin:8px 0}small,.small{font-size:13px;color:var(--muted)}
        svg{max-width:100%;height:auto;display:block}svg text{fill:var(--text);font:400 13px system-ui}canvas{max-width:100%}
        button,select,input,textarea{font:inherit;color:var(--text)}
        button{min-height:40px;padding:8px 16px;border:0;border-radius:20px;background:var(--soft);font-weight:500;cursor:pointer}button:active{opacity:.7}button.main{background:var(--marker);color:var(--on-marker)}button:disabled{opacity:.4}
        input[type=text],input[type=number],input[type=search],input:not([type]),select,textarea{min-height:40px;padding:8px 12px;border:0;border-radius:12px;background:var(--soft);max-width:100%;appearance:none}
        input[type=range],input[type=checkbox],input[type=radio],progress{accent-color:var(--marker)}input[type=range]{width:100%;min-height:32px}
        :focus-visible{outline:2px solid var(--marker);outline-offset:2px}
        table{border-collapse:collapse;width:100%}th{text-align:left;font-weight:500;font-size:13px;color:var(--muted)}th,td{padding:8px 12px 8px 0;border-bottom:1px solid var(--line)}tr:last-child td{border-bottom:0}
        @media (prefers-reduced-motion:reduce){*{animation:none!important;transition:none!important}}
    """.trimIndent()

    private val SHUT = Regex("<(/?)(?:[\\w.-]+:)?(link|iframe|frame|frameset|object|embed|base|meta|portal|fencedframe)(?=[\\s/>]|$)", RegexOption.IGNORE_CASE)
    fun clean(html: String) = SHUT.replace(html, "<$1x-$2")

    fun page(html: String) = "<!DOCTYPE html><html><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width,initial-scale=1\"><style>$look</style></head><body><div id=\"card\">${clean(html)}</div></body></html>"
}

@SuppressLint("RequiresFeature")
object Wall {
    private val LET = listOf("youtube-nocookie.com", "youtube.com", "google.com", "gstatic.com", "doubleclick.net", "ytimg.com", "googlevideo.com", "ggpht.com", "googleusercontent.com")
    private var up = false
    private val waits = mutableListOf<() -> Unit>()

    fun shut(then: () -> Unit) {
        if (up && waits.isEmpty()) { then(); return }
        waits += then
        if (up) return
        up = true
        val rules = ProxyConfig.Builder().addProxyRule("http://127.0.0.1:1").removeImplicitRules()
        for (one in LET) rules.addBypassRule(one).addBypassRule("*.$one")
        ProxyController.getInstance().setProxyOverride(rules.build(), { Handler(Looper.getMainLooper()).post(it) }) { if (up) waits.toList().also { waits.clear() }.forEach { it() } }
    }

    fun open(then: () -> Unit) {
        if (!up) { then(); return }
        up = false
        waits.clear()
        ProxyController.getInstance().clearProxyOverride({ Handler(Looper.getMainLooper()).post(it) }, then)
    }
}

private fun nothing() = WebResourceResponse("text/plain", "utf-8", 403, "Shut", emptyMap(), ByteArrayInputStream(ByteArray(0)))

@SuppressLint("SetJavaScriptEnabled")
private fun WebView.close(network: Boolean) {
    layoutParams = ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
    setBackgroundColor(Color.TRANSPARENT)
    isVerticalScrollBarEnabled = false
    isHorizontalScrollBarEnabled = false
    settings.apply {
        javaScriptEnabled = true
        blockNetworkLoads = !network
        blockNetworkImage = !network
        allowFileAccess = false
        allowContentAccess = false
        javaScriptCanOpenWindowsAutomatically = false
        setSupportMultipleWindows(false)
        setGeolocationEnabled(false)
        saveFormData = false
    }
}

fun WebView.end() {
    stopLoading()
    loadUrl("about:blank")
    (parent as? ViewGroup)?.removeView(this)
    destroy()
}

private abstract class Shut : WebChromeClient() { override fun onPermissionRequest(request: PermissionRequest) = request.deny() }

@SuppressLint("RequiresFeature")
class SealedWeb(context: Context, private val grew: (Int) -> Unit, private val asked: (String) -> Unit, private val broke: (String) -> Unit) : WebView(context) {
    private val host = "${UUID.randomUUID()}.invalid"
    private var html = ""
    private var over = false

    override fun destroy() {
        over = true
        super.destroy()
    }

    init {
        close(network = false)
        settings.mediaPlaybackRequiresUserGesture = true
        WebViewCompat.addDocumentStartJavaScript(this, Sealed.bridge, setOf("*"))
        WebViewCompat.addWebMessageListener(this, "card", setOf("*")) { _, message, _, main, _ -> if (main) came(message.data.orEmpty()) }
        webChromeClient = object : Shut() {}
        webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest) = true
            override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse {
                if (!request.isForMainFrame || request.url.host != host || request.url.path != "/card" || request.method != "GET") return nothing()
                val about = mapOf("Content-Security-Policy" to Sealed.RULES, "Referrer-Policy" to "no-referrer", "X-DNS-Prefetch-Control" to "off", "Cache-Control" to "no-store")
                return WebResourceResponse("text/html", "utf-8", 200, "OK", about, ByteArrayInputStream(Sealed.page(html).toByteArray()))
            }
            override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean { broke("it used too much memory"); end(); return true }
        }
    }

    fun show(new: String) {
        if (new == html) return
        html = new
        Wall.shut { if (!over) loadUrl("https://$host/card") }
    }

    private fun came(text: String) {
        if (text.length > 4000) return
        val said = runCatching { JSONObject(text) }.getOrNull() ?: return
        said.optDouble("height").takeIf { it.isFinite() }?.let { grew(it.toInt().coerceIn(40, 1600)) }
        (said.opt("ask") as? String)?.trim()?.take(400)?.takeIf { it.isNotEmpty() }?.let(asked)
        (said.opt("error") as? String)?.take(300)?.let(broke)
    }
}

private val TUBE = listOf("youtube-nocookie.com", "youtube.com", "google.com", "gstatic.com", "doubleclick.net")
private fun within(host: String?, all: List<String>) = host != null && all.any { host == it || host.endsWith(".$it") }

class TubeWeb(context: Context, code: String, private val fills: (View?, WebChromeClient.CustomViewCallback?) -> Unit) : WebView(context) {
    init {
        require(CODE.matches(code))
        close(network = true)
        setBackgroundColor(Color.BLACK)
        settings.domStorageEnabled = true
        settings.mediaPlaybackRequiresUserGesture = false
        webChromeClient = object : Shut() {
            override fun onShowCustomView(view: View, callback: CustomViewCallback) = fills(view, callback)
            override fun onHideCustomView() = fills(null, null)
        }
        webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                val to = request.url
                if (!request.isForMainFrame) return to.scheme != "about" && !(to.scheme == "https" && within(to.host, TUBE))
                if (request.hasGesture() && to.scheme == "https" && within(to.host, TUBE)) runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, to)) }
                return true
            }
            override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean { end(); return true }
        }
        val page = """
            <!DOCTYPE html><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="referrer" content="strict-origin-when-cross-origin">
            <style>html,body{margin:0;height:100%;background:#000;overflow:hidden}iframe{border:0;width:100%;height:100%;display:block}</style>
            <iframe src="https://www.youtube-nocookie.com/embed/$code?playsinline=1&autoplay=1&rel=0&origin=$HOME" allow="autoplay; encrypted-media; picture-in-picture; fullscreen" allowfullscreen referrerpolicy="strict-origin-when-cross-origin"></iframe>
        """.trimIndent()
        loadDataWithBaseURL("$HOME/", page, "text/html", "utf-8", null)
    }

    companion object {
        val CODE = Regex("[\\w-]{11}")
        private const val HOME = "https://com.eevee.android"
    }
}

class LiveWeb(context: Context, address: String) : WebView(context) {
    init {
        close(network = true)
        settings.domStorageEnabled = true
        webChromeClient = object : Shut() {}
        webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest) = request.url.scheme !in setOf("about", "blob") && !isLive(request.url.toString())
            override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean { end(); return true }
        }
        if (isLive(address)) Wall.open { loadUrl(address) }
    }
}
