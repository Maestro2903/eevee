import AppKit
import SwiftUI

@MainActor @Observable
final class KeyRing {
    enum State: Equatable {
        case none, checking
        case works(String)
        case problem(String, billing: Bool)
    }
    enum Relay: Equatable {
        case idle, setting(RelaySetup.Step), choosing([RelaySetup.Account]), ready, failed(String)
        var busy: Bool { if case .setting = self { true } else { false } }
    }

    private(set) var state: [Service: State] = [:]
    var relay = Relay.idle
    private(set) var agentsBusy = false
    var agentsProblem: String?
    private(set) var moved: String?

    @ObservationIgnored var onKey: ((Service, String) -> Void)?
    @ObservationIgnored var onRelay: (() -> Void)?
    @ObservationIgnored private var token: String?
    @ObservationIgnored private var waiting: [Service: String] = [:]
    @ObservationIgnored private var saved: [Service: State] = [:]
    var hasToken: Bool { token != nil }

    init(reads: Bool = true) { if reads { refresh() } }

    func refresh() {
        for (service, key) in [(Service.claude, Keychain.Key.anthropic), (.deepgram, .deepgram)] {
            let saved = Keychain.read(key)
            self.saved[service] = saved.isEmpty ? nil : .works(Service.hint(saved))
            state[service] = self.saved[service] ?? State.none
        }
    }

    func keep(_ service: Service) {
        waiting[service] = nil
        if let good = saved[service] { state[service] = good }
    }

    var enough: Bool { [Service.claude, .deepgram].allSatisfy { if case .works = state[$0] { true } else { false } } }

    func paste(_ meant: Service) {
        take((NSPasteboard.general.string(forType: .string) ?? "").trimmingCharacters(in: .whitespacesAndNewlines), for: meant)
    }

    func take(_ key: String, for meant: Service) {
        if let wrong = Service.mistake(key, for: Service.whose(key) ?? meant) { if meant == .cloudflare { relay = .failed(wrong) } else { state[meant] = .problem(wrong, billing: false) }; return }
        let service = Service.whose(key) ?? meant
        if service != meant { say("That was your \(service.name) key, so it went there.") }
        if service == .cloudflare { setUp(key); return }
        waiting[service] = key
        check(service)
    }

    func again(_ service: Service) { if service == .cloudflare { if let token { setUp(token) } } else { check(service) } }

    private func check(_ service: Service) {
        guard let key = waiting[service] else { return }
        state[service] = .checking
        Task {
            let result = await KeyCheck().check(service, key)
            guard waiting[service] == key else { return }
            if let why = KeyCheck.words(result, service) { state[service] = .problem(why, billing: result == .noCredit); return }
            waiting[service] = nil
            saved[service] = .works(Service.hint(key))
            state[service] = saved[service]
            onKey?(service, key)
        }
    }

    func refused(_ service: Service) { saved[service] = nil; state[service] = .problem(KeyCheck.words(.refused, service)!, billing: false) }

    func setUp(_ key: String, on account: RelaySetup.Account? = nil) {
        guard !relay.busy else { return }
        token = key
        relay = .setting(.account)
        Task {
            do {
                try await RelaySetup(token: key).run(on: account) { step in await MainActor.run { withAnimation(.fluid) { self.relay = .setting(step) } } }
                relay = .ready
                onRelay?()
            } catch RelaySetup.Failure.several(let all) { relay = .choosing(all) } catch {
                if error as? RelaySetup.Failure == .refused { token = nil }
                relay = .failed(error.localizedDescription)
            }
        }
    }

    func choose(_ account: RelaySetup.Account) { if let token { relay = .idle; setUp(token, on: account) } }

    func agents(_ on: Bool, pasted: Bool = false) {
        if pasted { token = (NSPasteboard.general.string(forType: .string) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        guard let token, !agentsBusy else { return }
        if let wrong = Service.mistake(token, for: .cloudflare) { self.token = nil; agentsProblem = wrong; return }
        (agentsBusy, agentsProblem) = (true, nil)
        Task {
            defer { agentsBusy = false }
            do { try await RelaySetup(token: token).agents(on ? Keychain.read(.anthropic) : nil); onRelay?() } catch { self.token = nil; agentsProblem = error.localizedDescription }
        }
    }

    private func say(_ text: String) {
        moved = text
        Task { try? await Task.sleep(for: .seconds(5)); if moved == text { moved = nil } }
    }

    func show(_ states: [Service: State], relay: Relay = .idle) { (state, saved, self.relay) = (states, states.filter { if case .works = $0.value { true } else { false } }, relay) }
}
