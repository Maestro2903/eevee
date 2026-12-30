import SwiftUI

struct SpendingPage<Group: View>: View {
    let model: EeveeModel
    let group: (_ title: String, _ note: String, _ content: AnyView) -> Group
    @State private var range = Spending.Range.month
    @State private var over: String?
    @Namespace private var slide
    @Environment(\.tight) private var tight

    var body: some View {
        let spending = model.spending ?? Spending([:]), all = Spending.days(Spending.Range.month.rawValue), days = Set(all.suffix(range.rawValue))
        VStack(alignment: .leading, spacing: 26) {
            group("", "", AnyView(headline(spending, all, days)))
            group("By model", "", AnyView(lines(spending.byModel(days), of: spending.cost(on: days), empty: "")))
            group("By what it did", note(spending), AnyView(lines(spending.byWork(days), of: spending.cost(on: days), empty: "Nothing in this time.")))
            HStack(spacing: 18) {
                Link("Claude’s bill", destination: URL(string: "https://platform.claude.com/usage")!)
                Link("Deepgram’s bill", destination: URL(string: "https://console.deepgram.com")!)
            }
            .foregroundStyle(.secondary).padding(.leading, 4)
        }
        .animation(.fluid, value: range).animation(.fluid, value: model.spending)
        .task {
            while !Task.isCancelled {
                model.askSpending()
                try? await Task.sleep(for: .seconds(8))
            }
        }
    }

    private func note(_ s: Spending) -> String {
        let since = Spending.date(s.since).map { $0.formatted(.dateTime.day().month(.wide)) } ?? "today"
        let priced = Spending.date(s.priced).map { $0.formatted(.dateTime.day().month(.wide).year()) } ?? ""
        return "An estimate, counted on this Mac since \(since)\(priced.isEmpty ? "" : " at the public prices of \(priced)"). The bills are the final word."
            + (s.unknown > 0 ? " Some work ran on a model whose price Eevee doesn’t know, and isn’t included." : "")
    }

    private func headline(_ s: Spending, _ all: [String], _ days: Set<String>) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(Spending.dollars(over.map { s.cost(on: [$0]) } ?? s.cost(on: days)))
                        .font(.ui(tight ? 28 : 34, .semibold)).tracking(-0.8).lineLimit(1).contentTransition(.numericText())
                    Text(over.flatMap(Spending.date).map { $0.formatted(.dateTime.weekday(.wide).day().month(.wide)) } ?? (s.rows.isEmpty ? "Counting starts now. Talk to Eevee and it shows up here." : range.caption))
                        .font(.ui(13)).foregroundStyle(.secondary).contentTransition(.opacity)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 8)
                ranges
            }
            DayBars(all: all, days: days, cost: { s.cost(on: [$0]) }, over: $over)
        }
        .padding(18).animation(.quick, value: over)
    }

    private var ranges: some View {
        HStack(spacing: 2) {
            ForEach(Spending.Range.allCases, id: \.self) { each in
                Button { range = each } label: {
                    Text(each.name).font(.ui(tight ? 12 : 13, range == each ? .medium : .regular)).foregroundStyle(.primary.opacity(range == each ? 1 : 0.62))
                        .padding(.horizontal, tight ? 7 : 12).frame(height: 30).contentShape(.rect)
                }
                .buttonStyle(Press()).matchedGeometryEffect(id: each, in: slide).accessibilityAddTraits(range == each ? .isSelected : [])
            }
        }
        .fixedSize()
        .background { Capsule().fill(.primary.opacity(0.12)).matchedGeometryEffect(id: range, in: slide, isSource: false) }
        .padding(3).background(.primary.opacity(0.05), in: .capsule)
    }

    @ViewBuilder
    private func lines(_ totals: [Spending.Total], of whole: Double, empty: String) -> some View {
        if totals.isEmpty { Text(empty).foregroundStyle(.secondary).padding(15) }
        ForEach(Array(totals.enumerated()), id: \.element.id) { i, total in
            if i > 0 { Color.hairline.frame(height: 1).padding(.leading, 15) }
            VStack(spacing: 9) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(total.name).lineLimit(1)
                        if !total.detail.isEmpty { Text(total.detail).font(.ui(12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                    }
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(Spending.dollars(total.cost)).fontWeight(.medium).monospacedDigit().contentTransition(.numericText())
                        if !total.detail.isEmpty { Text(Spending.used(total)).font(.ui(12.5)).foregroundStyle(.secondary) }
                    }
                    .lineLimit(1).fixedSize()
                    .foregroundStyle(.primary.opacity(total.cost > 0 ? 1 : 0.5))
                }
                if total.cost > 0 && whole > 0 {
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(.primary.opacity(0.08))
                            Capsule().fill(Color.ink).frame(width: max(4, g.size.width * total.cost / whole))
                        }
                    }
                    .frame(height: 4).accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 15).padding(.vertical, 12)
            .accessibilityElement(children: .combine)
        }
    }
}

private struct DayBars: View {
    let all: [String]
    let days: Set<String>
    let cost: (String) -> Double
    @Binding var over: String?

    var body: some View {
        let costs = all.map(cost), top = Self.ceiling(costs.max() ?? 0)
        VStack(spacing: 7) {
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(Array(all.enumerated()), id: \.element) { i, day in
                    ZStack(alignment: .bottom) {
                        Color.clear
                        if costs[i] > 0 {
                            UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4, style: .continuous)
                                .fill(Color.ink.opacity(over == day ? 1 : days.contains(day) ? (over == nil ? 0.9 : 0.45) : 0.18))
                                .frame(maxWidth: 24).frame(height: max(3, 110 * costs[i] / top)).padding(.horizontal, 1)
                        }
                    }
                    .contentShape(.rect)
                    .onHover { inside in if inside { over = day } else if over == day { over = nil } }
                    .accessibilityElement().accessibilityLabel(Spending.date(day)?.formatted(date: .long, time: .omitted) ?? day).accessibilityValue(Spending.dollars(costs[i]))
                }
            }
            .frame(height: 124)
            .background(alignment: .bottom) {
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Color.hairline.frame(height: 1)
                        Text(costs.contains { $0 > 0 } ? Self.label(top) : "").font(.ui(11.5).monospacedDigit()).foregroundStyle(.secondary)
                    }
                    .frame(height: 1)
                    Spacer(minLength: 0)
                    Color.primary.opacity(0.2).frame(height: 1)
                }
                .frame(height: 110)
            }
            HStack {
                Text(Spending.date(all.first ?? "").map(Self.short) ?? "")
                Spacer()
                Text("Today")
            }
            .font(.ui(11.5)).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Spending by day")
    }

    private static func short(_ date: Date) -> String { date.formatted(.dateTime.day().month(.abbreviated)) }

    private static func label(_ top: Double) -> String { top < 0.01 ? "1¢" : top.formatted(.currency(code: "USD").locale(Locale(identifier: "en_US")).precision(.fractionLength(top < 1 ? 2 : 0))) }

    static func ceiling(_ most: Double) -> Double {
        guard most > 0.01 else { return 0.01 }
        let unit = pow(10, floor(log10(most)))
        return ([1, 2, 5, 10].first { $0 * unit >= most - 1e-9 } ?? 10) * unit
    }
}
