import SwiftUI

struct Level: View {
    let level: () -> Float
    @State private var ease = Ease()

    @MainActor final class Ease {
        private var now: CGFloat = 0
        func to(_ next: Float) -> CGFloat {
            let next = CGFloat(min(1, max(0, next))).squareRoot()
            now += (next - now) * (next > now ? 0.45 : 0.16)
            return now
        }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { at in
            Canvas { context, size in
                let loud = ease.to(level()), t = at.date.timeIntervalSinceReferenceDate, wide: CGFloat = 6, gap: CGFloat = 6
                for (i, share) in [0.45, 0.8, 1, 0.8, 0.45].enumerated() {
                    let sway = 0.8 + 0.2 * sin(t * 9 + Double(i) * 1.7), tall = max(wide, size.height * loud * share * sway)
                    let x = size.width / 2 + (CGFloat(i) - 2) * (wide + gap) - wide / 2
                    context.fill(Capsule().path(in: CGRect(x: x, y: (size.height - tall) / 2, width: wide, height: tall)), with: .color(.marker.opacity(0.4 + 0.6 * min(1, loud * 2))))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

struct Halo: View {
    let level: () -> Float
    @State private var ease = Level.Ease()
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: still)) { _ in
            Circle().fill(Color.marker.opacity(0.28)).scaleEffect(still ? 1 : 1 + 0.22 * ease.to(level()))
        }
        .accessibilityHidden(true)
    }
}

struct Waves: View {
    let level: () -> Float
    @State private var trace = Trace()

    @MainActor final class Trace {
        private(set) var levels: [CGFloat] = []
        private var last = Date.distantPast
        func add(_ level: Float, at now: Date, most: Int) {
            guard now.timeIntervalSince(last) >= 0.055 else { return }
            last = now
            levels.append(CGFloat(min(1, max(0, level))))
            if levels.count > most { levels.removeFirst(levels.count - most) }
        }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { now in
            Canvas { context, size in
                let step: CGFloat = 5, most = Int(size.width / step)
                trace.add(level(), at: now.date, most: most)
                for i in 0..<most {
                    let from = i - (most - trace.levels.count), tall = from >= 0 ? max(3, trace.levels[from].squareRoot() * size.height) : 3
                    context.fill(Capsule().path(in: CGRect(x: CGFloat(i) * step + 1, y: (size.height - tall) / 2, width: 3, height: tall)), with: .color(from >= 0 && tall > 3 ? .marker : .marker.opacity(0.3)))
                }
            }
        }
        .accessibilityHidden(true)
    }
}
