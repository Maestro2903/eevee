import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct IslandBundle: WidgetBundle {
    var body: some Widget {
        TalkIsland()
        TalkControl()
    }
}

struct TalkControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.eevee.phone.talk") {
            ControlWidgetButton(action: TalkIntent()) { Label("Talk to Eevee", systemImage: "waveform") }
        }
        .displayName("Talk to Eevee").description("Opens Eevee and starts listening.")
    }
}

struct TalkIsland: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TalkActivity.self) { context in
            OnLockScreen(look: context.attributes, state: context.state).activityBackgroundTint(.black.opacity(0.72)).activitySystemActionForegroundColor(.white).environment(\.colorScheme, .dark).widgetURL(context.state.phase == .resting ? TalkActivity.talk : nil)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Face(look: context.attributes, state: context.state, size: 46).padding(.leading, 4) }
                DynamicIslandExpandedRegion(.trailing) { if context.state.asks > 0 { Asks(count: context.state.asks) } else { Mark(phase: context.state.phase, size: 22).padding(.trailing, 6).padding(.top, 10) } }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(context.state.title).font(.ui(16, .semibold))
                        if !context.state.words.isEmpty { Text(context.state.words).font(.ui(13)).foregroundStyle(.secondary).lineLimit(2) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                DynamicIslandExpandedRegion(.bottom) { Actions(state: context.state).padding(.top, 8) }
            } compactLeading: { Face(look: context.attributes, state: context.state, size: 24) } compactTrailing: { Mark(phase: context.state.phase, size: 16) } minimal: { Face(look: context.attributes, state: context.state, size: 22) }
            .widgetURL(context.state.phase == .resting ? TalkActivity.talk : nil)
        }
    }
}

private struct OnLockScreen: View {
    let look: TalkActivity
    let state: TalkActivity.ContentState
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Face(look: look, state: state, size: 48)
                VStack(alignment: .leading, spacing: 3) {
                    HStack { Text(state.title).font(.ui(17, .semibold)); Spacer(minLength: 8); if state.asks > 0 { Asks(count: state.asks) } }
                    if !state.words.isEmpty { Text(state.words).font(.ui(14)).foregroundStyle(.secondary).lineLimit(2).privacySensitive() }
                }
            }
            Actions(state: state)
        }
        .padding(18)
    }
}

private extension TalkActivity.ContentState {
    var title: String {
        switch phase { case .resting: "Talk to Eevee"; case .waiting: "Say “Eevee”"; case .listening: "Listening"; case .thinking: "Thinking"; case .speaking: "Speaking"; case .muted: "Muted" }
    }
}

private struct Mark: View {
    let phase: TalkActivity.ContentState.Phase
    let size: CGFloat
    var body: some View {
        Image(systemName: { switch phase { case .resting: "mic.fill"; case .waiting: "ear"; case .listening: "waveform"; case .thinking: "ellipsis"; case .speaking: "speaker.wave.2.fill"; case .muted: "mic.slash.fill" } }())
            .font(.system(size: size, weight: .semibold)).contentTransition(.symbolEffect(.replace)).foregroundStyle(.white)
    }
}

private struct Asks: View {
    let count: Int
    var body: some View { Text(count == 1 ? "1 needs you" : "\(count) need you").font(.ui(12, .semibold)).foregroundStyle(.black).padding(.horizontal, 10).frame(height: 26).background(.white, in: .capsule) }
}

private struct Actions: View {
    let state: TalkActivity.ContentState
    var body: some View {
        HStack(spacing: 10) {
            if state.phase == .resting {
                Link(destination: TalkActivity.talk) { face("Talk", "mic.fill", solid: true) }
                button(EndIntent(), "Hide", "xmark", solid: false)
            } else {
            if state.phase != .waiting { button(MuteIntent(), state.phase == .muted ? "Unmute" : "Mute", state.phase == .muted ? "mic.fill" : "mic.slash.fill", solid: false) }
            button(EndIntent(), state.phase == .waiting ? "Stop listening" : "End", state.phase == .waiting ? "ear.badge.waveform" : "stop.fill", solid: true)
            }
        }
    }

    private func button(_ intent: some LiveActivityIntent, _ name: String, _ icon: String, solid: Bool) -> some View {
        Button(intent: intent) { face(name, icon, solid: solid) }.buttonStyle(.plain)
    }

    private func face(_ name: String, _ icon: String, solid: Bool) -> some View {
        HStack(spacing: 7) { Image(systemName: icon).font(.system(size: 14, weight: .semibold)); Text(name).font(.ui(15, .semibold)) }
            .foregroundStyle(solid ? .black : .white).frame(maxWidth: .infinity, minHeight: 40).background(solid ? AnyShapeStyle(.white) : AnyShapeStyle(.white.opacity(0.18)), in: .capsule)
    }
}

private struct Face: View {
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
