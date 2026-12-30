import Foundation
import Testing
@testable import Eevee

final class Pretend: URLProtocol, @unchecked Sendable {
    struct Asked { let method, path: String; let auth: String?; let body: Data }
    nonisolated(unsafe) static var asked: [Asked] = []
    nonisolated(unsafe) static var answer: (Asked) -> (Int, Any) = { _ in (500, [:]) }
    static let lock = NSLock()

    static func session(_ answer: @escaping (Asked) -> (Int, Any)) -> URLSession {
        lock.withLock { asked = []; self.answer = answer }
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [Pretend.self]
        return URLSession(configuration: c)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        var body = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open(); var part = [UInt8](repeating: 0, count: 65_536)
            while case let n = stream.read(&part, maxLength: part.count), n > 0 { body += part[..<n] }
        }
        let url = request.url!, one = Asked(method: request.httpMethod ?? "GET", path: url.host()! + url.path(), auth: request.value(forHTTPHeaderField: "Authorization") ?? request.value(forHTTPHeaderField: "x-api-key"), body: body)
        let (code, made) = Self.lock.withLock { Self.asked.append(one); return Self.answer(one) }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: made))
        client?.urlProtocolDidFinishLoading(self)
    }
}

private final class Cloudflare: @unchecked Sendable {
    var accounts = ["a1": "Personal"], subdomain: String? = "made-up", scripts: [String: String] = [:], secrets: Set<String> = [], token = "cfut_" + String(repeating: "x", count: 40), mayWrite = true, waits = 2

    func reply(_ r: Pretend.Asked) -> (Int, Any) {
        func ok(_ result: Any) -> (Int, Any) { (200, ["success": true, "errors": [], "result": result]) }
        func no(_ status: Int, _ code: Int, _ text: String) -> (Int, Any) { (status, ["success": false, "errors": [["code": code, "message": text]]]) }
        if r.path.hasSuffix("workers.dev/link") { waits -= 1; return (waits < 0 ? 426 : 404, [:]) }
        guard r.auth == "Bearer \(token)" else { return no(400, 6003, "Invalid request headers") }
        let path = r.path.replacingOccurrences(of: "api.cloudflare.com/client/v4/", with: "")
        if path == "accounts" { return ok(accounts.map { ["id": $0.key, "name": $0.value] }) }
        guard mayWrite else { return no(403, 10000, "Authentication error") }
        if path.hasSuffix("/workers/scripts") { return ok(path.contains("a1") ? scripts.map { ["id": $0.key, "migration_tag": $0.value] } : []) }
        if path.hasSuffix("/workers/subdomain") {
            if r.method == "PUT" { subdomain = (try! JSONSerialization.jsonObject(with: r.body) as! [String: String])["subdomain"] }
            return subdomain.map { ok(["subdomain": $0]) } ?? no(404, 10007, "You do not have a workers.dev subdomain")
        }
        if path.hasSuffix("/scripts/eevee-link/subdomain") { return ok(["enabled": true]) }
        if path.hasSuffix("/secrets") { secrets.insert((try! JSONSerialization.jsonObject(with: r.body) as! [String: String])["name"]!); return ok([:]) }
        if path.contains("/secrets/") { return secrets.remove("ANTHROPIC_API_KEY") == nil ? no(404, 10056, "Secret not found") : ok([:]) }
        if path.hasSuffix("/scripts/eevee-link") {
            let m = Self.metadata(r.body), steps = m["migrations"] as? [String: Any]
            if (steps?["old_tag"] as? String ?? "") != scripts["eevee-link", default: ""], steps != nil { return no(412, 10079, "Migration tag precondition failed") }
            if steps == nil, scripts["eevee-link"] != "v2" { return no(400, 10061, "Cannot create binding for class 'Link'") }
            scripts["eevee-link"] = steps?["new_tag"] as? String ?? scripts["eevee-link"]
            return ok([:])
        }
        return no(404, 7003, "No route")
    }

    static func metadata(_ body: Data) -> [String: Any] {
        let text = String(decoding: body, as: UTF8.self), start = text.range(of: "application/json\r\n\r\n")!.upperBound
        return try! JSONSerialization.jsonObject(with: Data(text[start..<text.range(of: "\r\n--", range: start..<text.endIndex)!.lowerBound].utf8)) as! [String: Any]
    }
}

@Suite(.serialized) struct KeysTests {
    private func setup(_ there: Cloudflare, token: String? = nil, file: URL? = nil) -> (RelaySetup, URL) {
        let kept = file ?? FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).appending(path: "cloud.json")
        return (RelaySetup(token: token ?? there.token, session: Pretend.session(there.reply), kept: kept, code: { Data("export default {}".utf8) }, pause: .milliseconds(5)), kept)
    }

    @Test func aNewAccountGetsTheRelay() async throws {
        let there = Cloudflare()
        there.subdomain = nil
        let (setup, kept) = setup(there)
        let steps = Seen()
        try await setup.run { await steps.add($0) }
        #expect(await steps.all == [.account, .upload, .start])
        let relay = try #require(RelaySetup.read(kept))
        #expect(relay.url == "https://eevee-link.\(there.subdomain!).workers.dev" && there.subdomain!.hasPrefix("eevee-"))
        #expect(relay.key.count == 64 && relay.mac.count == 64 && relay.key != relay.mac && !relay.agents)
        #expect(try FileManager.default.attributesOfItem(atPath: kept.path)[.posixPermissions] as? Int == 0o600)
        let sent = try #require(Pretend.asked.first { $0.method == "PUT" && $0.path.hasSuffix("/eevee-link") })
        let m = Cloudflare.metadata(sent.body), secrets = (m["bindings"] as! [[String: String]]).filter { $0["type"] == "secret_text" }.reduce(into: [:]) { $0[$1["name"]!] = $1["text"] }
        #expect(secrets == ["LINK_KEY": relay.key, "MAC_KEY": relay.mac])
        #expect(String(decoding: sent.body, as: UTF8.self).contains("name=\"index.js\"; filename=\"index.js\"\r\nContent-Type: application/javascript+module\r\n\r\nexport default {}\r\n"))
        #expect(Pretend.asked.last?.auth == "Bearer \(relay.mac)")
        #expect(Pretend.asked.filter { $0.auth?.contains("cfut_") == true }.allSatisfy { $0.path.hasPrefix("api.cloudflare.com/") })
        #expect(!(try String(contentsOf: kept, encoding: .utf8)).contains("cfut_"))
    }

    @Test func anUpdateKeepsPhonesPaired() async throws {
        let there = Cloudflare()
        let (first, kept) = setup(there)
        try await first.run { _ in }
        let before = RelaySetup.read(kept)
        there.waits = 0
        try await setup(there, file: kept).0.run { _ in }
        #expect(RelaySetup.read(kept) == before)
        #expect(Cloudflare.metadata(Pretend.asked.first { $0.method == "PUT" }!.body)["migrations"] == nil)
        there.scripts["eevee-link"] = "v1"
        try await setup(there, file: kept).0.run { _ in }
        let steps = Cloudflare.metadata(Pretend.asked.first { $0.method == "PUT" }!.body)["migrations"] as? [String: Any]
        #expect(steps?["old_tag"] as? String == "v1" && (steps?["steps"] as? [[String: [String]]]) == [["new_sqlite_classes": ["Jobs"]]])
    }

    @Test func saysWhatIsWrongWithAToken() async {
        let there = Cloudflare()
        await #expect(throws: RelaySetup.Failure.refused) { try await self.setup(there, token: "cfut_wrong").0.run { _ in } }
        there.mayWrite = false
        await #expect(throws: RelaySetup.Failure.cantChange) { try await self.setup(there).0.run { _ in } }
        there.accounts = [:]
        await #expect(throws: RelaySetup.Failure.cantSee) { try await self.setup(there).0.run { _ in } }
    }

    @Test func asksWhichAccountOnlyWhenItCannotTell() async throws {
        let there = Cloudflare()
        there.accounts = ["a1": "Personal", "a2": "The studio"]
        do { try await setup(there).0.run { _ in }; Issue.record("it guessed") } catch RelaySetup.Failure.several(let all) { #expect(all.count == 2) }
        #expect(!Pretend.asked.contains { $0.method == "PUT" })
        try await setup(there).0.run(on: .init(id: "a1", name: "")) { _ in }
        there.waits = 0
        let (again, _) = setup(there)
        try await again.run { _ in }
        #expect(Pretend.asked.first { $0.method == "PUT" }?.path.contains("/a1/") == true)
    }

    @Test func cloudAgentsGoOnAndOff() async throws {
        let there = Cloudflare()
        let (setup, kept) = setup(there)
        try await setup.run { _ in }
        try await setup.agents("sk-ant-made-up")
        #expect(there.secrets == ["ANTHROPIC_API_KEY"] && RelaySetup.read(kept)?.agents == true)
        try await setup.agents(nil)
        #expect(there.secrets.isEmpty && RelaySetup.read(kept)?.agents == false)
        try await setup.agents(nil)
    }

    @Test func aKeyIsUsedOnceToSeeIfItWorks() async {
        let busy = KeyCheck(session: Pretend.session { r in (r.path.contains("anthropic") ? 200 : 402, ["err_code": "ASR_PAYMENT_REQUIRED"]) })
        #expect(await busy.check(.claude, "sk-ant-made-up") == .works)
        #expect(await busy.check(.deepgram, String(repeating: "a", count: 40)) == .noCredit)
        #expect(Pretend.asked.map(\.auth) == ["sk-ant-made-up", "Token " + String(repeating: "a", count: 40)])
        #expect(KeyCheck.meaning(400, #"{"error":{"message":"Your credit balance is too low to access the Anthropic API."}}"#) == .noCredit)
        #expect(KeyCheck.meaning(401, "") == .refused && KeyCheck.meaning(403, "") == .notAllowed && KeyCheck.meaning(429, "") == .works && KeyCheck.meaning(529, "") == .unreachable)
    }

    @Test func aKeyIsNeverSentToAnotherCompany() {
        let claude = "sk-ant-api03-" + String(repeating: "a", count: 80), deepgram = String(repeating: "0f", count: 20)
        #expect(Service.mistake(claude, for: .cloudflare)?.contains("Claude key") == true)
        #expect(Service.mistake(deepgram, for: .claude) != nil && Service.mistake(String(repeating: "Ab1_", count: 10), for: .claude) != nil)
        #expect(Service.mistake(deepgram, for: .deepgram) == nil && Service.mistake(claude, for: .claude) == nil)
    }

    @Test @MainActor func aWrongKeyDoesNotSpoilTheOneThatWorks() {
        let ring = KeyRing(reads: false)
        ring.show([.claude: .works("…x7Qa"), .deepgram: .works("…91fe")])
        ring.take("not a key", for: .claude)
        guard case .problem = ring.state[.claude] else { Issue.record("it was taken"); return }
        ring.keep(.claude)
        #expect(ring.state[.claude] == .works("…x7Qa") && ring.enough)
    }

    @Test func knowsWhoseKeyItIs() {
        #expect(Service.whose("sk-ant-api03-abc") == .claude && Service.whose(String(repeating: "0f", count: 20)) == .deepgram && Service.whose("cfut_abc") == .cloudflare && Service.whose("hello") == nil)
        #expect(Service.mistake("cfk_" + String(repeating: "a", count: 40), for: .cloudflare)?.contains("Global") == true && Service.mistake("two words that are long enough", for: .cloudflare) != nil && Service.mistake("", for: .cloudflare) != nil)
        #expect(Service.mistake("sk-ant-api03-" + String(repeating: "a", count: 80), for: .claude) == nil && Service.hint("sk-ant-api03-secret-x7Qa") == "…x7Qa")
        let page = Service.cloudflare.page.absoluteString
        #expect(page.contains("workers_scripts") && page.contains("account_settings") && page.contains("accountId=") && !page.contains("\""))
    }
}

private actor Seen { private(set) var all: [RelaySetup.Step] = []; func add(_ s: RelaySetup.Step) { all.append(s) } }
