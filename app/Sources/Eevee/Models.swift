import SwiftUI

struct Model: Identifiable, Equatable {
    let id, name: String
    var about = "", room: Int?, weighs: Bool

    init(id: String, name: String, about: String = "", room: Int? = nil, weighs: Bool? = nil) {
        (self.id, self.name, self.about, self.room) = (id, name, about, room.flatMap { $0 > 0 ? $0 : nil })
        self.weighs = weighs ?? Self.weighs(id)
    }

    static let efforts = [("low", "Low"), ("medium", "Medium"), ("high", "High")]

    static func isOlder(_ id: String) -> Bool {
        guard let m = id.firstMatch(of: #/claude-(?:[a-z]+-)?(\d{1,2})(?:[-.](\d{1,2}))?(?!\d)/#), let big = Int(m.1) else { return false }
        return (big, m.2.flatMap { Int($0) } ?? 0) < (4, 6)
    }

    static func weighs(_ id: String) -> Bool {
        id.contains("claude-") ? !isOlder(id) : id.firstMatch(of: #/(?:^|\/)(?:gpt-(?:[5-9]|\d\d)|o\d|gpt-oss|gemini-(?:2\.5|[3-9]|\d\d))/#) != nil
    }

    init?(_ d: [String: Any]) {
        guard let id = d["id"] as? String, !id.isEmpty else { return nil }
        self.init(id: id, name: d["name"] as? String ?? id, about: d["about"] as? String ?? "", room: d["room"] as? Int, weighs: d["weighs"] as? Bool)
    }

    var said: [String: Any] { ["id": id, "name": name, "about": about, "room": room ?? 0, "weighs": weighs] }

    static func size(_ n: Int) -> String {
        n >= 950_000 ? (Double(n) / 1e6).formatted(.number.precision(.fractionLength(0...1))) + "M" : n >= 1000 ? "\(Int((Double(n) / 1000).rounded()))K" : "\(n)"
    }

    static func short(_ id: String) -> String {
        let bare = (id.split(separator: "/").last.map(String.init) ?? id).split(separator: ":").first.map(String.init) ?? id
        var parts = bare.split(whereSeparator: { "-_ ".contains($0) }).map(String.init)
        if parts.count > 1, parts[0].lowercased() == "claude" { parts.removeFirst() }
        if let last = parts.last, last.count == 8, last.allSatisfy(\.isNumber) { parts.removeLast() }
        var out: [String] = []
        for p in parts {
            if let before = out.last, p.count <= 2, p.allSatisfy(\.isNumber), before.last?.isNumber == true, before.count <= 2, before.allSatisfy(\.isNumber) { out[out.count - 1] = before + "." + p; continue }
            out.append(["gpt", "oss", "vl", "ai", "glm"].contains(p.lowercased()) || p.wholeMatch(of: #/\d+b/#) != nil ? p.uppercased() : p.first?.isLetter == true ? p.prefix(1).uppercased() + p.dropFirst() : p)
        }
        if out.count > 1, out[0] == "GPT", out[1].first?.isNumber == true { out[0] = "GPT-" + out.remove(at: 1) }
        return out.joined(separator: " ")
    }
}

struct Company: Identifiable, Equatable {
    let id, name: String
    var models: [Model]?
    var failed = false

    init(id: String, name: String, models: [Model]? = nil, failed: Bool = false) { (self.id, self.name, self.models, self.failed) = (id, name, models, failed) }

    init?(_ d: [String: Any]) {
        guard let id = d["id"] as? String, let name = d["name"] as? String else { return nil }
        self.init(id: id, name: name, models: (d["models"] as? [[String: Any]] ?? []).compactMap(Model.init), failed: d["failed"] as? Bool ?? false)
    }

    var said: [String: Any] { ["id": id, "name": name, "models": (models ?? []).map(\.said), "failed": failed] }
}

struct Chosen: Equatable {
    var company = "", model = "", auto = true
    var firstCompany = "", firstModel = "", firstRuns = "", talk: Int?, effort = "low"
    var isFirst: Bool { firstCompany.isEmpty || company == firstCompany && (auto ? firstModel.isEmpty : model == firstModel) }

    var label: String { Model.short(model) + (effort != "low" && Model.weighs(model) ? " " + (Model.efforts.first { $0.0 == effort }?.1 ?? "") : "") }

    var onNewPage: Chosen {
        guard talk != nil, !firstCompany.isEmpty, !firstRuns.isEmpty else { return self }
        var new = self
        (new.company, new.model, new.auto, new.talk) = (firstCompany, firstRuns, firstModel.isEmpty, nil)
        return new
    }

    init() {}
    init?(_ d: [String: Any]) {
        guard let company = d["service"] as? String, let model = d["model"] as? String else { return nil }
        (self.company, self.model, auto) = (company, model, d["auto"] as? Bool ?? false)
        effort = d["effort"] as? String ?? "low"
        let first = d["default"] as? [String: Any]
        (firstCompany, firstModel) = (first?["service"] as? String ?? "", first?["model"] as? String ?? "")
        (firstRuns, talk) = (first?["runs"] as? String ?? firstModel, d["talk"] as? Int)
    }
}

struct ModelBook: View {
    let companies: [Company]
    let now: Chosen
    let used: Int?
    var offersAuto = true
    let pick: (String, String) -> Void
    var makeFirst: ((String, String) -> Void)?
    var weigh: ((String) -> Void)?
    var add: (() -> Void)?
    @State private var tab: String?
    @State private var query = ""

    private var open: Company? { companies.first { $0.id == tab ?? now.company } ?? companies.first }
    private var words: [String.SubSequence] { query.lowercased().split(separator: " ") }
    private func fits(_ m: Model, _ c: Company) -> Bool { let all = "\(m.id) \(m.name) \(c.name) \(Model.short(m.id))".lowercased(); return words.allSatisfy { all.contains($0) } }
    private var found: [(Company, Model)] { companies.flatMap { c in (c.models ?? []).filter { fits($0, c) }.map { (c, $0) } } }
    private var room: Int? { companies.first { $0.id == now.company }?.models?.first { $0.id == now.model }?.room }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) { Icon("search", size: 18).foregroundStyle(.secondary); TextField("Find a model", text: $query).textFieldStyle(.plain).autocorrectionDisabled() }
                .padding(.horizontal, 16).frame(height: Size.press)
            if companies.count > 1, words.isEmpty { tabs }
            Rectangle().fill(Color.hairline).frame(height: 1).padding(.horizontal, 16)
            ScrollView {
                LazyVStack(spacing: 2) {
                    if words.isEmpty { if let open { shelf(open) } } else {
                        ForEach(found, id: \.1.id) { c, m in row(c, m, showsCompany: companies.count > 1) }
                        if found.isEmpty { note(companies.contains { $0.models == nil && !$0.failed } ? "Still looking" : "No model like that") }
                    }
                }
                .padding(6)
            }
            .id(words.isEmpty ? open?.id : "found")
            if let weigh, companies.first(where: { $0.id == now.company })?.models?.first(where: { $0.id == now.model })?.weighs ?? Model.weighs(now.model) {
                Rectangle().fill(Color.hairline).frame(height: 1).padding(.horizontal, 16)
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 12) { Text("Effort"); Spacer(minLength: 0); Segments("Effort", now.effort, Model.efforts, says: "Effort, ", pick: weigh) }
                    Text("For typed answers. More takes longer and costs more.").font(.ui(Size.small)).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
            }
            if let used, used > 0 {
                Rectangle().fill(Color.hairline).frame(height: 1).padding(.horizontal, 16)
                VStack(alignment: .leading, spacing: 8) {
                    Text(room.map { "This chat uses \(Model.size(used)) of \(Model.size($0)) tokens" } ?? "This chat uses \(Model.size(used)) tokens").font(.ui(Size.small)).foregroundStyle(.secondary)
                    if let room {
                        GeometryReader { g in Capsule().fill(Color.primary.opacity(0.08)).overlay(alignment: .leading) { Capsule().fill(Color.marker).frame(width: max(5, g.size.width * min(1, Double(used) / Double(room)))) } }
                            .frame(height: 5).accessibilityHidden(true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 12)
            }
            if let makeFirst, !now.isFirst {
                Rectangle().fill(Color.hairline).frame(height: 1).padding(.horizontal, 16)
                Button { makeFirst(now.company, now.auto ? "" : now.model) } label: { HStack(spacing: 10) { Icon("pin", size: 16); Text("Use for new chats too"); Spacer(minLength: 0) }.padding(.horizontal, 16).frame(height: Size.press).contentShape(.rect) }.buttonStyle(Press())
            }
            if let add {
                Rectangle().fill(Color.hairline).frame(height: 1).padding(.horizontal, 16)
                Button(action: add) { HStack(spacing: 10) { Icon("add", size: 16); Text("Add a key"); Spacer(minLength: 0) }.padding(.horizontal, 16).frame(height: Size.press).contentShape(.rect) }.buttonStyle(Press())
            }
        }
        .font(.ui(Size.text))
    }

    private var tabs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(companies) { c in
                    let on = c.id == open?.id
                    Button { tab = c.id } label: {
                        Text(c.name).font(.ui(Size.small, .medium)).padding(.horizontal, 12).frame(height: 30)
                            .background(on ? Color.soft : Color.primary.opacity(0.06), in: .capsule).contentShape(.capsule)
                    }
                    .buttonStyle(Press()).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(.horizontal, 14)
        }
        .padding(.bottom, 10)
    }

    @ViewBuilder private func shelf(_ c: Company) -> some View {
        if offersAuto, c.id != "own" { line("Auto", "A quick one to talk, a stronger one for longer work", on: now.auto && now.company == c.id) { pick(c.id, "") } }
        ForEach(c.models ?? []) { row(c, $0, showsCompany: false) }
        if c.failed { note("The list couldn’t be read. Check the key and your connection.") } else if c.models == nil { ProgressView().controlSize(.small).padding(24) }
    }

    private func row(_ c: Company, _ m: Model, showsCompany: Bool) -> some View {
        line(m.name, [showsCompany ? c.name : "", m.room.map { "\(Model.size($0)) context" } ?? "", m.about].filter { !$0.isEmpty }.joined(separator: ", "), on: !now.auto && now.company == c.id && now.model == m.id) { pick(c.id, m.id) }
    }

    private func line(_ name: String, _ about: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).lineLimit(1)
                    if !about.isEmpty { Text(about).font(.ui(Size.small)).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer(minLength: 6)
                if on { Icon("checkmark", size: 16).foregroundStyle(Color.marker) }
            }
            .padding(.horizontal, 10).frame(minHeight: Size.press + 4).background(on ? Color.soft : .clear, in: .rect(cornerRadius: 12, style: .continuous)).contentShape(.rect)
        }
        .buttonStyle(Press()).accessibilityAddTraits(on ? .isSelected : [])
    }

    private func note(_ text: String) -> some View { Text(text).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(24) }
}

struct Segments<Value: Hashable>: View {
    let label: String, chosen: Value, all: [(Value, String)]
    var says = "", fills = false
    let pick: (Value) -> Void
    @Namespace private var space

    init(_ label: String, _ chosen: Value, _ all: [(Value, String)], says: String = "", fills: Bool = false, pick: @escaping (Value) -> Void) {
        (self.label, self.chosen, self.all, self.says, self.fills, self.pick) = (label, chosen, all, says, fills, pick)
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(all, id: \.0) { one in
                let on = one.0 == chosen
                Button { pick(one.0) } label: {
                    Text(one.1).font(.ui(Size.small, .medium)).foregroundStyle(.primary.opacity(on ? 1 : 0.7)).lineLimit(1).minimumScaleFactor(0.75)
                        .padding(.horizontal, 12).frame(maxWidth: fills ? .infinity : nil).frame(height: Size.segment)
                        .background { if on { Capsule().fill(Color.soft).strokeBorder(Color.marker.opacity(0.35)).matchedGeometryEffect(id: "on", in: space) } }.contentShape(.capsule)
                }
                .buttonStyle(.plain).accessibilityLabel(says + one.1).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2).background(Color.primary.opacity(0.06), in: .capsule).animation(.snappy(duration: 0.28), value: chosen).dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .fixedSize(horizontal: !fills, vertical: true).accessibilityElement(children: .contain).accessibilityLabel(label)
    }
}
