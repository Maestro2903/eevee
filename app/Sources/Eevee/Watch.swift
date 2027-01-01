import SwiftUI

struct Watch: Identifiable, Equatable {
    let id, said, why, last: String
    let on: Bool

    init?(_ d: [String: Any]) {
        guard let id = d["id"] as? String, let said = d["said"] as? String else { return nil }
        (self.id, self.said, on) = (id, said, d["on"] as? Bool == true)
        why = d["why"] as? String ?? ""
        last = (d["last"] as? [String: Any])?["line"] as? String ?? ""
    }

    static func coming(_ plans: [Plan], from now: Date, until: Date) -> [[String: Any]] {
        plans.compactMap { p in
            guard p.kind == .event, !p.allDay, let start = p.start, start > now.addingTimeInterval(-60), start < until else { return nil }
            return ["title": p.title, "at": start.timeIntervalSince1970]
        }
    }
}

struct WatchList: View {
    let model: EeveeModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Tell me when").font(.ui(14, .semibold)).padding(.leading, 15).padding(.top, 10)
            VStack(spacing: 0) {
                if model.watches.isEmpty { Text("Say “Tell me when Priya emails me”.").foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 15).frame(minHeight: 52) }
                ForEach(model.watches) { one in
                    if one.id != model.watches.first?.id { Color.hairline.frame(height: 1).padding(.horizontal, 15) }
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(one.said)
                            if let more = [one.why, one.last].first(where: { !$0.isEmpty }) { Text(more).font(.ui(13)).foregroundStyle(.secondary).lineLimit(2) }
                        }
                        Spacer(minLength: 12)
                        IconButton("delete", "Delete: \(one.said)", size: 16) { model.remove(watch: one) }
                        Toggle(one.said, isOn: .init(get: { one.on }, set: { model.turn(watch: one, $0) })).labelsHidden().toggleStyle(InkToggle())
                    }
                    .padding(.horizontal, 15).padding(.vertical, 10).frame(minHeight: 56)
                }
            }
            .background(Color.panel, in: .rect(cornerRadius: 16, style: .continuous))
        }
        .animation(.fluid, value: model.watches)
    }
}
