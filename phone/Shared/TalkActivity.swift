import ActivityKit
import AppIntents
import SwiftUI

struct TalkActivity: ActivityAttributes, Equatable {
    struct ContentState: Codable, Hashable {
        enum Phase: String, Codable { case resting, waiting, listening, thinking, speaking, muted }
        var phase: Phase
        var words = ""
        var asks = 0
    }

    var shape: Int, tint: UInt32
    static let talk = URL(string: "eevee://talk")!
}

enum Buttons {
    case talk, mute, end
    @MainActor static var press: ((Buttons) -> Void)?
}

struct TalkIntent: AppIntent {
    static let title: LocalizedStringResource = "Talk to Eevee"
    static let description = IntentDescription("Opens Eevee and starts listening.")
    static let openAppWhenRun = true

    @MainActor func perform() async throws -> some IntentResult { Buttons.press?(.talk); return .result() }
}

struct MuteIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Mute or unmute"
    static let isDiscoverable = false
    @MainActor func perform() async throws -> some IntentResult { Buttons.press?(.mute); return .result() }
}

struct EndIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "End the conversation"
    static let isDiscoverable = false
    @MainActor func perform() async throws -> some IntentResult { Buttons.press?(.end); return .result() }
}
