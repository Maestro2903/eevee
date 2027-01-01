import ActivityKit
import Foundation
import os

@MainActor
final class Island {
    private var activity: Activity<TalkActivity>?
    private var shown: TalkActivity.ContentState?
    private var sending: Task<Void, Never>?
    private var beating: Task<Void, Never>?

    private var hidden = false

    init() {
        let all = Activity<TalkActivity>.activities
        activity = all.first { $0.activityState == .active && $0.attributes == TalkActivity(shape: Prefs.shared.shape.rawValue, tint: Prefs.shared.tint.hex) }
        for old in all where old.id != activity?.id { Task { await old.end(nil, dismissalPolicy: .immediate) } }
    }

    func hide() { hidden = true; end() }
    func appeared(_ model: PhoneModel) { hidden = false; shown = nil; show(model) }

    func show(_ model: PhoneModel) {
        guard Prefs.shared.island != .never, !hidden || model.talking, ActivityAuthorizationInfo().areActivitiesEnabled, let state = Self.state(model) else { end(); return }
        guard state != shown else { return }
        shown = state
        beat()
        if activity == nil || activity?.activityState != .active {
            do { activity = try Activity.request(attributes: TalkActivity(shape: Prefs.shared.shape.rawValue, tint: Prefs.shared.tint.hex), content: .init(state: state, staleDate: Self.stale(state))) } catch { shown = nil; Logger(subsystem: "com.eevee.phone", category: "island").error("No Live Activity: \(error)") }
            return
        }
        guard sending == nil else { return }
        sending = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard let self, !Task.isCancelled else { return }
            self.sending = nil
            if let state = self.shown { await self.activity?.update(.init(state: state, staleDate: Self.stale(state))) }
        }
    }

    private static func stale(_ state: TalkActivity.ContentState) -> Date? { state.phase == .resting ? nil : .now + 150 }

    private func beat() {
        guard beating == nil else { return }
        beating = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard let self, !Task.isCancelled, let state = self.shown, state.phase != .resting else { continue }
                await self.activity?.update(.init(state: state, staleDate: Self.stale(state)))
            }
        }
    }

    private func end() {
        beating?.cancel()
        beating = nil
        sending?.cancel()
        (sending, shown) = (nil, nil)
        guard let old = activity else { return }
        activity = nil
        Task { await old.end(nil, dismissalPolicy: .immediate) }
    }

    static func state(_ model: PhoneModel) -> TalkActivity.ContentState? {
        let asks = model.waiting.count
        guard model.talking else {
            if model.waitingForName, Prefs.shared.wake == .always { return .init(phase: .waiting, asks: asks) }
            return Prefs.shared.island == .always && model.pairing != nil ? .init(phase: .resting, asks: asks) : nil
        }
        let doing: TalkActivity.ContentState.Phase = switch model.phase { case .speaking: .speaking; case .thinking, .working: .thinking; default: .listening }
        let phase = model.muted ? .muted : doing
        let words = model.moments.reversed().lazy.compactMap { m -> String? in switch m.kind { case .user(let t), .eevee(let t): t; default: nil } }.first ?? ""
        return .init(phase: phase, words: String(words.suffix(140)), asks: asks)
    }
}
