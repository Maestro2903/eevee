import SwiftUI

struct Presence: View {
    let model: EeveeModel
    let slide: Namespace.ID
    @Environment(\.column) private var column

    private var size: CGFloat { !model.talking ? 30 : model.moments.isEmpty ? 168 : 92 }

    var body: some View {
        let layout = model.talking ? AnyLayout(VStackLayout(spacing: model.moments.isEmpty ? 18 : 6)) : AnyLayout(HStackLayout(spacing: 10))
        layout {
            Button { model.toggleTalk() } label: {
                Orb(phase: model.phase, audio: model.audio, shape: model.bodyShape, tint: model.bodyColor, feeling: model.feeling, resting: model.phase == .asleep, saving: true)
                    .frame(width: size, height: size).contentShape(.circle)
            }
            .buttonStyle(Press())
            .matchedGeometryEffect(id: "eevee", in: slide)
            .accessibilityLabel(model.phase == .asleep ? "Talk to Eevee" : "Stop talking").help(model.phase == .asleep ? "Talk to Eevee" : "Stop talking")
            ZStack {
                if model.phase != .asleep { Text(model.phase.status).id(model.phase).transition(.fluid(from: 0.9)) }
            }
            .font(.ui(model.talking ? 14 : 13.5)).foregroundStyle(.secondary).frame(height: 20)
        }
        .frame(maxWidth: column, maxHeight: model.talking && model.moments.isEmpty ? .infinity : nil, alignment: model.talking ? .center : .leading)
        .padding(.top, model.talking ? 4 : 0).padding(.bottom, model.talking ? 14 : 0)
        .frame(maxWidth: .infinity)
        .animation(.fluid, value: model.phase)
    }
}

struct PresencePill: View {
    let model: EeveeModel

    private var line: String {
        for moment in model.moments.reversed() {
            switch moment.kind {
            case .user(let text), .eevee(let text): return text
            case .card: continue
            }
        }
        return ""
    }

    var body: some View {
        HStack(spacing: 10) {
            Button { model.place = .chat } label: {
                HStack(spacing: 11) {
                    Orb(phase: model.phase, audio: model.audio, shape: model.bodyShape, tint: model.bodyColor, feeling: model.feeling, saving: true).frame(width: 40, height: 40)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(model.phase.status).font(.ui(12.5)).foregroundStyle(.secondary).contentTransition(.opacity)
                        if !line.isEmpty { Text(line).lineLimit(1).truncationMode(.head).contentTransition(.opacity) }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(Press()).accessibilityLabel("Open the conversation")
            IconButton("stop_filled", "Stop talking", size: 16) { model.toggleTalk() }
        }
        .padding(.leading, 10).padding(.trailing, 9).frame(width: line.isEmpty ? 200 : 360, height: 58)
        .glass(29)
        .animation(.fluid, value: line.isEmpty).animation(.quick, value: model.phase)
    }
}

extension Phase {
    var status: String {
        switch self {
        case .asleep: ""
        case .listening: "Listening"
        case .thinking: "Thinking"
        case .working: "Working"
        case .speaking: "Speaking"
        }
    }
}
