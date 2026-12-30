import AppKit
import WebKit

@MainActor
final class InstagramSignIn: NSObject, WKNavigationDelegate, WKUIDelegate, WKHTTPCookieStoreObserver, NSWindowDelegate {
    private var window: NSWindow?
    private var page: WKWebView?
    private let done: (String?) -> Void
    private var finished = false

    init(done: @escaping (String?) -> Void) {
        self.done = done
        super.init()
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let page = WKWebView(frame: CGRect(x: 0, y: 0, width: 440, height: 680), configuration: config)
        page.navigationDelegate = self
        page.uiDelegate = self
        config.websiteDataStore.httpCookieStore.add(self)
        let w = NSWindow(contentRect: page.frame, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        w.title = "www.instagram.com"
        w.contentView = page
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.center()
        (window, self.page) = (w, page)
        page.load(URLRequest(url: URL(string: "https://www.instagram.com/accounts/login/")!))
        w.makeKeyAndOrderFront(nil)
    }

    static func belongs(_ url: URL?) -> Bool {
        guard let url, let host = url.host()?.lowercased() else { return url?.absoluteString == "about:blank" }
        return url.scheme == "https" && ["instagram.com", "facebook.com"].contains { host == $0 || host.hasSuffix("." + $0) }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        action.targetFrame?.isMainFrame == false || Self.belongs(action.request.url) ? .allow : .cancel
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) { window?.title = webView.url?.host() ?? "Instagram" }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if Self.belongs(action.request.url) { webView.load(action.request) }
        return nil
    }

    nonisolated func cookiesDidChange(in store: WKHTTPCookieStore) { Task { @MainActor in await look(store) } }

    private func look(_ store: WKHTTPCookieStore) async {
        let cookies = await store.allCookies()
        guard let session = cookies.first(where: { $0.name == "sessionid" && $0.domain.hasSuffix("instagram.com") && !$0.value.isEmpty }) else { return }
        finish(session.value)
    }

    func windowWillClose(_ notification: Notification) { finish(nil) }

    private func finish(_ session: String?) {
        guard !finished else { return }
        finished = true
        page?.configuration.websiteDataStore.httpCookieStore.remove(self)
        page?.stopLoading()
        page = nil
        window?.delegate = nil
        window?.close()
        window = nil
        done(session?.removingPercentEncoding ?? session)
    }
}
