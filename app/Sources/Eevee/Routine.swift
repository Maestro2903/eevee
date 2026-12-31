import Foundation

struct Routine: Identifiable, Equatable {
    struct Run: Equatable, Identifiable {
        enum How: String { case done, quiet, failed, missed }
        let at: Date, how: How, line: String, body: String, cost: Double, seen: Bool
        var id: Date { at }
    }

    enum Kind: String, CaseIterable { case daily, weekdays, weekends, chosen, month, hours, once
        var name: String { switch self { case .daily: "Every day"; case .weekdays: "Weekdays"; case .weekends: "Weekends"; case .chosen: "Chosen days"; case .month: "Every month"; case .hours: "Through the day"; case .once: "Once" } }
    }

    var id = ""
    var name = ""
    var what = ""
    var kind = Kind.daily
    var days: Set<Int> = [0]
    var every = 3
    var date = 1
    var day = Date.now
    var time = Routine.clock(8, 0)
    var on = true
    var aloud = true
    var said = ""
    var next: Date?
    var running = false
    var runs: [Run] = []
    var why = ""

    static func clock(_ hour: Int, _ minute: Int) -> Date { Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: .now) ?? .now }

    init(name: String = "", what: String = "", kind: Kind = .daily, days: Set<Int> = [0], at hour: Int = 8, _ minute: Int = 0) {
        (self.name, self.what, self.kind, self.days, time) = (name, what, kind, days, Self.clock(hour, minute))
    }

    init?(_ d: [String: Any]) {
        why = d["why"] as? String ?? ""
        guard let name = d["name"] as? String, let when = d["when"] as? [String: Any] else { return nil }
        (id, self.name, what, said) = (d["id"] as? String ?? "", name, d["what"] as? String ?? "", d["said"] as? String ?? "")
        (on, aloud, running) = (d["on"] as? Bool ?? true, d["aloud"] as? Bool ?? true, d["running"] as? Bool ?? false)
        next = (d["next"] as? Double).map(Date.init(timeIntervalSince1970:))
        let at = (when["at"] as? String ?? "").split(separator: ":").compactMap { Int($0) }
        if at.count == 2 { time = Self.clock(at[0], at[1]) }
        switch when["kind"] as? String {
        case "hours": (kind, every) = (.hours, when["every"] as? Int ?? 3)
        case "month": (kind, date) = (.month, when["day"] as? Int ?? 1)
        case "once": (kind, day) = (.once, (when["date"] as? String).flatMap(Self.date) ?? .now)
        default:
            days = Set(when["days"] as? [Int] ?? [])
            kind = days.count == 7 ? .daily : days == [0, 1, 2, 3, 4] ? .weekdays : days == [5, 6] ? .weekends : .chosen
        }
        runs = (d["runs"] as? [[String: Any]] ?? []).compactMap { r in
            guard let at = r["at"] as? Double, let how = (r["how"] as? String).flatMap(Run.How.init) else { return nil }
            return Run(at: Date(timeIntervalSince1970: at), how: how, line: r["line"] as? String ?? "", body: r["body"] as? String ?? "", cost: r["cost"] as? Double ?? 0, seen: r["seen"] as? Bool ?? true)
        }
    }

    private static var calendar: DateFormatter { let f = DateFormatter(); (f.locale, f.dateFormat) = (Locale(identifier: "en_US_POSIX"), "yyyy-MM-dd"); return f }
    private static func date(_ text: String) -> Date? { calendar.date(from: text) }

    func same(as other: Routine) -> Bool {
        let a = sent, b = other.sent
        func words(_ d: [String: Any]) -> String { (d["what"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        return words(a) == words(b) && NSDictionary(dictionary: a["when"] as? [String: Any] ?? [:]).isEqual(to: b["when"] as? [String: Any] ?? [:]) && aloud == other.aloud
    }

    var sent: [String: Any] {
        let c = Calendar.current.dateComponents([.hour, .minute], from: time), at = String(format: "%02d:%02d", c.hour ?? 8, c.minute ?? 0)
        let when: [String: Any] = switch kind {
        case .daily: ["kind": "days", "days": Array(0...6), "at": at]
        case .weekdays: ["kind": "days", "days": Array(0...4), "at": at]
        case .weekends: ["kind": "days", "days": [5, 6], "at": at]
        case .chosen: ["kind": "days", "days": days.sorted(), "at": at]
        case .month: ["kind": "month", "day": date, "at": at]
        case .hours: ["kind": "hours", "every": every, "at": at]
        case .once: ["kind": "once", "date": Self.calendar.string(from: day), "at": at]
        }
        return ["id": id, "name": name.trimmingCharacters(in: .whitespacesAndNewlines), "what": what.trimmingCharacters(in: .whitespacesAndNewlines), "when": when, "on": on, "aloud": aloud]
    }

    var ready: Bool { !what.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (kind != .chosen || !days.isEmpty) }

    var unread: Bool { runs.contains { !$0.seen } }
    var finished: Bool { kind == .once && !on && !runs.isEmpty }
    static func spent(_ cost: Double) -> String { cost <= 0 ? "" : cost < 0.001 ? "Less than 0.1¢" : cost < 1 ? String(format: "%.1f¢", cost * 100) : String(format: "$%.2f", cost) }
    static let wish = "Every Friday at 5, sum up my week"

    static func grouped(_ all: [Routine]) -> [(name: String, items: [Routine])] {
        [("", all.filter(\.on)), ("Paused", all.filter { !$0.on && !$0.finished }), ("Finished", all.filter(\.finished))].filter { !$0.1.isEmpty }
    }

    func coming(from now: Date = .now) -> String {
        guard on, let next else { return finished ? "Finished" : "Paused" }
        let time = next.formatted(date: .omitted, time: .shortened), calendar = Calendar.current
        if calendar.isDate(next, inSameDayAs: now) { return "Next today at \(time)" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(next, inSameDayAs: tomorrow) { return "Next tomorrow at \(time)" }
        return "Next \(next.formatted(.dateTime.weekday(.wide).day().month())) at \(time)"
    }

    static func ago(_ date: Date) -> String {
        Calendar.current.isDateInToday(date) ? date.formatted(date: .omitted, time: .shortened) : date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())
    }

    static let dayNames = ["M", "T", "W", "T", "F", "S", "S"], dayWords = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]

    struct Example: Identifiable { let icon: String, routine: Routine; var id: String { routine.name } }
    static let examples = [
        Example(icon: "sunrise", routine: Routine(name: "Morning briefing", what: "Tell me what’s on my calendar today, who has emailed me since yesterday evening and needs an answer, and today’s weather where I live.", kind: .daily, at: 8)),
        Example(icon: "mail", routine: Routine(name: "Evening email", what: "Look at the email that came today. Tell me who is waiting for an answer from me and what they want, in one line each. Leave out newsletters and offers.", kind: .weekdays, at: 18)),
        Example(icon: "chat", routine: Routine(name: "Unanswered messages", what: "Look at my WhatsApp chats and tell me who I haven’t answered today. Speak up only if there’s someone.", kind: .daily, at: 21)),
        Example(icon: "globe", routine: Routine(name: "News on a topic", what: "Search the web for this week’s most important news about artificial intelligence. Give me the three things that matter, with a link for each.", kind: .chosen, days: [4], at: 17)),
        Example(icon: "calendar_ltr", routine: Routine(name: "Week ahead", what: "Look at my calendar for the coming week. Tell me the busiest day, anything that overlaps, and what I should prepare.", kind: .chosen, days: [6], at: 19)),
        Example(icon: "music_note_2", routine: Routine(name: "Music to start work", what: "Play calm instrumental music, and set the volume to 35.", kind: .weekdays, at: 9, 30)),
    ]
}
