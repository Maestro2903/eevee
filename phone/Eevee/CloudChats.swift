import CryptoKit
import Foundation
import Security

struct KeptChat: Codable, Equatable {
    struct Turn: Codable, Equatable { var u: String, who: String, text: String, at: Double }
    struct Card: Codable, Equatable { var id: String, after: String, kind: String, data: Data }
    var id: String, n = 0, title: String, started: Double, touched: Double, pinned = false
    var turns: [Turn] = [], cards: [Card] = [], cut: Bool?
    static let mostCount = 1 << 40, mostText = 20_000, mostBytes = 730_000

    static func fresh(_ bytes: Int) -> String { (0..<bytes).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined() }
    static func isID(_ id: String, _ letters: Int = 32) -> Bool { id.count == letters && id.allSatisfy { "0123456789abcdef".contains($0) } }

    init(id: String, title: String, started: Double, touched: Double) { (self.id, self.title, self.started, self.touched) = (id, title, started, touched) }

    init?(_ d: [String: Any], id: String, now: Double = Date.now.timeIntervalSince1970) {
        guard d["id"] as? String == id else { return nil }
        func when(_ v: Any?) -> Double { (v as? Double).flatMap { $0.isFinite ? min(max($0, 0), now) : nil } ?? 0 }
        let late = when(d["touched"])
        self.init(id: id, title: String((d["title"] as? String ?? "").prefix(80)), started: when(d["started"]), touched: late)
        (n, pinned, cut) = (min(max(d["n"] as? Int ?? 0, 0), Self.mostCount), d["pinned"] as? Bool ?? false, d["cut"] as? Bool == true ? true : nil)
        turns = (d["turns"] as? [Any] ?? []).suffix(5000).compactMap { t in
            guard let t = t as? [String: Any], let u = t["u"] as? String, Self.isID(u, 16), let who = t["who"] as? String, ["User", "Eevee"].contains(who), let text = t["text"] as? String, !text.isEmpty else { return nil }
            let at = when(t["at"])
            return Turn(u: u, who: who, text: String(text.prefix(Self.mostText)), at: at > 0 ? at : late)
        }
        guard !turns.isEmpty else { return nil }
        if title.isEmpty { title = String(turns[0].text.prefix(60)) }
        cards = (d["cards"] as? [Any] ?? []).prefix(200).compactMap { c in
            guard let c = c as? [String: Any], let id = c["id"] as? String, id.count < 80, let after = c["after"] as? String, let kind = c["kind"] as? String, let inside = c["data"] as? [String: Any],
                  JSONSerialization.isValidJSONObject(inside), let data = try? JSONSerialization.data(withJSONObject: inside, options: .sortedKeys) else { return nil }
            return Card(id: id, after: after, kind: kind, data: data)
        }
    }

    var plain: Data? {
        var turns = turns, cards = cards
        while true {
            let d: [String: Any] = ["v": 1, "id": id, "n": n, "title": title, "started": started, "touched": touched, "pinned": pinned, "cut": turns.count < self.turns.count,
                                    "turns": turns.map { ["u": $0.u, "who": $0.who, "text": $0.text, "at": $0.at] },
                                    "cards": cards.map { ["id": $0.id, "after": $0.after, "kind": $0.kind, "data": (try? JSONSerialization.jsonObject(with: $0.data)) ?? [:]] }]
            guard let data = try? JSONSerialization.data(withJSONObject: d, options: .withoutEscapingSlashes) else { return nil }
            if data.count <= Self.mostBytes { return data }
            if !cards.isEmpty { cards.removeFirst(cards.count / 4 + 1) } else if turns.count > 1 { turns.removeFirst(turns.count / 8 + 1) } else { return nil }
        }
    }

    func isMore(than theirs: KeptChat) -> Bool {
        let since = theirs.cut == true ? theirs.turns.map(\.at).min() ?? 0 : -1
        return !Set(turns.filter { $0.at > since }.map(\.u)).isSubset(of: theirs.turns.map(\.u)) || theirs.cut != true && !Set(cards.map(\.id)).isSubset(of: theirs.cards.map(\.id))
    }

    mutating func join(_ mine: KeptChat) {
        let known = Set(turns.map(\.u)), shown = Set(cards.map(\.id)), first = turns.first?.at ?? 0, more = mine.turns.filter { !known.contains($0.u) }
        turns = more.filter { $0.at < first } + turns + more.filter { $0.at >= first }
        cards += mine.cards.filter { !shown.contains($0.id) }
        (touched, cut) = (max(touched, mine.touched), nil)
    }

    static func lock(_ text: String) -> SymmetricKey? {
        let plain = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        guard let raw = Data(base64Encoded: plain + String(repeating: "=", count: (4 - plain.count % 4) % 4)), raw.count == 32 else { return nil }
        return SymmetricKey(data: raw)
    }

    static func tag(_ key: SymmetricKey) -> String {
        SHA256.hash(data: Data("eevee chat lock 1 ".utf8) + key.withUnsafeBytes { Data($0) }).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    private static func seal(_ plain: Data, _ id: String, _ key: SymmetricKey) -> String? {
        (try? AES.GCM.seal(plain, using: key, authenticating: Data("eevee chat 1 \(id)".utf8)).combined)?
            .base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    func sealed(_ key: SymmetricKey) -> String? { plain.flatMap { Self.seal($0, id, key) } }
    static func end(_ id: String, _ key: SymmetricKey) -> String? { (try? JSONSerialization.data(withJSONObject: ["id": id, "gone": true])).flatMap { seal($0, id, key) } }

    private static func inside(_ sealed: Any?, _ id: String, _ key: SymmetricKey) -> [String: Any]? {
        guard let sealed = sealed as? String else { return nil }
        let plain = sealed.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        guard let all = Data(base64Encoded: plain + String(repeating: "=", count: (4 - plain.count % 4) % 4)), all.count > 28, let box = try? AES.GCM.SealedBox(combined: all),
              let open = try? AES.GCM.open(box, using: key, authenticating: Data("eevee chat 1 \(id)".utf8)), let d = try? JSONSerialization.jsonObject(with: open) as? [String: Any], d["id"] as? String == id else { return nil }
        return d
    }

    static func open(_ sealed: Any?, _ id: String, _ key: SymmetricKey) -> KeptChat? { inside(sealed, id, key).flatMap { KeptChat($0, id: id) } }
    static func isEnd(_ sealed: Any?, _ id: String, _ key: SymmetricKey) -> Bool { inside(sealed, id, key)?["gone"] as? Bool == true }
}

@MainActor @Observable
final class CloudChats {
    struct Entry: Codable, Equatable { var title: String, last: String, touched: Double, pinned: Bool, n: Int, seq: Int, waits = false }
    private struct Index: Codable { var after = 0, chats: [String: Entry] = [:], gone: [String] = [], told: [String] = [], born = "" }

    private(set) var chats: [String: Entry] = [:]
    private(set) var problem: String?
    @ObservationIgnored private var index = Index()
    @ObservationIgnored private var going: Task<Bool, Never>?
    @ObservationIgnored private var again = false
    @ObservationIgnored private var later: Task<Void, Never>?
    @ObservationIgnored private let folder: URL
    @ObservationIgnored var session = Straight.session()
    @ObservationIgnored var place: () -> (pairing: Pairing, lock: String)? = { nil }

    @ObservationIgnored private var shut = false
    @ObservationIgnored private var refused: [String: Int] = [:]

    init(folder: URL = URL.applicationSupportDirectory.appending(path: "chats")) {
        self.folder = folder
        wake()
    }

    func wake() {
        let file = folder.appending(path: "index.json")
        guard index.chats.isEmpty, index.gone.isEmpty, FileManager.default.fileExists(atPath: file.path) else { return }
        guard let data = try? Data(contentsOf: file) else { shut = true; return }
        shut = false
        if let kept = try? JSONDecoder().decode(Index.self, from: data) { (index, chats) = (kept, kept.chats) }
    }

    private func file(_ id: String) -> URL { folder.appending(path: id + ".json") }
    @discardableResult private func write(_ data: Data?, _ url: URL) -> Bool {
        guard let data else { return false }
        if !FileManager.default.fileExists(atPath: folder.path) {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var here = folder, no = URLResourceValues()
            no.isExcludedFromBackup = true
            try? here.setResourceValues(no)
        }
        return (try? data.write(to: url, options: [.atomic, .completeFileProtection])) != nil
    }
    private func settle() { guard !shut else { return }; index.chats = chats; write(try? JSONEncoder().encode(index), folder.appending(path: "index.json")) }

    func chat(_ id: String) -> KeptChat? { KeptChat.isID(id) && chats[id] != nil ? (try? Data(contentsOf: file(id))).flatMap { try? JSONDecoder().decode(KeptChat.self, from: $0) } : nil }

    @discardableResult private func keep(_ chat: KeptChat, seq: Int, waits: Bool) -> Bool {
        guard write(try? JSONEncoder().encode(chat), file(chat.id)) else { return false }
        chats[chat.id] = Entry(title: chat.title, last: String((chat.turns.last { $0.who == "Eevee" }?.text ?? "").prefix(160)), touched: chat.touched, pinned: chat.pinned, n: chat.n, seq: seq, waits: waits)
        return true
    }

    func forget() {
        later?.cancel()
        going?.cancel()
        (going, again, chats, index, problem, shut, refused) = (nil, false, [:], Index(), nil, false, [:])
        try? FileManager.default.removeItem(at: folder)
    }

    func take(_ talk: AloneTalk) {
        guard place() != nil, !shut else { return }
        let id = talk.key, now = Date.now.timeIntervalSince1970
        guard KeptChat.isID(id), !index.gone.contains(id), let first = talk.turns.first(where: { $0.who == "User" }) else { return }
        var chat = chat(id) ?? KeptChat(id: id, title: String(first.text.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(60)), started: now, touched: now)
        let known = Set(chat.turns.map(\.u)), shown = Set(chat.cards.map(\.id))
        var new = false
        for t in talk.turns where t.old != true {
            if let card = t.card { if !shown.contains(card), let data = t.data, let last = chat.turns.last { chat.cards.append(.init(id: card, after: last.u, kind: "show", data: data)); new = true } }
            else if let u = t.u, !known.contains(u) { chat.turns.append(.init(u: u, who: t.who, text: t.text, at: now)); new = true }
        }
        guard new else { return }
        chat.touched = now
        guard keep(chat, seq: chats[id]?.seq ?? 0, waits: true) else { return }
        settle()
        soon()
    }

    func holds(_ talk: AloneTalk) -> Bool {
        let known = Set(chat(talk.key)?.turns.map(\.u) ?? [])
        return talk.turns.allSatisfy { $0.card != nil || $0.old == true || $0.u.map(known.contains) == true }
    }

    func change(_ id: String, _ how: (inout KeptChat) -> Void) {
        guard var chat = chat(id) else { return }
        how(&chat)
        keep(chat, seq: chats[id]?.seq ?? 0, waits: true)
        settle()
        soon()
    }

    func delete(_ ids: [String]) {
        for id in ids where chats[id] != nil {
            index.gone.append(id)
            chats[id] = nil
            try? FileManager.default.removeItem(at: file(id))
        }
        settle()
        soon()
    }

    func soon(_ secs: Double = 1.5) {
        guard place() != nil else { return }
        later?.cancel()
        later = Task { try? await Task.sleep(for: .seconds(secs)); if !Task.isCancelled { await sync() } }
    }

    @discardableResult func sync() async -> Bool {
        if let going { again = true; return await going.value }
        let work = Task { () -> Bool in
            var fine = false
            repeat { again = false; fine = await once() } while again && fine && !Task.isCancelled
            return fine
        }
        going = work
        let fine = await work.value
        if going == work { going = nil }
        return fine
    }

    private func once() async -> Bool {
        guard !shut, let (pairing, text) = place(), let key = KeptChat.lock(text) else { return false }
        do {
            try await pull(pairing, key)
            if try await push(pairing, key) { try await pull(pairing, key); _ = try await push(pairing, key) }
            problem = nil
            return true
        } catch {
            if !(error is CancellationError) { problem = error.localizedDescription }
            return false
        }
    }

    private func ask(_ pairing: Pairing, _ key: SymmetricKey, _ method: String, _ path: String, _ body: [String: Any]? = nil) async throws -> (Int, [String: Any]) {
        guard let url = URL(string: pairing.url + "/chats" + path) else { throw CloudJobs.Problem(errorDescription: "The relay’s address is wrong.") }
        var r = URLRequest(url: url, timeoutInterval: 30)
        r.httpMethod = method
        r.setValue("Bearer \(pairing.access)", forHTTPHeaderField: "Authorization")
        r.setValue("\(pairing.id).\(CloudJobs.pass(pairing.key))", forHTTPHeaderField: "X-Eevee-Phone")
        r.setValue(KeptChat.tag(key), forHTTPHeaderField: "X-Eevee-Lock")
        if let body { r.httpBody = try JSONSerialization.data(withJSONObject: body); r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let data: Data, reply: URLResponse
        do { (data, reply) = try await session.data(for: r) } catch is CancellationError { throw CancellationError() } catch { throw CloudJobs.Problem(errorDescription: "Your Cloudflare can’t be reached.") }
        try Task.checkCancellation()
        guard place()?.pairing == pairing else { throw CancellationError() }
        return ((reply as? HTTPURLResponse)?.statusCode ?? 0, (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:])
    }

    private func drop(_ id: String) {
        chats[id] = nil
        if !index.gone.contains(id) { index.gone.append(id) }
        if !index.told.contains(id) { index.told.append(id) }
        try? FileManager.default.removeItem(at: file(id))
    }

    private func pull(_ pairing: Pairing, _ key: SymmetricKey) async throws {
        var again = false
        while true {
            let (status, said) = try await ask(pairing, key, "GET", "?after=\(index.after)")
            guard status == 200, let items = said["items"] as? [[String: Any]], let born = said["born"] as? String else { throw CloudJobs.Problem(errorDescription: said["problem"] as? String ?? "Your chats couldn’t be fetched.") }
            if born != index.born {
                guard !again else { throw CloudJobs.Problem(errorDescription: "Your Cloudflare gave an answer that makes no sense.") }
                again = true
                let whole = index.after == 0
                (index.after, index.told, index.born, refused) = (0, [], String(born.prefix(64)), [:])
                for id in chats.keys { chats[id]?.seq = 0; chats[id]?.waits = true }
                if !whole { continue }
            }
            for item in items {
                guard let id = item["id"] as? String, let seq = item["seq"] as? Int, seq > index.after, seq < KeptChat.mostCount else { throw CloudJobs.Problem(errorDescription: "Your Cloudflare gave an answer that makes no sense.") }
                guard KeptChat.isID(id) else { index.after = seq; continue }
                if KeptChat.isEnd(item["sealed"], id, key) { drop(id) } else if index.gone.contains(id) { index.told.removeAll { $0 == id } } else if chats[id]?.seq != seq {
                    if var theirs = KeptChat.open(item["sealed"], id, key) {
                        let old = chats[id], mine = chat(id)
                        var waits = old?.waits == true
                        if let mine {
                            waits = waits || mine.isMore(than: theirs) || theirs.n <= mine.n && (theirs.title, theirs.pinned) != (mine.title, mine.pinned)
                            if waits || theirs.n <= mine.n { (theirs.title, theirs.pinned) = (mine.title, mine.pinned) }
                            theirs.join(mine)
                            theirs.n = max(theirs.n, mine.n)
                        }
                        guard keep(theirs, seq: seq, waits: waits) else { settle(); throw CloudJobs.Problem(errorDescription: "Unlock the iPhone to fetch your chats.") }
                    } else if chats[id] != nil { chats[id]?.seq = seq; chats[id]?.waits = true }
                }
                index.after = seq
            }
            settle()
            guard said["more"] as? Bool == true else { return }
            if items.isEmpty { throw CloudJobs.Problem(errorDescription: "Your Cloudflare gave an answer that makes no sense.") }
        }
    }

    private func push(_ pairing: Pairing, _ key: SymmetricKey) async throws -> Bool {
        var clash = false
        for id in chats.keys.sorted() {
            guard let entry = chats[id], entry.waits, var chat = chat(id), refused[id] != chat.turns.count else { continue }
            chat.n = min(chat.n + 1, KeptChat.mostCount)
            guard let sealed = chat.sealed(key) else { refused[id] = chat.turns.count; continue }
            let (status, said) = try await ask(pairing, key, "PUT", "/\(id)", ["sealed": sealed, "was": entry.seq])
            switch status {
            case 200:
                guard let seq = said["seq"] as? Int, chats[id] != nil, var now = self.chat(id) else { continue }
                let more = now.isMore(than: chat) || (now.title, now.pinned) != (chat.title, chat.pinned)
                now.n = chat.n
                keep(now, seq: seq, waits: more)
                if more { again = true }
                if seq == index.after + 1 { index.after = seq }
            case 409: clash = true
            case 410: if KeptChat.isEnd(said["sealed"], id, key) { drop(id) } else { refused[id] = chat.turns.count }
            case 400, 413, 507: refused[id] = chat.turns.count
            default: throw CloudJobs.Problem(errorDescription: said["problem"] as? String ?? "Your chats couldn’t be kept on your Cloudflare.")
            }
        }
        for id in index.gone where !index.told.contains(id) {
            guard let sealed = KeptChat.end(id, key) else { continue }
            let (status, said) = try await ask(pairing, key, "PUT", "/\(id)", ["sealed": sealed, "was": 0, "gone": true])
            guard status == 200 else { throw CloudJobs.Problem(errorDescription: said["problem"] as? String ?? "A chat couldn’t be deleted on your Cloudflare.") }
            index.told.append(id)
            if let seq = said["seq"] as? Int, seq == index.after + 1 { index.after = seq }
        }
        settle()
        return clash
    }
}

extension Keep {
    private static let chats: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "com.eevee.phone", kSecAttrAccount: "chats", kSecAttrSynchronizable: false]

    static func readChatLock() -> String? {
        var q = chats
        q[kSecReturnData] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    @discardableResult static func writeChatLock(_ lock: String?) -> Bool {
        SecItemDelete(chats as CFDictionary)
        guard let lock else { return true }
        var q = chats
        q[kSecValueData] = Data(lock.utf8)
        q[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }
}
