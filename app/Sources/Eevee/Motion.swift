import SwiftUI

@MainActor
enum Dragging {
    static var on = false
}

extension View {
    func steadyWhileDragging() -> some View { transaction { if Dragging.on { $0.animation = nil } } }
}

extension Animation {
    static let fluid = Animation.spring(duration: 0.42, bounce: 0)
    static let quick = Animation.spring(duration: 0.3, bounce: 0.14)
}

struct Fluid: Transition {
    var from: CGFloat = 0.985
    var anchor = UnitPoint.center
    var soft = true

    func body(content: Content, phase: TransitionPhase) -> some View {
        content.modifier(Settle(away: !phase.isIdentity, leaving: phase == .didDisappear, scale: from, anchor: anchor, soft: soft))
    }

    private struct Settle: ViewModifier {
        let away, leaving: Bool
        let scale: CGFloat
        let anchor: UnitPoint
        let soft: Bool
        @Environment(\.accessibilityReduceMotion) private var still

        func body(content: Content) -> some View {
            content
                .scaleEffect(away && !still ? (leaving ? 2 - scale : scale) : 1, anchor: anchor)
                .blur(radius: away && soft && !still ? 7 : 0)
                .opacity(away ? 0 : 1)
        }
    }
}

extension Transition where Self == Fluid {
    static var fluid: Fluid { Fluid() }
    static var page: Fluid { Fluid(from: 0.992, soft: false) }
    static func fluid(from scale: CGFloat, anchor: UnitPoint = .center) -> Fluid { Fluid(from: scale, anchor: anchor) }
}

struct SwapIcon: View {
    let name: String
    let size: CGFloat

    var body: some View {
        ZStack { Icon(name, size: size).id(name).transition(.fluid(from: 0.6)) }
            .frame(width: size, height: size).animation(.quick, value: name)
    }
}

@MainActor enum Covers {
    private static let cache = NSCache<NSURL, NSImage>()

    static func seen(_ url: URL?) -> NSImage? { url.flatMap { cache.object(forKey: $0 as NSURL) } }

    static func load(_ url: URL) async -> NSImage? {
        if let hit = seen(url) { return hit }
        guard let (data, _) = try? await URLSession.shared.data(from: url), let image = NSImage(data: data) else { return nil }
        cache.setObject(image, forKey: url as NSURL)
        return image
    }
}
