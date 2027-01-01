import SwiftUI
import WebKit

#if os(macOS)
private typealias Native = NSViewRepresentable
#else
private typealias Native = UIViewRepresentable
#endif

struct Interactive: Equatable {
    let title, html: String
    let busy: Bool

    init(title: String, html: String, busy: Bool = false) { (self.title, self.html, self.busy) = (title, html, busy) }

    init?(_ data: [String: Any]) {
        guard let html = data["html"] as? String, html.utf8.count < 200_000 else { return nil }
        self.init(title: data["title"] as? String ?? "", html: html, busy: data["status"] as? String == "loading")
    }
}

enum SealedPage {
    static let scheme = "eevee-card"
    static let rules = [
        "default-src 'none'", "script-src 'unsafe-inline'", "style-src 'unsafe-inline'", "img-src data: blob:", "font-src data:", "media-src data: blob:",
        "connect-src 'none'", "frame-src 'none'", "child-src 'none'", "worker-src 'none'", "object-src 'none'", "form-action 'none'", "base-uri 'none'", "frame-ancestors 'none'", "webrtc 'block'", "sandbox allow-scripts allow-same-origin",
    ].joined(separator: "; ")

    static let shut = "[" + ["^https?:", "^wss?:", "^ftp:", "^file:"].map { "{\"trigger\":{\"url-filter\":\"\($0)\"},\"action\":{\"type\":\"block\"}}" }.joined(separator: ",") + "]"

    static let bridge = """
    (() => {
      const port = window.webkit?.messageHandlers?.card, send = m => { try { port?.postMessage(m) } catch {} };
      for (const n of ["RTCPeerConnection", "webkitRTCPeerConnection", "WebTransport", "WebSocket", "EventSource", "open"]) { try { Object.defineProperty(window, n, { value: undefined, configurable: false, writable: false }) } catch {} }
      if (window.top !== window) return;
      Object.defineProperty(window, "eevee", { value: Object.freeze({ ask: t => send({ ask: String(t).slice(0, 400) }) }) });
      addEventListener("error", e => send({ error: `${e.message || "error"}${e.lineno ? " (line " + e.lineno + ")" : ""}` }));
      addEventListener("unhandledrejection", e => send({ error: String(e.reason).slice(0, 300) }));
      addEventListener("DOMContentLoaded", () => {
        const tell = () => send({ height: Math.ceil(document.getElementById("card").getBoundingClientRect().height) });
        new ResizeObserver(tell).observe(document.getElementById("card"));
        tell();
      });
    })();
    """

    private static func inks(_ dark: Bool) -> String { Ink.hex.enumerated().map { "--c\($0 + 1):\(dark ? $1.dark : $1.light);" }.joined() }

    static let look = """
    :root{color-scheme:light dark;--text:#211F26;--muted:#65636D;--page:#FEFDFF;--soft:rgba(33,31,38,.055);--line:rgba(33,31,38,.13);--marker:#6E4FC6;--on-marker:#FFFFFF;--good:#2A7F9E;--bad:#B3316B;\(inks(false))}
    @media (prefers-color-scheme:dark){:root{--text:#EEEEF0;--muted:#B5B2BC;--page:#121116;--soft:rgba(255,255,255,.07);--line:rgba(255,255,255,.15);--marker:#CDB4F2;--on-marker:#1A1326;--good:#6FC3E2;--bad:#EE8DBA;\(inks(true))}}
    *{box-sizing:border-box}html,body{margin:0;background:transparent;color:var(--text);font:400 15px/1.5 -apple-system,system-ui,sans-serif;-webkit-text-size-adjust:100%;overflow-x:hidden}
    #card{padding:10px 16px 16px;overflow-wrap:anywhere}#card>*:first-child{margin-top:0}#card>*:last-child{margin-bottom:0}
    h1,h2,h3{font-weight:600;line-height:1.3;margin:16px 0 8px}h1{font-size:19px}h2{font-size:17px}h3{font-size:15px}p{margin:8px 0}small,.small{font-size:13px;color:var(--muted)}
    svg{max-width:100%;height:auto;display:block}svg text{fill:var(--text);font:400 13px -apple-system,system-ui}canvas{max-width:100%}
    button,select,input,textarea{font:inherit;color:var(--text)}
    button{min-height:40px;padding:8px 16px;border:0;border-radius:20px;background:var(--soft);font-weight:500;cursor:pointer}button:active{opacity:.7}button.main{background:var(--marker);color:var(--on-marker)}button:disabled{opacity:.4}
    input[type=text],input[type=number],input[type=search],input:not([type]),select,textarea{min-height:40px;padding:8px 12px;border:0;border-radius:12px;background:var(--soft);max-width:100%;appearance:none}
    input[type=range],input[type=checkbox],input[type=radio],progress{accent-color:var(--marker)}input[type=range]{width:100%;min-height:32px}
    :focus-visible{outline:2px solid var(--marker);outline-offset:2px}
    table{border-collapse:collapse;width:100%}th{text-align:left;font-weight:500;font-size:13px;color:var(--muted)}th,td{padding:8px 12px 8px 0;border-bottom:1px solid var(--line)}tr:last-child td{border-bottom:0}
    @media (prefers-reduced-motion:reduce){*{animation:none!important;transition:none!important}}
    """

    static func page(_ html: String) -> String {
        "<!DOCTYPE html><html><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width,initial-scale=1\"><style>\(look)</style></head><body><div id=\"card\">\(html)</div></body></html>"
    }
}

private final class CardServer: NSObject, WKURLSchemeHandler {
    var html = ""

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url, url.path == "/card" else { task.didFailWithError(URLError(.fileDoesNotExist)); return }
        let data = Data(SealedPage.page(html).utf8)
        task.didReceive(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [
            "Content-Type": "text/html; charset=utf-8", "Content-Length": String(data.count), "Content-Security-Policy": SealedPage.rules, "Referrer-Policy": "no-referrer", "X-DNS-Prefetch-Control": "off", "Cache-Control": "no-store"])!)
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}
}

private final class StillWeb: WKWebView {
    #if os(macOS)
    override func scrollWheel(with event: NSEvent) { nextResponder?.scrollWheel(with: event) }
    #endif
}

@MainActor private enum Sealed {
    private static var rules: WKContentRuleList?
    static func list() async -> WKContentRuleList? {
        if let rules { return rules }
        rules = try? await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "eevee-sealed", encodedContentRuleList: SealedPage.shut)
        return rules
    }
}

struct CardWeb: Native {
    let html: String
    let grew: (CGFloat) -> Void
    var asked: (String) -> Void = { _ in }
    var broke: (String) -> Void = { _ in }

    @MainActor final class Keeper: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
        var card: CardWeb
        fileprivate let server = CardServer()
        fileprivate(set) var web: WKWebView?
        private var shown = ""
        init(_ card: CardWeb) { self.card = card }

        func made() -> WKWebView {
            let c = WKWebViewConfiguration()
            c.websiteDataStore = .nonPersistent()
            c.setURLSchemeHandler(server, forURLScheme: SealedPage.scheme)
            c.preferences.javaScriptCanOpenWindowsAutomatically = false
            c.mediaTypesRequiringUserActionForPlayback = .all
            c.userContentController.addUserScript(WKUserScript(source: SealedPage.bridge, injectionTime: .atDocumentStart, forMainFrameOnly: false))
            c.userContentController.add(Weak(self), name: "card")
            let web = StillWeb(frame: .zero, configuration: c)
            (web.navigationDelegate, web.uiDelegate, web.allowsLinkPreview, web.allowsBackForwardNavigationGestures) = (self, self, false, false)
            #if os(macOS)
            web.setValue(false, forKey: "drawsBackground")
            #else
            (web.isOpaque, web.backgroundColor, web.scrollView.isScrollEnabled, web.scrollView.contentInsetAdjustmentBehavior) = (false, .clear, false, .never)
            #endif
            self.web = web
            return web
        }

        func show() {
            guard card.html != shown, let web else { return }
            shown = card.html
            server.html = card.html
            Task {
                guard let list = await Sealed.list() else { card.broke("it couldn’t be sealed"); return }
                web.configuration.userContentController.removeAllContentRuleLists()
                web.configuration.userContentController.add(list)
                web.load(URLRequest(url: URL(string: "\(SealedPage.scheme)://\(UUID().uuidString.lowercased())/card")!))
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            action.navigationType == .other && action.targetFrame?.isMainFrame == true && action.request.url?.scheme == SealedPage.scheme && action.request.url?.path == "/card" ? .allow : .cancel
        }
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? { nil }
        func webView(_ webView: WKWebView, decideMediaCapturePermissionsFor origin: WKSecurityOrigin, initiatedBy frame: WKFrameInfo, type: WKMediaCaptureType) async -> WKPermissionDecision { .deny }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { shown = ""; show() }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, let said = message.body as? [String: Any] else { return }
            if let height = (said["height"] as? NSNumber)?.doubleValue, height.isFinite { card.grew(min(1600, max(40, height))) }
            if let ask = (said["ask"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !ask.isEmpty { card.asked(String(ask.prefix(400))) }
            if let error = said["error"] as? String { card.broke(String(error.prefix(300))) }
        }

        func close() {
            web?.stopLoading()
            web?.configuration.userContentController.removeScriptMessageHandler(forName: "card")
            web = nil
        }
    }

    private final class Weak: NSObject, WKScriptMessageHandler {
        weak var to: Keeper?
        init(_ to: Keeper) { self.to = to }
        func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) { to?.userContentController(c, didReceive: m) }
    }

    func makeCoordinator() -> Keeper { Keeper(self) }

    #if os(macOS)
    func makeNSView(context: Context) -> WKWebView { context.coordinator.made() }
    func updateNSView(_ view: WKWebView, context: Context) { context.coordinator.card = self; context.coordinator.show() }
    static func dismantleNSView(_ view: WKWebView, coordinator: Keeper) { coordinator.close() }
    #else
    func makeUIView(context: Context) -> WKWebView { context.coordinator.made() }
    func updateUIView(_ view: WKWebView, context: Context) { context.coordinator.card = self; context.coordinator.show() }
    static func dismantleUIView(_ view: WKWebView, coordinator: Keeper) { coordinator.close() }
    #endif
}

@MainActor @Observable final class LiveCards {
    static let shared = LiveCards()
    static let most = 4
    private(set) var live: [String] = []
    func want(_ id: String) {
        guard live.last != id else { return }
        live = Array((live.filter { $0 != id } + [id]).suffix(Self.most))
    }
    func leave(_ id: String) { live.removeAll { $0 == id } }
}

struct InteractiveView: View {
    let id: String
    let widget: Interactive
    @State private var height: CGFloat = 160
    @State private var broken = false
    @Environment(\.showing) private var showing

    var body: some View {
        ZStack {
            if widget.html.isEmpty {
                HStack(spacing: 10) { ProgressView().controlSize(.small); Text("Making it").foregroundStyle(.secondary) }.frame(maxWidth: .infinity, alignment: .leading).padding(Size.side)
            } else {
                Group {
                    if LiveCards.shared.live.contains(id) {
                        CardWeb(html: widget.html, grew: { new in if abs(new - height) > 0.5 { withAnimation(.easeOut(duration: 0.2)) { height = new } } }, asked: showing.compose, broke: { showing.broke(id, $0) })
                            .transition(.opacity)
                    } else { Color.clear }
                }
                .frame(height: height).opacity(widget.busy ? 0.4 : 1).allowsHitTesting(!widget.busy)
                .onScrollVisibilityChange(threshold: 0.01) { if $0 { LiveCards.shared.want(id) } }
                .onAppear { LiveCards.shared.want(id) }
                .onDisappear { LiveCards.shared.leave(id) }
                if widget.busy { ProgressView().controlSize(.small) }
            }
        }
        .font(.ui(Size.text)).accessibilityElement(children: .contain).accessibilityLabel(widget.title)
    }
}

@MainActor @Observable final class Tube {
    static let shared = Tube()
    static let chat = "chat"
    private static let silent = ProcessInfo.processInfo.environment["EEVEE_DEMO_QUIET"] == "1"
    static let home = URL(string: "https://com.eevee.app/")!

    private(set) var code: String?
    private(set) var place = ""
    private(set) var tile: UUID?
    @ObservationIgnored private(set) var web: WKWebView?
    @ObservationIgnored private let keeper = Keeper()
    @ObservationIgnored private var waiting: Task<Void, Never>?

    func play(_ code: String, in place: String, _ tile: UUID) {
        guard code.wholeMatch(of: #/[\w-]{11}/#) != nil else { return }
        waiting?.cancel()
        if self.code != code { stop(); web = made(code) }
        (self.code, self.place, self.tile) = (code, place, tile)
    }

    func move(to place: String) {
        guard code != nil, self.place != place else { return }
        (self.place, tile) = (place, nil)
        waiting?.cancel()
        waiting = Task { try? await Task.sleep(for: .seconds(3)); if !Task.isCancelled, tile == nil { stop() } }
    }

    func isMine(_ code: String?, _ place: String, _ tile: UUID) -> Bool { code != nil && self.code == code && self.place == place && self.tile == tile }
    func isFree(_ code: String?, _ place: String) -> Bool { code != nil && self.code == code && self.place == place && tile == nil }

    func stop() {
        waiting?.cancel()
        (code, place, tile) = (nil, "", nil)
        guard let old = web else { return }
        web = nil
        old.setAllMediaPlaybackSuspended(true)
        old.stopLoading()
        old.loadHTMLString("", baseURL: nil)
        old.removeFromSuperview()
    }

    func stop(in place: String) { if self.place == place { stop() } }
    func stop(_ tile: UUID) { if self.tile == tile { stop() } }

    func seconds() async -> Int {
        guard let web, let at = try? await web.evaluateJavaScript("window.at || 0") as? Double, at.isFinite else { return 0 }
        return Int(at)
    }

    static func link(_ code: String, at seconds: Int = 0) -> URL { URL(string: "https://www.youtube.com/watch?v=\(code)" + (seconds > 5 ? "&t=\(seconds)s" : ""))! }

    static func page(_ code: String) -> String {
        """
        <!DOCTYPE html><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="referrer" content="strict-origin-when-cross-origin">
        <style>html,body{margin:0;height:100%;background:#000;overflow:hidden}iframe{border:0;width:100%;height:100%;display:block}</style>
        <iframe id="f" src="https://www.youtube-nocookie.com/embed/\(code)?playsinline=1&autoplay=1&rel=0&enablejsapi=1\(silent ? "&mute=1" : "")&origin=https://com.eevee.app" allow="autoplay; encrypted-media; picture-in-picture; fullscreen" allowfullscreen referrerpolicy="strict-origin-when-cross-origin"></iframe>
        <script>
        const from = "https://www.youtube-nocookie.com", f = document.getElementById("f")
        f.onload = () => f.contentWindow.postMessage(JSON.stringify({event: "listening", id: 1, channel: "widget"}), from)
        addEventListener("message", e => {
          if (e.origin !== from || typeof e.data !== "string") return
          try { const at = JSON.parse(e.data).info?.currentTime; if (typeof at === "number") window.at = at } catch {}
        })
        </script>
        """
    }

    private func made(_ code: String) -> WKWebView {
        let c = WKWebViewConfiguration()
        c.websiteDataStore = .nonPersistent()
        c.mediaTypesRequiringUserActionForPlayback = []
        c.preferences.isElementFullscreenEnabled = true
        #if os(iOS)
        c.allowsInlineMediaPlayback = true
        #endif
        let web = StillWeb(frame: .zero, configuration: c)
        (web.navigationDelegate, web.uiDelegate) = (keeper, keeper)
        #if os(iOS)
        (web.isOpaque, web.backgroundColor, web.scrollView.isScrollEnabled) = (false, .black, false)
        #endif
        web.loadHTMLString(Self.page(code), baseURL: Self.home)
        return web
    }

    @MainActor final class Keeper: NSObject, WKNavigationDelegate, WKUIDelegate {
        private static func ours(_ host: String?) -> Bool { ["youtube-nocookie.com", "youtube.com", "google.com", "gstatic.com", "doubleclick.net"].contains { host == $0 || host?.hasSuffix("." + $0) == true } }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let frame = action.targetFrame else { return .cancel }
            if frame.isMainFrame {
                if action.navigationType == .other, action.request.url == Tube.home || action.request.url?.scheme == "about" { return .allow }
                leave(action.request.url)
                return .cancel
            }
            return Self.ours(action.request.url?.host()) || action.request.url?.scheme == "about" ? .allow : .cancel
        }
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? { leave(action.request.url); return nil }

        private func leave(_ url: URL?) {
            guard let url, url.scheme == "https", Self.ours(url.host()) else { return }
            #if os(macOS)
            NSWorkspace.shared.open(url)
            #else
            UIApplication.shared.open(url)
            #endif
        }
    }
}

struct TubePlayer: Native {
    #if os(macOS)
    typealias Box = NSView
    func makeNSView(context: Context) -> Box { let box = Box(); hold(box); return box }
    func updateNSView(_ box: Box, context: Context) { hold(box) }
    #else
    typealias Box = UIView
    func makeUIView(context: Context) -> Box { let box = Box(); hold(box); return box }
    func updateUIView(_ box: Box, context: Context) { hold(box) }
    #endif

    private func hold(_ box: Box) {
        guard let web = Tube.shared.web, web.superview !== box else { return }
        web.frame = box.bounds
        #if os(macOS)
        web.autoresizingMask = [.width, .height]
        #else
        web.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        #endif
        box.addSubview(web)
    }
}

@MainActor struct LivePage {
    let url: URL

    @MainActor final class Keeper: NSObject, WKNavigationDelegate, WKUIDelegate {
        var url: URL?
        private func ours(_ to: URL?) -> Bool { to.map { ["https", "about", "blob"].contains($0.scheme) && ($0.scheme != "https" || $0.host() == "browserbase.com" || $0.host()?.hasSuffix(".browserbase.com") == true) || $0.host() == url?.host() } ?? false }
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy { ours(action.request.url) ? .allow : .cancel }
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? { nil }
        func webView(_ webView: WKWebView, decideMediaCapturePermissionsFor origin: WKSecurityOrigin, initiatedBy frame: WKFrameInfo, type: WKMediaCaptureType) async -> WKPermissionDecision { .deny }
    }

    func makeCoordinator() -> Keeper { Keeper() }

    private func made(_ keeper: Keeper) -> WKWebView {
        let c = WKWebViewConfiguration()
        c.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: .zero, configuration: c)
        (web.navigationDelegate, web.uiDelegate) = (keeper, keeper)
        return web
    }

    private func show(_ web: WKWebView, _ keeper: Keeper) {
        guard keeper.url != url else { return }
        keeper.url = url
        web.load(URLRequest(url: url))
    }
}

#if os(macOS)
extension LivePage: NSViewRepresentable {
    func makeNSView(context: Context) -> WKWebView { made(context.coordinator) }
    func updateNSView(_ view: WKWebView, context: Context) { show(view, context.coordinator) }
}
#else
extension LivePage: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView { made(context.coordinator) }
    func updateUIView(_ view: WKWebView, context: Context) { show(view, context.coordinator) }
}
#endif

struct WebRun: Equatable {
    let goal, site, step, turn, status, place: String
    let steps: [String]
    var working: Bool { status == "working" }
    var says: String { working ? [turn.isEmpty ? step : site, turn.isEmpty ? site : ""].filter { !$0.isEmpty }.joined(separator: ", ") : status == "done" ? "Finished" : "Didn’t finish" }

    init?(_ data: [String: Any]) {
        func text(_ key: String) -> String { data[key] as? String ?? "" }
        guard !text("goal").isEmpty else { return nil }
        (goal, site, step, turn, status, place) = (text("goal"), text("site"), text("step"), text("turn"), text("status"), text("where"))
        steps = (data["steps"] as? [String] ?? []).suffix(40)
    }
}

struct BrowserWindow: View {
    let web: WebRun
    let picture: Image?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Icon("globe", size: 14).foregroundStyle(.secondary)
                Text(web.site.isEmpty ? "New page" : web.site).font(.ui(13, .medium)).lineLimit(1).truncationMode(.middle).contentTransition(.opacity)
                Spacer(minLength: 8)
                if web.working { HStack(spacing: 6) { Circle().fill(Color.marker).frame(width: 7, height: 7); Text("Live").font(.ui(12, .medium)).foregroundStyle(.secondary) } }
            }
            .padding(.horizontal, 12).frame(height: 34).background(Color.primary.opacity(0.05))
            Color.primary.opacity(0.03).aspectRatio(16 / 10, contentMode: .fit)
                .overlay(alignment: .top) { if let picture { picture.resizable().scaledToFill().transition(.opacity) } }
                .overlay { if picture == nil { ProgressView().controlSize(.small) } }
                .clipped()
        }
        .clipShape(.rect(cornerRadius: 12, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.hairline, lineWidth: 1) }
        .contentShape(.rect).animation(.quick, value: picture == nil)
    }
}

struct BrowserSteps: View {
    let web: WebRun
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { withAnimation(.fluid) { open.toggle() } } label: {
                HStack(spacing: 9) {
                    if web.working { ProgressView().controlSize(.mini) } else { Icon(web.status == "done" ? "checkmark" : "error_circle", size: 16).foregroundStyle(.secondary) }
                    Text(web.working ? (web.turn.isEmpty ? web.step : web.turn) : web.says).lineLimit(1).contentTransition(.opacity)
                    Spacer(minLength: 6)
                    if web.steps.count > 1 { Text("\(web.steps.count) steps").foregroundStyle(.secondary); Icon("chevron_down", size: 14).foregroundStyle(.secondary).rotationEffect(.degrees(open ? 180 : 0)) }
                }
                .font(.ui(14)).frame(minHeight: 28).contentShape(.rect)
            }
            .buttonStyle(.plain).disabled(web.steps.count < 2).accessibilityLabel(open ? "Hide the steps" : "Show the steps")
            if open {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(Array(web.steps.enumerated()), id: \.offset) { n, step in
                        HStack(alignment: .firstTextBaseline, spacing: 9) { Text("\(n + 1)").foregroundStyle(.secondary).frame(width: 18, alignment: .trailing); Text(step).fixedSize(horizontal: false, vertical: true) }
                    }
                }
                .font(.ui(13)).transition(.opacity)
            }
        }
        .animation(.quick, value: web.step)
    }
}
