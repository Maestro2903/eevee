import CryptoKit
import Foundation
import SwiftUI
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
    var accounts = ["a1": "Personal"], subdomain: String? = "made-up", scripts: [String: String] = [:], secrets: Set<String> = [], token = "cfut_" + String(repeating: "x", count: 40), mayWrite = true, waits = 2, owner: String?, hiccup: (Int, Any)?

    func reply(_ r: Pretend.Asked) -> (Int, Any) {
        func ok(_ result: Any) -> (Int, Any) { (200, ["success": true, "errors": [], "result": result]) }
        func no(_ status: Int, _ code: Int, _ text: String) -> (Int, Any) { (status, ["success": false, "errors": [["code": code, "message": text]]]) }
        if r.path.hasSuffix("workers.dev/link"), let owner, r.auth != "Bearer \(owner)" { return (401, [:]) }
        if r.path.hasSuffix("workers.dev/health") { return (200, ["ok": true, "service": "eevee-link", "version": 8]) }
        if r.path.hasSuffix("workers.dev/link") { waits -= 1; return (waits < 0 ? 426 : 404, [:]) }
        guard r.auth == "Bearer \(token)" else { return no(400, 6003, "Invalid request headers") }
        let path = r.path.replacingOccurrences(of: "api.cloudflare.com/client/v4/", with: "")
        if path == "accounts" { return ok(accounts.map { ["id": $0.key, "name": $0.value] }) }
        if path == "user/tokens/verify" { return ok(["status": "active"]) }
        if let hiccup { return hiccup }
        guard mayWrite else { return no(403, 10000, "Authentication error") }
        if path.hasSuffix("/workers/scripts") { return ok(path.contains("a1") ? scripts.map { ["id": $0.key, "migration_tag": $0.value] } : []) }
        if path.hasSuffix("/workers/subdomain") {
            if r.method == "PUT" { subdomain = (try! JSONSerialization.jsonObject(with: r.body) as! [String: String])["subdomain"] }
            return subdomain.map { ok(["subdomain": $0]) } ?? no(404, 10007, "You do not have a workers.dev subdomain")
        }
        if path.hasSuffix("/scripts/eevee-link/subdomain") { return ok(["enabled": true]) }
        if path.hasSuffix("/secrets") { secrets.insert((try! JSONSerialization.jsonObject(with: r.body) as! [String: String])["name"]!); return ok([:]) }
        if path.contains("/secrets/") { return secrets.remove(String(path.split(separator: "/").last!)) == nil ? no(404, 10056, "Secret not found") : ok([:]) }
        if path.hasSuffix("/scripts/eevee-link") {
            let m = Self.metadata(r.body), steps = m["migrations"] as? [String: Any]
            if (steps?["old_tag"] as? String ?? "") != scripts["eevee-link", default: ""], steps != nil { return no(412, 10079, "Migration tag precondition failed") }
            if steps == nil, scripts["eevee-link"] != "v5" { return no(400, 10061, "Cannot create binding for class 'Link'") }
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
        #expect(steps?["old_tag"] as? String == "v1" && (steps?["steps"] as? [[String: [String]]]) == [["new_sqlite_classes": ["Jobs"]], ["new_sqlite_classes": ["Google"]], ["new_sqlite_classes": ["Keys"]], ["new_sqlite_classes": ["Chats"]]])
    }

    @Test @MainActor func anotherMacIsNeverCutOffUnasked() async throws {
        let there = Cloudflare()
        let (first, kept) = setup(there)
        try await first.run { _ in }
        there.waits = 0
        let (second, other) = setup(there), before = Pretend.asked.filter { $0.method == "PUT" }.count
        await #expect(throws: RelaySetup.Failure.taken) { try await second.run { _ in } }
        #expect(RelaySetup.read(other) == nil && Pretend.asked.filter { $0.method == "PUT" }.count == before)
        let ring = KeyRing(reads: false, safe: ({ "" }, { _ in true }), make: { _ in second })
        ring.setUp(there.token)
        for _ in 0..<200 where ring.relay.busy { try await Task.sleep(for: .milliseconds(10)) }
        #expect(ring.relay == .taken(nil))
        ring.take(over: nil)
        for _ in 0..<200 where ring.relay != .ready { try await Task.sleep(for: .milliseconds(10)) }
        #expect(ring.relay == .ready && RelaySetup.read(other)?.mac != RelaySetup.read(kept)?.mac)

        let elsewhere = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".json")
        try JSONEncoder().encode(RelaySetup.Relay(url: "https://eevee-link.my-old-account.workers.dev", key: String(repeating: "k", count: 64), mac: String(repeating: "m", count: 64), agents: false)).write(to: elsewhere)
        there.owner = RelaySetup.read(other)?.mac
        await #expect(throws: RelaySetup.Failure.taken, "a relay on another account doesn’t make this one ours") { try await self.setup(there, file: elsewhere).0.run { _ in } }
        #expect(RelaySetup.read(elsewhere)?.url.contains("my-old-account") == true)
    }

    @Test func setupGoesOnWhereItIsNeeded() {
        #expect(SetupStep.first(cloud: false, mind: true, voice: true) == .cloud && SetupStep.first(cloud: true, mind: false, voice: true) == .mind)
        #expect(SetupStep.first(cloud: true, mind: true, voice: false) == .voice && SetupStep.first(cloud: true, mind: true, voice: true) == .more)
        #expect(SetupStep.cloud.before == nil && SetupStep.cloud.after == .mind && SetupStep.more.after == nil)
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
        try await again.run(take: true) { _ in }
        #expect(Pretend.asked.first { $0.method == "PUT" }?.path.contains("/a1/") == true)
    }

    @Test func cloudAgentsGoOnAndOff() async throws {
        let there = Cloudflare()
        let (setup, kept) = setup(there)
        try await setup.run { _ in }
        try await setup.agents(.init(mind: .claude, key: "sk-ant-made-up"))
        #expect(there.secrets == ["ANTHROPIC_API_KEY"] && RelaySetup.read(kept)?.agents == true && RelaySetup.read(kept)?.mind == "claude")
        Pretend.lock.withLock { Pretend.asked = [] }
        try await setup.agents(.init(mind: .gemini, key: "made-up", lead: "gemini-4-neon"))
        #expect(there.secrets == ["AGENT"] && RelaySetup.read(kept)?.mind == "gemini")
        #expect(Pretend.asked.contains { $0.path.hasSuffix("/scripts/eevee-link") && $0.method == "PUT" }, "an older relay is brought up to date first")
        let sent = Pretend.asked.first { $0.path.hasSuffix("/secrets") }.flatMap { try? JSONSerialization.jsonObject(with: $0.body) as? [String: String] }
        #expect(sent?["text"] == #"{"key":"made-up","lead":"gemini-4-neon","mind":"gemini"}"# && sent?["type"] == "secret_text")
        try await setup.agents(.init(mind: .claude, key: "sk-ant-made-up"))
        #expect(there.secrets == ["ANTHROPIC_API_KEY"])
        try await setup.agents(nil)
        #expect(there.secrets.isEmpty && RelaySetup.read(kept)?.agents == false && RelaySetup.read(kept)?.mind == nil)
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

    @Test @MainActor func aTokenIsPastedOnceAndKeptUntilCloudflareRefusesIt() async throws {
        let there = Cloudflare(), kept = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).appending(path: "cloud.json")
        var safe = "", away = false
        func made() -> KeyRing {
            KeyRing(reads: false, safe: ({ safe }, { safe = $0; return true })) { token in
                var one = self.setup(there, token: token, file: kept).0
                if away { one.session = Pretend.session { _ in (500, [:]) } }
                return one
            }
        }
        func settled(_ ring: KeyRing) async throws { for _ in 0..<500 where ring.relay.busy || ring.agentsBusy { try await Task.sleep(for: .milliseconds(10)) } }
        let first = made()
        #expect(!first.hasToken)
        first.setUp(there.token)
        try await settled(first)
        #expect(first.relay == .ready && safe == there.token)

        let next = made()
        #expect(next.hasToken, "after a restart too")
        away = true
        next.again(.cloudflare)
        try await settled(next)
        guard case .failed = next.relay else { Issue.record("\(next.relay)"); return }
        #expect(next.hasToken && safe == there.token, "Cloudflare being away says nothing about the token")
        away = false
        next.again(.cloudflare)
        try await settled(next)
        #expect(next.relay == .ready)

        there.token = "cfut_" + String(repeating: "y", count: 40)
        next.again(.cloudflare)
        try await settled(next)
        #expect(!next.hasToken && safe.isEmpty && next.relay == .failed(RelaySetup.Failure.refused.localizedDescription))
        next.setUp(there.token)
        try await settled(next)
        next.forgetToken()
        #expect(!next.hasToken && safe.isEmpty && !made().hasToken)
    }

    @Test @MainActor func aHiccupAtCloudflareNeverCostsTheToken() async throws {
        let there = Cloudflare(), kept = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).appending(path: "cloud.json")
        var safe = "", anew: [Bool] = []
        let ring = KeyRing(reads: false, safe: ({ safe }, { safe = $0; return true })) { self.setup(there, token: $0, file: kept).0 }
        ring.onRelay = { anew.append($0) }
        func settled() async throws { for _ in 0..<500 where ring.relay.busy { try await Task.sleep(for: .milliseconds(10)) } }
        ring.setUp("cfut_" + String(repeating: "z", count: 40))
        try await settled()
        #expect(!ring.hasToken, "a wrong one that was never saved isn’t kept")
        there.waits = 1000
        ring.setUp(there.token)
        try await settled()
        #expect(ring.relay == .failed(RelaySetup.Failure.silent.localizedDescription) && anew.isEmpty && !ring.keepsToken)
        there.waits = 0
        ring.again(.cloudflare)
        try await settled()
        #expect(ring.keepsToken && anew == [true], "the first time it answers is the first time anyone hears of it")
        for bad: (Int, Any) in [(403, [:]), (401, [:]), (401, ["success": false, "errors": [["code": 10000, "message": "Authentication error"]]]), (403, ["success": false, "errors": [["code": 10000, "message": "Authentication error"]]])] {
            there.hiccup = bad
            await ring.renew()
            try await settled()
            guard case .failed = ring.relay else { Issue.record("\(ring.relay)"); return }
            #expect(ring.keepsToken && safe == there.token, "\(bad)")
        }
        there.hiccup = nil
        await ring.renew()
        try await settled()
        #expect(ring.relay == .ready && anew == [true, false], "the same relay, so no conversation has to end")

        there.owner = "another Mac's key"
        await ring.renew()
        guard case .failed(let why) = ring.relay else { Issue.record("\(ring.relay)"); return }
        #expect(why.contains("Another Mac") && ring.keepsToken && anew.count == 2)
        there.owner = nil
        ring.setUp("cfut_" + String(repeating: "z", count: 40))
        try await settled()
        #expect(ring.keepsToken && ring.hasToken && safe == there.token, "a wrong one pasted over it changes nothing")
        await ring.renew()
        try await settled()
        #expect(ring.relay == .ready)
        ring.forgetToken()
        #expect(!ring.keepsToken && safe.isEmpty && ring.relay == .idle)
    }

    @Test func theAppKnowsWhichRelayItBrings() throws {
        let code = try String(contentsOf: URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../cloud/relay.js"), encoding: .utf8)
        #expect(code.contains(#/version:\s*(\d+)/#) && code.firstMatch(of: #/service:\s*"eevee-link",\s*version:\s*(\d+)/#)?.1 == "\(RelaySetup.version)")
    }

    @Test func knowsEveryCompanysKeys() {
        let long = String(repeating: "a", count: 48)
        for (key, whose) in [("sk-or-v1-" + long, Service.openrouter), ("sk-proj-" + long, .openai), ("AIza" + long, .gemini), ("nvapi-" + long, .nvidia), ("gsk_" + long, .groq), ("sk_" + String(repeating: "0f", count: 24), .elevenlabs)] {
            #expect(Service.whose(key) == whose && Service.mistake(key, for: whose) == nil && Service.mistake(key, for: .claude) != nil)
        }
        #expect(Service.mistake("sk-ant-oat01-" + long, for: .claude)?.contains("Pro or Max") == true)
        #expect(Set(Service.allCases.filter { $0 != .cloudflare }.map(\.kept)).count == Service.allCases.count - 1)
    }

    @Test func onlyTakesASafeAddress() {
        for good in ["https://ai.example.com/v1", "http://localhost:11434/v1", "http://192.168.1.9:8000/v1", "http://studio.local:1234/v1", "http://172.20.0.4/v1"] { #expect(Service.safeAddress(good) != nil, "\(good)") }
        for bad in ["http://ai.example.com/v1", "ftp://localhost", "https://a:b@example.com", "http://8.8.8.8/v1", "https://example.com/?key=1", "", "localhost:11434", "http://127.0.0.1.example.com/v1", "file:///etc/passwd"] { #expect(Service.safeAddress(bad) == nil, "\(bad)") }
    }

    @Test func readsModelsAndVoices() throws {
        let given: [String: Any] = ["data": [
            ["id": "openai/gpt-6-luna", "name": "GPT-6 Luna", "pricing": ["prompt": "0.0000001", "completion": "0.0000005"], "supported_parameters": ["tools"]],
            ["id": "a/free", "pricing": ["prompt": "0", "completion": "0"], "supported_parameters": ["tools"]], ["id": "a/no-tools", "supported_parameters": ["temperature"]], ["id": "x/embed-1"]]]
        let models = Model.read(try JSONSerialization.data(withJSONObject: given), .openrouter)
        #expect(models.map(\.id) == ["openai/gpt-6-luna", "a/free"] && models[0].about == "$0.1 in, $0.5 out" && models[1].about == "Free")
        #expect(Model.read(Data(#"{"models":[{"slug":"gpt-6.2-sol","display_name":"GPT-6.2 Sol","visibility":"list"},{"slug":"hidden","visibility":"hide"}]}"#.utf8), .chatgpt).map(\.name) == ["GPT-6.2 Sol"])
        #expect(Model.read(Data(#"{"data":[{"id":"models/gemini-helium"}]}"#.utf8), .gemini).first?.id == "gemini-helium")
        let voices = Voices.read(Data(#"{"voices":[{"voice_id":"EXAVITQu4vr4xnSDxMaL","name":"Sarah - Mature, Confident"},{"voice_id":"abc","name":"Mine","labels":{"accent":"indian","gender":"female"}}]}"#.utf8))
        #expect(voices.map(\.about) == ["Mature, Confident", "Indian, female"] && voices[0].name == "Sarah")
    }

    @Test func tellsNoCreditFromBusy() {
        #expect(KeyCheck.meaning(429, #"{"error":{"code":"insufficient_quota"}}"#) == .noCredit && KeyCheck.meaning(429, #"{"error":{"code":"rate_limit_exceeded"}}"#) == .works)
        #expect(KeyCheck.meaning(400, #"{"error":{"message":"API key not valid"}}"#) == .refused && KeyCheck.meaning(401, "") == .refused && KeyCheck.meaning(402, "") == .noCredit)
    }

    private func visit(_ url: String) async throws -> (Int, String) {
        let (data, reply) = try await URLSession(configuration: .ephemeral).data(from: URL(string: url)!)
        return ((reply as! HTTPURLResponse).statusCode, String(decoding: data, as: UTF8.self))
    }

    @Test func signsInWithOpenRouter() async throws {
        let key = "sk-or-v1-" + String(repeating: "a", count: 40)
        let session = Pretend.session { r in
            let sent = (try? JSONSerialization.jsonObject(with: r.body)) as? [String: String] ?? [:]
            return r.path == "openrouter.ai/api/v1/auth/keys" && sent["code"] == "c+1/2" && (sent["code_verifier"]?.count ?? 0) >= 43 ? (200, ["key": key]) : (400, [:])
        }
        let got = try await OpenRouterSignIn.run(session) { url in
            let asked = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!.reduce(into: [String: String]()) { $0[$1.name] = $1.value }
            #expect(url.host() == "openrouter.ai" && asked["code_challenge_method"] == "S256" && asked["code_challenge"]?.count == 43 && !url.absoluteString.contains("code_verifier"))
            let back = asked["callback_url"]!.replacingOccurrences(of: "localhost", with: "127.0.0.1")
            Task {
                let wrong = try await visit(back + "x?code=stolen")
                #expect(wrong.0 == 404)
                let right = try await visit(back + "?code=c%2B1%2F2")
                #expect(right.0 == 200 && right.1.contains("Signed in to OpenRouter"))
            }
        }
        #expect(got == key)
    }

    private func token(_ claims: [String: Any]) -> String { "h." + (try! JSONSerialization.data(withJSONObject: claims)).web + ".s" }

    @Test func signsInWithAChatGPTPlanOnlyWhenItsAllowed() async throws {
        for (state, scope, nonceRight, works) in [("", ChatGPTPlan.needs, true, true), ("someone else's", ChatGPTPlan.needs, true, false), ("", "openid", true, false), ("", ChatGPTPlan.needs, false, false)] {
            nonisolated(unsafe) var nonce = ""
            let session = Pretend.session { r in
                let sent = String(decoding: r.body, as: UTF8.self)
                guard r.path == "auth.openai.com/api/accounts/oauth/token", sent.contains("client_id=oaiapp_1"), sent.contains("code_verifier="), sent.contains("grant_type=authorization_code") else { return (400, [:]) }
                let id = self.token(["iss": ChatGPTPlan.issuer, "aud": "oaiapp_1", "nonce": nonceRight ? nonce : "old", "exp": Date.now.timeIntervalSince1970 + 60, "email": "asha@example.com"])
                return (200, ["access_token": "at", "refresh_token": "rt", "id_token": id, "expires_in": 3600, "scope": "openid " + scope])
            }
            let plan = try? await ChatGPTPlan.signIn(session) { url in
                let asked = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!.reduce(into: [String: String]()) { $0[$1.name] = $1.value }
                nonce = asked["nonce"]!
                #expect(asked["client_id"] == "dynamic_agent_client" && asked["redirect_uri"]!.hasPrefix("http://127.0.0.1:") && asked["ext_agent_host_id"]!.hasPrefix("urn:uuid:"))
                let back = asked["redirect_uri"]! + "?code=abc&client_id=oaiapp_1&scope=openid+profile&state=" + (state.isEmpty ? asked["state"]! : "wrong")
                Task { _ = try await visit(back) }
            }
            #expect((plan != nil) == works, "\(state) \(scope) \(nonceRight)")
            if works { #expect(plan?.access == "at" && plan?.email == "asha@example.com" && plan?.client == "oaiapp_1") }
        }
    }

    @Test func renewsAPlanWithTheNewestToken() async throws {
        let old = ChatGPTPlan(client: "oaiapp_1", host: "h", access: "a", refresh: "r+1", email: "asha@example.com", until: .now)
        let session = Pretend.session { r in String(decoding: r.body, as: UTF8.self).contains("refresh_token=r%2B1") ? (200, ["access_token": "a2", "refresh_token": "r2", "expires_in": 3600]) : (400, ["error": "invalid_grant"]) }
        let new = try await old.renewed(session)
        #expect(new.access == "a2" && new.refresh == "r2" && new.until > .now.addingTimeInterval(3000))
        await #expect(throws: SignInProblem.declined) { try await new.renewed(session) }
    }

    @Test func signsInWithGoogleAndLocksIt() async throws {
        let client = "123456789012-abc123def456.apps.googleusercontent.com", secret = "GOCSPX-" + String(repeating: "a", count: 28)
        #expect(GoogleAccess.mistake(client: client, secret: secret) == nil && GoogleAccess.mistake(client: secret, secret: client)?.contains("other box") == true && GoogleAccess.mistake(client: client, secret: "no") != nil)
        for (state, scope, works) in [("", GoogleAccess.scopes.joined(separator: " "), true), ("wrong", GoogleAccess.scopes.joined(separator: " "), false), ("", GoogleAccess.scopes[0], false)] {
            let session = Pretend.session { r in
                let sent = String(decoding: r.body, as: UTF8.self)
                return r.path == "oauth2.googleapis.com/token" && (sent.contains("code=4/0abc") || sent.contains("code=4%2F0abc")) && sent.contains("code_verifier=") && sent.contains("client_secret=GOCSPX-") ? (200, ["access_token": "at", "refresh_token": "1//rt", "scope": scope]) : (400, [:])
            }
            let made = try? await GoogleAccess.signIn(client: client, secret: secret, session) { url in
                let asked = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!.reduce(into: [String: String]()) { $0[$1.name] = $1.value }
                #expect(url.host() == "accounts.google.com" && asked["access_type"] == "offline" && asked["code_challenge_method"] == "S256" && !url.absoluteString.contains("GOCSPX") && asked["scope"]?.contains("mail.google.com") == false)
                let back = asked["redirect_uri"]! + "?code=4%2F0abc&state=" + (state.isEmpty ? asked["state"]! : state)
                Task { _ = try await visit(back) }
            }
            #expect((made != nil) == works, "\(state) \(scope)")
            guard let made else { continue }
            #expect(made.refresh == "1//rt" && made.lock.count == 43)
            let sealed = try made.sealed(), box = Data(web: sealed)!
            #expect(!sealed.contains("GOCSPX") && !String(decoding: box, as: UTF8.self).contains("rt"))
            let opened = try AES.GCM.open(.init(combined: box), using: SymmetricKey(data: Data(web: made.lock)!), authenticating: Data("eevee google 1".utf8))
            #expect((try JSONSerialization.jsonObject(with: opened) as? [String: String]) == ["client": client, "secret": secret, "refresh": "1//rt"])
            #expect(throws: (any Error).self) { try AES.GCM.open(.init(combined: box), using: SymmetricKey(size: .bits256), authenticating: Data("eevee google 1".utf8)) }
        }
    }

    @Test func knowsWhoseKeyItIs() {
        #expect(Service.whose("sk-ant-api03-abc") == .claude && Service.whose(String(repeating: "0f", count: 20)) == .deepgram && Service.whose("cfut_abc") == .cloudflare && Service.whose("hello") == nil)
        #expect(Service.mistake("cfk_" + String(repeating: "a", count: 40), for: .cloudflare)?.contains("Global") == true && Service.mistake("two words that are long enough", for: .cloudflare) != nil && Service.mistake("", for: .cloudflare) != nil)
        #expect(Service.mistake("sk-ant-api03-" + String(repeating: "a", count: 80), for: .claude) == nil && Service.hint("sk-ant-api03-secret-x7Qa") == "…x7Qa")
        let page = Service.cloudflare.page.absoluteString
        #expect(page.contains("workers_scripts") && page.contains("account_settings") && page.contains("accountId=") && !page.contains("\""))
    }

    @Test func noticesWhenOllamaGivesAModelTooLittleRoom() async {
        let mine = OwnAI(address: "http://localhost:11434/v1", model: "made-up")
        nonisolated(unsafe) var loaded = false
        let small = Pretend.session { r in
            switch r.path {
            case "localhost/api/ps": return (200, ["models": loaded ? [["name": "other:latest", "context_length": 9], ["name": "made-up:latest", "context_length": 4096]] : []])
            case "localhost/api/version": return (200, ["version": "0.30.0"])
            case "localhost/api/generate": loaded = String(decoding: r.body, as: UTF8.self).contains("made-up"); return (200, ["done": true])
            default: return (404, [:])
            }
        }
        #expect(await mine.room(loading: false, session: small) == nil && !loaded)
        #expect(await mine.room(loading: true, session: small) == 4096 && loaded)
        #expect(await mine.room(loading: false, session: small) == 4096)
        let other = Pretend.session { _ in (404, [:]) }
        #expect(await mine.room(loading: true, session: other) == nil && Pretend.asked.allSatisfy { $0.method == "GET" })
        #expect(await OwnAI(address: "https://ai.example.com/openai", model: "x").room(loading: true, session: other) == nil)
    }
}

private actor Seen { private(set) var all: [RelaySetup.Step] = []; func add(_ s: RelaySetup.Step) { all.append(s) } }

@Test func onlyKeysThatWorkAwayFromHomeAreOffered() {
    #expect(Service.claude.travels("") && Service.openrouter.travels("") && !Service.chatgpt.travels(""))
    #expect(Service.own.travels("https://ai.example.com/v1") && !Service.own.travels("http://127.0.0.1:11434/v1"))
}

@Test func modelsSayTheirNameRoomAndPrice() throws {
    for (id, name) in ["claude-haiku-5-5": "Haiku 5.5", "anthropic/claude-opus-5.6": "Opus 5.6", "claude-opus-4-5-20251101": "Opus 4.5", "gpt-6.2-sol": "GPT-6.2 Sol", "openai/gpt-oss-120b": "GPT OSS 120B",
                       "gemini-3.5-flash-lite": "Gemini 3.5 Flash Lite", "llama3.3:latest": "Llama3.3", "claude-sonnet-5": "Sonnet 5", "": ""] { #expect(Model.short(id) == name) }
    #expect(Model.size(1_000_000) == "1M" && Model.size(1_048_576) == "1M" && Model.size(131_072) == "131K" && Model.size(14_200) == "14K" && Model.size(900) == "900")
    let claude = Model.read(Data(#"{"data":[{"id":"claude-opus-5-6","display_name":"Claude Opus 5.6","max_input_tokens":1000000},{"id":"old","max_input_tokens":0}]}"#.utf8), .claude)
    #expect(claude.map(\.room) == [1_000_000, nil])
    #expect(Model.read(Data(#"{"data":[{"id":"openai/gpt-oss-120b","context_window":131072},{"id":"whisper-large"},{"id":"gpt-image-3"}]}"#.utf8), .groq).map(\.room) == [131_072])
    let one = Company(id: "claude", name: "Claude", models: claude)
    #expect(Company(one.said) == one)
}

@MainActor @Test func onlyModelsThatAreThereCanBeChosen() {
    let ring = KeyRing(reads: false)
    ring.pretend([Company(id: "groq", name: "Groq", models: [Model(id: "a", name: "A")])])
    #expect(ring.companies.map(\.id) == ["groq"] && ring.has("groq", "a") && ring.has("groq", "") && !ring.has("groq", "b") && !ring.has("openai", "a") && !ring.has("nothing", "a"))
}

@Test func anOpenCodeKeyIsntTakenForOpenAIs() {
    let key = "sk-" + String(repeating: "aB3", count: 16)
    #expect(Service.mistake(key, for: .opencode) == nil && Service.mistake(key, for: .openai) == nil && Service.mistake(key, for: .groq) != nil)
    let zen = Model.read(Data(#"{"data":[{"id":"claude-haiku-5-5","name":"Claude Haiku 5.5","limit":{"context":1000000},"cost":{"text":{"input":{"price":0.1},"output":{"price":0.5}}}},{"id":"gpt-image-2.5"}]}"#.utf8), .opencode)
    #expect(zen == [Model(id: "claude-haiku-5-5", name: "Claude Haiku 5.5", about: "$0.1 in, $0.5 out", room: 1_000_000)])
}

@Test func knowsWhatNewChatsStartWith() throws {
    let auto = try #require(Chosen(["service": "claude", "model": "claude-haiku-5-5", "auto": true, "default": ["service": "claude", "model": ""]]))
    let other = try #require(Chosen(["service": "openai", "model": "gpt-6.2-sol", "auto": false, "default": ["service": "claude", "model": ""]]))
    #expect(auto.isFirst && !other.isFirst && Chosen(["service": "x"]) == nil)
}

@MainActor @Test func theListOfModelsFitsNarrowAndWide() throws {
    let all = [Company(id: "claude", name: "Claude", models: [Model(id: "claude-opus-5-6", name: "Claude Opus 5.6", about: "$4 in, $20 out", room: 1_000_000), Model(id: "claude-haiku-5-5", name: "Claude Haiku 5.5", about: "$0.1 in, $0.5 out", room: 1_000_000)]),
               Company(id: "chatgpt", name: "ChatGPT plan", models: [Model(id: "gpt-6.2-sol", name: "GPT-6.2 Sol")]), Company(id: "opencode", name: "OpenCode", models: [])]
    var now = Chosen()
    (now.company, now.model, now.auto, now.firstCompany) = ("claude", "claude-opus-5-6", false, "claude")
    for width in [300.0, 420] {
        let host = NSHostingView(rootView: ModelBook(companies: all, now: now, used: 240_000, pick: { _, _ in }, makeFirst: { _, _ in }, add: {}).frame(width: width, height: 440).background(Color.page))
        host.frame = CGRect(x: 0, y: 0, width: width, height: 440)
        host.layoutSubtreeIfNeeded()
        #expect(host.fittingSize.width <= width + 1)
        guard let folder = ProcessInfo.processInfo.environment["EEVEE_DRAW"], let shot = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
        host.cacheDisplay(in: host.bounds, to: shot)
        try shot.representation(using: .png, properties: [:])?.write(to: URL(filePath: folder).appending(path: "models-\(Int(width)).png"))
    }
}
