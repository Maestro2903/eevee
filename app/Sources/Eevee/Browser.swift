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

    var site: String { URL(string: address)?.host() ?? "" }

    nonisolated static let store = UUID(uuidString: "6B1F0E8A-4C0D-4F62-9C39-EE0EE0EE0EE0")!
    private static let world = WKContentWorld.world(name: "eevee")

    var working: Bool { !goal.isEmpty }

    static func openable(_ url: URL) -> Bool {
        guard ["http", "https"].contains(url.scheme?.lowercased()), url.user() == nil, var host = url.host()?.lowercased() else { return false }
        while host.hasSuffix(".") { host.removeLast() }
        if host.isEmpty || host.hasPrefix("[") || host.contains(":") || !host.contains(".") { return false }
        if ([".local", ".localhost", ".localdomain", ".internal", ".intranet", ".lan", ".home", ".corp", ".private", ".arpa", ".test", ".invalid"] + homes.map { ".\($0)" }).contains(where: ".\(host)".hasSuffix) { return false }
        guard host.allSatisfy({ $0.isNumber || $0 == "." || $0 == "x" || $0.isHexDigit }), host.split(separator: ".").last.map({ $0.allSatisfy(\.isNumber) || $0.hasPrefix("0x") }) == true else { return true }
        let p = host.split(separator: ".").compactMap { UInt8($0) }
        return p.count == 4 && host.split(separator: ".").count == 4 && !inside(p)
    }

    private static let homes = ["fritz.box", "routerlogin.net", "routerlogin.com", "tplinkwifi.net", "tplinklogin.net", "mywifiext.net", "asusrouter.com", "orbilogin.com", "nip.io", "sslip.io", "localtest.me", "lvh.me"]

    nonisolated static func inside(_ b: [UInt8]) -> Bool {
        if b.count == 16 {
            if b.prefix(10).allSatisfy({ $0 == 0 }), b[10] == b[11], [0, 0xff].contains(b[10]) { return b[10] == 0 && b[12...].prefix(3).allSatisfy { $0 == 0 } || inside(Array(b[12...])) }
            if b.starts(with: [0, 0x64, 0xff, 0x9b]) { return inside(Array(b[12...])) }
            return b[0] & 0xfe == 0xfc || b[0] == 0xfe && b[1] & 0xc0 == 0x80 || b[0] == 0xfe && b[1] & 0xc0 == 0xc0 || b[0] == 0xff
        }
        guard b.count == 4 else { return true }
        return b[0] == 0 || b[0] == 10 || b[0] == 127 || b[0] >= 224 || b[0] == 169 && b[1] == 254 || b[0] == 172 && (16...31).contains(b[1]) || b[0] == 192 && b[1] == 168 || b[0] == 100 && (64...127).contains(b[1])
    }

    static func leadsInside(_ host: String) async -> Bool {
        await Task.detached {
            var hints = addrinfo(), list: UnsafeMutablePointer<addrinfo>?
            hints.ai_socktype = SOCK_STREAM
            guard getaddrinfo(host, nil, &hints, &list) == 0 else { return false }
            defer { freeaddrinfo(list) }
            var one = list
            while let a = one {
                let bytes: [UInt8]? = switch a.pointee.ai_family {
                case AF_INET: a.pointee.ai_addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { withUnsafeBytes(of: $0.pointee.sin_addr) { Array($0) } }
                case AF_INET6: a.pointee.ai_addr.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { withUnsafeBytes(of: $0.pointee.sin6_addr) { Array($0) } }
                default: nil
                }
                if let bytes, inside(bytes) { return true }
                one = a.pointee.ai_next
            }
            return false
        }.value
    }

    static let rules: String = {
        let start = "^[a-z]+://", end = "[:/]", n = "[0-9]+"
        let nets = ["0\\.", "10\\.", "127\\."].map { start + $0 + "\(n)\\.\(n)\\.\(n)" + end }
            + ["192\\.168\\.", "169\\.254\\.", "172\\.1[6-9]\\.", "172\\.2[0-9]\\.", "172\\.3[01]\\.", "100\\.6[4-9]\\.", "100\\.[7-9][0-9]\\.", "100\\.1[01][0-9]\\.", "100\\.12[0-7]\\."].map { start + $0 + "\(n)\\.\(n)" + end }
        let names = ["local", "localhost", "localdomain", "internal", "intranet", "lan", "home", "corp", "private"].flatMap { [start + "[^/]*\\.\($0)" + end, start + "[^/]*\\.\($0)\\." + end] } + homes.map { start + "[^/]*" + $0.replacingOccurrences(of: ".", with: "\\.") + end }
        let all = nets + names + [start + "\\[", start + "[^./:]+" + end, start + "[^./:]+\\." + end]
        let list = all.map { ["trigger": ["url-filter": $0], "action": ["type": "block"]] }
        return (try? JSONSerialization.data(withJSONObject: list)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
    }()

    enum Verdict: Equatable { case go, ask(String), no(String) }
    struct Thing: Equatable { var kind = "", label = "", words = "", raw = "", to = "", submits = false, post = false, form = false, search = false, secret = false, locked = false, found = false }

    private static let ending = "deactivate|close (your |my |the |this )?account|revoke|leave (the |this )?(group|team|channel|chat|server|organi[sz]ation)|unfriend|terminate|end (your |my |the )?(subscription|membership|plan|trial|session)|destroy|disconnect|ban|kick"
    private static let sends = try! NSRegularExpression(pattern: #"\b(reply|comment|follow|unfollow|proceed|bid|get it now|upgrade|join|rsvp|vote|apply|claim|start (your |my |the )?(free )?trial|pledge|tip|invite|enrol|enroll|register|renew|redeem|hire|rent|like|repost|place|\#(ending))\b|^\W*yes\b"#, options: .caseInsensitive)
    private static let abroad = try! NSRegularExpression(pattern: #"\b(kauf\w*|bestell\w*|bezahl\w*|absenden|senden|lösch\w*|kündig\w*|abonn\w+|bestätig\w*|buchen|comprar?|pagar?|enviar|publicar|eliminar|borrar|confirmar|suscrib\w+|reservar|achet\w+|payer|envoyer|publier|supprimer|commander|réserver|acquist\w+|pagare|invia|cancella|cancellare|prenota|excluir|apagar|finalizar|kopen|betalen|versturen|verwijderen)\b|खरीद|भुगतान|भेज|हटा|வாங்|செலுத்|அனுப்|நீக்|購入|注文|送信|削除|购买|支付|发送|删除|구매|결제|보내기|삭제|купить|оплат|отправ|удал|شراء|دفع|إرسال|حذف"#, options: .caseInsensitive)
    private static let linked = try! NSRegularExpression(pattern: #"\b(follow|unfollow|bid|upgrade|renew|redeem|claim|vote|rsvp|\#(ending))\b"#, options: .caseInsensitive)
    private static let personal = try! NSRegularExpression(pattern: #"\b(your|my|account|now|here|today)\b"#, options: .caseInsensitive)
    private static let acts = try! NSRegularExpression(pattern: #"[/?&=](buy|order|checkout|pay|payment|purchase|delete|remove|unsubscribe|confirm|logout|signout|cancel|subscribe|transfer)(?=[/?&=]|$)"#, options: .caseInsensitive)
    private static let onward = try! NSRegularExpression(pattern: #"\b(continue|next|go|go on|finish|done|ok|okay|yes|save|start|create|add|update|change)\b"#, options: .caseInsensitive)
    private static func finds(_ r: NSRegularExpression, _ s: String) -> Bool { r.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil }

    static func familiar(_ text: String) -> Bool {
        let words: [String] = text.split { !$0.isLetter }.map { String($0) }.filter { $0.count > 1 }
        guard !words.isEmpty else { return true }
        for w in words.prefix(12) where w.allSatisfy({ $0.isASCII }) {
            for one in [w, w.lowercased()] where NSSpellChecker.shared.checkSpelling(of: one, startingAt: 0, language: "en", wrap: false, inSpellDocumentWithTag: 0, wordCount: nil).location == NSNotFound { return true }
        }
        return false
    }

    static func judge(click t: Thing) -> Verdict {
        if t.kind == "gone" { return .no("That isn’t on the page any more. Read the page again.") }
        if t.secret, t.submits || t.kind == "button" { return .no("This form has a password or card in it, so only the user can send it. Use hand_over.") }
        let words = t.words.isEmpty ? t.label : t.words, name = t.label.isEmpty ? "a button without a name" : t.label
        if t.kind == "link", t.found { return .go }
        if t.kind == "link", !t.to.isEmpty {
            let said = t.label.split(separator: " ")
            let long = said.count > 7
            if !long && (finds(abroad, words) || finds(linked, words) || finds(acts, t.to) && (finds(onward, words) || finds(personal, words))) || Hands.serious(long ? said.prefix(3).joined(separator: " ") : words) || long && (finds(acts, t.to) || Hands.serious(words) && finds(personal, words)) { return .ask(name) }
            return .go
        }
        if Hands.serious(words) || finds(sends, words) || finds(abroad, words) { return .ask(name) }
        if t.submits, t.post || !t.search { return .ask(t.label.isEmpty ? "Send this form" : t.label) }
        if ["check", "list", "box", "link"].contains(t.kind) { return .go }
        if t.label.isEmpty || t.form && !t.search && finds(onward, words) || !familiar(words) { return .ask(name) }
        return .go
    }

    static func judge(fill t: Thing, enter: Bool) -> Verdict {
        if t.kind == "gone" { return .no("That isn’t on the page any more. Read the page again.") }
        if t.secret { return .no("Only the user types passwords, codes and card details. Use hand_over.") }
        if t.kind != "box" { return .no("Nothing can be typed there.") }
        if enter, t.locked { return .no("Return would send a form with a password or card in it, so only the user can. Use hand_over.") }
        if !enter || t.search && !t.post { return .go }
        return .ask("Return in \(t.label.isEmpty ? "this box" : "“\(t.label)”")")
    }

    func show(front: Bool = true) {
        let web = made()
        if window == nil {
            let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1060, height: 760), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            (w.title, w.isReleasedWhenClosed, w.minSize, w.delegate) = ("Eevee’s browser", false, CGSize(width: 520, height: 400), self)
            w.contentView = NSHostingView(rootView: BrowserView(it: self, web: web))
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

    static func search(_ words: String) -> URL {
        var c = URLComponents(string: "https://duckduckgo.com/")!
        c.queryItems = [URLQueryItem(name: "q", value: words)]
        return c.url!
    }

    func back() { web?.goBack() }
    func forward() { web?.goForward() }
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
            secured = []
            if let cloud { await cloud.go(url) } else { made().load(URLRequest(url: url, timeoutInterval: 25)) }
        case "back": if let cloud { await cloud.back() } else { made().goBack() }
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

    private func settle(quick: Bool = false) async {
        try? await Task.sleep(for: .milliseconds(quick ? 40 : 250))
        let end = Date.now.addingTimeInterval(14)
        while cloud?.loading ?? web?.isLoading == true, Date.now < end { try? await Task.sleep(for: .milliseconds(120)) }
        var last = -1
        for _ in 0..<8 {
            let now = await js("return document.body ? document.body.innerText.length : 0") as? Int ?? 0
            if now == last, now > 0 { break }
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

    private func thing(_ n: Int) async -> Thing {
        guard let d = await js(Self.about, ["n": n]) as? [String: Any] else { return Thing(kind: "gone") }
func said(_ key: String) -> String { d[key] as? String ?? "" }
        func yes(_ key: String) -> Bool { d[key] as? Bool ?? false }
        return Thing(kind: said("kind"), label: said("label"), words: said("words"), raw: said("raw"), to: said("to"), submits: yes("submits"), post: yes("post"), form: yes("form"), search: yes("search"), secret: yes("secret"), locked: yes("locked"), found: yes("found"))
    }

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

    static let watch = #"""
    window.__eeveeTyped = new WeakSet();
    window.addEventListener('input', e => { if (e.isTrusted && !window.__eeveeFilling) window.__eeveeTyped.add(e.composedPath()[0]); }, true);
    """#

    static let tools = #"""
    const squash = t => (t || '').replace(/\s+/g, ' ').trim();
    const field = e => ['INPUT', 'TEXTAREA', 'SELECT'].includes(e.tagName);
    const pressed = e => e.tagName === 'INPUT' && ['submit', 'button', 'reset', 'image'].includes(e.type);
    const pointed = e => (e.getAttribute('aria-labelledby') || '').split(' ').map(i => i && document.getElementById(i)?.innerText || '').join(' ');
    const named = e => squash((!field(e) && !e.isContentEditable && e.innerText) || (pressed(e) && (e.getAttribute('value') || e.alt)) || e.getAttribute('aria-label') || pointed(e)
      || (e.labels && e.labels[0]?.innerText) || e.placeholder || e.title || e.querySelector?.('img[alt]')?.alt || e.getAttribute('name') || (pressed(e) && e.type === 'submit' && 'Submit') || '');
    const labelled = e => named(e).slice(0, 120);
    const wordsOf = e => squash([!field(e) && !e.isContentEditable && e.innerText, !field(e) && !e.isContentEditable && e.textContent, pressed(e) && e.getAttribute('value'), e.getAttribute('aria-label'), pointed(e), e.title, e.alt, ...[...(e.querySelectorAll?.('img[alt], [aria-label], svg title') || [])].slice(0, 12).map(x => x.alt || x.getAttribute('aria-label') || x.textContent)].filter(Boolean).join(' ')).slice(0, 4000);
    const inner = 'a[href], button, input, select, textarea, [role=button], [onclick]';
    const kindOf = e => {
      const t = e.tagName, r = e.getAttribute('role');
      if (t === 'BODY' || t === 'HTML' || t === 'FORM') return '';
      if (t === 'SELECT') return 'list';
      if (t === 'TEXTAREA' || e.isContentEditable && !e.parentElement?.isContentEditable || r === 'textbox' || r === 'searchbox' || r === 'combobox' && t === 'INPUT') return 'box';
      if (t === 'INPUT') return ['checkbox', 'radio'].includes(e.type) ? 'check' : pressed(e) ? 'button' : ['hidden', 'file'].includes(e.type) ? '' : 'box';
      if (t === 'A' && e.href) return /^https?:/.test(e.href) && !e.hasAttribute('onclick') && e.href.split('#')[0] !== location.href.split('#')[0] ? 'link' : 'button';
      if (t === 'BUTTON') return ['checkbox', 'radio', 'switch'].includes(r) ? 'check' : 'button';
      if (['checkbox', 'radio', 'switch', 'option', 'menuitemradio', 'menuitemcheckbox'].includes(r)) return 'check';
      if (t === 'SUMMARY' || ['button', 'menuitem', 'link', 'combobox', 'tab'].includes(r)) return 'button';
      return e.hasAttribute('onclick') && !e.querySelector(inner) ? 'button' : '';
    };
    const plainCode = /(promo|discount|coupon|voucher|zip|postal|post|country|area|gift|product|item|dial\w*|colou?r|course|airport|error|qr|bar|source)[\s_-]*code|\b(quantity|qty|zip|day|month|year|date|guests?|adults?|child(ren)?|rooms?|nights?|price|min|max|minimum|maximum|age|hours?|minutes?|amount|number of \w+)\b/i;
    const area = /\bpin[\s_-]*code/i, money = /card|atm|debit|credit|bank|upi|wallet|account|log.?in|sign.?in|secur|secret|verif|enter your pin\b/i;
    const strong = /pass[\s_-]?(word|code|phrase|wort)|\botp\b|\bcvv|\bcvc|\bcsc\b|security[\s_-]?code|card[\s_-]?(number|num\b|no\b)|one.?time|verif|expir|\biban\b|\bssn\b|kennwort|kartennummer|contrase|mot de passe|\bsenha\b|\bclave\b|パスワード|密码|비밀번호|парол/i;
    const weak = /\bpin\b|\bcode\b|\bcódigo\b|कोड|குறியீடு/i;
    const secretBox = e => {
      if (kindOf(e) !== 'box') return false;
      const about = named(e) + ' ' + ['name', 'id', 'aria-label', 'placeholder'].map(k => e.getAttribute(k) || '').join(' ').replace(/([a-z])([A-Z])/g, '$1 $2').replace(/[_-]/g, ' ');
      if (e.type === 'password' || /(^|\s)(cc-|one-time-code|current-password|new-password)/i.test(e.getAttribute('autocomplete') || '')) return true;
      if (strong.test(about)) return true;
      if (area.test(about) && !money.test(about)) return false;
      return !plainCode.test(about) && !searchBox(e) && (weak.test(about) || /numeric|tel/.test(e.getAttribute('inputmode') || '') && e.maxLength > 0 && e.maxLength <= 8);
    };
    const looksFor = /^\W*(search|find|suche|buscar|rechercher|cerca|zoek|தேடு|खोज|検索|搜索|검색|поиск)/i;
    const searchBox = e => (e.tagName !== 'TEXTAREA' || e.getAttribute('name') === 'q' || ['combobox', 'searchbox'].includes(e.getAttribute('role'))) && (e.type === 'search' || e.getAttribute('role') === 'searchbox' || !!e.closest('[role=search]') || /^(q|s|k|wd|query|search\w*|search_query|keywords?|field-keywords)$/i.test(e.getAttribute('name') || '') || looksFor.test(named(e)));
    const formOf = e => { const id = e.getAttribute('form'); return id ? document.getElementById(id) : e.closest('form'); };
    const look = e => {
      const kind = kindOf(e), f = formOf(e);
      const boxes = f ? [...document.querySelectorAll('input, textarea, [contenteditable]')].filter(x => kindOf(x) === 'box' && formOf(x) === f) : [];
      const submits = !!f && (e.tagName === 'BUTTON' && !['button', 'reset', 'menu'].includes((e.getAttribute('type') || '').toLowerCase()) || e.tagName === 'INPUT' && ['submit', 'image'].includes(e.type));
      const method = (submits && e.getAttribute('formmethod') || f?.getAttribute('method') || 'get').toLowerCase();
      const d = { kind, label: labelled(e), words: wordsOf(e), to: e.tagName === 'A' && !/^(#|javascript:|$)/i.test((e.getAttribute('href') || '').trim()) ? e.href.replace(/^https?:\/\/[^/]*/, '') : '', form: !!f, submits, post: !!f && method === 'post', secret: secretBox(e) || !!f && kind !== 'box' && boxes.some(secretBox), locked: boxes.some(secretBox), found: /(^|\.)duckduckgo\.com$/.test(location.hostname),
        search: kind === 'box' ? searchBox(e) : !!f && (looksFor.test(named(e)) && !boxes.some(b => b.tagName === 'TEXTAREA' && !searchBox(b)) || boxes.length > 0 && boxes.every(searchBox)) };
      d.raw = JSON.stringify([d.kind, d.words, d.label, d.submits, d.post, d.secret, d.locked, d.search, e.getAttribute('href'), e.getAttribute('formaction') || f?.getAttribute('action') || '']);
      return d;
    };
    const gist = e => { const d = look(e), f = formOf(e); return JSON.stringify([d.submits, d.post, d.secret, d.locked, d.search, f?.getAttribute('action') || '']); };
    const get = n => { const e = (window.__eevee || [])[n]; return e && e.isConnected ? e : null; };
    const changed = "The page changed, so nothing was done. Read the page again.";
    """#

    static let read = #"""
    const all = window.__eevee ||= [], numbers = window.__eeveeNumbers ||= new WeakMap();
    all.forEach((e, i) => { if (e && !e.isConnected) all[i] = null; });
    const blocks = /^(ADDRESS|ARTICLE|ASIDE|BLOCKQUOTE|DD|DIV|DL|DT|FIELDSET|FIGURE|FOOTER|FORM|H[1-6]|HEADER|HR|LI|MAIN|NAV|OL|P|PRE|SECTION|TABLE|TR|UL)$/;
    let out = '';
    const shown = e => { const s = getComputedStyle(e); return s.display !== 'none' && s.visibility !== 'hidden' && s.opacity !== '0'; };
    const walk = e => {
      if (e.nodeType === 3) { const t = e.data.replace(/\s+/g, ' '); if (t.trim()) out += t; return; }
      if (e.nodeType !== 1 || ['SCRIPT', 'STYLE', 'NOSCRIPT', 'TEMPLATE', 'SVG', 'svg', 'IFRAME', 'VIDEO', 'CANVAS', 'HEAD'].includes(e.tagName) || e.getAttribute('aria-hidden') === 'true' && !e.children.length || !shown(e)) return;
      const kind = kindOf(e), block = blocks.test(e.tagName);
      if (kind) {
        if (!numbers.has(e)) numbers.set(e, all.push(e) - 1);
        const n = numbers.get(e), label = labelled(e);
        all[n] = e;
        let more = '';
        if (kind === 'box' && window.__eeveeTyped?.has(e)) more = ' (filled in by the user)';
        else if (kind === 'box' && !secretBox(e)) { const v = squash(e.value ?? e.innerText).slice(0, 80); if (v) more = ` = "${v}"`; }
        if (kind === 'check') more = (e.checked || e.getAttribute('aria-checked') === 'true' || e.getAttribute('aria-selected') === 'true') ? ' on' : ' off';
        if (kind === 'list') more = ` = "${squash(e.selectedOptions[0]?.text)}" of ${[...e.options].slice(0, 25).map(o => squash(o.text)).join(' | ')}`;
        if (e.disabled || e.getAttribute('aria-disabled') === 'true') more += ' (off)';
        if (label || kind !== 'link') out += ` [${n} ${secretBox(e) ? 'secret box' : kind}: ${label}${more}] `;
        if (field(e) || kind === 'box' || (e.innerText || '').length <= 120) return;
      }
      if (block) out += '\n';
      if (/^H[1-6]$/.test(e.tagName)) out += '# ';
      if (e.tagName === 'LI') out += '- ';
      if (e.tagName === 'IMG' && e.alt) out += ` (picture: ${squash(e.alt).slice(0, 80)}) `;
      if (['TD', 'TH'].includes(e.tagName)) out += ' | ';
      for (const c of (e.shadowRoot || e).childNodes) walk(c);
      if (block) out += '\n';
    };
    if (document.body) walk(document.body);
    out = out.split('\n').map(l => l.replace(/ +/g, ' ').trim()).filter(Boolean).join('\n');
    const start = Math.max(0, from), end = start + 9000;
    const links = [...document.links].map(a => { try { const u = new URL(a.href), to = u.searchParams.get('uddg'); return to && /(^|\.)duckduckgo\.com$/.test(u.hostname) ? to : u.href; } catch { return ''; } }).filter(h => /^https?:/.test(h) && !/^https?:\/\/([^/]*\.)?duckduckgo\.com/.test(h)).slice(0, 80);
    return { url: location.href, title: document.title, text: out.slice(start, end), next: end < out.length ? end : 0, links, loaded: performance.timeOrigin };
    """#

    static let about = #"""
    const e = get(n);
    return e ? look(e) : null;
    """#

    static let click = #"""
    const e = get(n);
    if (!e || look(e).raw !== raw) return changed;
    e.scrollIntoView({ block: 'center' });
    if (e.target === '_blank') e.target = '_self';
    for (const t of ['pointerdown', 'mousedown', 'pointerup', 'mouseup']) e.dispatchEvent(new (t.startsWith('p') ? PointerEvent : MouseEvent)(t, { bubbles: true, cancelable: true, composed: true, view: window }));
    e.click();
    return 'ok';
    """#

    static let fill = #"""
    const e = get(n);
    if (!e || look(e).raw !== raw) return changed;
    const before = gist(e);
    e.scrollIntoView({ block: 'center' }); window.__eeveeFilling = true; e.focus();
    if (e.isContentEditable) { document.getSelection().selectAllChildren(e); document.execCommand('insertText', false, text); }
    else {
      const set = Object.getOwnPropertyDescriptor(e.tagName === 'TEXTAREA' ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype, 'value')?.set;
      set ? set.call(e, text) : e.value = text;
      e.dispatchEvent(new InputEvent('input', { bubbles: true, data: text, inputType: 'insertText' })); e.dispatchEvent(new Event('change', { bubbles: true }));
    }
    window.__eeveeFilling = false; window.__eeveeTyped?.delete(e);
    if (enter) {
      if (gist(e) !== before) return "The text is in the box, but the page changed, so Return wasn’t pressed. Read the page again.";
      const go = ['keydown', 'keypress', 'keyup'].map(t => e.dispatchEvent(new KeyboardEvent(t, { key: 'Enter', code: 'Enter', keyCode: 13, which: 13, bubbles: true, cancelable: true })));
      if (go[0] && e.form && (e.tagName !== 'TEXTAREA' || searchBox(e))) e.form.requestSubmit ? e.form.requestSubmit() : e.form.submit();
    }
    return 'ok';
    """#

    static let choose = #"""
    const e = get(n);
    if (!e || e.tagName !== 'SELECT') return "That isn’t a list.";
    const o = [...e.options].find(o => squash(o.text).toLowerCase() === text.toLowerCase()) || [...e.options].find(o => squash(o.text).toLowerCase().includes(text.toLowerCase()));
    if (!o) return "That isn’t one of its choices.";
    e.value = o.value;
    e.dispatchEvent(new Event('input', { bubbles: true })); e.dispatchEvent(new Event('change', { bubbles: true }));
    return 'ok';
    """#
}

extension Browser: WKNavigationDelegate, WKUIDelegate, NSWindowDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url else { return .cancel }
        if action.targetFrame?.isMainFrame == false { return ["about", "data", "blob"].contains(url.scheme?.lowercased()) || Self.openable(url) ? .allow : .cancel }
        await fence(webView)
        if url.absoluteString == "about:blank" { return .allow }
        guard Self.openable(url), let host = url.host(), !(await Self.leadsInside(host)) else { failed = "That address can’t be opened here."; return .cancel }
        if url.scheme?.lowercased() == "http" {
            var safe = URLComponents(url: url, resolvingAgainstBaseURL: false)
            safe?.scheme = "https"
            safe?.port = nil
            if action.request.httpMethod ?? "GET" == "GET", url.port == nil || url.port == 80, let to = safe?.url, secured.insert(to).inserted { webView.load(URLRequest(url: to, timeoutInterval: 25)) } else { failed = "That page isn’t encrypted, so it can’t be opened here." }
            return .cancel
        }
        return action.shouldPerformDownload ? .cancel : .allow
    }
    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        if response.canShowMIMEType { return .allow }
        failed = "That’s a file to download, and Eevee’s browser doesn’t download."
        return .cancel
    }
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) { secured = []; commit(webView) }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { commit(webView) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { note(error) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { note(error) }
    private func note(_ error: Error) { if (error as NSError).code != NSURLErrorCancelled, (error as NSError).code != 102 { failed = "The page didn’t load: \(error.localizedDescription)" } }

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
                IconButton("chevron_left", "Back", size: 17) { it.back() }.disabled(!it.canBack)
                IconButton("chevron_right", "Forward", size: 17) { it.forward() }.disabled(!it.canForward)
                IconButton(it.loading ? "dismiss" : "arrow_clockwise", it.loading ? "Stop loading" : "Load again", size: 16) { it.reload() }
                TextField("Search or type an address", text: $typed).textFieldStyle(.plain).focused($typing).onSubmit { it.go(typed); typing = false }
                    .padding(.horizontal, 13).frame(height: 34).background(.primary.opacity(0.07), in: .capsule).contentShape(.capsule).onTapGesture { typing = true }
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            if it.working || !it.turn.isEmpty {
                HStack(spacing: 11) {
                    if it.turn.isEmpty { ProgressView().controlSize(.small) } else { Icon("cursor", size: 17).foregroundStyle(Color.marker) }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(it.turn.isEmpty ? it.goal : it.turn).lineLimit(2)
                        if !it.turn.isEmpty { Text("This page is from \(it.site)").font(.ui(12.5)).foregroundStyle(.secondary) }
                    }
                    Spacer(minLength: 8)
                    if !it.turn.isEmpty { Button("Done") { it.done() }.buttonStyle(InkButton()) }
                    Button("Stop") { it.stop() }.buttonStyle(QuietButton())
                }
                .padding(.horizontal, 15).padding(.vertical, 9).background(Color.soft).transition(.opacity)
            }
            Color.hairline.frame(height: 1)
            if let live = it.live {
                LivePage(url: live).overlay { if it.turn.isEmpty { Color.clear.contentShape(.rect).onTapGesture {} } }
            } else { Page(web: web) }
        }
        .background(Color.page).font(.ui(14)).foregroundStyle(Color.ink).tint(.ink)
        .animation(.fluid, value: it.working).animation(.fluid, value: it.turn)
        .onChange(of: it.address, initial: true) { if !typing { typed = it.address } }
    }

    private struct Page: NSViewRepresentable {
        let web: WKWebView
        func makeNSView(context: Context) -> WKWebView { web }
        func updateNSView(_ view: WKWebView, context: Context) {}
    }
}
