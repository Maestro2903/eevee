import Foundation
import Network
import Testing
@testable import Eevee

@MainActor final class PretendBrowserbase {
    let listener: NWListener
    var asked: [(line: String, body: [String: Any], key: String)] = []
    var socket = "", view = "", status = 200
    var port: UInt16 { listener.port?.rawValue ?? 0 }
    var base: URL { URL(string: "http://127.0.0.1:\(port)")! }

    init() async throws {
        listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { [weak self] c in c.start(queue: .main); MainActor.assumeIsolated { self?.read(c, Data()) } }
        listener.start(queue: .main)
        for _ in 0..<500 where port == 0 { try await Task.sleep(for: .milliseconds(10)) }
    }

    private func read(_ c: NWConnection, _ had: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, _ in
            MainActor.assumeIsolated {
                guard let self, let data else { return }
                let all = had + data, text = String(decoding: all, as: UTF8.self)
                guard let head = text.range(of: "\r\n\r\n") else { if !done { self.read(c, all) }; return }
                let lines = text[..<head.lowerBound].components(separatedBy: "\r\n"), body = text[head.upperBound...]
                let length = lines.first { $0.lowercased().hasPrefix("content-length:") }.flatMap { Int($0.split(separator: ":")[1].trimmingCharacters(in: .whitespaces)) } ?? 0
                guard body.utf8.count >= length else { self.read(c, all); return }
                let line = lines[0].components(separatedBy: " ").prefix(2).joined(separator: " ")
                let key = lines.first { $0.lowercased().hasPrefix("x-bb-api-key:") }.map { $0.dropFirst(13).trimmingCharacters(in: .whitespaces) } ?? ""
                self.asked.append((line, (try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any]) ?? [:], key))
                let reply = self.answer(line)
                c.send(content: Data("HTTP/1.1 \(self.status) X\r\nContent-Type: application/json\r\nContent-Length: \(reply.utf8.count)\r\nConnection: close\r\n\r\n\(reply)".utf8), completion: .contentProcessed { _ in c.cancel() })
            }
        }
    }

    private func answer(_ line: String) -> String {
        switch line {
        case "POST /v1/sessions": #"{"id":"made-up-session","connectUrl":"\#(socket)"}"#
        case "GET /v1/sessions/made-up-session/debug": #"{"debuggerFullscreenUrl":"\#(view)"}"#
        case "GET /v1/projects": #"[{"id":"p1","name":"Mine"}]"#
        case "GET /v1/projects/p1/usage": #"{"browserMinutes":12,"proxyBytes":0}"#
        case "POST /v1/contexts": #"{"id":"6B1F0E8A-4C0D-4F62-9C39-EE0EE0EE0EE1"}"#
        default: "{}"
        }
    }
}

@Suite(.serialized) @MainActor struct CloudBrowserTests {
    @Test func whichAddressesItMayOpen() {
        #expect(CloudBrowser.decide("https://shop.example/a", method: "GET", main: true) == .go)
        #expect(CloudBrowser.decide("http://shop.example/a?b=1", method: "GET", main: true) == .secure("https://shop.example/a?b=1"))
        for bad in ["http://169.254.169.254/latest/meta-data", "https://localhost/", "file:///etc/passwd", "javascript:alert(1)", "http://shop.example:8080/", "https://user:pw@shop.example/", "chrome://settings"] {
            if case .no = CloudBrowser.decide(bad, method: "GET", main: true) {} else { Issue.record("\(bad)") }
        }
        if case .no = CloudBrowser.decide("http://shop.example/", method: "POST", main: true) {} else { Issue.record("a form without encryption") }
        #expect(CloudBrowser.decide("http://10.0.0.1/", method: "GET", main: false) == .no("") && CloudBrowser.decide("about:blank", method: "GET", main: false) == .go)
        #expect([5.5: "ap-southeast-1", 1: "eu-central-1", -5: "us-east-1", -8: "us-west-2"].allSatisfy { CloudBrowser.region(hoursEast: $0) == $1 })
    }

    @Test func onlyBrowserbaseIsTrusted() {
        let it = CloudBrowser(key: "made-up")
        #expect(it.trusts("wss://connect.browserbase.com/x?signingKey=1", ["wss"]) != nil && it.trusts("https://www.browserbase.com/devtools-fullscreen/a", ["https"]) != nil)
        for bad in ["ws://connect.browserbase.com/", "wss://browserbase.com.evil.example/", "wss://evilbrowserbase.com/", "wss://a@connect.browserbase.com/", "wss://127.0.0.1/", "", nil] { #expect(it.trusts(bad, ["wss"]) == nil) }
    }

    @Test func theKeyIsTriedAndProblemsAreSaidPlainly() async throws {
        let there = try await PretendBrowserbase(), it = CloudBrowser(key: "made-up-key", base: there.base)
        defer { there.listener.cancel() }
        #expect(try await it.minutes() == 12 && there.asked.allSatisfy { $0.key == "made-up-key" })
        #expect(UUID(uuidString: try await it.newContext()) != nil)
        for (status, words) in [(401, "accept its key"), (402, "no browser time"), (429, "Too many"), (500, "isn’t working")] {
            there.status = status
            do { try await it.begin(); Issue.record("\(status)") } catch { #expect(error.localizedDescription.contains(words), "\(error.localizedDescription)") }
        }
        there.status = 200
        there.socket = "ws://evil.example/"
        await #expect(throws: CloudBrowser.Trouble.self) { try await it.begin() }
        #expect(!it.open && there.asked.last?.line == "POST /v1/sessions/made-up-session" && there.asked.last?.body["status"] as? String == "REQUEST_RELEASE", "it never leaves a browser running")
    }

    @Test func stoppingWhileItOpensStillClosesIt() async throws {
        let there = try await PretendBrowserbase(), it = CloudBrowser(key: "made-up-key", base: there.base)
        defer { there.listener.cancel() }
        there.socket = "ws://127.0.0.1:9/"
        let opening = Task { try await it.begin() }
        await Task.yield()
        opening.cancel()
        await #expect(throws: (any Error).self) { try await opening.value }
        for _ in 0..<200 where there.asked.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(there.asked.contains { $0.line == "POST /v1/sessions" } && there.asked.contains { $0.line == "POST /v1/sessions/made-up-session" && $0.body["status"] as? String == "REQUEST_RELEASE" }, "\(there.asked.map(\.line))")
    }

    @Test func bothDevicesGetTheSameSignIns() async throws {
        let there = try await PretendBrowserbase(), store = UserDefaults(suiteName: "eevee-both-\(UUID().uuidString)")!
        defer { there.listener.cancel() }
        let place = BrowsePlace(key: "made-up-key", store: store, base: there.base) { _ in }
        place.stays = true
        async let one = place.lent(), two = place.lent()
        let both = await [one, two].map { $0["context"] as? String ?? "" }
        #expect(both[0] == both[1] && !both[0].isEmpty && there.asked.count { $0.line == "POST /v1/contexts" } == 1)
    }

    @Test func whatAnIPhoneIsLentToBrowse() async throws {
        let there = try await PretendBrowserbase(), store = UserDefaults(suiteName: "eevee-lent-\(UUID().uuidString)")!
        defer { there.listener.cancel() }
        let none = BrowsePlace(key: "", store: store, base: there.base) { _ in }
        #expect(await none.lent() as? [String: String] == ["key": "", "context": ""])
        let place = BrowsePlace(key: "made-up-key", store: store, base: there.base) { _ in }
        #expect(await place.lent() as? [String: String] == ["key": "made-up-key", "context": ""] && there.asked.isEmpty, "sign-ins only stay if they chose so")
        place.stays = true
        let lent = await place.lent() as? [String: String]
        #expect(lent?["context"] == "6B1F0E8A-4C0D-4F62-9C39-EE0EE0EE0EE1" && store.string(forKey: "browseContext") == lent?["context"], "both use the same one")
        #expect(await place.lent() as? [String: String] == lent && there.asked.count == 1)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["EEVEE_CHROMIUM"] != nil)) func aRealBrowserIsReadAndUsed() async throws {
        let there = try await PretendBrowserbase()
        defer { there.listener.cancel() }
        (there.socket, there.view) = (ProcessInfo.processInfo.environment["EEVEE_CHROMIUM"]!, "http://127.0.0.1:\(there.port)/view")
        let browser = Browser(), hired = CloudBrowser(key: "made-up-key", base: there.base)
        browser.hires = { try await hired.begin(); return hired }
        let began = await browser.act(["do": "begin", "goal": "Try it"], checks: true)
        #expect(began["where"] as? String == "Browserbase", "\(began)")
        let opts = there.asked.first { $0.line == "POST /v1/sessions" }?.body["browserSettings"] as? [String: Any]
        #expect(opts?["recordSession"] as? Bool == false && opts?["logSession"] as? Bool == false && opts?["solveCaptchas"] as? Bool == false && opts?["context"] == nil)

        var reply = await browser.act(["do": "go", "url": "http://example.com/"])
        var page = reply["page"] as? [String: Any]
        #expect(page?["url"] as? String == "https://example.com/" && (page?["text"] as? String)?.contains("documentation examples") == true, "\(reply)")
        #expect(browser.site == "example.com")
        for _ in 0..<100 where hired.latest == nil { try await Task.sleep(for: .milliseconds(50)) }
        #expect((await browser.glimpse()?.count ?? 0) > 1000)
        #expect(((await browser.act(["do": "look"]))["image"] as? String)?.isEmpty == false)

        reply = await browser.act(["do": "go", "url": "https://en.wikipedia.org/wiki/Special:Search?search=&ns0=1"])
        page = reply["page"] as? [String: Any]
        let text = page?["text"] as? String ?? ""
        let box = text.firstMatch(of: #/\[(\d+) box: [^\]]*[Ss]earch/#).flatMap { Int($0.1) }
        #expect(box != nil, "\(text.prefix(500))")
        reply = await browser.act(["do": "fill", "n": box ?? 0, "text": "Pokémon Eevee", "enter": true])
        for _ in 0..<60 where !browser.address.contains("Eevee") { try await Task.sleep(for: .milliseconds(100)) }
        #expect(browser.address.contains("Eevee"), "\(browser.address) \(reply["problem"] ?? "")")
        reply = await browser.act(["do": "back"])
        #expect(((reply["page"] as? [String: Any])?["url"] as? String)?.contains("Special:Search") == true, "\(reply)")

        _ = await hired.js("document.body.innerHTML = '<form method=post action=/buy><button>Buy now</button></form><a id=p href=https://example.com/ target=_blank onclick=\"window.open(this.href);return false\">More</a>'; return 1", [:])
        page = (await browser.act(["do": "read"]))["page"] as? [String: Any]
        let buy = (page?["text"] as? String)?.firstMatch(of: #/\[(\d+) button: Buy now/#).flatMap { Int($0.1) }
        #expect((await browser.act(["do": "click", "n": buy ?? -1]))["confirm"] as? String == "Buy now", "buying asks first here too")
        #expect((await browser.act(["do": "go", "url": "http://169.254.169.254/"]))["problem"] != nil)
        _ = await hired.js("setTimeout(() => location.href = 'http://169.254.169.254/latest', 0); return 1", [:])
        try await Task.sleep(for: .milliseconds(700))
        #expect(!hired.address.contains("169.254"))

        #expect((await browser.act(["do": "live"]))["url"] as? String == "", "nobody gets the live address unless it’s their turn")
        _ = await browser.act(["do": "end"])
        #expect(!hired.open && there.asked.last?.body["status"] as? String == "REQUEST_RELEASE")
    }
}
