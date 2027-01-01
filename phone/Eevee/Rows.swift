import SwiftUI

extension ContainerValues {
    @Entry var ruleInset: CGFloat = 16
}

struct CardPage<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) { content }.padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 36).frame(maxWidth: .infinity)
        }
        .background(Color.page.ignoresSafeArea())
    }
}

struct RowCard<Content: View>: View {
    var title = "", note = ""
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !title.isEmpty { Text(title).font(.ui(15, .medium)).foregroundStyle(.secondary).padding(.horizontal, 16).accessibilityAddTraits(.isHeader) }
            VStack(spacing: 0) {
                Group(subviews: content) { rows in
                    ForEach(rows) { row in
                        row
                        if row.id != rows.last?.id { Color.hairline.frame(height: 1).padding(.leading, row.containerValues.ruleInset).padding(.trailing, 16) }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.panel).clipShape(.rect(cornerRadius: Space.card, style: .continuous))
            if !note.isEmpty { Text(note).font(.ui(14)).foregroundStyle(.secondary).lineSpacing(2).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 16) }
        }
    }
}

private struct RowSpace: ViewModifier {
    let icon: Bool
    func body(content: Content) -> some View {
        content.padding(.horizontal, 16).padding(.vertical, 11).frame(maxWidth: .infinity, minHeight: 58, alignment: .leading).contentShape(.rect).containerValue(\.ruleInset, icon ? 54 : 16)
    }
}

extension View {
    func rowSpace(icon: Bool = false) -> some View { modifier(RowSpace(icon: icon)) }
}

struct RowName: View {
    let icon: String, name: String
    var detail = ""
    var on = false
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        HStack(spacing: 14) {
            if !icon.isEmpty { Badge(icon, on: on) }
            VStack(alignment: .leading, spacing: 2) {
                Text(name).lineLimit(size.isAccessibilitySize ? 3 : 1).minimumScaleFactor(0.85)
                if !detail.isEmpty { Text(detail).font(.ui(13)).foregroundStyle(.secondary).lineLimit(size.isAccessibilitySize ? 3 : 1) }
            }
        }
    }
}

struct CardRow: View {
    enum End { case none, goes, opens, picks }
    let icon: String, name: String
    var detail = "", value = "", on = false, end = End.none
    @Environment(\.dynamicTypeSize) private var size

    init(_ icon: String, _ name: String, _ value: String = "", detail: String = "", on: Bool = false, end: End = .none) {
        (self.icon, self.name, self.value, self.detail, self.on, self.end) = (icon, name, value, detail, on, end)
    }

    var body: some View {
        HStack(spacing: 8) {
            let under = size.isAccessibilitySize && !value.isEmpty
            RowName(icon: icon, name: name, detail: [detail, under ? value : ""].filter { !$0.isEmpty }.joined(separator: "\n"), on: on).layoutPriority(1)
            Spacer(minLength: 8)
            if !value.isEmpty, !under { Text(value).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).minimumScaleFactor(0.85) }
            if let mark = [End.goes: "chevron_right", .opens: "arrow_up_right", .picks: "chevron_down"][end] { Icon(mark, size: 16).foregroundStyle(.secondary) }
        }
        .rowSpace(icon: !icon.isEmpty).accessibilityElement(children: .combine)
    }
}

struct SwitchRow: View {
    let icon: String, name: String
    @Binding var on: Bool
    init(_ icon: String, _ name: String, _ on: Binding<Bool>) { (self.icon, self.name, _on) = (icon, name, on) }
    var body: some View { Toggle(isOn: $on) { RowName(icon: icon, name: name) }.toggleStyle(InkSwitch()).rowSpace(icon: true) }
}

struct PickRow<Value: Hashable>: View {
    let icon: String, name: String
    @Binding var chosen: Value
    let all: [(Value, String)]

    init(_ icon: String, _ name: String, _ chosen: Binding<Value>, _ all: [(Value, String)]) { (self.icon, self.name, _chosen, self.all) = (icon, name, chosen, all) }

    var body: some View {
        Menu {
            Picker(name, selection: $chosen) { ForEach(all, id: \.0) { Text($0.1).tag($0.0) } }
        } label: { CardRow(icon, name, all.first { $0.0 == chosen }?.1 ?? "", end: .picks) }
            .buttonStyle(RowPress(radius: 0)).containerValue(\.ruleInset, 54)
    }
}
