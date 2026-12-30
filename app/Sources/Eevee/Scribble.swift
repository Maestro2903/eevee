import SwiftUI

struct Scribble: Shape {
    var round = false
    var width: CGFloat = 6
    var seed: UInt64 = 1
    var drawn: CGFloat = 1

    var animatableData: CGFloat {
        get { drawn }
        set { drawn = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var random = seed &* 0x9E3779B97F4A7C15 | 1
        func wobble() -> CGFloat {
            random ^= random << 13; random ^= random >> 7; random ^= random << 17
            return CGFloat(random % 2000) / 1000 - 1
        }
        let half = CGSize(width: rect.width / 2 - width * 0.55, height: rect.height / 2 - width * 0.55)
        guard half.width > 0, half.height > 0 else { return Path() }
        let along = CGVector(dx: cos(0.98), dy: -sin(0.98)), across = CGVector(dx: -along.dy, dy: along.dx)
        let far = half.width * abs(across.dx) + half.height * abs(across.dy), count = max(2, Int((2 * far / (width * 0.72)).rounded()))
        var strokes = Path()
        for i in 0...count {
            let bend = (wobble(), wobble())
            guard CGFloat(i) <= drawn * CGFloat(count) else { break }
            let off = -far + 2 * far * CGFloat(i) / CGFloat(count), o = CGPoint(x: across.dx * off, y: across.dy * off)
            var from: CGFloat, to: CGFloat
            if round {
                let d = CGVector(dx: along.dx / half.width, dy: along.dy / half.height), p = CGPoint(x: o.x / half.width, y: o.y / half.height)
                let a = d.dx * d.dx + d.dy * d.dy, b = d.dx * p.x + d.dy * p.y, inside = b * b - a * (p.x * p.x + p.y * p.y - 1)
                guard inside > 0 else { continue }
                (from, to) = ((-b - inside.squareRoot()) / a, (-b + inside.squareRoot()) / a)
            } else {
                let x = [(-half.width - o.x) / along.dx, (half.width - o.x) / along.dx].sorted(), y = [(-half.height - o.y) / along.dy, (half.height - o.y) / along.dy].sorted()
                (from, to) = (max(x[0], y[0]), min(x[1], y[1]))
                guard from < to else { continue }
            }
            let give = min(width * 0.42, (to - from) * 0.2)
            from += give * bend.0
            to += give * bend.1
            strokes.move(to: CGPoint(x: rect.midX + o.x + along.dx * from, y: rect.midY + o.y + along.dy * from))
            strokes.addLine(to: CGPoint(x: rect.midX + o.x + along.dx * to, y: rect.midY + o.y + along.dy * to))
        }
        return strokes.strokedPath(StrokeStyle(lineWidth: width, lineCap: .round))
    }
}

struct Shading: View {
    var round = false
    var width: CGFloat = 6
    var seed: UInt64 = 1
    @State private var drawn: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        Scribble(round: round, width: width, seed: seed, drawn: drawn).fill(Color.marker)
            .onAppear { withAnimation(still ? nil : .easeOut(duration: 0.30)) { drawn = 1 } }
            .accessibilityHidden(true)
    }
}

struct InkToggle: ToggleStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        Button { withAnimation(.snappy(duration: 0.24)) { configuration.isOn.toggle() } } label: {
            ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                Capsule().strokeBorder(Color.ink.opacity(configuration.isOn ? 0 : 0.35), lineWidth: 1.5)
                if configuration.isOn { Shading(width: 5, seed: 4).clipShape(.capsule) }
                Circle().fill(configuration.isOn ? Color.onMarker : Color.ink.opacity(0.7)).frame(width: 16, height: 16).padding(5)
            }
            .frame(width: 46, height: 26).contentShape(.capsule).opacity(enabled ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch) }
    }
}
