import SwiftUI

struct Face: View {
    let look: TalkActivity
    let state: TalkActivity.ContentState
    let size: CGFloat

    var body: some View {
        let hex = look.tint, dark = hex == 0x0F0F11
        ZStack {
            Petals(shape: look.shape).fill(Color(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255))
                .overlay { if dark { Petals(shape: look.shape).stroke(.white.opacity(0.5), lineWidth: 1) } }
            HStack(spacing: size * 0.1) { eye(1); eye(3) }.foregroundStyle(dark ? .white : .black).offset(y: size * 0.01)
        }
        .frame(width: size, height: size).accessibilityHidden(true)
    }

    @ViewBuilder private func eye(_ seed: UInt64) -> some View {
        switch state.phase {
        case .waiting, .muted, .resting: Capsule().frame(width: size * 0.2, height: max(1.5, size * 0.045))
        case .thinking: Scribble(round: true, width: size * 0.06, seed: seed).frame(width: size * 0.2, height: size * 0.15).offset(x: size * 0.03, y: -size * 0.05)
        default: Scribble(round: true, width: size * 0.06, seed: seed).frame(width: size * 0.21, height: size * 0.23)
        }
    }

    private struct Petals: Shape {
        let shape: Int
        func path(in r: CGRect) -> Path {
            let full = min(r.width, r.height) / 2
            return Path { p in
                for i in 0...180 {
                    let a = Double(i) / 180 * 2 * .pi
                    let far: Double = switch shape {
                    case 0: 0.96
                    case 1: 0.89 + 0.08 * cos(5 * a + .pi / 2)
                    case 2: 0.80 + 0.13 * cos(4 * a)
                    default: 0.91 + 0.065 * cos(8 * a + .pi)
                    }
                    let at = CGPoint(x: r.midX + full * far * sin(a), y: r.midY - full * far * cos(a))
                    i == 0 ? p.move(to: at) : p.addLine(to: at)
                }
                p.closeSubpath()
            }
        }
    }
}
