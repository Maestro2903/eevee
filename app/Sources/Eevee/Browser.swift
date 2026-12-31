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
    @ObservationIgnored private var web: WKWebView?
    @ObservationIgnored private var window: NSWindow?
    @ObservationIgnored private var watching: [NSKeyValueObservation] = []
    @ObservationIgnored private var waiting: CheckedContinuation<Bool, Never>?
    @ObservationIgnored private var said = ""
    @ObservationIgnored private var failed = ""

    nonisolated static let store = UUID(uuidString: "6B1F0E8A-4C0D-4F62-9C39-EE0EE0EE0EE0")!
    private static let world = WKContentWorld.world(name: "eevee")

    var working: Bool { !goal.isEmpty }

    static func openable(_ url: URL) -> Bool {
        guard ["http", "https"].contains(url.scheme?.lowercased()), url.user() == nil, var host = url.host()?.lowercased(), !host.isEmpty else { return false }
        if host.hasPrefix("["), host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
        if host.contains(":") { return false }
        if host == "localhost" || !host.contains(".") || [".local", ".localhost", ".internal", ".lan", ".home", ".arpa"].contains(where: host.hasSuffix) { return false }
        guard host.allSatisfy({ $0.isNumber || $0 == "." || $0 == "x" || $0.isHexDigit }), host.split(separator: ".").last.map({ $0.allSatisfy(\.isNumber) || $0.hasPrefix("0x") }) == true else { return true }
        let p = host.split(separator: ".").compactMap { Int($0) }
        guard p.count == 4, p.allSatisfy({ (0...255).contains($0) }) else { return false }
        return !(p[0] == 0 || p[0] == 10 || p[0] == 127 || p[0] >= 224 || p[0] == 169 && p[1] == 254 || p[0] == 172 && (16...31).contains(p[1]) || p[0] == 192 && p[1] == 168 || p[0] == 100 && (64...127).contains(p[1]))
    }

    enum Verdict: Equatable { case go, ask(String), no(String) }
    struct Thing: Equatable { var kind = "", label = "", type = "", method = "", form = false, search = false, secret = false }

    static func judge(click t: Thing) -> Verdict {
        if t.kind == "gone" { return .no("That isn’t on the page any more. Read the page again.") }
        if Hands.serious(t.label) { return .ask(t.label) }
        if ["link", "check", "list", "box", "tab"].contains(t.kind) { return .go }
        if t.secret { return .no("This form has a password or card in it, so only the user can send it. Use hand_over.") }
        if t.type == "submit", t.form, t.method == "post", !t.search { return .ask(t.label.isEmpty ? "Send this form" : t.label) }
        if t.label.isEmpty { return .ask("a button without a name") }
        return .go
    }

    static func judge(fill t: Thing, enter: Bool) -> Verdict {
        if t.kind == "gone" { return .no("That isn’t on the page any more. Read the page again.") }
        if t.secret { return .no("Only the user types passwords, codes and card details. Use hand_over.") }
        if t.kind != "box" { return .no("Nothing can be typed there.") }
        guard enter, !t.search, !(t.form && t.method == "get") else { return .go }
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
        if UserDefaults.demo { window?.orderBack(nil) } else if front { window?.makeKeyAndOrderFront(nil); NSApp.activate() } else { window?.orderFrontRegardless() }
    }

    private func made() -> WKWebView {
        if let web { return web }
        let c = WKWebViewConfiguration()
        c.websiteDataStore = UserDefaults.demo ? .nonPersistent() : WKWebsiteDataStore(forIdentifier: Self.store)
        c.applicationNameForUserAgent = "Version/26.0 Safari/605.1.15"
        c.mediaTypesRequiringUserActionForPlayback = .all
        c.preferences.isElementFullscreenEnabled = false
        let made = WKWebView(frame: CGRect(x: 0, y: 0, width: 1060, height: 710), configuration: c)
        (made.navigationDelegate, made.uiDelegate, made.allowsBackForwardNavigationGestures) = (self, self, true)
        watching = [
            made.observe(\.url, options: [.initial, .new]) { [weak self] w, _ in MainActor.assumeIsolated { self?.address = w.url?.absoluteString ?? "" } },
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

    static func forget() async { try? await WKWebsiteDataStore.remove(forIdentifier: store) }
    func clear() async {
        window?.close()
        (web, window, watching) = (nil, nil, [])
        try? await Task.sleep(for: .milliseconds(400))
        await Self.forget()
    }

    func act(_ e: [String: Any], checks open: Bool = true) async -> [String: Any] {
        let n = e["n"] as? Int ?? -1, sure = e["was"] as? String
        failed = ""; said = ""
        switch e["do"] as? String {
        case "begin": goal = e["goal"] as? String ?? "Working"; show(front: false); return ["ok": true]
        case "end": (goal, turn) = ("", ""); waiting?.resume(returning: false); waiting = nil; return ["ok": true]
        case "go":
            guard let url = (e["url"] as? String).flatMap(URL.init(string:)), Self.openable(url) else { return ["problem": "That address can’t be opened here."] }
            made().load(URLRequest(url: url, timeoutInterval: 25))
        case "back": made().goBack()
        case "click", "fill":
            let filling = e["do"] as? String == "fill", enter = e["enter"] as? Bool == true, thing = await thing(n)
            switch filling ? Self.judge(fill: thing, enter: enter) : Self.judge(click: thing) {
            case .no(let why): return ["problem": why]
            case .ask(let label) where sure != label: return ["confirm": label]
            default: break
            }
            let done = await js(filling ? Self.fill : Self.click, ["n": n, "text": e["text"] as? String ?? "", "enter": enter]) as? String
            if let done, done != "ok" { return ["problem": done] }
        case "choose": if let why = await js(Self.choose, ["n": n, "text": e["text"] as? String ?? ""]) as? String, why != "ok" { return ["problem": why] }
        case "read": break
        case "look": return await picture()
        case "hand_over":
            turn = e["why"] as? String ?? "Your turn"
            show()
            let went = await withCheckedContinuation { waiting?.resume(returning: false); waiting = $0 }
            turn = ""
            guard went else { return ["stopped": true] }
        default: return ["problem": "Eevee’s browser can’t do that."]
        }
        guard !open || window?.isVisible == true || UserDefaults.demo else { return ["stopped": true] }
        await settle()
        return await page(from: e["from"] as? Int ?? 0)
    }

    private func settle() async {
        try? await Task.sleep(for: .milliseconds(250))
        let end = Date.now.addingTimeInterval(14)
        while web?.isLoading == true, Date.now < end { try? await Task.sleep(for: .milliseconds(120)) }
        var last = -1
        for _ in 0..<8 {
            let now = await js("return document.body ? document.body.innerText.length : 0") as? Int ?? 0
            if now == last, now > 0 { break }
            last = now
            try? await Task.sleep(for: .milliseconds(250))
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
        return Thing(kind: d["kind"] as? String ?? "gone", label: d["label"] as? String ?? "", type: d["type"] as? String ?? "", method: d["method"] as? String ?? "", form: d["form"] as? Bool ?? false, search: d["search"] as? Bool ?? false, secret: d["secret"] as? Bool ?? false)
    }

    private func js(_ body: String, _ given: [String: Any] = [:]) async -> Any? {
        guard let web else { return nil }
        return try? await web.callAsyncJavaScript(Self.tools + body, arguments: given, in: nil, contentWorld: Self.world)
    }

    private func picture() async -> [String: Any] {
        guard let web else { return ["problem": "There’s no page yet."] }
        let c = WKSnapshotConfiguration()
        c.snapshotWidth = 1100
        guard let image = try? await web.takeSnapshot(configuration: c), let tiff = image.tiffRepresentation, let jpeg = NSBitmapImageRep(data: tiff)?.representation(using: .jpeg, properties: [.compressionFactor: 0.6]) else { return ["problem": "The page couldn’t be drawn."] }
        return ["ok": true, "image": jpeg.base64EncodedString()]
    }

    static let tools = #"""
    const squash = t => (t || '').replace(/\s+/g, ' ').trim();
    const labelled = e => squash(e.getAttribute('aria-label') || (e.getAttribute('aria-labelledby') || '').split(' ').map(i => document.getElementById(i)?.innerText || '').join(' ')
      || (e.labels && e.labels[0]?.innerText) || (['submit', 'button', 'reset'].includes(e.type) && e.value) || e.placeholder || (!['INPUT', 'TEXTAREA', 'SELECT'].includes(e.tagName) && e.innerText) || e.title || e.querySelector?.('img[alt]')?.alt || e.name || '').slice(0, 120);
    const kindOf = e => {
      const t = e.tagName, r = e.getAttribute('role');
      if (t === 'A' && e.href) return 'link';
      if (t === 'SELECT') return 'list';
      if (t === 'TEXTAREA' || e.isContentEditable || r === 'textbox' || r === 'searchbox' || r === 'combobox' && t === 'INPUT') return 'box';
      if (t === 'INPUT') return ['checkbox', 'radio'].includes(e.type) ? 'check' : ['submit', 'button', 'reset', 'image'].includes(e.type) ? 'button' : e.type === 'hidden' ? '' : e.type === 'file' ? '' : 'box';
      if (['checkbox', 'radio', 'switch', 'option', 'menuitemradio', 'menuitemcheckbox'].includes(r)) return 'check';
      if (r === 'tab') return 'tab';
      if (t === 'BUTTON' || t === 'SUMMARY' || ['button', 'menuitem', 'link', 'combobox'].includes(r) || e.hasAttribute('onclick')) return 'button';
      return '';
    };
    const hiddenField = /pass(word|code)|\bpin\b|\botp\b|cvv|cvc|security code|card ?number|one.?time|verification code/i;
    const secretBox = e => e.type === 'password' || /^(cc-|one-time-code|current-password|new-password)/.test(e.autocomplete || '') || (kindOf(e) === 'box' && hiddenField.test(labelled(e) + ' ' + (e.name || '') + ' ' + (e.id || '')));
    const get = n => { const e = (window.__eevee || [])[n]; return e && e.isConnected ? e : null; };
    """#

    static let read = #"""
    const all = window.__eevee = [];
    const blocks = /^(ADDRESS|ARTICLE|ASIDE|BLOCKQUOTE|DD|DIV|DL|DT|FIELDSET|FIGURE|FOOTER|FORM|H[1-6]|HEADER|HR|LI|MAIN|NAV|OL|P|PRE|SECTION|TABLE|TR|UL)$/;
    let out = '';
    const shown = e => { const s = getComputedStyle(e); return s.display !== 'none' && s.visibility !== 'hidden' && s.opacity !== '0'; };
    const walk = e => {
      if (e.nodeType === 3) { const t = e.data.replace(/\s+/g, ' '); if (t.trim()) out += t; return; }
      if (e.nodeType !== 1 || ['SCRIPT', 'STYLE', 'NOSCRIPT', 'TEMPLATE', 'SVG', 'svg', 'IFRAME', 'VIDEO', 'CANVAS', 'HEAD'].includes(e.tagName) || e.getAttribute('aria-hidden') === 'true' && !e.children.length || !shown(e)) return;
      const kind = kindOf(e), block = blocks.test(e.tagName);
      if (kind) {
        const n = all.push(e) - 1, label = labelled(e);
        let more = '';
        if (kind === 'box' && !secretBox(e)) { const v = squash(e.value ?? e.innerText).slice(0, 80); if (v) more = ` = "${v}"`; }
        if (kind === 'check') more = (e.checked || e.getAttribute('aria-checked') === 'true' || e.getAttribute('aria-selected') === 'true') ? ' on' : ' off';
        if (kind === 'list') more = ` = "${squash(e.selectedOptions[0]?.text)}" of ${[...e.options].slice(0, 25).map(o => squash(o.text)).join(' | ')}`;
        if (e.disabled || e.getAttribute('aria-disabled') === 'true') more += ' (off)';
        if (label || kind !== 'link') out += ` [${n} ${secretBox(e) ? 'secret box' : kind}: ${label}${more}] `;
        return;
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
    return { url: location.href, title: document.title, text: out.slice(start, end), next: end < out.length ? end : 0 };
    """#

    static let about = #"""
    const e = get(n);
    if (!e) return null;
    const f = e.form || e.closest('form'), label = labelled(e);
    return { kind: kindOf(e), label, type: e.tagName === 'BUTTON' && !e.hasAttribute('type') && f ? 'submit' : (e.type === 'image' ? 'submit' : e.type || ''), method: f ? (f.method || 'get').toLowerCase() : '', form: !!f,
      search: e.type === 'search' || e.getAttribute('role') === 'searchbox' || !!e.closest('[role=search]') || /search|find|suche|buscar|தேடு|खोज/i.test(label + ' ' + (e.name || '')) || f?.getAttribute('role') === 'search',
      secret: secretBox(e) || !!f && kindOf(e) !== 'box' && [...f.elements].some(x => secretBox(x)) };
    """#

    static let click = #"""
    const e = get(n);
    if (!e) return "That isn’t on the page any more. Read the page again.";
    e.scrollIntoView({ block: 'center' });
    if (e.target === '_blank') e.target = '_self';
    for (const t of ['pointerdown', 'mousedown', 'pointerup', 'mouseup']) e.dispatchEvent(new (t.startsWith('p') ? PointerEvent : MouseEvent)(t, { bubbles: true, cancelable: true, composed: true, view: window }));
    e.click();
    return 'ok';
    """#

    static let fill = #"""
    const e = get(n);
    if (!e) return "That isn’t on the page any more. Read the page again.";
    e.scrollIntoView({ block: 'center' }); e.focus();
    if (e.isContentEditable) { document.getSelection().selectAllChildren(e); document.execCommand('insertText', false, text); }
    else {
      const set = Object.getOwnPropertyDescriptor(e.tagName === 'TEXTAREA' ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype, 'value')?.set;
      set ? set.call(e, text) : e.value = text;
      e.dispatchEvent(new InputEvent('input', { bubbles: true, data: text, inputType: 'insertText' })); e.dispatchEvent(new Event('change', { bubbles: true }));
    }
    if (enter) {
      const go = ['keydown', 'keypress', 'keyup'].map(t => e.dispatchEvent(new KeyboardEvent(t, { key: 'Enter', code: 'Enter', keyCode: 13, which: 13, bubbles: true, cancelable: true })));
      if (go[0] && e.form && e.tagName !== 'TEXTAREA') e.form.requestSubmit ? e.form.requestSubmit() : e.form.submit();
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
        if action.targetFrame?.isMainFrame == false { return ["http", "https", "about", "data", "blob"].contains(url.scheme?.lowercased()) ? .allow : .cancel }
        if url.absoluteString == "about:blank" || Self.openable(url) { return action.shouldPerformDownload ? .cancel : .allow }
        failed = "That address can’t be opened here."
        return .cancel
    }
    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        if response.canShowMIMEType { return .allow }
        failed = "That’s a file to download, and Eevee’s browser doesn’t download."
        return .cancel
    }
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
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType) async -> WKPermissionDecision { .deny }

    func windowWillClose(_ notification: Notification) {
        turn = ""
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
                IconButton("chevron_left", "Back", size: 17) { it.back() }.disabled(!it.canBack)
                IconButton("chevron_right", "Forward", size: 17) { it.forward() }.disabled(!it.canForward)
                IconButton(it.loading ? "dismiss" : "arrow_clockwise", it.loading ? "Stop loading" : "Load again", size: 16) { it.reload() }
                TextField("Search or type an address", text: $typed).textFieldStyle(.plain).focused($typing).onSubmit { it.go(typed); typing = false }
                    .padding(.horizontal, 13).frame(height: 34).background(.primary.opacity(0.07), in: .capsule).contentShape(.capsule).onTapGesture { typing = true }
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            if it.working || !it.turn.isEmpty {
                HStack(spacing: 11) {
                    if it.turn.isEmpty { ProgressView().controlSize(.small) } else { Icon("cursor", size: 17).foregroundStyle(Color.marker) }
                    Text(it.turn.isEmpty ? it.goal : it.turn).lineLimit(2)
                    Spacer(minLength: 8)
                    if !it.turn.isEmpty { Button("Done") { it.done() }.buttonStyle(InkButton()) }
                    Button("Stop") { it.stop() }.buttonStyle(QuietButton())
                }
                .padding(.horizontal, 15).padding(.vertical, 9).background(Color.soft).transition(.opacity)
            }
            Color.hairline.frame(height: 1)
            Page(web: web)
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
