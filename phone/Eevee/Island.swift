import ActivityKit
import Foundation
import os

@MainActor
final class Island {
    private var activity: Activity<TalkActivity>?
    private var shown: TalkActivity.ContentState?
    private var sending: Task<Void, Never>?

    init() {
        for old in Activity<TalkActivity>.activities { Task { await old.end(nil, dismissalPolicy: .immediate) } }
    }

    func show(_ model: PhoneModel) {
        guard Prefs.shared.island, ActivityAuthorizationInfo().areActivitiesEnabled, let state = Self.state(model) else { end(); return }
        guard state != shown else { return }
        shown = state
        if activity == nil || activity?.activityState != .active {
            do { activity = try Activity.request(attributes: TalkActivity(shape: Prefs.shared.shape.rawValue, tint: Prefs.shared.tint.hex), content: .init(state: state, staleDate: nil)) } catch { shown = nil; Logger(subsystem: "com.eevee.phone", category: "island").error("No Live Activity: \(error)") }
            return
        }
        guard sending == nil else { return }
        sending = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard let self, !Task.isCancelled else { return }
            self.sending = nil
            if let state = self.shown { await self.activity?.update(.init(state: state, staleDate: nil)) }
        }
    }

    private func end() {
        sending?.cancel()
        (sending, shown) = (nil, nil)
        guard let old = activity else { return }
        activity = nil
        Task { await old.end(nil, dismissalPolicy: .immediate) }
    }

    static func state(_ model: PhoneModel) -> TalkActivity.ContentState? {
        let asks = model.waiting.count
        guard model.talking else { return model.waitingForName && Prefs.shared.wake == .always ? .init(phase: .waiting, asks: asks) : nil }
        let doing: TalkActivity.ContentState.Phase = switch model.phase { case .speaking: .speaking; case .thinking, .working: .thinking; default: .listening }
        let phase = model.muted ? .muted : doing
        let words = model.moments.reversed().lazy.compactMap { m -> String? in switch m.kind { case .user(let t), .eevee(let t): t; default: nil } }.first ?? ""
        return .init(phase: phase, words: String(words.suffix(140)), asks: asks)
    }
}
