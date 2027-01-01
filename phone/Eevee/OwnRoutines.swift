import Foundation
import UserNotifications

enum Times {
    static func isReal(_ date: String) -> Bool {
        guard let c = day(date) else { return false }
        return DateComponents(calendar: Calendar(identifier: .gregorian), year: c.year, month: c.month, day: c.day).isValidDate
    }

    private static func clock(_ when: [String: Any]) -> (Int, Int) {
        let p = (when["at"] as? String ?? "").split(separator: ":").compactMap { Int($0) }
        return p.count == 2 && (0..<24).contains(p[0]) && (0..<60).contains(p[1]) ? (p[0], p[1]) : (8, 0)
    }

    private static func day(_ text: String) -> DateComponents? {
        let p = text.split(separator: "-").compactMap { Int($0) }
        return p.count == 3 && (1...12).contains(p[1]) && (1...31).contains(p[2]) ? DateComponents(year: p[0], month: p[1], day: p[2]) : nil
    }

    static func next(_ when: [String: Any], after now: Double, _ calendar: Calendar = .current) -> Double? {
        let (hour, minute) = clock(when), kind = when["kind"] as? String
        if kind == "once" {
            guard var c = day(when["date"] as? String ?? "") else { return nil }
            (c.hour, c.minute) = (hour, minute)
            return calendar.date(from: c).map(\.timeIntervalSince1970).flatMap { $0 > now ? $0 : nil }
        }
        let today = calendar.startOfDay(for: Date(timeIntervalSince1970: now))
        for ahead in 0..<(kind == "month" ? 63 : 9) {
            guard let day = calendar.date(byAdding: .day, value: ahead, to: today) else { continue }
            if kind == "month" {
                let last = calendar.range(of: .day, in: .month, for: day)?.count ?? 31
                guard calendar.component(.day, from: day) == min(when["day"] as? Int ?? 1, last) else { continue }
            } else if kind == "days" {
                guard (when["days"] as? [Int] ?? []).contains((calendar.component(.weekday, from: day) + 5) % 7) else { continue }
            }
            for h in kind == "hours" ? Array(stride(from: hour, to: 24, by: max(1, when["every"] as? Int ?? 1))) : [hour] {
                var c = calendar.dateComponents([.year, .month, .day], from: day)
                (c.hour, c.minute) = (h, minute)
                if let at = calendar.date(from: c)?.timeIntervalSince1970, at > now { return at }
            }
        }
        return nil
    }

    static func latest(_ when: [String: Any], _ first: Double, _ now: Double) -> Double {
        var at = first
        if now - at > 63 * 86_400 { at = next(when, after: now - 63 * 86_400) ?? at }
        while let then = next(when, after: at), then <= now { at = then }
        return at
    }

    static func grace(_ when: [String: Any]) -> Double {
        switch when["kind"] as? String { case "once", "month": 86_400; case "hours": Double(when["every"] as? Int ?? 1) * 1800; default: 21_600 }
    }

    static func said(_ when: [String: Any]) -> String {
        let (hour, minute) = clock(when), at = "\((hour + 11) % 12 + 1):\(String(format: "%02d", minute)) \(hour < 12 ? "AM" : "PM")"
        switch when["kind"] as? String {
        case "once":
            guard let date = day(when["date"] as? String ?? "").flatMap({ Calendar(identifier: .gregorian).date(from: $0) }) else { return "Once, at \(at)" }
            let f = DateFormatter()
            (f.locale, f.calendar, f.dateFormat) = (Locale(identifier: "en_US_POSIX"), Calendar(identifier: .gregorian), "EEEE d MMMM")
            return "Once, on \(f.string(from: date)) at \(at)"
        case "month":
            let d = when["day"] as? Int ?? 1, end = (11...19).contains(d) ? "th" : [1: "st", 2: "nd", 3: "rd"][d % 10] ?? "th"
            return "Every month on the \(d)\(end) at \(at)"
        case "hours": let n = when["every"] as? Int ?? 1; return n > 1 ? "Every \(n) hours from \(at)" : "Every hour from \(at)"
        default:
            let days = when["days"] as? [Int] ?? [], names = days.compactMap { Routine.dayWords.indices.contains($0) ? Routine.dayWords[$0] + "s" : nil }
            let named = days.count == 7 ? "Every day" : days == [0, 1, 2, 3, 4] ? "Weekdays" : days == [5, 6] ? "Weekends" : names.count > 1 ? names.dropLast().joined(separator: ", ") + " and " + names.last! : names.first ?? "Never"
            return "\(named) at \(at)"
        }
    }
}

@MainActor
final class OwnRoutines {
    struct Problem: LocalizedError, Equatable { let errorDescription: String? }
    enum End: Equatable { case told(String, String), nothing, needsMac }
    typealias One = [String: Any]

    static let most = 30, claimed = 300.0, late = 25.0, mostGone = 300, room = 100_000
    private static let waits = [30.0, 120, 300, 900]
    private(set) var all: [One] = []
    private var gone: [String: Double] = [:]
    private(set) var running: Set<String> = []
    private var looking = false, resting = 0.0
    private var me = KeptChat.fresh(8)
    private var jobs: [String: Task<Void, Never>] = [:], later: [String: Double] = [:]
    private var said: [String: String] = [:]
    private var seen: [String: (String, ContinuousClock.Instant)] = [:]

    var logins: () -> CloudLogins? = { nil }
    var away: () -> Bool = { false }
    var does: (_ name: String, _ what: String, _ last: String) async throws -> End = { _, _, _ in .nothing }
    var changed: () -> Void = {}
    var prepare: () async -> Bool = { true }
    var could: () -> String = { "" }
    var stays: (@escaping @MainActor () -> Void) -> (() -> Void) = { _ in {} }
    var tidies: (_ id: String) -> Void = { _ in }
    var tells: (_ id: String, _ name: String, _ run: One) -> Void = { _, _, _ in }
    var now: () -> Double = { Date.now.timeIntervalSince1970 }
    private let keep: (Data?) -> Void

    private nonisolated static let file = URL.applicationSupportDirectory.appending(path: "routines.json")
    nonisolated static func read() -> Data? { try? Data(contentsOf: file) }
    nonisolated static func write(_ data: Data?) {
        guard let data else { try? FileManager.default.removeItem(at: file); return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: [.atomic, .completeFileProtection])
        var here = file, no = URLResourceValues()
        no.isExcludedFromBackup = true
        try? here.setResourceValues(no)
    }

    init(read: () -> Data? = OwnRoutines.read, write: @escaping (Data?) -> Void = { OwnRoutines.write($0) }) {
        keep = write
        if let doc = read().flatMap({ try? JSONSerialization.jsonObject(with: $0) }) as? One { take(doc); if let mine = doc["me"] as? String { me = mine }; for (id, text) in doc["could"] as? [String: String] ?? [:] { if let i = place(id) { all[i]["could"] = text } } }
    }

    func forget() {
        stop()
        for one in all { tidies(one["id"] as? String ?? "") }
        (all, gone, running) = ([], [:], [])
        keep(nil)
        changed()
    }

    func stop() { for one in jobs.values { one.cancel() } }

    private static func number(_ v: Any?, _ most: Double) -> Double { guard let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), abs(n.doubleValue) < 1e12 else { return 0 }; return min(max(n.doubleValue, 0), most) }
    private static func isID(_ text: String) -> Bool { text.wholeMatch(of: #/[0-9a-f]{12}/#) != nil }
    private static func cut(_ v: Any?, _ n: Int) -> String { { var s = String.UnicodeScalarView(); s.append(contentsOf: (v as? String ?? "").unicodeScalars.prefix(n)); return String(s) }() }

    static func clean(_ d: One) -> One? {
        let what = cut((d["what"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines), 2000).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !what.isEmpty, let when = d["when"] as? One, let at = when["at"] as? String, at.wholeMatch(of: #/([01]?[0-9]|2[0-3]):[0-5][0-9]/#) != nil else { return nil }
        var made: One = ["at": at.count == 4 ? "0" + at : at]
        switch when["kind"] as? String {
        case "days":
            let days = Set(when["days"] as? [Int] ?? []).filter { (0...6).contains($0) }.sorted()
            guard !days.isEmpty else { return nil }
            (made["kind"], made["days"]) = ("days", days)
        case "month": guard let n = when["day"] as? Int, (1...31).contains(n) else { return nil }; (made["kind"], made["day"]) = ("month", n)
        case "hours": guard let n = when["every"] as? Int, (1...12).contains(n) else { return nil }; (made["kind"], made["every"]) = ("hours", n)
        case "once": guard let date = when["date"] as? String, date.wholeMatch(of: #/20[0-9]{2}-[0-9]{2}-[0-9]{2}/#) != nil, Times.isReal(date) else { return nil }; (made["kind"], made["date"]) = ("once", date)
        default: return nil
        }
        let name = cut((d["name"] as? String ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " "), 60).trimmingCharacters(in: .whitespacesAndNewlines)
        return ["name": name.isEmpty ? what.split(whereSeparator: \.isWhitespace).prefix(5).joined(separator: " ") : name, "what": what, "when": made, "on": d["on"] as? Bool != false, "aloud": d["aloud"] as? Bool != false]
    }

    private static func run(_ v: Any, _ now: Double) -> One? {
        guard let d = v as? One, let how = d["how"] as? String, Routine.Run.How(rawValue: how) != nil, case let at = number(d["at"], 1e12), at > 0, at <= now + 86_400 else { return nil }
        return ["at": at, "how": how, "line": cut(d["line"], 600), "body": cut(d["body"], 8000), "cost": number(d["cost"], 1000), "seen": d["seen"] as? Bool == true]
    }

    private static func joined(_ mine: [One], _ theirs: [One]) -> [One] {
        func at(_ d: One) -> Double { d["at"] as? Double ?? 0 }
        var out = mine
        for one in theirs {
            if let i = out.firstIndex(where: { abs(at($0) - at(one)) < 1 }) {
                out[i]["seen"] = out[i]["seen"] as? Bool != false || one["seen"] as? Bool == true
                if (out[i]["body"] as? String ?? "").isEmpty { out[i]["body"] = one["body"] }
            } else { out.append(one) }
        }
        return Array(out.sorted { at($0) > at($1) }.prefix(20))
    }

    private static func time(_ r: One, _ key: String) -> Double { r[key] as? Double ?? (r[key] as? NSNumber)?.doubleValue ?? 0 }
    private static func next(_ r: One) -> Double? { r["on"] as? Bool == true ? Times.next(r["when"] as? One ?? [:], after: max(time(r, "changed"), time(r, "ran"))) : nil }

    @discardableResult func take(_ doc: One) -> One {
        let now = now()
        for i in all.indices { (all[i]["changed"], all[i]["ran"]) = (min(Self.time(all[i], "changed"), now), min(Self.time(all[i], "ran"), now)) }
        for (id, v) in doc["gone"] as? One ?? [:] where Self.isID(id) { let at = Self.number(v, now); if at > gone[id] ?? 0 { gone[id] = at } }
        gone = Dictionary(uniqueKeysWithValues: gone.filter { now - $0.value < 90 * 86_400 }.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(Self.mostGone).map { ($0.key, $0.value) })
        for v in (doc["routines"] as? [Any] ?? []).prefix(Self.most * 2) {
            guard let d = v as? One, let id = d["id"] as? String, Self.isID(id), let new = Self.clean(d) else { continue }
            let changed = Self.number(d["changed"], now), ran = Self.number(d["ran"], now)
            var i = all.firstIndex { $0["id"] as? String == id }
            if i == nil {
                guard all.count < Self.most, gone[id] ?? -1 < changed else { continue }
                all.append(["id": id, "changed": -1.0, "ran": 0.0, "runs": [One]()])
                i = all.count - 1
            }
            var r = all[i!]
            if changed > Self.time(r, "changed") {
                r.merge(new) { $1 }
                r["changed"] = changed
                for key in ["claim", "mac", "why", "could", "tried"] { r[key] = nil }
                later[id] = nil
                let why = Self.cut(d["why"], 200)
                if !why.isEmpty { r["why"] = why }
            }
            if ran > Self.time(r, "ran") { (r["ran"], r["tried"]) = (ran, nil); later[id] = nil }
            let mine = (r["claim"] as? One)?["by"] as? String == me && Self.time(r["claim"] as? One ?? [:], "due") > max(ran, Self.time(r, "ran"))
            if let c = d["claim"] as? One, c["by"] as? String != me, case let due = Self.number(c["due"], now), due > ran, due > Self.time(r, "ran"), !mine || isTaken(["id": id, "claim": c], due) {
                r["claim"] = ["due": due, "by": Self.cut(c["by"], 40), "until": Self.number(c["until"], now + Self.claimed), "tries": Self.number(c["tries"], 9).rounded(.down)] as One
            } else if !mine, changed >= Self.time(r, "changed") || Self.time(r["claim"] as? One ?? [:], "due") <= Self.time(r, "ran") { r["claim"] = nil }
            if r["mac"] == nil, case let at = Self.number(d["mac"], now), at > 0, at == Self.time(r, "changed") { r["mac"] = at }
            r["runs"] = Self.joined(r["runs"] as? [One] ?? [], (d["runs"] as? [Any] ?? []).prefix(20).compactMap { Self.run($0, now) })
            if Self.next(r) == nil { r["on"] = false }
            all[i!] = r
        }
        all.removeAll { gone[$0["id"] as? String ?? ""] ?? -1 >= Self.time($0, "changed") }
        return doc2()
    }

    private static func light(_ doc: One) -> NSDictionary {
        var d = doc
        d["routines"] = (doc["routines"] as? [One])?.map { r in r.merging(["runs": (r["runs"] as? [One] ?? []).map { $0.merging(["body": ""]) { $1 } }]) { $1 } } ?? doc["routines"]
        return d as NSDictionary
    }

    private static func size(_ text: String) -> Int { text.utf8.count + text.unicodeScalars.reduce(0) { $0 + ("\"\\/\n\r\t".unicodeScalars.contains($1) ? 1 : $1.value < 32 ? 5 : 0) } }
    private static func weight(_ r: One) -> Int { size(r["what"] as? String ?? "") + (r["runs"] as? [One] ?? []).reduce(0) { $0 + size($1["line"] as? String ?? "") + size($1["body"] as? String ?? "") } }

    private func doc2() -> One {
        func one(_ r: One, _ runs: Int, _ body: Int) -> One {
            var d: One = [:]
            for key in ["id", "name", "what", "when", "on", "aloud", "changed", "ran", "why", "claim", "mac"] { if let v = r[key] { d[key] = v } }
            d["runs"] = (r["runs"] as? [One] ?? []).prefix(runs).enumerated().map { i, x -> One in x.merging(["line": Self.cut(x["line"], i == 0 ? 600 : 200), "body": i == 0 ? Self.cut(x["body"], body) : ""]) { $1 } }
            return d
        }
        var made: [One] = []
        for (runs, body) in [(5, 3000), (5, 800), (1, 0)] {
            made = all.map { one($0, runs, body) }.sorted { ($0["id"] as? String ?? "") < ($1["id"] as? String ?? "") }
            if made.reduce(0, { $0 + Self.weight($1) }) < Self.room { break }
        }
        var room = Self.room
        made = made.filter { let n = Self.weight($0); if n <= room { room -= n; return true }; return false }
        return ["v": 1, "routines": made, "gone": gone]
    }

    private func save() {
        let could = all.reduce(into: [String: String]()) { if let id = $1["id"] as? String, let text = $1["could"] as? String { $0[id] = text } }
        keep(try? JSONSerialization.data(withJSONObject: ["v": 1, "routines": all, "gone": gone, "me": me, "could": could]))
        changed()
    }

    func sync() async throws {
        guard let logins = logins() else { throw Problem(errorDescription: "Turn on Accounts for this iPhone in Eevee’s Settings on your Mac.") }
        do {
            try await logins.meet("routines") {
                guard self.logins() === logins else { return $0 }
                let new = self.take($0)
                return Self.light(new).isEqual(to: Self.light($0) as? [AnyHashable: Any] ?? [:]) ? $0 : new
            }
        } catch CloudLogins.Away.gone { throw Problem(errorDescription: "Open Eevee on your Mac once, so that routines come to this iPhone.") }
        guard self.logins() === logins else { throw CancellationError() }
        save()
    }

    var shown: [One] {
        all.map { r in
            var d = r
            let id = r["id"] as? String ?? "", when = r["when"] as? One ?? [:]
            (d["said"], d["next"], d["running"]) = (Times.said(when), needsMac(r) ? nil : Self.next(r), running.contains(id))
            if needsMac(r), (r["why"] as? String ?? "").isEmpty { d["why"] = "It needs something only your Mac can do, so it runs there." }
            return d
        }
    }

    func needsMac(_ r: One) -> Bool { r["mac"] != nil && Self.time(r, "mac") == Self.time(r, "changed") && (r["could"] as? String).map { could().isEmpty || $0 == could() } ?? true }
    private func place(_ id: String) -> Int? { all.firstIndex { $0["id"] as? String == id } }

    func put(_ d: One) throws {
        guard var new = Self.clean(d) else { throw Problem(errorDescription: "Say what it should do, and when.") }
        let id = d["id"] as? String ?? "", now = now(), i = place(id)
        guard i != nil || all.count < Self.most else { throw Problem(errorDescription: "There can be \(Self.most) routines at most. Remove one first.") }
        if let i, new["on"] as? Bool == false, let old = all[i]["when"] as? One, old["kind"] as? String == "once", !((all[i]["runs"] as? [One] ?? []).isEmpty), !NSDictionary(dictionary: old).isEqual(to: new["when"] as? One ?? [:]) { new["on"] = true }
        if new["on"] as? Bool == true, Times.next(new["when"] as? One ?? [:], after: now) == nil { throw Problem(errorDescription: "That time has passed. Choose a later one.") }
        new["changed"] = now
        if let i { all[i].merge(new) { $1 }; for key in ["claim", "mac", "why", "could", "tried"] { all[i][key] = nil }; later[id] = nil } else {
            all.append(new.merging(["id": Self.isID(id) && gone[id] == nil ? id : (0..<12).map { _ in String("0123456789abcdef".randomElement()!) }.joined(), "ran": 0.0, "runs": [One]()]) { $1 })
        }
        save()
    }

    func turn(_ id: String, _ on: Bool) throws { if let i = place(id) { try put(all[i].merging(["on": on]) { $1 }) } }
    func remove(_ id: String) { all.removeAll { $0["id"] as? String == id }; gone[id] = now(); jobs[id]?.cancel(); tidies(id); save() }
    func saw(_ id: String) {
        guard let i = place(id) else { return }
        all[i]["runs"] = (all[i]["runs"] as? [One] ?? []).map { $0.merging(["seen": true]) { $1 } }
        save()
    }

    private func isTaken(_ r: One, _ due: Double) -> Bool {
        guard let c = r["claim"] as? One, c["by"] as? String != me, abs(Self.time(c, "due") - due) < 1, Self.time(c, "until") > now() else { return false }
        let id = r["id"] as? String ?? "", mark = "\(Self.time(c, "until"))"
        if seen[id]?.0 != mark { seen[id] = (mark, .now) }
        return ContinuousClock.now - seen[id]!.1 < .seconds(Self.claimed)
    }

    private func due(_ r: One) -> Double? {
        let id = r["id"] as? String ?? "", now = now()
        guard !running.contains(id), !needsMac(r), later[id] ?? 0 <= now, let first = Self.next(r), first + Self.late <= now else { return nil }
        let at = Times.latest(r["when"] as? One ?? [:], first, now - Self.late)
        return isTaken(r, at) ? nil : at
    }

    private func tried(_ r: One, _ at: Double) -> Double { (r["tried"] as? [Double]).map { $0.count == 2 && abs($0[0] - at) < 1 ? $0[1] : 0 } ?? 0 }

    private func isMine(_ id: String) -> Bool { place(id).map { (all[$0]["claim"] as? One)?["by"] as? String == me } ?? false }

    func look() async {
        guard !looking, away(), resting <= now(), logins() != nil, all.contains(where: { due($0) != nil }) else { return }
        looking = true
        defer { looking = false }
        guard (try? await sync()) != nil, all.contains(where: { due($0) != nil }) else { return }
        for id in all.compactMap({ $0["id"] as? String }) {
            guard let i = place(id), let at = due(all[i]), now() - at > Times.grace(all[i]["when"] as? One ?? [:]) else { continue }
            finish(id, at, "missed", "Your Mac was asleep, and Eevee wasn’t opened here.", "")
            tidies(id)
        }
        guard all.contains(where: { due($0) != nil }) else { _ = try? await sync(); return }
        guard await prepare() else { resting = now() + 300; return }
        for id in all.compactMap({ $0["id"] as? String }) {
            guard !Task.isCancelled else { return }
            guard away(), let i = place(id), let at = due(all[i]) else { continue }
            all[i]["claim"] = ["due": at, "by": me, "until": now() + Self.claimed, "tries": tried(all[i], at) + 1] as One
            guard (try? await sync()) != nil, isMine(id), !running.contains(id) else {
                if isMine(id), !running.contains(id), let j = place(id) { all[j]["claim"] = nil }
                continue
            }
            await begin(id, at)
        }
        _ = try? await sync()
    }

    func run(_ id: String) async -> String? {
        guard place(id) != nil, !running.contains(id) else { return nil }
        guard await prepare() else { return "Eevee can’t get to your keys just now. Try again in a moment." }
        guard !running.contains(id) else { return nil }
        said[id] = nil
        await begin(id, nil)
        return said.removeValue(forKey: id)
    }

    private func begin(_ id: String, _ at: Double?) async {
        guard let i = place(id) else { return }
        let r = all[i]
        running.insert(id)
        changed()
        let job = Task {
            await work(r, id, at)
            if !Task.isCancelled { _ = try? await sync() }
        }
        jobs[id] = job
        let done = stays { job.cancel() }, limit = Task { do { try await Task.sleep(for: .seconds(Self.claimed - 15)); later[id] = -1; job.cancel() } catch {} }
        await job.value
        limit.cancel()
        done()
        jobs[id] = nil
        if later[id] == -1 { later[id] = nil }
    }

    private func work(_ r: One, _ id: String, _ at: Double?) async {
        let name = r["name"] as? String ?? "", last = (r["runs"] as? [One] ?? []).first { $0["how"] as? String == "done" }
        defer { running.remove(id); changed() }
        do {
            let end = try await does(name, r["what"] as? String ?? "", last.map { "\(Date(timeIntervalSince1970: Self.time($0, "at")).formatted(date: .complete, time: .shortened)): \(Self.cut($0["line"], 600))" } ?? "")
            switch end {
            case .told(let line, let body): finish(id, at, "done", line, body)
            case .nothing: finish(id, at, "quiet", "Nothing new.", ""); tidies(id)
            case .needsMac:
                guard let i = place(id) else { return }
                (all[i]["mac"], all[i]["could"], all[i]["claim"]) = (all[i]["changed"], could(), nil)
                said[id] = "It needs something only your Mac can do, so it runs there."
                tidies(id)
                save()
            }
        } catch {
            if later[id] == -1 { finish(id, at, "failed", "It took too long, so it was stopped.", ""); return }
            let status = (error as? Thinker.Problem)?.status
            guard at != nil, let i = place(id) else {
                if Task.isCancelled { if place(id) != nil { save() }; return }
                finish(id, at, "failed", (error as? LocalizedError)?.errorDescription ?? "Something went wrong.", "")
                return
            }
            if Task.isCancelled || error is CancellationError { save(); return }
            let tried = Int(tried(all[i], at ?? 0))
            if let status, ![400, 401, 402, 403, 404].contains(status), tried < Self.waits.count {
                (all[i]["claim"], all[i]["tried"], later[id]) = (nil, [at ?? 0, Double(tried + 1)], now() + Self.waits[tried])
                save()
                return
            }
            finish(id, at, "failed", (error as? LocalizedError)?.errorDescription ?? "Something went wrong.", "")
        }
    }

    private func finish(_ id: String, _ at: Double?, _ how: String, _ line: String, _ body: String) {
        guard let i = place(id) else { return }
        let one: One = ["at": (now() * 1000).rounded() / 1000, "how": how, "line": Self.cut(line, 600), "body": Self.cut(body, 8000), "cost": 0.0, "seen": how == "quiet" || how == "missed"]
        all[i]["runs"] = Self.joined([one], all[i]["runs"] as? [One] ?? [])
        if let at { all[i]["ran"] = max(at, Self.time(all[i], "ran")); (all[i]["claim"], all[i]["tried"], later[id]) = (nil, nil, nil); if Self.next(all[i]) == nil { all[i]["on"] = false } }
        save()
        if how == "done" || how == "failed" { tells(id, all[i]["name"] as? String ?? "", one) }
    }
}

enum Reminders {
    static let mark = "routine-"

    static func plan(_ all: [[String: Any]], now: Double = Date.now.timeIntervalSince1970) -> [(id: String, name: String, at: DateComponents, again: Bool)] {
        var out: [(id: String, name: String, at: DateComponents, again: Bool)] = []
        for r in all where r["on"] as? Bool == true {
            guard let id = r["id"] as? String, let when = r["when"] as? [String: Any], let kind = when["kind"] as? String, kind != "hours" else { continue }
            let p = (when["at"] as? String ?? "08:00").split(separator: ":").compactMap { Int($0) }, name = r["name"] as? String ?? ""
            guard p.count == 2 else { continue }
            if kind == "days" {
                let days = when["days"] as? [Int] ?? []
                for d in days.count == 7 ? [nil] : days.map(Optional.some) { out.append((id, name, DateComponents(hour: p[0], minute: p[1], weekday: d.map { ($0 + 1) % 7 + 1 }), true)) }
            } else if let next = Times.next(when, after: now) {
                out.append((id, name, Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: Date(timeIntervalSince1970: next)), false))
            }
        }
        return Array(out.prefix(60))
    }

    @MainActor private static var setting: Task<Void, Never>?

    @MainActor static func set(_ all: [[String: Any]], on: Bool) {
        let before = setting, plan = on ? plan(all) : []
        setting = Task {
            await before?.value
            let center = UNUserNotificationCenter.current()
            guard await center.notificationSettings().authorizationStatus == .authorized else { return }
            center.removePendingNotificationRequests(withIdentifiers: await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(mark) })
            for (i, one) in plan.enumerated() {
                let note = UNMutableNotificationContent()
                (note.title, note.body, note.sound, note.threadIdentifier, note.userInfo) = (one.name, "It’s time. Open Eevee to see it.", .default, mark + one.id, ["routine": one.id])
                try? await center.add(.init(identifier: "\(mark)\(one.id)-\(i)", content: note, trigger: UNCalendarNotificationTrigger(dateMatching: one.at, repeats: one.again)))
            }
        }
    }

    static func allowed() async -> Bool { (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) == true }

    static func clear(_ id: String) async {
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: await center.deliveredNotifications().map(\.request.identifier).filter { $0.hasPrefix(mark + id) })
    }
}
