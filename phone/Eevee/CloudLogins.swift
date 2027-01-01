import CryptoKit
import Foundation
import Security
import UIKit

@MainActor
final class CloudLogins {
    struct Row { let name: String; var turn: Int; var spec: [String: Any]; var kept: [String: String]; var n = 0 }
    struct Problem: LocalizedError, Equatable { let errorDescription: String? }
    enum Away: Error { case changed, gone }

    let pairing: Pairing
    private let lock: String, key: SymmetricKey, session: URLSession
    private var rows: [String: Row] = [:]
    private var at = Date.distantPast
    var pause = Duration.milliseconds(700)
    var waits = [0, 0.4, 1, 2, 4]
    private var renewing: [String: Task<String, Error>] = [:]

    private struct Unsaved: Codable, Equatable { let slot, held, new: String; var at: Double? = Date.now.timeIntervalSince1970 }
    private struct Memory: Codable { var tag = "", seen: [String: Int] = [:], unsaved: [String: Unsaved] = [:] }
    private var memory = Memory()
    private let remember: (Data?) -> Void
    private func note() { if !over { remember(try? JSONEncoder().encode(memory)) } }

    init?(pairing: Pairing, lock: String, session: URLSession = Straight.session(), read: () -> Data? = Keep.readLoginMemory, write: @escaping (Data?) -> Void = { Keep.writeLoginMemory($0) }) {
        guard lock.wholeMatch(of: #/[A-Za-z0-9_-]{43}/#) != nil, let key = KeptChat.lock(lock) else { return nil }
        (self.pairing, self.lock, self.key, self.session, remember) = (pairing, lock, key, session, write)
        memory = read().flatMap { try? JSONDecoder().decode(Memory.self, from: $0) } ?? Memory()
        if memory.tag != Self.tag(key) { (memory.tag, memory.seen) = (Self.tag(key), [:]) }
    }

    var had: [String: Row] { rows }
    var owes: Bool { !memory.unsaved.isEmpty }
    private var over = false, delivering = false, again = false
    private var nap: Task<Void, Error>?
    private var holds: [String: (text: String, since: ContinuousClock.Instant)] = [:]
    static let longest = Duration.seconds(120)
    var longest = CloudLogins.longest

    private func isHeld(_ name: String, _ text: String?, until: Double?) -> Bool {
        guard let text, let until, until > Date.now.timeIntervalSince1970 else { return false }
        if holds[name]?.text != text { holds[name] = (text, .now) }
        return ContinuousClock.now - holds[name]!.since < longest
    }

    private func missing(_ name: String) {
        guard let one = memory.unsaved[name], Date.now.timeIntervalSince1970 - (one.at ?? 0) > 86_400 else { return }
        memory.unsaved[name] = nil
        note()
    }

    func send() async { for name in memory.unsaved.keys where renewing[name] == nil { _ = try? await fresh(name) } }
    func end() { over = true; rows = [:]; at = .distantPast }

    static let gaps = [0.0, 3, 10, 30, 60, 300]
    func deliver(_ gaps: [Double] = gaps) async {
        if delivering { again = true; nap?.cancel(); return }
        guard owes else { return }
        delivering = true
        defer { (delivering, again) = (false, false) }
        var i = 0
        while i < gaps.count {
            let one = Task { try await Task.sleep(for: .seconds(gaps[i])) }
            nap = one
            _ = try? await one.value
            if over { return }
            if again { (again, i) = (false, 0) }
            await send()
            if !owes { return }
            i += 1
        }
    }

    private static func inside(_ text: String?) -> (refresh: String, busyUntil: Double) {
        let d = text.flatMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any] } ?? [:]
        return (d["refresh"] as? String ?? (d["tokens"] as? [String: Any])?["refresh_token"] as? String ?? "", (d["lock"] as? [String: Any])?["expires_at"] as? Double ?? d["busy"] as? Double ?? 0)
    }

    static func tag(_ key: SymmetricKey) -> String {
        SHA256.hash(data: Data("eevee login lock 1 ".utf8) + key.withUnsafeBytes { Data($0) }).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    static func open(_ sealed: String, _ name: String, _ key: SymmetricKey) -> (spec: [String: Any], kept: [String: String], n: Int)? {
        let plain = sealed.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        guard let all = Data(base64Encoded: plain + String(repeating: "=", count: (4 - plain.count % 4) % 4)), all.count > 28, let box = try? AES.GCM.SealedBox(combined: all),
              let inside = try? AES.GCM.open(box, using: key, authenticating: Data("eevee login 1 \(name)".utf8)), let d = try? JSONSerialization.jsonObject(with: inside) as? [String: Any],
              let spec = d["spec"] as? [String: Any], let kept = d["kept"] as? [String: Any], let n = d["n"] as? Int else { return nil }
        return (spec, kept.compactMapValues { $0 as? String }, n)
    }

    static func seal(_ row: Row, _ key: SymmetricKey) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: ["n": row.n, "spec": row.spec, "kept": row.kept], options: .withoutEscapingSlashes) else { return nil }
        return (try? AES.GCM.seal(data, using: key, authenticating: Data("eevee login 1 \(row.name)".utf8)).combined)?
            .base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    private func ask(_ method: String, _ path: String, _ body: [String: Any]? = nil) async throws -> (status: Int, said: [String: Any]) {
        guard !over else { throw Problem(errorDescription: "This iPhone may not use your accounts any more.") }
        guard let url = URL(string: pairing.url + "/logins" + path) else { throw Problem(errorDescription: "The relay’s address is wrong.") }
        var r = URLRequest(url: url, timeoutInterval: 8)
        r.httpMethod = method
        r.setValue("Bearer \(pairing.access)", forHTTPHeaderField: "Authorization")
        r.setValue("\(pairing.id).\(CloudJobs.pass(pairing.key))", forHTTPHeaderField: "X-Eevee-Phone")
        r.setValue(Self.tag(key), forHTTPHeaderField: "X-Eevee-Lock")
        if let body { r.httpBody = try JSONSerialization.data(withJSONObject: body) }
        let data: Data, reply: URLResponse
        do { (data, reply) = try await session.data(for: r) } catch is CancellationError { throw CancellationError() } catch {
            throw Problem(errorDescription: "Your Cloudflare couldn’t be reached for your accounts. Check your connection.")
        }
        let said = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:], status = (reply as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200: return (status, said)
        case 404: throw Away.gone
        case 409: throw Away.changed
        case 423: throw Problem(errorDescription: "This iPhone can’t open your accounts any more. Open Eevee on your Mac once, near this iPhone.")
        case 403: throw Problem(errorDescription: "This iPhone may not use your accounts. Turn them on in Eevee’s Settings on your Mac, under iPhone.")
        default: throw Problem(errorDescription: "Your Cloudflare couldn’t give your accounts. Try again in a moment.")
        }
    }

    private func row(from item: [String: Any]) -> Row? {
        guard let name = item["name"] as? String, let turn = item["turn"] as? Int, let sealed = item["sealed"] as? String, let inside = Self.open(sealed, name, key), inside.n >= memory.seen[name] ?? 0 else { return nil }
        if inside.n > memory.seen[name] ?? 0 { memory.seen[name] = inside.n; note() }
        return Row(name: name, turn: turn, spec: inside.spec, kept: inside.kept, n: inside.n)
    }

    func all(within: TimeInterval = 300) async throws -> [String: Row] {
        if Date.now.timeIntervalSince(at) < within { return rows }
        guard let items = try await ask("GET", "").said["items"] as? [[String: Any]] else { throw Problem(errorDescription: "Your Cloudflare couldn’t give your accounts. Try again in a moment.") }
        let names = Set(items.compactMap { $0["name"] as? String }), new = items.compactMap(row)
        rows = Dictionary(new.map { ($0.name, $0) }) { $1 }.merging(rows.filter { names.contains($0.key) }) { a, _ in a }
        at = new.count == items.count ? .now : .distantPast
        for name in memory.unsaved.keys { if !names.contains(name) { missing(name) } else if let row = new.first(where: { $0.name == name }), renewing[name] == nil { _ = await settled(row) } }
        return rows
    }

    private func settled(_ row: Row) async -> Row {
        guard let mine = memory.unsaved[row.name] else { return row }
        if row.kept[mine.slot] != mine.held {
            let theirs = Self.inside(row.kept[mine.slot])
            if row.kept[mine.slot] == nil || !theirs.refresh.isEmpty && theirs.refresh != Self.inside(mine.held).refresh { memory.unsaved[row.name] = nil; note(); return row }
            if isHeld(row.name, row.kept[mine.slot], until: theirs.busyUntil) { return row }
        }
        var new = row
        new.kept[mine.slot] = mine.new
        rows[row.name] = new
        guard let saved = try? await put(new) else { return new }
        if memory.unsaved[row.name] == mine { memory.unsaved[row.name] = nil; note() }
        return saved
    }

    func fresh(_ name: String) async throws -> Row {
        do {
            guard let new = row(from: try await ask("GET", "/" + name).said), new.name == name else { throw Problem(errorDescription: "This iPhone can’t open that account. Open Eevee on your Mac once, near this iPhone.") }
            rows[name] = new
            return await settled(new)
        } catch Away.gone { rows[name] = nil; missing(name); throw Problem(errorDescription: "That account isn’t connected any more.") }
    }

    func meet(_ name: String, _ with: ([String: Any]) -> [String: Any]) async throws {
        for _ in 0..<4 {
            guard var one = row(from: try await ask("GET", "/" + name).said), one.name == name else { throw Problem(errorDescription: "This iPhone can’t open that. Open Eevee on your Mac once, near this iPhone.") }
            let new = with(one.spec)
            if NSDictionary(dictionary: new).isEqual(to: one.spec) { return }
            one.spec = new
            do { _ = try await put(one); return } catch Away.changed {}
        }
        throw Problem(errorDescription: "Your Mac is changing the same thing. Try again in a moment.")
    }

    private func put(_ row: Row) async throws -> Row {
        var new = row
        new.n = max((memory.seen[row.name] ?? 0) + 1, Int(Date.now.timeIntervalSince1970 * 1000))
        guard let sealed = Self.seal(new, key) else { throw Problem(errorDescription: "That account couldn’t be locked.") }
        new.turn = try await ask("PUT", "/" + row.name, ["sealed": sealed, "was": row.turn]).said["turn"] as? Int ?? 0
        rows[row.name] = new
        memory.seen[row.name] = new.n
        note()
        return new
    }

    struct Pass { var access: String?, until: Double?, refresh: String?, busyUntil: Double? }
    struct Way {
        let slot: String
        let read: (String) -> Pass?
        let hold: (String) -> String?
        let free: (String) -> String?
        let renew: (String) async throws -> String
        let missing: String
    }

    func pass(_ name: String, _ way: Way, refused: String? = nil) async throws -> String {
        if refused == nil, let had = rows[name]?.kept[way.slot].flatMap(way.read), let access = had.access, had.until.map({ $0 > Date.now.timeIntervalSince1970 + 60 }) ?? true { return access }
        if let going = renewing[name] { return try await going.value }
        let work = Task {
            let stay = Stay()
            stay.begin()
            defer { stay.end() }
            return try await self.renewed(name, way, refused, stay)
        }
        renewing[name] = work
        defer { renewing[name] = nil }
        return try await work.value
    }

    private final class Stay {
        private var id = UIBackgroundTaskIdentifier.invalid
        private(set) var over = false
        func begin() { id = UIApplication.shared.beginBackgroundTask(withName: "sign-in") { [weak self] in self?.over = true; self?.end() } }
        func end() { if id != .invalid { UIApplication.shared.endBackgroundTask(id); id = .invalid } }
    }

    private func renewed(_ name: String, _ way: Way, _ refused: String?, _ stay: Stay) async throws -> String {
        for _ in 0..<120 {
            if stay.over { throw Problem(errorDescription: "That took too long. Try again.") }
            var row = try await fresh(name)
            guard let text = row.kept[way.slot], let had = way.read(text) else { throw Problem(errorDescription: way.missing) }
            let now = Date.now.timeIntervalSince1970
            if let access = had.access, access != refused, had.until.map({ $0 > now + 60 }) ?? true { return access }
            if isHeld(name, text, until: had.busyUntil) { try await Task.sleep(for: pause); continue }
            guard had.refresh?.isEmpty == false, let held = way.hold(text) else { throw Problem(errorDescription: way.missing) }
            row.kept[way.slot] = held
            do { row = try await put(row) } catch Away.changed { continue }
            if stay.over || (way.read(held)?.busyUntil ?? .infinity) < Date.now.timeIntervalSince1970 + 22 { continue }
            let new: String
            do { new = try await way.renew(held) } catch {
                if let free = way.free(held) { row.kept[way.slot] = free; _ = try? await put(row) }
                throw error
            }
            row.kept[way.slot] = new
            rows[name] = row
            memory.unsaved[name] = Unsaved(slot: way.slot, held: held, new: new)
            note()
            for wait in waits {
                try? await Task.sleep(for: .seconds(wait))
                if (try? await fresh(name)) != nil, memory.unsaved[name] == nil { break }
            }
            guard let access = way.read(new)?.access else { throw Problem(errorDescription: way.missing) }
            return access
        }
        throw Problem(errorDescription: "That sign-in is being renewed on your Mac. Try again in a moment.")
    }
}

extension Keep {
    private static let logins: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "com.eevee.phone", kSecAttrAccount: "logins", kSecAttrSynchronizable: false]

    static func readLoginLock() -> String? {
        var q = logins
        q[kSecReturnData] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    @discardableResult static func writeLoginLock(_ lock: String?) -> Bool {
        SecItemDelete(logins as CFDictionary)
        guard let lock else { return true }
        var q = logins
        q[kSecValueData] = Data(lock.utf8)
        #if targetEnvironment(simulator)
        q[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        #else
        q[kSecAttrAccessible] = kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly
        #endif
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }
}

extension Keep {
    private static let memory: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "com.eevee.phone", kSecAttrAccount: "login-memory", kSecAttrSynchronizable: false]

    static func readLoginMemory() -> Data? {
        var q = memory
        q[kSecReturnData] = true
        var out: CFTypeRef?
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }

    static func writeLoginMemory(_ data: Data?) {
        guard let data else { SecItemDelete(memory as CFDictionary); return }
        let new: [CFString: Any] = [kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        if SecItemUpdate(memory as CFDictionary, new as CFDictionary) == errSecItemNotFound { SecItemAdd(memory.merging(new) { $1 } as CFDictionary, nil) }
    }
}

enum Secret {
    static let gone = "(a key, left out by Eevee)"
    private static let keys = try! NSRegularExpression(pattern: #"-----BEGIN[ A-Z0-9_-]{0,100}PRIVATE KEY(?: BLOCK)?-----[\s\S]*?(?:-----END[ A-Z0-9_-]{0,100}KEY(?: BLOCK)?-----|\z)|\bsk-(?:ant|proj|svcacct|admin)-[\w-]{16,}|\bsk-[A-Za-z0-9]{32,}\b|\b(?:A3T[A-Z0-9]|AKIA|ASIA|ABIA|ACCA)[A-Z2-7]{16}\b|\bgh[pousr]_[0-9A-Za-z]{36,}|\bgithub_pat_\w{40,}|\bglpat-[\w-]{20,}|\bAIza[\w-]{35}|\bya29\.[\w-]{20,}|\bxox[abeprs]-[\w-]{20,}|\bxapp-[\w-]{20,}|\b(?:sk|rk|whsec)_(?:(?:test|live|prod)_)?[A-Za-z0-9]{20,}|\bcf(?:k|ut|at|oat)_[\w-]{30,}|\bnpm_[A-Za-z0-9]{36}|\bhf_[A-Za-z]{34}|\bSG\.[\w.-]{40,}|\bdop_v1_[a-f0-9]{64}|\bhvs\.[\w-]{60,}|\bey[A-Za-z0-9]{17,}\.ey[\w/-]{17,}\.[\w/-]{10,}={0,2}"#)
    private static let named = try! NSRegularExpression(pattern: #"([\w.-]{0,50}?(?:access|auth|api|credential|creds|key|passw(?:or)?d|passphrase|secret|token)[\w.-]{0,20}["']?\s{0,3}(?:=>|:=|=|:)\s{0,3}(?:bearer\s+)?["'`]?)([\w.=+/~!@#$%^&*-]{10,200})"#, options: .caseInsensitive)
    private static let inAddress = try! NSRegularExpression(pattern: #"(\b[a-z][a-z0-9+.-]{1,20}://[^\s:/@]{0,80}:)([^\s/@]{3,200})(?=@)"#, options: .caseInsensitive)
    private static let pages: Set = ["nextpagetoken", "pagetoken", "prevpagetoken", "previouspagetoken", "nexttoken", "synctoken", "nextsynctoken", "continuationtoken", "cursortoken"], ids: Set = ["key", "issuekey", "projectkey", "parentkey", "epickey"]

    private static func random(_ text: String) -> Bool {
        guard text.contains(where: { $0.isASCII && $0.isNumber }), text.contains(where: { $0.isASCII && $0.isLetter }) else { return false }
        let n = Double(text.count)
        return -Dictionary(grouping: text) { $0 }.values.map { Double($0.count) / n }.map { $0 * log2($0) }.reduce(0, +) >= 3.2
    }

    static func hide(_ text: String) -> String {
        func whole(_ s: String) -> NSRange { NSRange(s.startIndex..., in: s) }
        let one = keys.stringByReplacingMatches(in: text, range: whole(text), withTemplate: NSRegularExpression.escapedTemplate(for: gone))
        var two = inAddress.stringByReplacingMatches(in: one, range: whole(one), withTemplate: "$1" + NSRegularExpression.escapedTemplate(for: gone))
        for m in named.matches(in: two, range: whole(two)).reversed() {
            guard let name = Range(m.range(at: 1), in: two), let value = Range(m.range(at: 2), in: two), random(String(two[value])) else { continue }
            let bare = two[name].split(whereSeparator: { "\"' :=\n\t".contains($0) }).first.map(String.init) ?? "", loud = bare == bare.uppercased() && bare.contains(where: \.isLetter)
            let plain = loud || two[value].hasPrefix("EAA") ? "" : bare.lowercased().filter { ("a"..."z").contains($0) }
            if pages.contains(plain) || ids.contains(plain) && two[value].wholeMatch(of: #/[A-Z][A-Z0-9_]{1,12}-\d{1,8}/#) != nil { continue }
            two.replaceSubrange(value, with: gone)
        }
        return two
    }
}
