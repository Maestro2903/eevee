import Foundation
import Security

struct Common {
    var read: (String) -> Data?
    var write: (Data, String) -> Bool
    var drop: (String) -> Void
    var names: () -> [String]

    static let keychain = Common(
        read: { name in
            var out: CFTypeRef?
            return SecItemCopyMatching(find(name, [kSecReturnData: true]), &out) == errSecSuccess ? out as? Data : nil
        },
        write: { data, name in
            SecItemDelete(find(name))
            return SecItemAdd(find(name, [kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]), nil) == errSecSuccess
        },
        drop: { SecItemDelete(find($0)) },
        names: {
            var out: CFTypeRef?
            guard SecItemCopyMatching(find(nil, [kSecReturnAttributes: true, kSecMatchLimit: kSecMatchLimitAll]), &out) == errSecSuccess else { return [] }
            return (out as? [[CFString: Any]] ?? []).compactMap { $0[kSecAttrAccount] as? String }
        })

    private static func find(_ name: String?, _ more: [CFString: Any] = [:]) -> CFDictionary {
        var q: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "com.eevee.phone.shared", kSecAttrSynchronizable: false, kSecAttrAccessGroup: group]
        if let name { q[kSecAttrAccount] = name }
        return q.merging(more) { $1 } as CFDictionary
    }

    private static let group: String = {
        let mine: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "com.eevee.phone.team", kSecAttrAccount: "team"]
        var out: CFTypeRef?
        if SecItemCopyMatching(mine.merging([kSecReturnAttributes: true]) { $1 } as CFDictionary, &out) != errSecSuccess {
            SecItemAdd(mine.merging([kSecValueData: Data(), kSecReturnAttributes: true, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { $1 } as CFDictionary, &out)
        }
        return name(given: (out as? [CFString: Any])?[kSecAttrAccessGroup] as? String ?? "", shared: Bundle.main.object(forInfoDictionaryKey: "EeveeShared") as? String ?? "com.eevee.phone.shared")
    }()

    static func name(given: String, shared: String) -> String {
        let team = given.prefix { $0 != "." }
        return team.count == 10 && team.allSatisfy { $0.isUppercase || $0.isNumber } ? "\(team).\(shared)" : shared
    }
}

struct Glance: Codable, Equatable {
    struct Event: Codable, Equatable { var title: String, start: Date, end: Date, place = "", allDay = false }
    struct Song: Codable, Equatable { var title: String, artist: String }

    var events: [Event] = []
    var knowsCalendar = false
    var unread: Int?
    var mailAt: Date?
    var song: Song?
    var songAt: Date?
    var shape = 3
    var tint: UInt32 = 0xCFB2F0

    static let widget = "com.eevee.phone.today"

    func next(at now: Date) -> Event? { events.filter { $0.end > now }.min { ($0.allDay ? 1 : 0, $0.start) < ($1.allDay ? 1 : 0, $1.start) } }
    func mail(at now: Date) -> Int? { mailAt.map { now.timeIntervalSince($0) < 12 * 3600 } == true ? unread : nil }
    func playing(at now: Date) -> Song? { songAt.map { now.timeIntervalSince($0) < 1800 } == true ? song : nil }

    func turns(from now: Date) -> [Date] {
        let ends = events.flatMap { [$0.start, $0.end] } + [songAt?.addingTimeInterval(1800), mailAt?.addingTimeInterval(12 * 3600)].compactMap { $0 }
        return [now] + Set(ends.filter { $0 > now && $0 < now.addingTimeInterval(36 * 3600) }).sorted().prefix(30)
    }

    static func read(in common: Common = .keychain) -> Glance { common.read("glance").flatMap { try? JSONDecoder().decode(Glance.self, from: $0) } ?? Glance() }

    @discardableResult func write(in common: Common = .keychain) -> Bool { (try? JSONEncoder().encode(self)).map { common.write($0, "glance") } ?? false }
}

struct Handed: Codable, Equatable {
    struct Piece: Codable, Equatable { var name: String, parts: Int }

    static let open = URL(string: "eevee://shared")!
    static let most = 8, largest = 20_000_000, part = 1_000_000

    var words = ""
    var links: [String] = []
    var files: [Piece] = []
    var at = Date.now

    var text: String { ([words] + links).filter { !$0.isEmpty }.joined(separator: "\n") }

    static func name(_ wanted: String, beside: [String] = []) -> String {
        let clean = wanted.components(separatedBy: CharacterSet(charactersIn: "/\\:\0")).joined(separator: "-").trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        let base = clean.isEmpty ? "File" : String(clean.suffix(120))
        return beside.contains(base) ? "\(beside.count + 1) \(base)" : base
    }

    static func clear(in common: Common = .keychain) { for name in common.names() where name.hasPrefix("shared.") { common.drop(name) } }

    func leave(_ from: [URL], in common: Common = .keychain) -> Bool {
        Self.clear(in: common)
        var note = self
        note.files = []
        for (i, url) in from.prefix(Self.most).enumerated() {
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), data.count <= Self.largest else { Self.clear(in: common); return false }
            let parts = max(1, (data.count + Self.part - 1) / Self.part)
            for n in 0..<parts {
                guard common.write(Data(data[min(data.count, n * Self.part)..<min(data.count, (n + 1) * Self.part)]), "shared.\(i).\(n)") else { Self.clear(in: common); return false }
            }
            note.files.append(Piece(name: url.lastPathComponent, parts: parts))
        }
        if let data = try? JSONEncoder().encode(note), common.write(data, "shared.note") { return true }
        Self.clear(in: common)
        return false
    }

    static func take(in common: Common = .keychain, now: Date = .now) -> (Handed, [URL])? {
        guard let note = common.read("shared.note").flatMap({ try? JSONDecoder().decode(Handed.self, from: $0) }) else { return nil }
        defer { clear(in: common) }
        guard now.timeIntervalSince(note.at) < 24 * 3600 else { return nil }
        let folder = FileManager.default.temporaryDirectory.appending(path: "attached/\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let files = note.files.prefix(most).enumerated().compactMap { i, file -> URL? in
            guard (1...(largest / part + 1)).contains(file.parts) else { return nil }
            var whole = Data()
            for n in 0..<file.parts { guard let some = common.read("shared.\(i).\(n)") else { return nil }; whole += some }
            let url = folder.appending(path: name(file.name))
            return (try? whole.write(to: url)) == nil ? nil : url
        }
        return (note, files)
    }
}
