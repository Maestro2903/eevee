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

    var mind = Service(rawValue: UserDefaults.own.string(forKey: "mind") ?? "").flatMap { $0.thinks ? $0 : nil } ?? .claude { didSet { UserDefaults.own.set(mind.rawValue, forKey: "mind"); if mind != oldValue { onChoice?() } } }
    var speech = Service(rawValue: UserDefaults.own.string(forKey: "speech") ?? "").flatMap { $0.speaks ? $0 : nil } ?? .deepgram { didSet { UserDefaults.own.set(speech.rawValue, forKey: "speech"); if speech != oldValue { onChoice?() } } }
    var own = OwnAI.read()
    private(set) var picks: [Service: String] = Service.minds.reduce(into: [:]) { $0[$1] = UserDefaults.own.string(forKey: "model." + $1.rawValue) }
    @ObservationIgnored var onChoice: (() -> Void)?
    @ObservationIgnored private var signing: Task<Void, Never>?

    func refresh() {
        for service in Service.minds + Service.speakers {
            let key = Keychain.read(service.kept)
            let found: State? = switch service {
            case .own: own.ready ? .works(own.address) : nil
            case .chatgpt: ChatGPTPlan.read().map { .works($0.email) }
            default: key.isEmpty ? nil : .works(Service.hint(key))
            }
            saved[service] = found
            state[service] = found ?? State.none
        }
    }

    func works(_ service: Service) -> Bool { if case .works = state[service] { true } else { false } }
    func model(_ service: Service) -> String { picks[service] ?? "" }

    func use(_ model: String, for service: Service) {
        picks[service] = model.isEmpty ? nil : model
        UserDefaults.own.set(picks[service], forKey: "model." + service.rawValue)
        if service == .own { own.model = model; own.keep(); refresh() }
        if service == mind { onChoice?() }
    }

    func models(_ service: Service) async throws -> [Model] {
        try await Model.list(service, key: service == .chatgpt ? ChatGPTPlan.read()?.access ?? "" : Keychain.read(service.kept), address: own.address)
    }

    func signIn(_ service: Service) {
        signing?.cancel()
        state[service] = .checking
        signing = Task {
            do {
                if service == .openrouter {
                    let key = try await OpenRouterSignIn.run { NSWorkspace.shared.open($0) }
                    try Task.checkCancellation()
                    waiting[service] = key
                    check(service)
                } else {
                    let plan = try await ChatGPTPlan.signIn { NSWorkspace.shared.open($0) }
                    try Task.checkCancellation()
                    guard plan.keep() else { throw SignInProblem.odd("The keychain didn’t take the sign-in. Unlock it, then try again.") }
                    if let there = try? await Model.list(.chatgpt, key: plan.access), let first = there.first, !there.contains(where: { $0.id == Service.chatgpt.usual }) { use(first.id, for: .chatgpt) }
                    saved[service] = .works(plan.email)
                    state[service] = saved[service]
                    onKey?(service, "")
                }
                NSApp.activate()
            } catch is CancellationError { keep(service) } catch {
                state[service] = .problem((error as? SignInProblem)?.localizedDescription ?? "\(service.name) couldn’t be reached. Check your connection, then try again.", billing: false)
            }
        }
    }

    func stopSigningIn(_ service: Service) { signing?.cancel(); signing = nil; keep(service) }

    func forget(_ service: Service) {
        guard service != .cloudflare else { return }
        Keychain.write(service.kept, "")
        if service == .own { own = OwnAI(); own.keep(); picks[.own] = nil }
        (saved[service], waiting[service]) = (nil, nil)
        state[service] = State.none
        if service == mind || service == speech { onChoice?() }
    }

    func setOwn(_ address: String, key: String) {
        guard let url = Service.safeAddress(address) else { state[.own] = .problem("Use a full address: https://, or http:// for something on this Mac or your own network.", billing: false); return }
        state[.own] = .checking
        Task {
            do {
                let there = try await Model.list(.own, key: key, address: url.absoluteString)
                guard let first = there.first else { state[.own] = .problem("It answered, but has no models yet. Add one there first.", billing: false); return }
                guard Keychain.write(.own, key) else { state[.own] = .problem("The keychain didn’t take the key.", billing: false); return }
                own = OwnAI(address: url.absoluteString, model: there.contains { $0.id == own.model } ? own.model : first.id)
                own.keep()
                picks[.own] = own.model
                saved[.own] = .works(own.address)
                state[.own] = saved[.own]
                onKey?(.own, key)
            } catch { state[.own] = .problem("Nothing answered at \(url.host() ?? "that address"). Is it running, and does the address end in /v1?", billing: false) }
        }
    }

    func keep(_ service: Service) {
        waiting[service] = nil
        state[service] = saved[service] ?? State.none
    }

    var enough: Bool { works(mind) && works(speech) }

    func take(_ key: String, for meant: Service) {
        if let wrong = Service.mistake(key, for: Service.whose(key) ?? meant) { if meant == .cloudflare { relay = .failed(wrong) } else { state[meant] = .problem(wrong, billing: false) }; return }
        let service = Service.whose(key) ?? meant
        if service != meant {
            say("That was your \(service.name) key, so it went there.")
            if meant.thinks, service.thinks { mind = service } else if meant.speaks, service.speaks { speech = service }
        }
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

    func signedOut(_ service: Service) { saved[service] = nil; state[service] = .problem("You’ve been signed out. Sign in again to go on.", billing: false) }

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

    func agents(_ on: Bool, with given: String? = nil) {
        if let given { token = given }
        guard let token, !agentsBusy else { return }
        if let wrong = Service.mistake(token, for: .cloudflare) { self.token = nil; agentsProblem = wrong; return }
        let claude = Keychain.read(.anthropic)
        if on, claude.isEmpty { agentsProblem = "Cloud agents only run on Claude. Choose Claude under Keys and add its key there first."; return }
        (agentsBusy, agentsProblem) = (true, nil)
        Task {
            defer { agentsBusy = false }
            do { try await RelaySetup(token: token).agents(on ? claude : nil); onRelay?() } catch { self.token = nil; agentsProblem = error.localizedDescription }
        }
    }

    private func say(_ text: String) {
        moved = text
        Task { try? await Task.sleep(for: .seconds(5)); if moved == text { moved = nil } }
    }

    func pretend(_ mind: Service, _ speech: Service) { let then = onChoice; onChoice = nil; (self.mind, self.speech) = (mind, speech); onChoice = then }
    func show(_ states: [Service: State], relay: Relay = .idle) { (state, saved, self.relay) = (states, states.filter { if case .works = $0.value { true } else { false } }, relay) }
}
