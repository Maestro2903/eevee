import Foundation

struct Spending: Equatable {
    struct Row: Equatable { let day, work, model: String; let used, cost: Double }
    struct Model: Equatable, Identifiable { let id, name, price: String }
    struct Total: Equatable, Identifiable { let id, name: String; var detail = "", used = 0.0, cost = 0.0 }

    enum Range: Int, CaseIterable {
        case today = 1, week = 7, month = 30
        var name: String { self == .today ? "Today" : "\(rawValue) days" }
        var caption: String { self == .today ? "Today" : "Last \(rawValue) days" }
    }

    var rows: [Row] = [], models: [Model] = [], work: [String] = []
    var since = "", priced = "", unknown = 0

    init(_ e: [String: Any]) {
        func text(_ d: [String: Any], _ key: String) -> String { d[key] as? String ?? "" }
        rows = (e["rows"] as? [[String: Any]] ?? []).map { Row(day: text($0, "day"), work: text($0, "work"), model: text($0, "model"), used: $0["used"] as? Double ?? 0, cost: $0["cost"] as? Double ?? 0) }
        models = (e["models"] as? [[String: Any]] ?? []).map { Model(id: text($0, "id"), name: text($0, "name"), price: text($0, "price")) }
        work = e["work"] as? [String] ?? []
        (since, priced, unknown) = (text(e, "since"), text(e, "priced"), e["unknown"] as? Int ?? 0)
    }

    static func days(_ count: Int, to now: Date = .now) -> [String] {
        (0..<count).reversed().map { key(Calendar.current.date(byAdding: .day, value: -$0, to: now) ?? now) }
    }

    static func key(_ date: Date) -> String {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func date(_ day: String) -> Date? {
        let p = day.split(separator: "-").compactMap { Int($0) }
        return p.count == 3 ? Calendar(identifier: .gregorian).date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: 12)) : nil
    }

    func cost(on days: Set<String>) -> Double { rows.reduce(0) { $0 + (days.contains($1.day) ? $1.cost : 0) } }

    func byModel(_ days: Set<String>) -> [Total] {
        models.map { m in
            rows.reduce(into: Total(id: m.id, name: m.name, detail: m.price)) { if $1.model == m.id && days.contains($1.day) { $0.used += $1.used; $0.cost += $1.cost } }
        }
    }

    func byWork(_ days: Set<String>) -> [Total] {
        work.map { w in rows.reduce(into: Total(id: w, name: w)) { if $1.work == w && days.contains($1.day) { $0.cost += $1.cost } } }
            .filter { $0.cost > 0 }.sorted { $0.cost > $1.cost }
    }

    static func dollars(_ amount: Double) -> String {
        if amount > 0 && amount < 0.01 { return "under 1¢" }
        return amount.formatted(.currency(code: "USD").locale(Locale(identifier: "en_US")))
    }

    static func used(_ total: Total) -> String {
        func many(_ n: Double, _ one: String, _ more: String) -> String { "\(n.formatted(.number.notation(.compactName).precision(.significantDigits(1...3)))) \(n == 1 ? one : more)" }
        guard total.used > 0 else { return "Not used" }
        return switch total.id {
        case "hearing": total.used < 60 ? "under a minute" : many((total.used / 60).rounded(), "minute", "minutes")
        case "speaking": many(total.used, "character", "characters")
        case "search": many(total.used, "search", "searches")
        default: many(total.used, "token", "tokens")
        }
    }
}
