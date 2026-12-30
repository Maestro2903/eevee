import AppKit
import EventKit
import UserNotifications

struct Plan: Identifiable, Equatable {
    enum Kind { case event, reminder }
    let id: String
    let kind: Kind
    let title: String
    var start: Date?
    var end: Date?
    var allDay = false
    var place = ""

    var spoken: [String: String] {
        var d = ["title": title, "kind": kind == .event ? "event" : "reminder"]
        if let start { d["when"] = allDay ? start.formatted(date: .complete, time: .omitted) + ", all day" : start.formatted(date: .complete, time: .shortened) }
        if let end, !allDay { d["until"] = end.formatted(date: .omitted, time: .shortened) }
        if !place.isEmpty { d["place"] = place }
        return d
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
                 allDay: $0.isAllDay, place: $0.location ?? "")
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

    func remove(_ plan: Plan) throws {
        switch plan.kind {
        case .event: if let e = store.event(withIdentifier: plan.id) { try store.remove(e, span: .thisEvent) }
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
