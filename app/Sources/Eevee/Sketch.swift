import SwiftUI

struct Mark: Identifiable, Equatable {
    enum Kind: String { case point, circle, box, underline, arrow, step }
    let id: Int
    let kind: Kind
    let from, to: CGPoint
    let label: String
    var number = 0

    var rect: CGRect { CGRect(x: min(from.x, to.x), y: min(from.y, to.y), width: abs(to.x - from.x), height: abs(to.y - from.y)) }

    var tip: CGPoint {
        switch kind {
        case .point: CGPoint(x: rect.midX + min(8, rect.width * 0.18), y: rect.midY + min(6, rect.height * 0.18))
        case .circle: CGPoint(x: rect.midX + rect.width * 0.42, y: rect.midY + rect.height * 0.46)
        case .box, .step: CGPoint(x: rect.maxX + 3, y: rect.maxY + 3)
        case .underline: CGPoint(x: rect.maxX + 4, y: rect.maxY + 5)
        case .arrow: to
        }
    }
}

struct Sketch: Shape {
    let mark: Mark

    func path(in _: CGRect) -> Path {
        var random = UInt64(bitPattern: Int64(mark.id &+ 7)) &* 0x9E3779B97F4A7C15 | 1
        func wobble(_ by: CGFloat) -> CGFloat {
            random ^= random << 13; random ^= random >> 7; random ^= random << 17
            return (CGFloat(random % 2000) / 1000 - 1) * by
        }
        let r = mark.rect
        var path = Path()
        switch mark.kind {
        case .circle:
            let a = max(r.width / 2 * 1.14 + 11, 30), b = max(r.height / 2 * 1.14 + 11, 30), start = -2.2 + wobble(0.2), lean = wobble(0.05)
            for i in 0...72 {
                let t = CGFloat(i) / 72, turn = start + t * (2 * .pi + 0.42), grow = 0.965 + t * 0.06
                let x = cos(turn) * a * grow, y = sin(turn) * b * grow
                let p = CGPoint(x: r.midX + x * cos(lean) - y * sin(lean), y: r.midY + x * sin(lean) + y * cos(lean))
                if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
        case .box, .step, .point:
            let gap: CGFloat = mark.kind == .point ? 5 : 7, o = r.insetBy(dx: -gap, dy: -gap), give: CGFloat = mark.kind == .point ? 0 : min(3, min(o.width, o.height) * 0.05)
            let radius = min(mark.kind == .point ? 10 : 14, min(o.width, o.height) / 2.2)
            let c = [CGPoint(x: o.minX, y: o.minY), CGPoint(x: o.maxX, y: o.minY), CGPoint(x: o.maxX, y: o.maxY), CGPoint(x: o.minX, y: o.maxY)].map { CGPoint(x: $0.x + wobble(give), y: $0.y + wobble(give)) }
            path.move(to: CGPoint(x: c[0].x + radius, y: c[0].y))
            for i in 1...4 { path.addArc(tangent1End: c[i % 4], tangent2End: c[(i + 1) % 4], radius: radius) }
            if mark.kind == .point { path.closeSubpath() } else { path.addLine(to: CGPoint(x: c[0].x + radius + 12, y: c[0].y + wobble(2))) }
        case .underline:
            let y = r.maxY + 4
            path.move(to: CGPoint(x: r.minX - 3, y: y + wobble(1.5)))
            path.addQuadCurve(to: CGPoint(x: r.maxX + 3, y: y + wobble(1.5)), control: CGPoint(x: r.midX, y: y + 3 + wobble(2)))
        case .arrow:
            let d = CGVector(dx: mark.to.x - mark.from.x, dy: mark.to.y - mark.from.y), long = max(1, hypot(d.dx, d.dy)), bow = min(46, long * 0.16)
            let mid = CGPoint(x: (mark.from.x + mark.to.x) / 2 + d.dy / long * bow, y: (mark.from.y + mark.to.y) / 2 - d.dx / long * bow)
            path.move(to: mark.from)
            path.addQuadCurve(to: mark.to, control: mid)
            let back = atan2(mid.y - mark.to.y, mid.x - mark.to.x), head = min(20, max(11, long * 0.14))
            path.move(to: CGPoint(x: mark.to.x + cos(back + 0.5) * head, y: mark.to.y + sin(back + 0.5) * head))
            path.addLine(to: mark.to)
            path.addLine(to: CGPoint(x: mark.to.x + cos(back - 0.5) * head, y: mark.to.y + sin(back - 0.5) * head))
        }
        return path
    }
}

struct Stroke_: View {
    let mark: Mark
    let tint: BodyColor
    @State private var drawn: CGFloat = 0
    @State private var glow = false
    @State private var wave: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        let width: CGFloat = mark.kind == .point ? 4 : 6
        ZStack {
            if !still && (mark.kind == .point || mark.kind == .circle) {
                Ellipse().stroke(tint.color, lineWidth: 4 * (1 - wave)).frame(width: mark.rect.width + 24 + 150 * wave, height: mark.rect.height + 24 + 150 * wave)
                    .opacity(0.9 * (1 - wave)).position(x: mark.rect.midX, y: mark.rect.midY)
            }
            Sketch(mark: mark).trim(to: drawn).stroke(.black.opacity(0.5), style: StrokeStyle(lineWidth: width + 5, lineCap: .round, lineJoin: .round)).blur(radius: 2.5)
            Sketch(mark: mark).trim(to: drawn).stroke(.white, style: StrokeStyle(lineWidth: width + 3.5, lineCap: .round, lineJoin: .round))
            Sketch(mark: mark).trim(to: drawn).stroke(tint.color, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
                .shadow(color: tint.color.opacity(glow ? 0.9 : 0.2), radius: glow ? 9 : 2)
        }
        .onAppear {
            withAnimation(still ? nil : .easeInOut(duration: mark.kind == .point ? 0.32 : 0.5)) { drawn = 1 }
            if !still { withAnimation(.easeOut(duration: 1.1).repeatCount(3, autoreverses: false)) { wave = 1 } }
            if mark.kind == .point && !still { withAnimation(.easeInOut(duration: 0.7).delay(0.3).repeatCount(4, autoreverses: true)) { glow = true } }
        }
        .accessibilityHidden(true)
    }
}

extension BodyColor {
    var edge: Color { self == .black ? .white : .black }
}

struct Pointer: View {
    let tint: BodyColor
    static let size: CGFloat = 46

    private struct Arrow: Shape {
        func path(in r: CGRect) -> Path {
            let u = r.width / 38
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * u, y: r.minY + y * u) }
            var path = Path()
            path.move(to: p(4.4, 11))
            path.addArc(tangent1End: p(2, 2), tangent2End: p(33, 13.6), radius: 3.6 * u)
            path.addArc(tangent1End: p(34.5, 14.2), tangent2End: p(19.5, 19.5), radius: 3 * u)
            path.addArc(tangent1End: p(19.5, 19.5), tangent2End: p(14.2, 34.5), radius: 4.5 * u)
            path.addArc(tangent1End: p(14.2, 34.5), tangent2End: p(2, 2), radius: 3 * u)
            path.closeSubpath()
            return path
        }
    }

    var body: some View {
        ZStack {
            Arrow().stroke(.white, style: StrokeStyle(lineWidth: 5, lineJoin: .round))
            Arrow().fill(tint.color)
            Arrow().fill(LinearGradient(colors: [.white.opacity(0.38), .white.opacity(0), .black.opacity(0.16)], startPoint: .topLeading, endPoint: .bottomTrailing))
        }
        .frame(width: Self.size, height: Self.size)
        .compositingGroup()
        .shadow(color: .black.opacity(0.36), radius: 6, x: 1, y: 5).shadow(color: .black.opacity(0.2), radius: 1.5, y: 1)
        .accessibilityHidden(true)
    }
}

struct Trip: Equatable {
    var from: CGPoint
    var to: CGPoint
    var began: Date
    var lasts: Double

    static func between(_ a: CGPoint, _ b: CGPoint, still: Bool = false) -> Trip {
        let far = hypot(b.x - a.x, b.y - a.y)
        return Trip(from: a, to: b, began: .now, lasts: still || far < 1 ? 0 : min(0.95, 0.38 + far / 2200))
    }

    func at(_ now: Date) -> (point: CGPoint, lean: Double, done: Bool) {
        let raw = lasts <= 0 ? 1 : min(1, max(0, now.timeIntervalSince(began) / lasts))
        guard raw < 1 else { return (to, 0, true) }
        let t = raw * raw * raw * (raw * (raw * 6 - 15) + 10), dx = to.x - from.x, dy = to.y - from.y, far = max(1, hypot(dx, dy))
        let bow = min(120, far * 0.2) * (dx >= 0 ? 1 : -1), mid = CGPoint(x: (from.x + to.x) / 2 + dy / far * bow, y: (from.y + to.y) / 2 - dx / far * bow), s = 1 - t
        let point = CGPoint(x: s * s * from.x + 2 * s * t * mid.x + t * t * to.x, y: s * s * from.y + 2 * s * t * mid.y + t * t * to.y)
        return (point, sin(raw * .pi) * max(-26, min(26, dx / 18)), false)
    }
}
