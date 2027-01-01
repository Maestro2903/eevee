import AppKit
import EventKit
import UserNotifications

struct Plan: Identifiable, Equatable {
    enum Kind { case event, reminder }

    static func once(_ all: [Plan]) -> [Plan] {
        var seen: Set<String> = []
        return all.filter { one in
            let when = one.start.map { one.allDay ? Calendar.current.startOfDay(for: $0) : $0 }
            return seen.insert("\(one.title.lowercased().filter { $0.isLetter || $0.isNumber }) \(one.allDay) \(when?.timeIntervalSince1970 ?? 0)").inserted
        }
    }

    let id: String
    let kind: Kind
    var title: String
    var start: Date?
    var end: Date?
    var allDay = false
    var place = ""
    var google = false
    var guests: [String] = []
    var calendar = ""
    var canChange = true
    var repeats = false

    var handle: String { google ? "google:\(id)" : "mac:\(id)@\(Int(start?.timeIntervalSince1970 ?? 0))" }

    var spoken: [String: String] {
        var d = ["title": title, "kind": kind == .event ? "event" : "reminder"]
        if let start { d["when"] = allDay ? start.formatted(date: .complete, time: .omitted) + ", all day" : start.formatted(date: .complete, time: .shortened) }
        if let end, !allDay { d["until"] = end.formatted(date: .omitted, time: .shortened) }
        if !place.isEmpty { d["place"] = place }
        if kind == .event {
            if google || !calendar.isEmpty { d["calendar"] = google ? "Google" : calendar }
            if canChange { d["id"] = handle } else { d["cannot_be_changed"] = "true" }
            if repeats { d["repeats"] = "true" }
        }
        if !guests.isEmpty { d["guests"] = guests.joined(separator: ", ") }
        return d
    }
}

struct PlanEdit: Equatable {
    var title: String, start: Date, end: Date, allDay: Bool, place: String, guests: [String]

    init(_ p: Plan) {
        let start = p.start ?? .now
        (title, self.start, end, allDay, place, guests) = (p.title, start, p.end ?? start.addingTimeInterval(3600), p.allDay, p.place, p.guests)
    }

    var days: Int { max(1, Int((end.timeIntervalSince(start) / 86_400).rounded(.up))) }

    init(_ p: Plan, fields: [String: String]) throws {
        self.init(p)
        title = (fields["title"] ?? title).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw Planner.Problem("An event needs a name.") }
        let when = (fields["start"] ?? "").replacingOccurrences(of: " ", with: "T")
        guard let start = Planner.date(when) else { throw Planner.Problem("That isn’t a date and time.") }
        let length = days, before = allDay ? 3600 : end.timeIntervalSince(self.start)
        (self.start, allDay) = (start, when.count <= 10)
        end = allDay ? Calendar.current.date(byAdding: .day, value: p.allDay ? length : 1, to: start) ?? start
            : start.addingTimeInterval(fields["minutes"].flatMap { Double($0.trimmingCharacters(in: .whitespaces)) }.map { max(1, $0) * 60 } ?? before)
        place = fields["where"] ?? place
        if let list = fields["guests"] { guests = list.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty } }
    }
}

extension Plan {
    var fields: [String: String] {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = allDay ? "yyyy-MM-dd" : "yyyy-MM-dd HH:mm"
        return ["title": title, "start": start.map(f.string) ?? "", "minutes": allDay ? "" : end.flatMap { e in start.map { String(max(1, Int(e.timeIntervalSince($0) / 60))) } } ?? "60", "where": place, "guests": guests.joined(separator: ", ")]
    }

    var line: String { [title, spoken["when"], calendar.isEmpty ? nil : calendar].compactMap { $0 }.joined(separator: ", ") }

    init?(google d: [String: Any]) {
        guard let id = d["id"] as? String, let from = d["start"] as? String else { return nil }
        let whole = d["all_day"] as? Bool ?? false
        func time(_ text: String?) -> Date? { text.flatMap { whole ? Planner.date($0) : ISO8601DateFormatter().date(from: $0) } }
        guard let start = time(from) else { return nil }
        self.init(id: id, kind: .event, title: d["title"] as? String ?? "Untitled", start: start, end: time(d["end"] as? String), allDay: whole, place: d["where"] as? String ?? "", google: true, guests: d["guests"] as? [String] ?? [], calendar: "Google",
                  canChange: d["can_change"] as? Bool ?? true, repeats: d["repeats"] as? Bool ?? false)
    }
}

@MainActor
final class Planner {
    struct Problem: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    private let store = EKEventStore()
    static var allowed: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }
    static var undecided: Bool { EKEventStore.authorizationStatus(for: .event) == .notDetermined }

    private func allow(_ kind: Plan.Kind) async throws {
        let ok = kind == .event ? try? await store.requestFullAccessToEvents() : try? await store.requestFullAccessToReminders()
        guard ok == true else {
            let name = kind == .event ? "Calendars" : "Reminders"
            throw Problem("Eevee isn't allowed to use \(name). Turn it on in System Settings, Privacy & Security, \(name).")
        }
    }

    nonisolated static func date(_ text: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.isLenient = false
        f.dateFormat = text.count > 10 ? "yyyy-MM-dd'T'HH:mm" : "yyyy-MM-dd"
        return f.date(from: String(text.prefix(16)))
    }

    nonisolated static func joined(_ mac: [Plan], _ google: [Plan]) -> [Plan] {
        struct Same: Hashable { let title: String, start: Date?, whole: Bool }
        var order: [Same] = [], groups: [Same: [Plan]] = [:], rest: [Plan] = []
        for p in mac + google {
            guard p.kind == .event else { rest.append(p); continue }
            let key = Same(title: p.title.lowercased(), start: p.start, whole: p.allDay)
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(p)
        }
        return order.flatMap { key -> [Plan] in
            let all = groups[key]!, mine = all.filter(\.canChange), online = mine.filter(\.google)
            return !online.isEmpty ? online : !mine.isEmpty ? mine : Array(all.prefix(1))
        } + rest
    }

    nonisolated static func only(_ plans: [Plan], from: Date, to: Date) -> [Plan] {
        plans.filter { p in
            guard let start = p.start, start < to else { return false }
            return start >= from || p.kind == .event && (p.end ?? start) > from
        }
        .sorted { a, b in a.allDay != b.allDay ? b.allDay : (a.start ?? from) < (b.start ?? from) }
    }

    func plans(from first: Date, days: Int) async throws -> [Plan] {
        try await allow(.event)
        let from = Calendar.current.startOfDay(for: first)
        guard let to = Calendar.current.date(byAdding: .day, value: days, to: from) else { return [] }
        let events = store.events(matching: store.predicateForEvents(withStart: from, end: to, calendars: nil)).filter { e in
            e.status != .canceled && e.attendees?.contains { $0.isCurrentUser && $0.participantStatus == .declined } != true
        }.map {
            Plan(id: $0.eventIdentifier ?? UUID().uuidString, kind: .event, title: $0.title ?? "Untitled", start: $0.startDate, end: $0.endDate,
                 allDay: $0.isAllDay, place: $0.location ?? "", calendar: $0.calendar?.title ?? "",
                 canChange: $0.calendar?.allowsContentModifications == true && $0.organizer?.isCurrentUser != false, repeats: $0.hasRecurrenceRules)
        }
        guard (try? await allow(.reminder)) != nil else { return Self.only(events, from: from, to: to) }
        let due = store.predicateForIncompleteReminders(withDueDateStarting: from.addingTimeInterval(-1), ending: to, calendars: nil)
        let reminders: [Plan] = await withCheckedContinuation { done in
            store.fetchReminders(matching: due) { found in
                done.resume(returning: (found ?? []).map {
                    Plan(id: $0.calendarItemIdentifier, kind: .reminder, title: $0.title ?? "Untitled",
                         start: $0.dueDateComponents.flatMap { Calendar.current.date(from: $0) }, allDay: $0.dueDateComponents?.hour == nil)
                })
            }
        }
        return Self.only(events + reminders, from: from, to: to)
    }

    func addEvent(_ title: String, start: Date, minutes: Int, place: String) async throws -> Plan {
        try await allow(.event)
        guard let calendar = store.defaultCalendarForNewEvents else { throw Problem("There is no calendar to add to. Add one in the Calendar app.") }
        let e = EKEvent(eventStore: store)
        e.calendar = calendar
        e.title = title
        e.startDate = start
        e.endDate = start.addingTimeInterval(Double(max(1, minutes)) * 60)
        if !place.isEmpty { e.location = place }
        try store.save(e, span: .thisEvent)
        return Plan(id: e.eventIdentifier, kind: .event, title: title, start: e.startDate, end: e.endDate, place: place)
    }

    func addReminder(_ title: String, due: Date?) async throws -> Plan {
        try await allow(.reminder)
        guard let list = store.defaultCalendarForNewReminders() else { throw Problem("There is no reminders list to add to. Add one in the Reminders app.") }
        let r = EKReminder(eventStore: store)
        r.calendar = list
        r.title = title
        if let due {
            r.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: due)
            r.addAlarm(EKAlarm(absoluteDate: due))
        }
        try store.save(r, commit: true)
        return Plan(id: r.calendarItemIdentifier, kind: .reminder, title: title, start: due)
    }

    private func find(_ plan: Plan) -> EKEvent? {
        guard let start = plan.start else { return store.event(withIdentifier: plan.id) }
        let near = store.predicateForEvents(withStart: start.addingTimeInterval(-60), end: start.addingTimeInterval(86_400), calendars: nil)
        return store.events(matching: near).first { $0.eventIdentifier == plan.id && $0.startDate == start } ?? (plan.repeats ? nil : store.event(withIdentifier: plan.id))
    }

    func change(_ plan: Plan, _ edit: PlanEdit) throws {
        guard edit.guests == plan.guests else { throw Problem("Inviting people needs Google Calendar.") }
        guard let e = find(plan) else { throw Problem("That event isn’t there any more.") }
        (e.title, e.isAllDay, e.startDate, e.location) = (edit.title, edit.allDay, edit.start, edit.place.isEmpty ? nil : edit.place)
        e.endDate = edit.allDay ? Calendar.current.date(byAdding: .day, value: edit.days - 1, to: edit.start) ?? edit.start : edit.end
        try store.save(e, span: .thisEvent)
    }

    func remove(_ plan: Plan) throws {
        switch plan.kind {
        case .event: if let e = find(plan) { try store.remove(e, span: .thisEvent) }
        case .reminder: if let r = store.calendarItem(withIdentifier: plan.id) as? EKReminder { try store.remove(r, commit: true) }
        }
    }
}

struct Countdown: Identifiable, Equatable, Codable {
    var id = "timer-" + UUID().uuidString
    let label: String
    let end: Date
    var ringing = false
    var total: Double?

    var title: String { label.isEmpty ? "Timer" : label }
}

@MainActor
final class Timers {
    private(set) var all: [Countdown] = [] {
        didSet { if !demo { UserDefaults.own.set(try? JSONEncoder().encode(all.filter { !$0.ringing }), forKey: "timers") } }
    }
    private let demo = ProcessInfo.processInfo.environment["EEVEE_DEMO"] == "1"
    var onRing: ((Countdown) -> Void)?
    private var waiting: [String: Task<Void, Never>] = [:]
    private var center: UNUserNotificationCenter? { demo || Bundle.main.bundleIdentifier == nil ? nil : .current() }

    func restore() {
        guard !demo, let data = UserDefaults.own.data(forKey: "timers"),
              let saved = try? JSONDecoder().decode([Countdown].self, from: data) else { return }
        all = saved.filter { $0.end > .now }
        all.forEach(wait)
    }

    func start(seconds: Int, label: String) -> Countdown {
        let t = Countdown(label: label, end: .now.addingTimeInterval(Double(seconds)), total: Double(seconds))
        all.append(t)
        wait(t)
        Task {
            guard let center, (try? await center.requestAuthorization(options: [.alert, .sound])) == true,
                  all.contains(where: { $0.id == t.id }), t.end.timeIntervalSinceNow > 0 else { return }
            let note = UNMutableNotificationContent()
            note.title = t.title
            note.body = "Time’s up"
            note.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: t.end.timeIntervalSinceNow + 2, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: t.id, content: note, trigger: trigger))
        }
        return t
    }

    func cancel(_ id: String) {
        waiting.removeValue(forKey: id)?.cancel()
        all.removeAll { $0.id == id }
        center?.removePendingNotificationRequests(withIdentifiers: [id])
    }

    private func wait(_ t: Countdown) {
        waiting[t.id] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, t.end.timeIntervalSinceNow)), clock: .continuous)
            guard let self, !Task.isCancelled, let i = self.all.firstIndex(where: { $0.id == t.id }) else { return }
            self.center?.removePendingNotificationRequests(withIdentifiers: [t.id])
            self.all[i].ringing = true
            self.onRing?(self.all[i])
            for _ in 0..<24 where !Task.isCancelled {
                NSSound(named: "Glass")?.play()
                try? await Task.sleep(for: .seconds(2.5))
            }
        }
    }
}
