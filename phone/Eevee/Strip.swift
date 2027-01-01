import SwiftUI

struct Slices {
    static let slice: CGFloat = 26, tall: CGFloat = 46, gap: CGFloat = 2, air: CGFloat = 9
    static let step = slice + gap

    struct One: Equatable { let index: Int; let middle, wide: CGFloat }

    static func places(_ at: CGFloat, of count: Int, across: CGFloat, open: CGFloat, full: (Int) -> CGFloat) -> [One] {
        guard count > 0 else { return [] }
        let p = min(max(at, 0), CGFloat(count - 1)), reach = Int(across / 2 / step) + 3, near = Int(p.rounded())
        let all = Array(max(0, near - reach)...min(count - 1, near + reach))
        func opens(_ i: Int) -> CGFloat { max(0, 1 - abs(CGFloat(i) - p)) * open }
        var x: CGFloat = 0, out: [One] = []
        for i in all {
            let wide = slice + (max(slice, full(i)) - slice) * opens(i)
            if let last = out.last { x += last.wide / 2 + gap + (air - gap) * max(opens(i), opens(last.index)) + wide / 2 }
            out.append(One(index: i, middle: x, wide: wide))
        }
        let low = Int(p.rounded(.down)), part = p - CGFloat(low), first = all[0]
        let a = out[low - first].middle, b = out[min(low + 1, all[all.count - 1]) - first].middle
        let middle = a + (b - a) * part + (at - p) * step * -1
        return out.map { One(index: $0.index, middle: $0.middle - middle, wide: $0.wide) }
    }
}

struct Room: Equatable {
    var top: CGFloat = 0, bottom: CGFloat = 0

    @MainActor static func now(strip: Bool) -> Room {
        let safe = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.safeAreaInsets ?? .zero
        return Room(top: safe.top + 58, bottom: strip ? safe.bottom + Slices.tall + 20 : 0)
    }

    func place(_ size: CGSize, in all: CGSize) -> CGRect {
        guard size.width > 0, size.height > 0, all.width > 0, all.height > top + bottom else { return CGRect(origin: .zero, size: all) }
        let scale = min(all.width / size.width, (all.height - top - bottom) / size.height), wide = size.width * scale, tall = size.height * scale
        return CGRect(x: (all.width - wide) / 2, y: min(max((all.height - tall) / 2, top), all.height - bottom - tall), width: wide, height: tall)
    }
}

@MainActor @Observable
final class Along {
    var at: CGFloat = 0
    var held = false
    var drawn = 0
}

private struct Steps: ScrollTargetBehavior {
    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) { target.rect.origin.x = (target.rect.minX / Slices.step).rounded() * Slices.step }
}

struct Strip: View {
    let model: PhoneModel
    let items: [MacFile]
    let along: Along
    let lead: (Int, _ gliding: Bool) -> Void
    @State private var scroll = ScrollPosition()
    @State private var across: CGFloat = 0

    private var now: Int { min(max(Int(along.at.rounded()), 0), items.count - 1) }

    var body: some View {
        ScrollView(.horizontal) {
            Color.clear.frame(width: Slices.step * CGFloat(items.count - 1) + across, height: Slices.tall).contentShape(.rect)
                .onTapGesture(coordinateSpace: .scrollView) { tap($0.x) }
        }
        .scrollIndicators(.hidden).scrollPosition($scroll).scrollTargetBehavior(Steps()).frame(height: Slices.tall)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { across = $0; follow() }
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.x } action: { _, x in
            guard along.held else { return }
            let before = now
            along.at = x / Slices.step
            if now != before { Haptic.picked.play(); lead(now, false) }
        }
        .onScrollPhaseChange { _, phase in
            if phase == .interacting || phase == .decelerating { along.held = true }
            if phase == .idle, along.held { along.held = false; along.at = CGFloat(now); lead(now, false) }
        }
        .onChange(of: along.at) { if !along.held { follow() } }
        .onDisappear { along.held = false }
        .background { Row(model: model, items: items, along: along, at: along.at, across: across, open: along.held ? 0 : 1).animation(.fluid, value: along.held) }
        .mask { LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.07), .init(color: .black, location: 0.93), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing) }
        .accessibilityElement(children: .ignore).accessibilityLabel("All photos here").accessibilityValue("\(now + 1) of \(items.count), \(items[now].name)")
        .accessibilityAdjustableAction { way in
            let next = now + (way == .increment ? 1 : -1)
            if items.indices.contains(next) { lead(next, true) }
        }
    }

    private func follow() { scroll.scrollTo(x: along.at * Slices.step) }

    private func tap(_ x: CGFloat) {
        let all = Slices.places(along.at, of: items.count, across: across, open: 1) { Row.full(items[$0], model.files) }
        guard let one = all.min(by: { abs($0.middle + across / 2 - x) < abs($1.middle + across / 2 - x) }), one.index != now else { return }
        Haptic.picked.play()
        lead(one.index, true)
    }

    private struct Row: View, @preconcurrency Animatable {
        let model: PhoneModel
        let items: [MacFile]
        let along: Along
        let at, across: CGFloat
        var open: CGFloat
        var animatableData: CGFloat { get { open } set { open = newValue } }

        static func full(_ f: MacFile, _ files: MacFiles) -> CGFloat {
            let size = files.known(f, size: 160)?.size ?? CGSize(width: 1, height: 1)
            return min(Slices.tall * 1.7, max(Slices.slice, Slices.tall * size.width / max(1, size.height)))
        }

        var body: some View {
            let _ = along.drawn
            let all = Slices.places(at, of: items.count, across: across, open: open) { Self.full(items[$0], model.files) }
            ZStack {
                ForEach(all, id: \.index) { one in
                    Thumb(model: model, file: items[one.index], size: 160) { along.drawn += 1 }
                        .frame(width: one.wide, height: Slices.tall).clipShape(.rect(cornerRadius: 5, style: .continuous)).offset(x: one.middle)
                }
            }
            .frame(maxWidth: .infinity).clipped()
        }
    }
}
