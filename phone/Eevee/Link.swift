import CryptoKit
import Foundation
import Network

struct Pairing: Codable, Equatable {
    var url: String, access: String, id: String, key: Data, mac: String
    var fresh: Bool?

    init?(code: String) {
        guard let parts = URLComponents(string: code), parts.scheme == "eevee", parts.host == "pair" else { return nil }
        let q = Dictionary((parts.queryItems ?? []).map { ($0.name, $0.value ?? "") }) { $1 }
        guard let url = q["u"], let access = q["a"], let id = q["i"], id.count == 16, Data(hex: id) != nil, let key = q["k"].flatMap(Data.init(base64URL:)), key.count == 32,
              let there = URL(string: url), there.scheme == "https" || Self.isTest(there), access.count >= 32 else { return nil }
        (self.url, self.access, self.id, self.key, mac, fresh) = (url, access, id, key, q["n"] ?? "Mac", true)
    }

    private static func isTest(_ url: URL) -> Bool {
        #if DEBUG
        url.host == "127.0.0.1"
        #else
        false
        #endif
    }
}

extension Data {
    init?(base64URL text: String) {
        let plain = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        self.init(base64Encoded: plain + String(repeating: "=", count: (4 - plain.count % 4) % 4))
    }

    init?(hex: String) {
        guard hex.count % 2 == 0 else { return nil }
        var out = Data(), rest = Substring(hex)
        while !rest.isEmpty {
            guard let byte = UInt8(rest.prefix(2), radix: 16) else { return nil }
            out.append(byte)
            rest = rest.dropFirst(2)
        }
        self = out
    }
}

struct Seal {
    enum Broken: Error { case broken }
    private let out, into: SymmetricKey
    private var sent: UInt64 = 0, got: UInt64 = 0

    init(mine: Curve25519.KeyAgreement.PrivateKey, theirs: Data, key: Data, phone: Data, mac: Data, isPhone: Bool = true) throws {
        let shared = try mine.sharedSecretFromKeyAgreement(with: .init(rawRepresentation: theirs))
        let both = shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: key, sharedInfo: Data("eevee link 1 keys".utf8) + phone + mac, outputByteCount: 64)
            .withUnsafeBytes { Data($0) }
        let up = SymmetricKey(data: both.prefix(32)), down = SymmetricKey(data: both.suffix(32))
        (out, into) = isPhone ? (up, down) : (down, up)
    }

    static func prove(_ key: Data, _ who: String, _ parts: Data...) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: parts.reduce(Data("eevee link 1 \(who)".utf8), +), using: SymmetricKey(data: key)))
    }

    private static func nonce(_ n: UInt64) throws -> ChaChaPoly.Nonce {
        try .init(data: Data(count: 4) + withUnsafeBytes(of: n.bigEndian) { Data($0) })
    }

    mutating func seal(_ message: Data) throws -> Data {
        sent += 1
        let box = try ChaChaPoly.seal(message, using: out, nonce: Self.nonce(sent))
        return Data([3]) + box.ciphertext + box.tag
    }

    mutating func open(_ sealed: Data) throws -> Data {
        let body = sealed.dropFirst()
        guard body.count >= 16 else { throw Broken.broken }
        let message = try ChaChaPoly.open(.init(nonce: Self.nonce(got + 1), ciphertext: body.dropLast(16), tag: body.suffix(16)), using: into)
        got += 1
        return message
    }
}

@MainActor
final class Link {
    enum Status: Equatable { case off, connecting, waitingForMac, offline, unreachable, refused, on }

    private(set) var status = Status.off { didSet { if status != oldValue { onStatus?(status) } } }
    var onStatus: ((Status) -> Void)?
    var onWords: (([String: Any]) -> Void)?
    var onSound: ((Data) -> Void)?
    var onShell: ((Data) -> Void)?
    var onFile: ((Data) -> Void)?
    var onGiven: ((Set<String>) -> Void)?
    var onPairing: ((Pairing) -> Void)?

    private var pairing: Pairing?
    private var socket: URLSessionWebSocketTask?
    private var seal: Seal?
    private var running: Task<Void, Never>?
    private var heardAt = ContinuousClock.now, reachedAt = ContinuousClock.now, online = true
    private var paths: NWPathMonitor?
    private var way = "", nap: Task<Void, Never>?
    private let session = URLSession(configuration: { let c = URLSessionConfiguration.ephemeral; c.waitsForConnectivity = false; c.timeoutIntervalForRequest = 20; return c }())

    func open(_ pairing: Pairing) {
        close()
        self.pairing = pairing
        (reachedAt, online) = (.now, true)
        watchPaths()
        running = Task { [weak self] in
            var wait = 0.5
            while !Task.isCancelled {
                guard let self else { return }
                let began = Date.now
                if self.status == .off { self.status = .connecting }
                await self.connect()
                if Task.isCancelled { return }
                self.seal = nil
                if self.status == .on { (self.status, self.reachedAt) = (.connecting, .now) }
                self.judge()
                if Date.now.timeIntervalSince(began) > 10 { wait = 0.5 }
                let secs = self.status == .refused ? 30 : wait, nap = Task<Void, Never> { try? await Task.sleep(for: .seconds(secs)) }
                self.nap = nap
                await withTaskCancellationHandler { await nap.value } onCancel: { nap.cancel() }
                wait = min(wait * 2, 15)
            }
        }
    }

    private func watchPaths() {
        guard paths == nil else { return }
        let paths = NWPathMonitor()
        self.paths = paths
        paths.pathUpdateHandler = { [weak self] path in
            let on = path.status == .satisfied, new = on ? path.availableInterfaces.first.map { "\($0.type) \($0.name)" } ?? "" : ""
            Task { @MainActor in self?.moved(to: new, online: on) }
        }
        paths.start(queue: .global())
    }

    func moved(to new: String, online now: Bool) {
        defer { way = new }
        if now != online {
            online = now
            if now {
                reachedAt = .now
                if status == .offline { status = .connecting }
                nap?.cancel()
            } else {
                Task {
                    try? await Task.sleep(for: .seconds(2))
                    guard !online, running != nil else { return }
                    if status == .on { socket?.cancel(with: .abnormalClosure, reason: nil) } else { judge() }
                }
            }
        }
        guard !new.isEmpty, new != way, running != nil else { return }
        nap?.cancel()
        guard let socket, !way.isEmpty || status == .on else { return }
        let asked = ContinuousClock.now
        socket.send(.string("ping")) { _ in }
        Task { try? await Task.sleep(for: .seconds(4)); if self.socket === socket, heardAt < asked { socket.cancel(with: .abnormalClosure, reason: nil) } }
    }

    private func judge() {
        guard ![.off, .on, .refused].contains(status) else { return }
        if !online { status = .offline } else if .now - reachedAt > .seconds(Self.doubt) { status = .unreachable }
    }

    func close() {
        paths?.cancel()
        (paths, way) = (nil, "")
        running?.cancel()
        running = nil
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        seal = nil
        status = .off
    }

    func say(_ words: [String: Any]) {
        #if DEBUG
        if let demo { if words["voice"] as? String == "open" { demo("voice_open", [:]) }; return }
        #endif
        guard let data = try? JSONSerialization.data(withJSONObject: words) else { return }
        send(0, data)
    }

    #if DEBUG
    var demo: ((String, [String: Any]) -> Void)?
    func pretend() { status = .on }
    #endif

    func ask(_ type: String, _ more: [String: Any] = [:]) {
        #if DEBUG
        if let demo { demo(type, more); return }
        #endif
        say(["ask": more.merging(["type": type]) { $1 }])
    }
    func hear(_ sound: Data) { send(1, sound) }
    func type(_ keys: Data) { send(2, keys) }

    private func send(_ kind: UInt8, _ data: Data) {
        guard let socket, let sealed = try? seal?.seal(Data([kind]) + data) else { return }
        socket.send(.data(sealed)) { _ in }
    }

    private func connect() async {
        guard let pairing, let there = URL(string: pairing.url.replacingOccurrences(of: "http", with: "ws", options: .anchored) + "/link?role=phone"), let id = Data(hex: pairing.id) else { return }
        var request = URLRequest(url: there)
        request.setValue("Bearer \(pairing.access)", forHTTPHeaderField: "Authorization")
        let socket = session.webSocketTask(with: request)
        socket.maximumMessageSize = 2 * 1024 * 1024
        self.socket = socket
        socket.resume()
        heardAt = .now
        let alive = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Self.beat))
                guard !Task.isCancelled else { return }
                if .now - heardAt > .seconds(Self.beat * 2.5) { socket.cancel(with: .abnormalClosure, reason: nil); return }
                socket.send(.string("ping")) { _ in }
            }
        }
        let doubting = Task {
            try? await Task.sleep(for: .seconds(Self.doubt) - (.now - reachedAt) + .milliseconds(50))
            if !Task.isCancelled { judge() }
        }
        var asking: Task<Void, Never>?
        defer { alive.cancel(); doubting.cancel(); asking?.cancel(); socket.cancel(with: .goingAway, reason: nil) }

        var mine: Curve25519.KeyAgreement.PrivateKey?
        func hello() async throws {
            let key = Curve25519.KeyAgreement.PrivateKey(), pub = key.publicKey.rawRepresentation
            mine = key
            seal = nil
            try await socket.send(.data(Data([1]) + id + pub + Seal.prove(pairing.key, "phone", id, pub)))
        }
        do {
            while !Task.isCancelled {
                let came = try await socket.receive()
                (heardAt, reachedAt) = (.now, .now)
                doubting.cancel()
                switch came {
                case .string(let text):
                    guard let said = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any], let mac = said["mac"] as? Bool else { continue }
                    if mac {
                        if [.on, .offline, .unreachable].contains(status) { status = .connecting }
                        try await hello()
                        asking?.cancel()
                        asking = Task {
                            while true {
                                try? await Task.sleep(for: .seconds(Self.patience))
                                guard !Task.isCancelled, self.socket === socket, seal == nil else { return }
                                status = .waitingForMac
                                try? await hello()
                            }
                        }
                    } else { asking?.cancel(); seal = nil; status = .waitingForMac }
                case .data(let data):
                    let data = Data(data)
                    if data.first == 2, data.count == 65, let key = mine, seal == nil {
                        let theirs = Data(data[1..<33]), pub = key.publicKey.rawRepresentation
                        guard HMAC<SHA256>.isValidAuthenticationCode(data[33...], authenticating: Data("eevee link 1 mac".utf8) + pub + theirs, using: SymmetricKey(data: pairing.key)) else { continue }
                        seal = try Seal(mine: key, theirs: theirs, key: pairing.key, phone: pub, mac: theirs)
                        say(["hello": Self.name])
                    } else if data.first == 4, seal == nil {
                        status = .refused
                        return
                    } else if data.first == 3, seal != nil {
                        let inside = try seal!.open(data)
                        switch inside.first {
                        case 1: onSound?(inside.dropFirst()); continue
                        case 2: onShell?(inside.dropFirst()); continue
                        case 3: onFile?(inside.dropFirst()); continue
                        default: break
                        }
                        guard let words = try JSONSerialization.jsonObject(with: inside.dropFirst()) as? [String: Any] else { continue }
                        if let given = words["given"] as? [String] { onGiven?(Set(given)) }
                        if let fresh = (words["rekey"] as? String).flatMap(Data.init(base64URL:)), fresh.count == 32 {
                            self.pairing?.key = fresh
                            if let changed = self.pairing { onPairing?(changed) }
                            say(["rekeyed": true])
                        } else if words["ready"] as? Bool == true {
                            let before = self.pairing
                            if let mac = words["mac"] as? String, !mac.isEmpty { self.pairing?.mac = mac }
                            self.pairing?.fresh = nil
                            if let now = self.pairing, now != before { onPairing?(now) }
                            status = .on
                        } else { onWords?(words) }
                    }
                @unknown default: break
                }
            }
        } catch {
            if (socket.response as? HTTPURLResponse)?.statusCode == 401 { status = .refused }
        }
    }

    static var name = "iPhone"
    static var patience = 6.0
    static var beat = 15.0
    static var doubt = 10.0
}
