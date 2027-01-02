import Foundation
import Testing
@testable import Eevee

private final class PretendVault: URLProtocol {
    nonisolated(unsafe) static var held: [String: (sealed: String, turn: Int)] = [:]
    nonisolated(unsafe) static var version = 4, down = false, spoils = false
    nonisolated(unsafe) static var seen: [String] = []
    static func session() -> URLSession { let c = URLSessionConfiguration.ephemeral; c.protocolClasses = [PretendVault.self]; return URLSession(configuration: c) }
    static func empty() { (held, version, down, spoils, seen) = ([:], 4, false, false, []) }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        if Self.down { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)); return }
        var body = request.httpBody ?? Data()
        if let s = request.httpBodyStream { s.open(); var part = [UInt8](repeating: 0, count: 65536); while case let n = s.read(&part, maxLength: part.count), n > 0 { body += part[..<n] } }
        let given = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:], box = request.url!.lastPathComponent
        Self.seen.append("\(request.httpMethod!) \(request.url!.path) \(String(decoding: body, as: UTF8.self))")
        let (status, said): (Int, [String: Any]) = switch (request.httpMethod!, box) {
        case (_, "health"): (200, ["version": Self.version])
        case ("GET", _): Self.held[box].map { (200, ["sealed": Self.spoils ? String($0.sealed.reversed()) : $0.sealed, "turn": $0.turn]) } ?? (404, [:])
        case ("PUT", _):
            if (Self.held[box]?.turn ?? 0) != given["was"] as? Int { (409, [:]) } else { { Self.held[box] = (given["sealed"] as! String, (given["was"] as! Int) + 1); return (200, ["turn": Self.held[box]!.turn]) }() }
        default: { Self.held = [:]; return (200, [:]) }()
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: said))
        client?.urlProtocolDidFinishLoading(self)
    }
}

private final class PretendKeychain: @unchecked Sendable { var kept: [Keychain.Key: String] = [:]; var full = false }

@Suite(.serialized) @MainActor struct KeyVaultTests {
    private let store = UserDefaults(suiteName: "eevee-vault-\(UUID().uuidString)")!
    private func made(_ k: PretendKeychain, relay: RelaySetup.Relay? = .init(url: "https://eevee.example", key: "k", mac: "made-up-mac", agents: false), session: URLSession = PretendVault.session()) -> KeyVault {
        let v = KeyVault(store: store, session: session, device: (read: { k.kept[$0] ?? "" }, write: { if k.full { return false }; k.kept[$0] = $1.isEmpty ? nil : $1; return true }), relay: { relay })
        v.retry = .milliseconds(60)
        return v
    }
    private func until(_ done: () -> Bool) async throws { for _ in 0..<300 where !done() { try await Task.sleep(for: .milliseconds(20)) } }

    @Test func everyKeyMovesLockedAndLeavesTheMac() async throws {
        PretendVault.empty()
        let k = PretendKeychain()
        k.kept = [.anthropic: "made-up-claude", .deepgram: "made-up-voice", .gmail: "me@example.com\nword", .spotify: "made-up-song", .chatgpt: "made-up-plan", .plugs: "[]", .phones: "[pairing]"]
        let v = made(k)
        await v.turnOn()
        #expect(v.on && v.state == .still, "\(v.state)")
        #expect(Set(k.kept.keys) == [.phones, .vault], "only the lock and the iPhone's pairing stay: \(k.kept.keys)")
        #expect(v.values.read(.anthropic) == "made-up-claude" && v.values.read(.gmail) == "me@example.com\nword" && v.values.read(.openai) == "" && v.values.read(.phones) == nil)
        #expect(!PretendVault.seen.joined().contains("made-up-claude") && !PretendVault.seen.joined().contains("example.com\\nword"), "Cloudflare only ever sees locked boxes")
        let locks = try JSONDecoder().decode([String: String].self, from: Data(k.kept[.vault]!.utf8))
        let ai = SealedBox.open(PretendVault.held["ai"]!.sealed, locks["ai"]!)
        #expect(ai == ["anthropic": "made-up-claude", "deepgram": "made-up-voice"], "an iPhone can’t find Gmail or Spotify in its box")
        #expect(SealedBox.open(PretendVault.held["mac"]!.sealed, locks["ai"]!) == nil && v.lockForPhones == locks["ai"]!)

        let later = made(k)
        #expect(later.on && later.values.read(.anthropic) == "")
        try await later.open()
        #expect(later.values.read(.anthropic) == "made-up-claude" && later.values.read(.spotify) == "made-up-song")
    }

    @Test func keysLeftOnTheMacMoveAsSoonAsTheresAPlace() async throws {
        PretendVault.empty()
        let k = PretendKeychain()
        k.kept = [.anthropic: "made-up-claude"]
        let nowhere = made(k, relay: nil)
        await nowhere.asWished()
        #expect(!nowhere.on && nowhere.state == .still && PretendVault.seen.isEmpty)
        PretendVault.down = true
        let away = made(k)
        await away.asWished()
        #expect(!away.on && k.kept[.anthropic] == "made-up-claude")
        PretendVault.down = false
        let next = made(k)
        await next.asWished()
        #expect(next.on && k.kept[.anthropic] == nil && next.values.read(.anthropic) == "made-up-claude", "the next start finishes it")
    }

    @Test func anEmptyMacStartsOnCloudflare() async throws {
        PretendVault.empty()
        let k = PretendKeychain(), v = made(k)
        await v.turnOn()
        #expect(v.on && v.isOpen && Set(k.kept.keys) == [.vault] && PretendVault.held.count == 2, "\(v.state)")
        #expect(v.values.hold(.deepgram, "made-up-voice"))
        try await until { k.kept[.deepgram] == nil }
        let later = made(k)
        try await later.open()
        #expect(later.values.read(.deepgram) == "made-up-voice" && k.kept[.deepgram] == nil, "the first key goes straight there")
    }

    @Test func nothingIsLostWhenItDoesntWork() async throws {
        let k = PretendKeychain()
        let ways: [() -> Void] = [{ PretendVault.down = true }, { PretendVault.version = 3 }, { PretendVault.spoils = true }, { k.full = true }]
        for n in ways.indices {
            PretendVault.empty()
            (k.kept, k.full) = ([.anthropic: "made-up-claude", .gmail: "made-up-mail"], false)
            ways[n]()
            let v = made(k)
            await v.turnOn()
            #expect(!v.on && k.kept[.anthropic] == "made-up-claude" && k.kept[.gmail] == "made-up-mail", "\(n)")
            var failed = false
            if case .failed = v.state { failed = true }
            #expect(n == 1 ? v.state == .old : failed, "\(n) \(v.state)")
        }
        PretendVault.empty()
        PretendVault.version = 3
        k.full = false
        let v = made(k)
        await v.turnOn()
        PretendVault.version = 4
        v.relayUpdated()
        try await until { v.on }
        #expect(v.on, "it goes on by itself after the update")
        #expect(!made(k, relay: nil).hasRelay)
    }

    @Test func newKeysAreSavedAndWaitWhileOffline() async throws {
        PretendVault.empty()
        let k = PretendKeychain()
        k.kept = [.anthropic: "made-up-claude", .openai: "made-up-old"]
        let v = made(k)
        await v.turnOn()
        PretendVault.down = true
        #expect(v.values.hold(.groq, "made-up-groq") && v.values.hold(.openai, ""))
        try await Task.sleep(for: .milliseconds(150))
        #expect(k.kept[.groq] == "made-up-groq" && v.values.read(.groq) == "made-up-groq" && v.values.read(.openai) == "", "it waits in the keychain")

        let restarted = made(k)
        await #expect(throws: KeyVault.Trouble.self) { try await restarted.open() }
        #expect(!restarted.isOpen)
        PretendVault.down = false
        try await until { k.kept[.groq] == nil }
        #expect(k.kept[.groq] == nil, "and leaves it once it’s saved")
        let after = made(k)
        try await after.open()
        #expect(after.values.read(.groq) == "made-up-groq" && after.values.read(.openai) == "" && after.values.read(.anthropic) == "made-up-claude")

        PretendVault.held["ai"]!.turn += 5
        #expect(after.values.hold(.gemini, "made-up-gem"))
        try await until { k.kept[.gemini] == nil }
        let last = made(k)
        try await last.open()
        #expect(last.values.read(.gemini) == "made-up-gem" && last.values.read(.groq) == "made-up-groq", "a change from elsewhere isn’t written over")
        last.startAgain()
        #expect(!last.on && last.values.read(.gemini) == nil)
    }

    @Test func anEmptyRelayIsNeverTakenForNoKeys() async throws {
        PretendVault.empty()
        let k = PretendKeychain()
        k.kept = [.anthropic: "made-up-claude", .gmail: "made-up-mail"]
        let v = made(k)
        await v.turnOn()
        PretendVault.held = [:]
        let restarted = made(k)
        await #expect(throws: KeyVault.Trouble.self) { try await restarted.open() }
        #expect(!restarted.isOpen && restarted.on)

        #expect(v.values.hold(.groq, "made-up-groq"))
        try await until { k.kept[.groq] == nil }
        #expect(v.values.read(.anthropic) == "made-up-claude", "a new key doesn’t push out the others")
        v.relayUpdated()
        try await until { PretendVault.held.count == 2 }
        let after = made(k)
        try await after.open()
        #expect(after.values.read(.anthropic) == "made-up-claude" && after.values.read(.gmail) == "made-up-mail" && after.values.read(.groq) == "made-up-groq")
    }

    @Test func movingAgainKeepsWhatIsThere() async throws {
        PretendVault.empty()
        let k = PretendKeychain()
        k.kept = [.anthropic: "made-up-claude", .deepgram: "made-up-voice"]
        let v = made(k)
        await v.turnOn()
        v.startAgain()
        k.kept[.deepgram] = "made-up-new"
        await v.turnOn()
        #expect(v.values.read(.anthropic) == "made-up-claude" && v.values.read(.deepgram) == "made-up-new")

        let other = PretendKeychain()
        other.kept = [.anthropic: "made-up-other"]
        let there = PretendVault.held["ai"]!.sealed
        let second = KeyVault(store: UserDefaults(suiteName: "eevee-vault-\(UUID().uuidString)")!, session: PretendVault.session(), device: (read: { other.kept[$0] ?? "" }, write: { other.kept[$0] = $1.isEmpty ? nil : $1; return true }), relay: { .init(url: "https://eevee.example", key: "k", mac: "m", agents: false) })
        await second.turnOn()
        #expect(second.state == .others && !second.on && PretendVault.held["ai"]!.sealed == there && other.kept[.anthropic] == "made-up-other", "another Mac’s keys aren’t written over")
        await second.turnOn(replacing: true)
        #expect(second.on)

        let theirs = PretendVault.held["ai"]!.sealed
        v.relayUpdated()
        try await Task.sleep(for: .milliseconds(200))
        #expect(PretendVault.held["ai"]!.sealed == theirs, "boxes another Mac locked stay as they are")
        v.mayReplace()
        PretendVault.down = true
        v.relayUpdated()
        try await until { k.kept[.anthropic] == "made-up-claude" }
        try await until { if case .failed = v.state { true } else { false } }
        #expect(!v.on && k.kept[.anthropic] == "made-up-claude", "broken off halfway, the keys are back on the Mac")
        PretendVault.down = false
        await made(k).asWished()
        #expect(k.kept[.anthropic] == nil && PretendVault.held["ai"]!.sealed != theirs)
        let after = made(k)
        try await after.open()
        #expect(after.values.read(.anthropic) == "made-up-claude", "after taking over, this Mac’s keys are there")
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["EEVEE_RELAY"] != nil)) func theRealRelayTakesThem() async throws {
        let k = PretendKeychain()
        k.kept = [.anthropic: "made-up-claude", .gmail: "made-up-mail"]
        let relay = RelaySetup.Relay(url: ProcessInfo.processInfo.environment["EEVEE_RELAY"]!, key: "", mac: "another-made-up-key-only-for-the-mac-0123", agents: false)
        let v = made(k, relay: relay, session: .shared)
        await v.turnOn()
        #expect(v.on && Set(k.kept.keys) == [.vault], "\(v.state)")
        #expect(v.values.hold(.groq, "made-up-groq"))
        try await until { k.kept[.groq] == nil }
        let later = made(k, relay: relay, session: .shared)
        try await later.open()
        #expect(later.values.read(.groq) == "made-up-groq" && later.values.read(.gmail) == "made-up-mail")
    }
}
