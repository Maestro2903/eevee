import AppKit
import SwiftUI
import WebKit

@MainActor @Observable
final class Browser: NSObject {
    private(set) var address = ""
    private(set) var title = ""
    private(set) var loading = false
    private(set) var goal = ""
    private(set) var turn = ""
    private(set) var canBack = false
    private(set) var canForward = false
    private(set) var full = false
    @ObservationIgnored var stop: () -> Void = {}
    @ObservationIgnored var hires: () async throws -> CloudBrowser? = { nil }
    @ObservationIgnored private var cloud: CloudBrowser?
    @ObservationIgnored private var turns = 0
    @ObservationIgnored private var begun = 0
    private(set) var live: URL?
    @ObservationIgnored private var web: WKWebView?
    @ObservationIgnored private var window: NSWindow?
    @ObservationIgnored private var watching: [NSKeyValueObservation] = []
    @ObservationIgnored private var waiting: CheckedContinuation<Bool, Never>?
    @ObservationIgnored private var said = ""
    @ObservationIgnored private var failed = ""
    @ObservationIgnored private var opened = false
    @ObservationIgnored private var asked = ""
    @ObservationIgnored private var guarded = false
    @ObservationIgnored private var secured: Set<URL> = []
    @ObservationIgnored private var heading: WKNavigation?
    @ObservationIgnored private var arrived = true
    @ObservationIgnored private var lost = ""
    @ObservationIgnored private var toward: URL?
    @ObservationIgnored private var alone = true

    var site: String { URL(string: address)?.host() ?? "" }

    nonisolated static let store = UUID(uuidString: "6B1F0E8A-4C0D-4F62-9C39-EE0EE0EE0EE0")!
    private static let world = WKContentWorld.world(name: "eevee")

    var working: Bool { !goal.isEmpty }

    static let rules: String = {
        let start = "^[a-z]+://", end = "[:/]", n = "[0-9]+"
        let nets = ["0\\.", "10\\.", "127\\."].map { start + $0 + "\(n)\\.\(n)\\.\(n)" + end }
            + ["192\\.168\\.", "169\\.254\\.", "172\\.1[6-9]\\.", "172\\.2[0-9]\\.", "172\\.3[01]\\.", "100\\.6[4-9]\\.", "100\\.[7-9][0-9]\\.", "100\\.1[01][0-9]\\.", "100\\.12[0-7]\\."].map { start + $0 + "\(n)\\.\(n)" + end }
        let names = ["local", "localhost", "localdomain", "internal", "intranet", "lan", "home", "corp", "private"].flatMap { [start + "[^/]*\\.\($0)" + end, start + "[^/]*\\.\($0)\\." + end] } + homes.map { start + "[^/]*" + $0.replacingOccurrences(of: ".", with: "\\.") + end }
        let all = nets + names + [start + "\\[", start + "[^./:]+" + end, start + "[^./:]+\\." + end]
        let list = all.map { ["trigger": ["url-filter": $0], "action": ["type": "block"]] }
        return (try? JSONSerialization.data(withJSONObject: list)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
    }()

    func show(front: Bool = true) {
        let web = made()
        if window == nil {
            let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1060, height: 760), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            (w.title, w.isReleasedWhenClosed, w.minSize, w.delegate) = ("Eevee’s browser", false, CGSize(width: 520, height: 400), self)
            w.contentView = NSHostingView(rootView: BrowserView(it: self, web: web))
            (w.titlebarAppearsTransparent, w.titleVisibility, w.titlebarSeparatorStyle, w.toolbarStyle) = (true, .hidden, .none, .unified)
            w.toolbar = NSToolbar()
            w.initialFirstResponder = web
            w.setFrameAutosaveName("browser")
            if !w.setFrameUsingName("browser") { w.center() }
            window = w
        }
        opened = true
        if UserDefaults.demo { window?.orderBack(nil) } else if front { window?.makeKeyAndOrderFront(nil); NSApp.activate() } else { window?.orderFrontRegardless() }
    }

    private func made() -> WKWebView {
        if let web { return web }
        let c = WKWebViewConfiguration()
        c.websiteDataStore = UserDefaults.demo ? .nonPersistent() : WKWebsiteDataStore(forIdentifier: Self.store)
        c.applicationNameForUserAgent = "Version/26.0 Safari/605.1.15"
        c.mediaTypesRequiringUserActionForPlayback = .all
        c.preferences.isElementFullscreenEnabled = false
        c.preferences.inactiveSchedulingPolicy = .none
        c.userContentController.addUserScript(WKUserScript(source: Self.watch, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: Self.world))
        let made = WKWebView(frame: CGRect(x: 0, y: 0, width: 1060, height: 710), configuration: c)
        (made.navigationDelegate, made.uiDelegate, made.allowsBackForwardNavigationGestures) = (self, self, true)
        watching = [
            made.observe(\.url, options: [.initial, .new]) { [weak self] w, _ in MainActor.assumeIsolated { self?.commit(w) } },
            made.observe(\.title) { [weak self] w, _ in MainActor.assumeIsolated { self?.title = w.title ?? "" } },
            made.observe(\.isLoading) { [weak self] w, _ in MainActor.assumeIsolated { self?.loading = w.isLoading } },
            made.observe(\.canGoBack) { [weak self] w, _ in MainActor.assumeIsolated { self?.canBack = w.canGoBack } },
            made.observe(\.canGoForward) { [weak self] w, _ in MainActor.assumeIsolated { self?.canForward = w.canGoForward } },
        ]
        web = made
        return made
    }

    func go(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let looks = text.contains("://") ? text : text.contains(".") && !text.contains(" ") ? "https://\(text)" : nil
        let url = looks.flatMap(URL.init(string:)) ?? Self.search(text)
        if Self.openable(url) { made().load(URLRequest(url: url)) }
    }

    private func commit(_ web: WKWebView) { address = web.backForwardList.currentItem?.url.absoluteString ?? "" }

    private func fence(_ web: WKWebView) async {
        guard !guarded else { return }
        if let list = try? await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "home", encodedContentRuleList: Self.rules) { web.configuration.userContentController.add(list); if web === self.web { guarded = true } }
    }

    func back() { step(web?.backForwardList.backList.reversed()) }
    func forward() { step(web?.backForwardList.forwardList) }
    private func step(_ all: [WKBackForwardListItem]?) { if let one = all?.first(where: { $0.url.absoluteString != "about:blank" }) { web?.go(to: one) } }
    func reload() { if loading { web?.stopLoading() } else { web?.reload() } }
    func lay(_ html: String) { made().loadHTMLString(html, baseURL: URL(string: "https://example.com/")) }
    func done() { turn = ""; waiting?.resume(returning: true); waiting = nil }

    func quit() { begun += 1; (goal, turn) = ("", ""); waiting?.resume(returning: false); waiting = nil; Task { await letGo() } }

    static func forget() async { try? await WKWebsiteDataStore.remove(forIdentifier: store) }
    func clear() async {
        window?.close()
        (web, window, watching, guarded) = (nil, nil, [], false)
        try? await Task.sleep(for: .milliseconds(400))
        await Self.forget()
    }

    func act(_ e: [String: Any], checks open: Bool = true) async -> [String: Any] {
        let n = e["n"] as? Int ?? -1, sure = e["was"] as? String
        switch e["do"] as? String {
        case "glimpse": return ["image": turn.isEmpty ? await glimpse()?.base64EncodedString() ?? "" : ""]
        case "live": return ["url": turn.isEmpty ? "" : live?.absoluteString ?? "", "turn": turns]
        case "done": if !turn.isEmpty, e["turn"] as? Int == turns { done() }; return ["ok": true]
        default: break
        }
        failed = ""; said = ""
        switch e["do"] as? String {
        case "begin":
            begun += 1
            let mine = begun
            goal = e["goal"] as? String ?? "Working"
            await letGo()
            do {
                guard let hired = try await hires() else { show(front: false); return ["ok": true] }
                guard working, begun == mine else { await hired.close(); return ["stopped": true] }
                take(hired)
                return ["ok": true, "where": "Browserbase"]
            } catch { if begun == mine { goal = "" }; return ["problem": error.localizedDescription] }
        case "end": (goal, turn) = ("", ""); waiting?.resume(returning: false); waiting = nil; await letGo(); return ["ok": true]
        case "go":
            guard let url = (e["url"] as? String).flatMap(URL.init(string:)), Self.openable(url) else { return ["problem": "That address can’t be opened here."] }
            if let cloud { await cloud.go(url) } else { await head(for: url) { open && !self.opened && !UserDefaults.demo } }
        case "back": if let cloud { await cloud.back() } else { back() }
        case "click", "fill":
            let filling = e["do"] as? String == "fill", enter = e["enter"] as? Bool == true, thing = await thing(n)
            guard !open || opened || UserDefaults.demo else { return ["stopped": true] }
            switch filling ? Self.judge(fill: thing, enter: enter) : Self.judge(click: thing) {
            case .no(let why): return ["problem": why]
            case .ask(let label) where sure != label || asked != thing.raw: asked = thing.raw; return ["confirm": label]
            default: break
            }
            asked = ""
            let done = await js(filling ? Self.fill : Self.click, ["n": n, "raw": thing.raw, "text": e["text"] as? String ?? "", "enter": enter]) as? String
            if let done, done != "ok" { return ["problem": done] }
        case "choose": if let why = await js(Self.choose, ["n": n, "text": e["text"] as? String ?? ""]) as? String, why != "ok" { return ["problem": why] }
        case "read": break
        case "look": return await picture()
        case "hand_over":
            turn = e["why"] as? String ?? "Your turn"
            turns += 1
            cloud?.userActs = true
            defer { cloud?.userActs = false }
            show()
            let went = await withCheckedContinuation { waiting?.resume(returning: false); waiting = $0 }
            turn = ""
            guard went else { return ["stopped": true] }
        default: return ["problem": "Eevee’s browser can’t do that."]
        }
        guard !open || opened || UserDefaults.demo else { return ["stopped": true] }
        await settle(quick: !open)
        return await page(from: e["from"] as? Int ?? 0)
    }

    private static func bare(_ url: URL?) -> String { let name = url?.host()?.lowercased() ?? ""; return name.hasPrefix("www.") ? String(name.dropFirst(4)) : name }

    private func head(for url: URL, until over: () -> Bool) async {
        let web = made()
        for turn in 0..<2 {
            web.stopLoading()
            (secured, arrived, lost, toward, alone) = ([], false, "", url, turn > 0 || web.url == nil)
            if turn > 0 {
                heading = web.load(URLRequest(url: URL(string: "about:blank")!))
                for _ in 0..<40 where !arrived { try? await Task.sleep(for: .milliseconds(50)) }
                (arrived, lost) = (false, "")
            }
            heading = web.load(URLRequest(url: url, timeoutInterval: 25))
            let end = Date.now.addingTimeInterval(30)
            var idle = 0
            while !arrived, lost.isEmpty, failed.isEmpty, idle < 30, Date.now < end, !over() {
                try? await Task.sleep(for: .milliseconds(50))
                idle = web.isLoading ? 0 : idle + 1
            }
            if arrived || !failed.isEmpty || over() || web.url == url { arrived = true; return }
        }
        (arrived, failed) = (true, lost.isEmpty ? "The page didn’t load." : lost)
    }

    private func settle(quick: Bool = false) async {
        try? await Task.sleep(for: .milliseconds(quick ? 40 : 250))
        let end = Date.now.addingTimeInterval(14)
        while cloud?.loading ?? web?.isLoading == true, Date.now < end { try? await Task.sleep(for: .milliseconds(120)) }
        var last = -1
        for turn in 0..<32 {
            let now = await js("return document.body ? document.body.innerText.length : 0") as? Int ?? 0
            if now > 0, now == last || turn > 6 { break }
            last = now
            try? await Task.sleep(for: .milliseconds(quick ? 40 : 250))
        }
    }

    private func page(from: Int) async -> [String: Any] {
        guard failed.isEmpty else { return ["problem": failed] }
        guard var seen = await js(Self.read, ["from": from]) as? [String: Any] else { return ["problem": "The page didn’t load."] }
        if !said.isEmpty { seen["said"] = said }
        return ["ok": true, "page": seen]
    }

    private func thing(_ n: Int) async -> Thing { Self.thing(await js(Self.about, ["n": n]) as? [String: Any]) }

    private func js(_ body: String, _ given: [String: Any] = [:]) async -> Any? {
        if let cloud { return await cloud.js(Self.tools + body, given) }
        guard let web else { return nil }
        return try? await web.callAsyncJavaScript(Self.tools + body, arguments: given, in: nil, contentWorld: Self.world)
    }

    private func take(_ hired: CloudBrowser) {
        (cloud, live, opened, address) = (hired, hired.live, true, "")
        hired.moved = { [weak self] in self?.address = $0 }
        hired.says = { [weak self] in self?.said = $0 }
        hired.fails = { [weak self] in self?.failed = $0 }
        hired.ended = { [weak self] in
            guard let self, self.cloud === hired else { return }
            let was = working
            (cloud, live, goal, turn) = (nil, nil, "", "")
            waiting?.resume(returning: false); waiting = nil
            if was { stop() }
        }
    }

    private func letGo() async {
        guard let old = cloud else { return }
        (cloud, live, address) = (nil, nil, web?.backForwardList.currentItem?.url.absoluteString ?? "")
        if window?.isVisible == true, web?.url == nil { window?.close() }
        await old.close()
    }

    private(set) var frames: [String: NSImage] = [:]
    func keep(_ picture: NSImage, for id: String) { if frames.count > 8, frames[id] == nil { frames = [:] }; frames[id] = picture }

    func glimpse() async -> Data? {
        if let cloud { return cloud.latest }
        guard working, let web, web.url != nil else { return nil }
        let c = WKSnapshotConfiguration()
        c.snapshotWidth = 900
        guard let image = try? await web.takeSnapshot(configuration: c), let tiff = image.tiffRepresentation else { return nil }
        return NSBitmapImageRep(data: tiff)?.representation(using: .jpeg, properties: [.compressionFactor: 0.45])
    }

    private func picture() async -> [String: Any] {
        if let cloud { return await cloud.picture().map { ["ok": true, "image": $0.base64EncodedString()] } ?? ["problem": "The page couldn’t be drawn."] }
        guard let web else { return ["problem": "There’s no page yet."] }
        let c = WKSnapshotConfiguration()
        c.snapshotWidth = 1100
        guard let image = try? await web.takeSnapshot(configuration: c), let tiff = image.tiffRepresentation, let jpeg = NSBitmapImageRep(data: tiff)?.representation(using: .jpeg, properties: [.compressionFactor: 0.6]) else { return ["problem": "The page couldn’t be drawn."] }
        return ["ok": true, "image": jpeg.base64EncodedString()]
    }

}

extension Browser: WKNavigationDelegate, WKUIDelegate, NSWindowDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url else { return .cancel }
        if action.targetFrame?.isMainFrame == false { return ["about", "data", "blob"].contains(url.scheme?.lowercased()) || Self.openable(url) ? .allow : .cancel }
        await fence(webView)
        if url.absoluteString == "about:blank" { return .allow }
        guard Self.openable(url), let host = url.host(), !(await Self.leadsInside(host)) else { failed = "That address can’t be opened here."; return .cancel }
        if url.scheme?.lowercased() == "http" {
            if !arrived, !alone, Self.bare(url) != Self.bare(toward) { lost = "The page didn’t load."; return .cancel }
            var safe = URLComponents(url: url, resolvingAgainstBaseURL: false)
            safe?.scheme = "https"
            safe?.port = nil
            if action.request.httpMethod ?? "GET" == "GET", url.port == nil || url.port == 80, let to = safe?.url, secured.insert(to).inserted { heading = webView.load(URLRequest(url: to, timeoutInterval: 25)) } else { failed = "That page isn’t encrypted, so it can’t be opened here." }
            return .cancel
        }
        return action.shouldPerformDownload ? .cancel : .allow
    }
    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        if response.canShowMIMEType { return .allow }
        failed = "That’s a file to download, and Eevee’s browser doesn’t download."
        return .cancel
    }
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) { secured = []; if navigation === heading { arrived = true }; commit(webView) }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { commit(webView) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { note(error, navigation) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { note(error, navigation) }
    private func note(_ error: Error, _ navigation: WKNavigation?) {
        let code = (error as NSError).code, why = "The page didn’t load: \(error.localizedDescription)"
        if !arrived {
            guard navigation === heading else { return }
            if code == NSURLErrorCancelled || code == NSURLErrorNetworkConnectionLost { lost = why } else if code != 102 { failed = why }
        } else if code != NSURLErrorCancelled, code != 102 { failed = why }
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url, Self.openable(url) { webView.load(action.request) }
        return nil
    }
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async { said = String(message.prefix(300)) }
    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async -> Bool {
        said = String(message.prefix(300))
        guard !working || !turn.isEmpty, let window else { return false }
        let a = NSAlert()
        (a.messageText, a.informativeText) = (frame.request.url?.host() ?? "This page", message)
        a.addButton(withTitle: "OK"); a.addButton(withTitle: "Cancel")
        return await a.beginSheetModal(for: window) == .alertFirstButtonReturn
    }
    func webView(_ webView: WKWebView, decideMediaCapturePermissionsFor origin: WKSecurityOrigin, initiatedBy frame: WKFrameInfo, type: WKMediaCaptureType) async -> WKPermissionDecision { .deny }

    func windowWillEnterFullScreen(_ notification: Notification) { window?.toolbar = nil; full = true }
    func windowWillExitFullScreen(_ notification: Notification) { full = false }
    func windowDidExitFullScreen(_ notification: Notification) { window?.toolbar = NSToolbar() }

    func windowWillClose(_ notification: Notification) {
        if cloud != nil, turn.isEmpty { return }
        (turn, opened) = ("", cloud != nil)
        waiting?.resume(returning: false); waiting = nil
        if working { goal = ""; stop() }
    }
}

struct BrowserView: View {
    @Bindable var it: Browser
    let web: WKWebView
    @State private var typed = ""
    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                if it.live != nil { Icon("globe", size: 16).foregroundStyle(.secondary).frame(width: 34, height: 34); Text(it.address).lineLimit(1).truncationMode(.middle).textSelection(.enabled); Spacer(minLength: 0) } else {
                IconButton("chevron_left", "Back", size: 18) { it.back() }.disabled(!it.canBack)
                IconButton("chevron_right", "Forward", size: 18) { it.forward() }.disabled(!it.canForward)
                IconButton(it.loading ? "dismiss" : "arrow_clockwise", it.loading ? "Stop loading" : "Load again", size: 16) { it.reload() }
                TextField("Search or type an address", text: $typed).textFieldStyle(.plain).focused($typing).onSubmit { it.go(typed); typing = false }
                    .padding(.horizontal, 13).frame(height: 34).background(.primary.opacity(0.07), in: .capsule).contentShape(.capsule).onTapGesture { typing = true }
                }
            }
            .padding(.leading, it.full ? 8 : 82).padding(.trailing, 10).frame(height: 52)
            if it.working || !it.turn.isEmpty {
                HStack(spacing: 11) {
                    if it.turn.isEmpty { ProgressView().controlSize(.small) } else { Icon("cursor", size: 18).foregroundStyle(Color.marker) }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(it.turn.isEmpty ? it.goal : it.turn).lineLimit(2)
                        if !it.turn.isEmpty { Text("This page is from \(it.site)").font(.ui(13)).foregroundStyle(.secondary) }
                    }
                    Spacer(minLength: 8)
                    if !it.turn.isEmpty { Button("Done") { it.done() }.buttonStyle(InkButton()) }
                    Button("Stop") { it.stop() }.buttonStyle(QuietButton())
                }
                .padding(.horizontal, 14).padding(.vertical, 8).background(Color.soft, in: .rect(cornerRadius: 12)).padding(.horizontal, 8).padding(.bottom, 8).transition(.opacity)
            }
            Group {
            if let live = it.live {
                LivePage(url: live).overlay { if it.turn.isEmpty { Color.clear.contentShape(.rect).onTapGesture {} } }
            } else { Page(web: web) }
            }
            .clipShape(.rect(cornerRadius: 12)).padding([.horizontal, .bottom], 8)
        }
        .ignoresSafeArea(.container, edges: .top)
        .background(Color.page).font(.ui(14)).foregroundStyle(Color.ink).tint(.ink)
        .animation(.fluid, value: it.working).animation(.fluid, value: it.turn)
        .onChange(of: it.address, initial: true) { if !typing || it.working { typed = it.address } }
        .onChange(of: typing) { if !typing { typed = it.address } }
    }

    private struct Page: NSViewRepresentable {
        let web: WKWebView
        func makeNSView(context: Context) -> WKWebView { web }
        func updateNSView(_ view: WKWebView, context: Context) {}
    }
}
