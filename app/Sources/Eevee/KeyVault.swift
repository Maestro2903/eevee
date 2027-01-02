import CryptoKit
import Foundation
import Observation
import os

final class VaultValues: @unchecked Sendable {
    private struct Inside { var on = false; var values: [Keychain.Key: String] = [:] }
    private let inside = OSAllocatedUnfairLock(initialState: Inside())
    private let device: KeyVault.Device, store: UserDefaults
    var changed: (@Sendable () -> Void)?
    init(_ device: KeyVault.Device, _ store: UserDefaults) { (self.device, self.store) = (device, store) }
    var gone: Set<String> { get { Set(store.stringArray(forKey: "keysGone") ?? []) } set { store.set(newValue.isEmpty ? nil : Array(newValue), forKey: "keysGone") } }

    var on: Bool { inside.withLock { $0.on } }

    func read(_ key: Keychain.Key) -> String? { inside.withLock { $0.on && key.box != nil ? $0.values[key] ?? "" : nil } }
    func hold(_ key: Keychain.Key, _ value: String) -> Bool {
        guard device.write(key, value) else { return false }
        if value.isEmpty { gone.insert(key.rawValue) } else { gone.remove(key.rawValue) }
        inside.withLock { $0.values[key] = value.isEmpty ? nil : value }
        changed?()
        return true
    }
    func set(on: Bool, _ values: [Keychain.Key: String]) { inside.withLock { $0 = Inside(on: on, values: values.filter { !$0.value.isEmpty }) } }
    var all: [Keychain.Key: String] { inside.withLock { $0.values } }
}

extension Keychain.Key {
    enum Box: String, CaseIterable { case ai, mac }
    var box: Box? {
        switch self {
        case .deepgram, .elevenlabs, .anthropic, .openrouter, .openai, .gemini, .nvidia, .groq, .opencode, .own: .ai
        case .spotify, .gmail, .plugs, .browserbase, .chatgpt, .google: .mac
        case .phones, .vault, .chats, .logins, .cloudflare: nil
        }
    }
    static func inside(_ box: Box) -> [Self] { allCases.filter { $0.box == box } }
}

struct SealedBox {
    static func seal(_ values: [String: String], _ lock: String) throws -> String {
        guard let key = Data(web: lock), key.count == 32 else { throw KeyVault.Trouble(words: "The lock on your keys is broken.") }
        let box = try AES.GCM.seal(JSONEncoder().encode(values), using: SymmetricKey(data: key), authenticating: Data("eevee keys 1".utf8))
        return (Data(box.nonce) + box.ciphertext + box.tag).web
    }

    static func open(_ sealed: String, _ lock: String) -> [String: String]? {
        guard let key = Data(web: lock), key.count == 32, let all = Data(web: sealed), all.count > 28, let box = try? AES.GCM.SealedBox(combined: all) else { return nil }
        return (try? AES.GCM.open(box, using: SymmetricKey(data: key), authenticating: Data("eevee keys 1".utf8))).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) }
    }
}

@MainActor @Observable
final class KeyVault {
    struct Trouble: LocalizedError { let words: String; var away = false; var errorDescription: String? { words } }
    enum State: Equatable { case still, busy, old, others, failed(String) }
    private struct Locked: Error {}
    typealias Device = (read: (Keychain.Key) -> String, write: (Keychain.Key, String) -> Bool)
    static let needs = 4

    private(set) var state = State.still
    private(set) var on: Bool
    private(set) var isOpen = false
    @ObservationIgnored let values: VaultValues
    @ObservationIgnored private var turns: [Keychain.Key.Box: Int] = [:]
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private var again = false
    @ObservationIgnored private let device: Device
    @ObservationIgnored private let store: UserDefaults
    @ObservationIgnored private let session: URLSession
    @ObservationIgnored private let relay: () -> RelaySetup.Relay?
    @ObservationIgnored var retry = Duration.seconds(10)
    @ObservationIgnored var onMove: (() -> Void)?

    init(store: UserDefaults = .own, session: URLSession = .shared, device: Device = (Keychain.here, Keychain.keep), relay: @escaping () -> RelaySetup.Relay? = { RelaySetup.read(RelaySetup(token: "").kept) }) {
        (values, self.store, self.session, self.device, self.relay) = (VaultValues(device, store), store, session, device, relay)
        on = !UserDefaults.demo && store.bool(forKey: "keysInCloud")
        values.set(on: on, [:])
        values.changed = { [weak self] in Task { @MainActor in self?.changed() } }
    }

    var hasRelay: Bool { UserDefaults.demo ? false : relay().map { !$0.url.isEmpty } ?? false }
    var lockForPhones: String { on ? locks["ai"] ?? "" : "" }

    private var locks: [String: String] { (try? JSONDecoder().decode([String: String].self, from: Data(device.read(.vault).utf8))) ?? [:] }
    private var gone: Set<String> { get { values.gone } set { values.gone = newValue } }

    private func madeLocks() throws -> [String: String] {
        var have = locks
        for box in Keychain.Key.Box.allCases where have[box.rawValue].flatMap(Data.init(web:))?.count != 32 { have[box.rawValue] = Proof.random(32) }
        guard device.write(.vault, String(decoding: try JSONEncoder().encode(have), as: UTF8.self)), locks == have else { throw Trouble(words: "The keychain didn’t take the lock. Unlock it, then try again.") }
        return have
    }

    private func ask(_ method: String, _ path: String, _ body: [String: Any]? = nil) async throws -> (status: Int, said: [String: Any]) {
        guard let relay = relay(), let url = URL(string: relay.url + "/keys/" + path), url.scheme == "https" || url.host() == "127.0.0.1" else { throw Trouble(words: "Set up your Cloudflare first, in Settings, under Phone.") }
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        r.httpMethod = method
        r.setValue("Bearer \(relay.mac)", forHTTPHeaderField: "Authorization")
        if let body { r.httpBody = try JSONSerialization.data(withJSONObject: body); r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        guard let (data, reply) = try? await session.data(for: r, delegate: Straight()), let status = (reply as? HTTPURLResponse)?.statusCode else { throw Trouble(words: "Your keys are on your Cloudflare, and it couldn’t be reached. Check your connection.", away: true) }
        return (status, (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:])
    }

    private final class Straight: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? { nil }
    }

    func version() async -> Int? {
        guard let relay = relay(), let url = URL(string: relay.url + "/health") else { return nil }
        guard let (data, _) = try? await session.data(for: URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)) else { return nil }
        return ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["version"] as? Int
    }

    private func fetch(_ box: Keychain.Key.Box, _ locks: [String: String]) async throws -> [Keychain.Key: String]? {
        let (status, said) = try await ask("GET", box.rawValue)
        if status == 404 { turns[box] = 0; return nil }
        guard status == 200, let sealed = said["sealed"] as? String, let turn = said["turn"] as? Int else { throw Trouble(words: status == 401 ? "Your Cloudflare didn’t accept this Mac. Set it up again in Settings, under Phone." : "Your Cloudflare couldn’t give the keys. Try again in a moment.") }
        turns[box] = turn
        guard let inside = SealedBox.open(sealed, locks[box.rawValue] ?? "") else { throw Locked() }
        return inside.reduce(into: [:]) { if let key = Keychain.Key(rawValue: $1.key), key.box == box { $0[key] = $1.value } }
    }

    private func put(_ box: Keychain.Key.Box, _ all: [Keychain.Key: String], _ locks: [String: String]) async throws {
        let inside = Dictionary(uniqueKeysWithValues: all.filter { $0.key.box == box && !$0.value.isEmpty }.map { ($0.key.rawValue, $0.value) })
        let (status, said) = try await ask("PUT", box.rawValue, ["sealed": try SealedBox.seal(inside, locks[box.rawValue] ?? ""), "was": turns[box] ?? 0])
        guard status == 200, let turn = said["turn"] as? Int else { throw Trouble(words: status == 409 ? "The keys were changed somewhere else." : "Your Cloudflare couldn’t save the keys. Try again in a moment.") }
        turns[box] = turn
    }

    private func waiting() -> [Keychain.Key: String] {
        let left = gone
        return Keychain.Key.allCases.filter { $0.box != nil }.reduce(into: [:]) { let kept = device.read($1); if !kept.isEmpty { $0[$1] = kept } else if left.contains($1.rawValue) { $0[$1] = "" } }
    }

    func open() async throws {
        let locks = locks
        var all: [Keychain.Key: String] = [:]
        do {
            for box in Keychain.Key.Box.allCases {
                guard let inside = try await fetch(box, locks) else { throw Trouble(words: "Your keys aren’t on your Cloudflare any more. It may have been set up again, or on another account.") }
                all.merge(inside) { $1 }
            }
        } catch {
            let why = error is Locked ? Trouble(words: "This Mac can’t open the keys on your Cloudflare.") : error
            state = .failed(why.localizedDescription)
            throw why
        }
        state = .still
        let new = waiting()
        values.set(on: true, all.merging(new) { $1 })
        isOpen = true
        if !new.isEmpty { save() }
    }

    func asWished() async {
        guard !on, state != .busy, hasRelay else { return }
        await turnOn()
    }

    func turnOn(replacing: Bool = false) async {
        guard !on, state != .busy else { return }
        let replacing = replacing || store.bool(forKey: "keysReplace")
        state = .busy
        do {
            guard let there = await version() else { throw Trouble(words: "Your Cloudflare couldn’t be reached. Check your connection.") }
            guard there >= Self.needs else { state = .old; return }
            let locks = try madeLocks()
            let sent = waiting().filter { !$0.value.isEmpty }
            var mine = sent
            for box in Keychain.Key.Box.allCases {
                do { mine.merge(try await fetch(box, locks) ?? [:]) { here, _ in here } } catch is Locked { guard replacing else { state = .others; return } }
            }
            for box in Keychain.Key.Box.allCases {
                try await put(box, mine, locks)
                guard try await fetch(box, locks) == mine.filter({ $0.key.box == box }) else { throw Trouble(words: "Your Cloudflare gave something else back, so your keys stay on this Mac.") }
            }
            let now = waiting()
            values.set(on: true, mine.filter { sent[$0.key] == nil || now[$0.key] != nil }.merging(now) { $1 })
            store.set(true, forKey: "keysInCloud")
            (on, isOpen) = (true, true)
            store.removeObject(forKey: "keysReplace")
            gone = Set(sent.keys.filter { now[$0] == nil }.map(\.rawValue))
            for (key, value) in mine where device.read(key) == value { _ = device.write(key, "") }
            state = .still
            if !waiting().isEmpty { save() }
            onMove?()
        } catch { state = .failed(error.localizedDescription) }
    }

    func mayReplace() { store.set(true, forKey: "keysReplace") }

    private func fillAgain() {
        saving?.cancel()
        Task {
            await saving?.value
            for _ in 0..<30 {
                guard on, isOpen else { return }
                if let there = await version(), there >= Self.needs { break }
                try? await Task.sleep(for: retry / 5)
            }
            let locks = locks
            var gone = false
            for box in Keychain.Key.Box.allCases {
                var found: Bool?
                for _ in 0..<5 where found == nil {
                    guard on, isOpen else { return }
                    do { found = try await fetch(box, locks) != nil } catch is Locked { found = !store.bool(forKey: "keysReplace") } catch { try? await Task.sleep(for: retry / 5) }
                }
                if found != true { gone = true }
            }
            guard on, isOpen else { return }
            if gone { await moveAgain() } else { store.removeObject(forKey: "keysReplace"); save() }
        }
    }

    private func moveAgain() async {
        for (key, value) in values.all { guard device.write(key, value), device.read(key) == value else { state = .failed("The keychain didn’t take every key. Unlock it, then try again."); return } }
        store.removeObject(forKey: "keysInCloud")
        values.set(on: false, [:])
        (on, isOpen, gone, turns, state) = (false, false, [], [:], .still)
        await turnOn()
    }

    func relayUpdated() {
        if on { if isOpen { fillAgain() }; return }
        state = .busy
        Task {
            for _ in 0..<30 {
                if let there = await version(), there >= Self.needs { state = .still; await turnOn(); return }
                try? await Task.sleep(for: .seconds(2))
            }
            state = .failed("Cloudflare is still putting the update in place. Try again in a minute.")
        }
    }

    private func changed() { if on, isOpen { save() } }

    func startAgain() {
        store.removeObject(forKey: "keysInCloud")
        values.set(on: false, [:])
        (on, isOpen, gone, turns, state) = (false, false, [], [:], .still)
        onMove?()
    }

    private func save() {
        guard saving == nil else { again = true; return }
        saving = Task {
            defer { saving = nil }
            repeat {
                again = false
                let all = values.all, new = waiting(), locks = locks
                do {
                    for box in Set(new.keys.compactMap(\.box)) {
                        do { try await put(box, all, locks) } catch let e as Trouble where e.words.contains("somewhere else") {
                            let there = try await fetch(box, locks) ?? all.filter { $0.key.box == box }
                            let mixed = there.merging(new.filter { $0.key.box == box }) { $1 }
                            try await put(box, mixed, locks)
                            values.set(on: true, values.all.filter { $0.key.box != box }.merging(mixed) { $1 }.merging(waiting()) { $1 })
                        }
                    }
                    for (key, value) in new where device.read(key) == value { if value.isEmpty { gone.remove(key.rawValue) } else { _ = device.write(key, "") } }
                } catch {
                    guard !Task.isCancelled else { return }
                    try? await Task.sleep(for: retry)
                    again = on && !Task.isCancelled
                }
            } while again
        }
    }

    func pretend() { (on, isOpen, state) = (true, true, .still) }
    func saved() async { await saving?.value }
}
