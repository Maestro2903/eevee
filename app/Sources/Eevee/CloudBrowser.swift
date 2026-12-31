import Foundation
import Observation

@MainActor
final class CloudBrowser {
    struct Trouble: LocalizedError { let words: String; var errorDescription: String? { words } }
    enum Decision: Equatable { case go, secure(String), no(String) }

    static let home = URL(string: "https://api.browserbase.com")!
    private static let stays: TimeInterval = 1800

    private let key: String, base: URL
    private let http: URLSession
    private var socket: URLSessionWebSocketTask?
    private var waiting: [Int: CheckedContinuation<[String: Any], Error>] = [:]
    private var next = 0
    private var id = "", target = "", page = "", frame = "", world: Int?
    private var frames: Set<String> = []
    private var closing: Set<String> = []
    private(set) var loading = false
    private(set) var latest: Data?
    private(set) var live: URL?
    private(set) var address = ""
    var open: Bool { socket != nil }
    var userActs = false
    var moved: (String) -> Void = { _ in }
    var says: (String) -> Void = { _ in }
    var fails: (String) -> Void = { _ in }
    var ended: () -> Void = {}

    init(key: String, base: URL = CloudBrowser.home) {
        (self.key, self.base) = (key, base)
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 25
        c.httpCookieStorage = nil
        http = URLSession(configuration: c, delegate: Straight(), delegateQueue: nil)
    }

    private final class Straight: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? { nil }
    }

    func trusts(_ text: String?, _ schemes: Set<String>) -> URL? {
        guard let url = text.flatMap(URL.init(string:)), let host = url.host()?.lowercased(), schemes.contains(url.scheme?.lowercased() ?? ""), url.user() == nil else { return nil }
        return host == "browserbase.com" || host.hasSuffix(".browserbase.com") || base != Self.home && host == base.host() ? url : nil
    }

    static func region(hoursEast: Double = Double(TimeZone.current.secondsFromGMT()) / 3600) -> String {
        switch hoursEast { case ..<(-6.5): "us-west-2"; case ..<(-1.5): "us-east-1"; case ..<4.6: "eu-central-1"; default: "ap-southeast-1" }
    }

    private func rest(_ method: String, _ path: String, _ body: [String: Any]? = nil) async throws -> Any {
        var r = URLRequest(url: base.appending(path: path))
        r.httpMethod = method
        r.setValue(key, forHTTPHeaderField: "X-BB-API-Key")
        if let body { r.httpBody = try JSONSerialization.data(withJSONObject: body); r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let data: Data, reply: URLResponse
        do { (data, reply) = try await http.data(for: r) } catch { throw Trouble(words: "Browserbase couldn’t be reached. Check your connection.") }
        switch (reply as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200..<300: return (try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)) ?? [:]
        case 401, 403: throw Trouble(words: "Browserbase didn’t accept its key. Check it in Settings, Tools.")
        case 402: throw Trouble(words: "There’s no browser time left on your Browserbase plan.")
        case 404: throw Trouble(words: "Browserbase couldn’t find that.")
        case 429: throw Trouble(words: "Too many browsers are open at Browserbase. Try again in a minute.")
        default: throw Trouble(words: "Browserbase isn’t working right now. Try again in a moment.")
        }
    }

    func minutes() async throws -> Int {
        let projects = try await rest("GET", "v1/projects") as? [[String: Any]] ?? []
        guard let id = projects.first?["id"] as? String else { throw Trouble(words: "That key has no project at Browserbase.") }
        let used = try? await rest("GET", "v1/projects/\(id)/usage") as? [String: Any]
        return (used?["browserMinutes"] as? NSNumber)?.intValue ?? 0
    }

    func newContext() async throws -> String {
        guard let made = try await rest("POST", "v1/contexts", [:]) as? [String: Any], let id = made["id"] as? String, UUID(uuidString: id) != nil else { throw Trouble(words: "Browserbase couldn’t keep your sign-ins.") }
        return id
    }

    func forget(context: String) async throws {
        guard UUID(uuidString: context) != nil else { return }
        do { _ = try await rest("DELETE", "v1/contexts/\(context)") } catch let e as Trouble where e.words.hasSuffix("find that.") {}
    }

    func begin(context: String? = nil) async throws {
        var settings: [String: Any] = ["viewport": ["width": 1280, "height": 800], "blockAds": true, "solveCaptchas": false, "recordSession": false, "logSession": false]
        if let context { settings["context"] = ["id": context, "persist": true] }
        guard let made = try await rest("POST", "v1/sessions", ["browserSettings": settings, "timeout": Int(Self.stays), "keepAlive": false, "region": Self.region()]) as? [String: Any],
              let id = made["id"] as? String, id.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }) else { throw Trouble(words: "Browserbase couldn’t open a browser.") }
        self.id = id
        do {
            guard let at = trusts(made["connectUrl"] as? String, base == Self.home ? ["wss"] : ["ws", "wss"]) else { throw Trouble(words: "Browserbase couldn’t open a browser.") }
            let socket = http.webSocketTask(with: at)
            socket.maximumMessageSize = 48 << 20
            self.socket = socket
            socket.resume()
            receive(socket)
            try await attach()
            let views = try? await rest("GET", "v1/sessions/\(id)/debug") as? [String: Any]
            live = trusts(views?["debuggerFullscreenUrl"] as? String, base == Self.home ? ["https"] : ["http", "https"])
        } catch {
            await close()
            throw error as? Trouble ?? Trouble(words: "Browserbase’s browser didn’t answer.")
        }
    }

    private func attach() async throws {
        let there = try await call("Target.getTargets", whole: true)["targetInfos"] as? [[String: Any]] ?? []
        if let one = there.first(where: { $0["type"] as? String == "page" })?["targetId"] as? String { target = one }
        else { target = try await call("Target.createTarget", ["url": "about:blank"], whole: true)["targetId"] as? String ?? "" }
        page = try await call("Target.attachToTarget", ["targetId": target, "flatten": true], whole: true)["sessionId"] as? String ?? ""
        guard !page.isEmpty else { throw Trouble(words: "Browserbase’s browser didn’t answer.") }
        _ = try await call("Page.enable")
        let tree = try await call("Page.getFrameTree")["frameTree"] as? [String: Any]
        frame = (tree?["frame"] as? [String: Any])?["id"] as? String ?? target
        _ = try await call("Fetch.enable", ["patterns": [["resourceType": "Document"]]])
        _ = try await call("Page.addScriptToEvaluateOnNewDocument", ["source": Browser.watch, "worldName": "eevee"])
        _ = try? await call("Browser.setDownloadBehavior", ["behavior": "deny"], whole: true)
        _ = try await call("Target.setAutoAttach", ["autoAttach": true, "waitForDebuggerOnStart": true, "flatten": true])
        _ = try await call("Target.setDiscoverTargets", ["discover": true], whole: true)
        _ = try? await call("Page.startScreencast", ["format": "jpeg", "quality": 50, "maxWidth": 960, "maxHeight": 600])
    }

    func close() async {
        let socket = self.socket, id = self.id
        (self.socket, self.id, page, world, live, latest, loading, address, frames, closing) = (nil, "", "", nil, nil, nil, false, "", [], [])
        drop(Trouble(words: "The browser was closed."))
        socket?.cancel(with: .normalClosure, reason: nil)
        if !id.isEmpty { _ = try? await rest("POST", "v1/sessions/\(id)", ["status": "REQUEST_RELEASE"]) }
    }

    private func drop(_ why: Error) {
        let all = waiting.values
        waiting = [:]
        all.forEach { $0.resume(throwing: why) }
    }

    private func call(_ method: String, _ given: [String: Any] = [:], whole: Bool = false, on other: String? = nil, wait: TimeInterval = 20) async throws -> [String: Any] {
        guard let socket else { throw Trouble(words: "The browser was closed.") }
        next += 1
        let n = next
        var all: [String: Any] = ["id": n, "method": method, "params": given]
        if !whole { all["sessionId"] = other ?? page }
        let text = String(decoding: try JSONSerialization.data(withJSONObject: all), as: UTF8.self)
        let late = Task { [weak self] in
            try await Task.sleep(for: .seconds(wait))
            self?.waiting.removeValue(forKey: n)?.resume(throwing: Trouble(words: "The page didn’t answer in time."))
        }
        defer { late.cancel() }
        return try await withCheckedThrowingContinuation { c in
            waiting[n] = c
            socket.send(.string(text)) { [weak self] error in
                if error != nil { Task { @MainActor in self?.waiting.removeValue(forKey: n)?.resume(throwing: Trouble(words: "The connection to Browserbase was lost.")) } }
            }
        }
    }

    private func tell(_ method: String, _ given: [String: Any] = [:], whole: Bool = false, on other: String? = nil) { Task { _ = try? await call(method, given, whole: whole, on: other) } }

    private func receive(_ socket: URLSessionWebSocketTask) {
        Task { [weak self] in
            while let message = try? await socket.receive() {
                let data = switch message { case .string(let s): Data(s.utf8); case .data(let d): d; @unknown default: Data() }
                guard let said = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                guard let self, self.socket === socket else { return }
                self.came(said)
            }
            guard let self, self.socket === socket else { return }
            await self.close()
            self.ended()
        }
    }

    private func came(_ said: [String: Any]) {
        if let n = said["id"] as? Int {
            guard let one = waiting.removeValue(forKey: n) else { return }
            if let error = said["error"] as? [String: Any] { one.resume(throwing: Trouble(words: error["message"] as? String ?? "That didn’t work.")) } else { one.resume(returning: said["result"] as? [String: Any] ?? [:]) }
            return
        }
        let p = said["params"] as? [String: Any] ?? [:], name = said["method"] as? String ?? ""
        if name == "Target.targetCreated" || name == "Target.targetInfoChanged" { popped(p["targetInfo"] as? [String: Any] ?? [:]); return }
        let from = said["sessionId"] as? String ?? ""
        if name == "Target.attachedToTarget", !from.isEmpty, from == page || frames.contains(from), let new = p["sessionId"] as? String { met(new, p["targetInfo"] as? [String: Any] ?? [:]); return }
        if frames.contains(from) { if name == "Fetch.requestPaused" { stopped(p, on: from) }; return }
        guard from == page else { return }
        switch name {
        case "Page.frameNavigated":
            guard let f = p["frame"] as? [String: Any], f["parentId"] == nil else { return }
            (frame, world) = (f["id"] as? String ?? frame, nil)
            address = f["url"] as? String ?? ""
            moved(address)
        case "Page.navigatedWithinDocument": if p["frameId"] as? String == frame { address = p["url"] as? String ?? address; moved(address) }
        case "Page.frameStartedLoading": if p["frameId"] as? String == frame { loading = true }
        case "Page.frameStoppedLoading": if p["frameId"] as? String == frame { loading = false }
        case "Page.javascriptDialogOpening":
            says(String((p["message"] as? String ?? "").prefix(300)))
            let kind = p["type"] as? String
            if kind == "alert" || kind == "beforeunload" || !userActs { tell("Page.handleJavaScriptDialog", ["accept": kind == "alert" || kind == "beforeunload"]) }
        case "Page.screencastFrame":
            latest = (p["data"] as? String).flatMap { Data(base64Encoded: $0) }
            let n = p["sessionId"] ?? 0
            Task { try? await Task.sleep(for: .milliseconds(400)); tell("Page.screencastFrameAck", ["sessionId": n]) }
        case "Fetch.requestPaused": stopped(p)
        default: break
        }
    }

    static func decide(_ url: String, method: String, main: Bool) -> Decision {
        guard let at = URL(string: url) else { return .no("That address can’t be opened here.") }
        if !main { return ["about", "data", "blob"].contains(at.scheme?.lowercased()) || Browser.openable(at) ? .go : .no("") }
        if url == "about:blank" { return .go }
        guard Browser.openable(at) else { return .no("That address can’t be opened here.") }
        guard at.scheme?.lowercased() == "http" else { return .go }
        if method == "GET", at.port == nil || at.port == 80, var safe = URLComponents(url: at, resolvingAgainstBaseURL: false) {
            (safe.scheme, safe.port) = ("https", nil)
            if let to = safe.string { return .secure(to) }
        }
        return .no("That page isn’t encrypted, so it can’t be opened here.")
    }

    private func met(_ new: String, _ about: [String: Any]) {
        frames.insert(new)
        Task {
            if about["type"] as? String == "iframe" {
                guard (try? await call("Fetch.enable", ["patterns": [["resourceType": "Document"]]], on: new)) != nil else { return }
                _ = try? await call("Target.setAutoAttach", ["autoAttach": true, "waitForDebuggerOnStart": true, "flatten": true], on: new)
            }
            _ = try? await call("Runtime.runIfWaitingForDebugger", on: new)
        }
    }

    private func stopped(_ p: [String: Any], on other: String? = nil) {
        let request = p["request"] as? [String: Any] ?? [:], n = p["requestId"] as? String ?? "", main = other == nil && p["frameId"] as? String == frame, url = request["url"] as? String ?? ""
        switch Self.decide(url, method: request["method"] as? String ?? "GET", main: main) {
        case .go:
            Task {
                if let host = URL(string: url)?.host(), await Browser.leadsInside(host) {
                    if main { fails("That address can’t be opened here.") }
                    _ = try? await call("Fetch.failRequest", ["requestId": n, "errorReason": "BlockedByClient"], on: other)
                } else { _ = try? await call("Fetch.continueRequest", ["requestId": n], on: other) }
            }
        case .secure(let to): tell("Fetch.fulfillRequest", ["requestId": n, "responseCode": 307, "responseHeaders": [["name": "Location", "value": to]]], on: other)
        case .no(let why):
            if main { fails(why) }
            tell("Fetch.failRequest", ["requestId": n, "errorReason": "BlockedByClient"], on: other)
        }
    }

    private func popped(_ t: [String: Any]) {
        guard t["type"] as? String == "page", let one = t["targetId"] as? String, one != target else { return }
        guard !closing.contains(one), let url = t["url"] as? String, !url.isEmpty, url != "about:blank" else { return }
        closing.insert(one)
        tell("Target.closeTarget", ["targetId": one], whole: true)
        if let to = URL(string: url), Browser.openable(to) { Task { await go(to) } }
    }

    func go(_ url: URL) async {
        do {
            let reply = try await call("Page.navigate", ["url": url.absoluteString], wait: 30)
            if let why = reply["errorText"] as? String, !why.isEmpty, why != "net::ERR_ABORTED", why != "net::ERR_BLOCKED_BY_CLIENT" { fails("The page didn’t load: \(why.replacingOccurrences(of: "net::ERR_", with: "").replacingOccurrences(of: "_", with: " ").lowercased())") }
        } catch { fails(error.localizedDescription) }
    }

    func back() async {
        guard let past = try? await call("Page.getNavigationHistory"), let at = past["currentIndex"] as? Int, let all = past["entries"] as? [[String: Any]], at > 0, all.indices.contains(at - 1), let entry = all[at - 1]["id"] else { return }
        _ = try? await call("Page.navigateToHistoryEntry", ["entryId": entry])
    }

    func js(_ body: String, _ given: [String: Any]) async -> Any? {
        let names = given.keys.sorted(), values = names.map { ["value": given[$0]!] }
        for _ in 0..<2 {
            do {
                if world == nil { world = try await call("Page.createIsolatedWorld", ["frameId": frame, "worldName": "eevee"])["executionContextId"] as? Int }
                guard let world else { return nil }
                let reply = try await call("Runtime.callFunctionOn", ["functionDeclaration": "async function(\(names.joined(separator: ", "))) {\(body)\n}", "executionContextId": world, "arguments": values, "returnByValue": true, "awaitPromise": true])
                if reply["exceptionDetails"] != nil { return nil }
                return (reply["result"] as? [String: Any])?["value"]
            } catch { world = nil }
        }
        return nil
    }

    func picture() async -> Data? {
        guard let shot = try? await call("Page.captureScreenshot", ["format": "jpeg", "quality": 60])["data"] as? String else { return nil }
        return Data(base64Encoded: shot)
    }
}

@MainActor @Observable
final class BrowsePlace {
    enum State: Equatable { case none, checking, on(Int?), problem(String) }

    private(set) var state = State.none
    private(set) var trouble: String?
    var cloud: Bool { didSet { store.set(cloud, forKey: "browsesInCloud"); onChange?() } }
    @ObservationIgnored var onChange: (() -> Void)?
    var spot: String { !cloud ? "mac" : key.isEmpty ? "cloud_without_key" : "cloud" }
    var stays: Bool { didSet { store.set(stays, forKey: "browseStays"); if !stays { Task { await forget() } } } }
    @ObservationIgnored private var key: String
    @ObservationIgnored private let store: UserDefaults
    @ObservationIgnored private let base: URL
    @ObservationIgnored private let write: (String) -> Void
    var hasKey: Bool { state != .none }

    init(key: String, store: UserDefaults = .own, base: URL = CloudBrowser.home, write: @escaping (String) -> Void) {
        (self.key, self.store, self.base, self.write) = (key, store, base, write)
        (cloud, stays) = (store.bool(forKey: "browsesInCloud"), store.bool(forKey: "browseStays"))
        if !key.isEmpty { state = .on(nil) }
    }

    func take(_ new: String) async {
        let old = key
        trouble = nil
        state = .checking
        do {
            let used = try await CloudBrowser(key: new, base: base).minutes()
            if new != old { store.removeObject(forKey: "browseContext"); write(new) }
            key = new
            state = .on(used)
            onChange?()
        } catch { state = .problem(error.localizedDescription) }
    }

    func look() async { if !key.isEmpty, let used = try? await CloudBrowser(key: key, base: base).minutes(), !key.isEmpty { state = .on(used) } }

    func again(_ key: String) { self.key = key; state = key.isEmpty ? .none : .on(nil); onChange?() }

    func remove() async {
        guard await forget() else { return }
        (key, state, cloud) = ("", .none, false)
        write("")
    }

    @discardableResult private func forget() async -> Bool {
        guard let old = store.string(forKey: "browseContext") else { return true }
        do { try await CloudBrowser(key: key, base: base).forget(context: old); store.removeObject(forKey: "browseContext"); return true } catch { state = .on(nil); trouble = "Your sign-ins couldn’t be deleted at Browserbase. Try again when you’re online."; return false }
    }

    func hire() async throws -> CloudBrowser? {
        guard cloud else { return nil }
        guard !key.isEmpty else { throw CloudBrowser.Trouble(words: "Add your Browserbase key in Settings, Tools, or browse on this Mac.") }
        let it = CloudBrowser(key: key, base: base)
        var context: String?
        if stays {
            context = store.string(forKey: "browseContext")
            if context == nil { context = try await it.newContext(); store.set(context, forKey: "browseContext") }
        }
        try await it.begin(context: context)
        return it
    }
}
