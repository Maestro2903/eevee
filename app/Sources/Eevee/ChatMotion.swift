import SwiftUI

enum ChatMotion {
    static let spring = Animation.spring(response: 0.36, dampingFraction: 0.86)
}

struct Sent: Transition {
    func body(content: Content, phase: TransitionPhase) -> some View { content.modifier(Entrance(phase: phase, rise: 46, scale: 0.9, anchor: .bottomTrailing)) }
}

struct Came: Transition {
    func body(content: Content, phase: TransitionPhase) -> some View { content.modifier(Entrance(phase: phase, rise: 16, scale: 0.97, anchor: .bottomLeading)) }
}

extension Transition where Self == Sent { static var sent: Sent { Sent() } }
extension Transition where Self == Came { static var came: Came { Came() } }

private struct Entrance: ViewModifier {
    let phase: TransitionPhase
    let rise, scale: CGFloat
    let anchor: UnitPoint
    @Environment(\.accessibilityReduceMotion) private var still

    func body(content: Content) -> some View {
        let away = phase == .willAppear && !still
        content.scaleEffect(away ? scale : 1, anchor: anchor).offset(y: away ? rise : 0).opacity(phase.isIdentity ? 1 : 0)
    }
}

struct ArrivingText: View {
    let text: String
    var old = false
    @State private var shown = 0.0
    @State private var solid = 0
    @State private var settled = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        Group {
            if old || settled || still { Text(text).textSelection(.enabled) } else { Text(text).textRenderer(Arriving(shown: shown, solid: solid)) }
        }
        .onChange(of: text, initial: true) { before, now in
            guard !old, !still else { return }
            let had = before == now || !now.hasPrefix(before) ? 0 : before.count
            if settled || had == 0 { (solid, shown) = (had, Double(had)) }
            settled = false
            let new = Double(max(1, now.count - had))
            withAnimation(.linear(duration: min(1.1, max(0.3, new * 0.013)))) { shown = Double(now.count) + Arriving.edge } completion: { if text == now { settled = true } }
        }
    }
}

private struct Arriving: TextRenderer {
    static let edge = 16.0
    var shown: Double
    let solid: Int
    var animatableData: Double { get { shown } set { shown = newValue } }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        var i = 0
        for line in layout {
            for run in line {
                for letter in run {
                    let part = i < solid ? 1 : min(1, max(0, (shown - Double(i)) / Self.edge))
                    i += 1
                    if part >= 1 { context.draw(letter) }
                    else if part > 0 {
                        var faint = context
                        faint.opacity = part
                        faint.translateBy(x: 0, y: (1 - part) * 3)
                        faint.draw(letter)
                    }
                }
            }
        }
    }
}

struct ChatStream<Seen: Equatable, Content: View>: View {
    let seen: Seen
    let mine: Bool
    var jump = 0
    var earlier: (() -> Void)?
    @Binding var atEnd: Bool
    @ViewBuilder let content: Content
    @State private var position = ScrollPosition(edge: .bottom)
    @State private var room: CGFloat = 0
    @State private var follows = true
    @State private var growing = false
    @State private var spot = Spot(y: 0, tall: 0, room: 0, top: 0)
    @State private var opened = false
    @State private var moving = false

    private struct Spot: Equatable { let y, tall, room, top: CGFloat; var toEnd: CGFloat { tall - y - room } }

    private struct Place: Equatable { let room: CGFloat; let near: Bool }

    private func grow() {
        guard let earlier, opened, !growing, spot.toEnd > 100 else { return }
        (growing, follows) = (true, false)
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { earlier() }
    }

    var body: some View {
        ScrollView {
            content.frame(maxWidth: .infinity, minHeight: max(0, room), alignment: .bottom).animation(ChatMotion.spring, value: seen)
        }
        .scrollPosition($position)
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        .onScrollGeometryChange(for: Spot.self) { Spot(y: $0.visibleRect.minY, tall: $0.contentSize.height, room: $0.containerSize.height, top: $0.contentInsets.top) } action: { old, new in
            spot = new
            if new.toEnd < 100 { opened = true }
            if growing, new.tall > old.tall {
                growing = false
                spot = Spot(y: new.y + new.tall - old.tall, tall: new.tall, room: new.room, top: new.top)
                position.scrollTo(y: spot.y + new.top)
            } else if new.y < 200, !moving { grow() }
        }
        .onScrollGeometryChange(for: Place.self) {
            Place(room: $0.containerSize.height.rounded(), near: $0.contentSize.height + $0.contentInsets.bottom - $0.visibleRect.maxY < 100)
        } action: { _, new in
            atEnd = new.near || follows
            guard new.room != room else { return }
            let first = room == 0
            var how = Transaction(animation: first ? nil : ChatMotion.spring)
            how.disablesAnimations = first
            withTransaction(how) {
                room = new.room
                if follows { position.scrollTo(edge: .bottom) }
            }
        }
        .onScrollPhaseChange { _, phase, place in
            moving = phase != .idle
            let near = place.geometry.contentSize.height + place.geometry.contentInsets.bottom - place.geometry.visibleRect.maxY < 100
            if phase == .interacting || phase == .decelerating { follows = near; atEnd = near } else if phase == .idle, near { follows = true; atEnd = true }
            if phase == .idle, spot.y < 2500 { grow() }
        }
        .onChange(of: seen) { if follows || mine { toEnd() } }
        .onChange(of: jump) { toEnd() }
    }

    private func toEnd() {
        (follows, atEnd) = (true, true)
        withAnimation(ChatMotion.spring) { position.scrollTo(edge: .bottom) }
    }
}
