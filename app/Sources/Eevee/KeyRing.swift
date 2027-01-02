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
        case idle, setting(RelaySetup.Step), choosing([RelaySetup.Account]), taken(RelaySetup.Account?), ready, failed(String)
        var busy: Bool { if case .setting = self { true } else { false } }
        var failed: Bool { if case .failed = self { true } else { false } }
    }

    private(set) var state: [Service: State] = [:]
    var relay = Relay.idle
    private(set) var agentsBusy = false
    var agentsProblem: String?
    private(set) var moved: String?

    @ObservationIgnored var onKey: ((Service, String) -> Void)?
    @ObservationIgnored var onRelay: ((_ anew: Bool) -> Void)?
    @ObservationIgnored private(set) var took = false
    private var token: String?
    @ObservationIgnored private var waiting: [Service: String] = [:]
    @ObservationIgnored private var saved: [Service: State] = [:]
    var hasToken: Bool { token != nil }
    private(set) var keepsToken = false
    @ObservationIgnored private var untold = false

    typealias Safe = (read: () -> String, write: (String) -> Bool)
    @ObservationIgnored private let safe: Safe
    @ObservationIgnored private let make: (String) -> RelaySetup

    init(reads: Bool = true, safe: Safe? = nil, make: @escaping (String) -> RelaySetup = { RelaySetup(token: $0) }) {
        (self.safe, self.make) = (safe ?? (reads && !UserDefaults.demo ? ({ Keychain.here(.cloudflare) }, { Keychain.keep(.cloudflare, $0) }) : ({ "" }, { _ in true })), make)
        let kept = self.safe.read()
        token = kept.isEmpty ? nil : kept
        keepsToken = !kept.isEmpty
        if reads { refresh() }
    }

    func forgetToken() {
        token = nil
        _ = safe.write("")
        keepsToken = false
        if !relay.busy { relay = .idle }
    }

    private func keepToken(_ key: String) { if token == key { keepsToken = safe.write(key) } }

    private func failed(_ error: Error, _ key: String) async {
        guard let why = error as? RelaySetup.Failure, [.refused, .cantSee, .cantChange].contains(why), token == key else { return }
        let kept = safe.read()
        if key != kept { token = kept.isEmpty ? nil : kept } else if await make(key).isDead(), token == key { forgetToken() }
    }

    func renew(evenIfAnothers: Bool = false) async {
        guard let token, !relay.busy else { return }
        let before = relay
        if !evenIfAnothers {
            let mine = await make(token).isMine()
            guard relay == before, self.token == token else { return }
            if mine == false { relay = .failed("Another Mac set this relay up again. Updating it from here would cut that Mac off."); return }
            if mine == nil { relay = .failed("Your relay couldn’t be reached. Check your connection, then try again."); return }
        }
        setUp(token)
    }

    var mind = Service(rawValue: UserDefaults.own.string(forKey: "mind") ?? "").flatMap { $0.thinks ? $0 : nil } ?? .claude { didSet { UserDefaults.own.set(mind.rawValue, forKey: "mind"); if mind != oldValue { onChoice?() } } }
    var speech = Service(rawValue: UserDefaults.own.string(forKey: "speech") ?? "").flatMap { $0.speaks ? $0 : nil } ?? .deepgram { didSet { UserDefaults.own.set(speech.rawValue, forKey: "speech"); if speech != oldValue { onChoice?() } } }
    var own = OwnAI.read()
    private(set) var room: Int?
    @ObservationIgnored private var measuring: Task<Void, Never>?
    var tooSmall: Int? { room.flatMap { $0 < OwnAI.needs ? $0 : nil } }

    func measure(loading: Bool) {
        measuring?.cancel()
        let asked = own
        guard asked.ready else { room = nil; return }
        measuring = Task { let found = await asked.room(loading: loading); if !Task.isCancelled, asked == own { room = found } }
    }
    private(set) var picks: [Service: String] = Service.minds.reduce(into: [:]) { $0[$1] = UserDefaults.own.string(forKey: "model." + $1.rawValue) }
    @ObservationIgnored var onChoice: (() -> Void)?
    @ObservationIgnored private var signing: Task<Void, Never>?

    func refresh() {
        for service in Service.minds + Service.speakers where service != .mac {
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

    func works(_ service: Service) -> Bool { if service == .mac { return true }; return if case .works = state[service] { true } else { false } }
    func model(_ service: Service) -> String { picks[service] ?? "" }

    func use(_ model: String, for service: Service) {
        picks[service] = model.isEmpty ? nil : model
        UserDefaults.own.set(picks[service], forKey: "model." + service.rawValue)
        if service == .own { own.model = model; own.keep(); refresh(); measure(loading: true) }
        if service == mind { onChoice?() }
    }

    private(set) var shelf: [Service: Company] = [:]
    @ObservationIgnored private var stocked: [Service: Date] = [:]
    @ObservationIgnored var prices: [String: String] = [:]
    var companies: [Company] { Service.minds.filter(works).map { shelf[$0] ?? Company(id: $0.rawValue, name: $0.name) } }

    func stock() async {
        await withTaskGroup(of: Void.self) { group in
            for service in Service.minds.filter(works) where shelf[service]?.failed != false || stocked[service, default: .distantPast] < .now.addingTimeInterval(-900) {
                group.addTask { @MainActor in
                    let found = try? await self.models(service)
                    if found == nil, self.shelf[service]?.models != nil { return }
                    self.shelf[service] = Company(id: service.rawValue, name: service.name, models: found?.map { m in Model(id: m.id, name: m.name, about: m.about.isEmpty ? self.prices[m.id] ?? "" : m.about, room: service == .own && m.id == self.own.model ? self.room : m.room) }, failed: found == nil)
                    self.stocked[service] = .now
                }
            }
        }
    }

    func choose(_ company: String, _ id: String) {
        guard let service = Service(rawValue: company), service.thinks, works(service), !id.isEmpty || service != .own else { return }
        if service == .own { own.model = id; own.keep(); measure(loading: true) }
        picks[service] = id.isEmpty ? nil : id
        UserDefaults.own.set(picks[service], forKey: "model." + service.rawValue)
        if mind == service { onChoice?() } else { mind = service }
    }

    func has(_ company: String, _ id: String) -> Bool { id.isEmpty || Service(rawValue: company).flatMap { shelf[$0]?.models }?.contains { $0.id == id } == true }

    func pretend(_ all: [Company]) { for c in all { if let s = Service(rawValue: c.id) { (shelf[s], stocked[s], state[s]) = (c, .distantFuture, .works("")) } } }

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
                    settle(service)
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
        guard service != .cloudflare, service != .mac else { return }
        Keychain.write(service.kept, "")
        if service == .own { own = OwnAI(); own.keep(); picks[.own] = nil }
        (saved[service], waiting[service]) = (nil, nil)
        state[service] = State.none
        shelf[service] = nil
        if work?.service == service { work = nil; UserDefaults.own.removeObject(forKey: "workMind") }
        if service == mind, let next = Service.minds.first(where: works) { quietly { mind = next } }
        onChoice?()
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
                settle(.own)
                onKey?(.own, key)
                measure(loading: true)
            } catch { state[.own] = .problem("Nothing answered at \(url.host() ?? "that address"). Is it running, and does the address end in /v1?", billing: false) }
        }
    }

    func keep(_ service: Service) {
        waiting[service] = nil
        state[service] = saved[service] ?? State.none
    }

    var enough: Bool { works(mind) && works(speech) }

    func take(_ key: String, for meant: Service) {
        let whose = meant == .opencode && Service.whose(key) == .openai ? meant : Service.whose(key) ?? meant
        if let wrong = Service.mistake(key, for: whose) { if meant == .cloudflare { relay = .failed(wrong) } else { state[meant] = .problem(wrong, billing: false) }; return }
        let service = whose
        if service != meant {
            say("That was your \(service.name) key, so it went there.")
            if meant.thinks, service.thinks { if !works(mind) { quietly { mind = service } } } else if meant.speaks, service.speaks { speech = service }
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
            settle(service)
            onKey?(service, key)
        }
    }

    private func quietly(_ change: () -> Void) { let then = onChoice; onChoice = nil; change(); onChoice = then }
    private func settle(_ new: Service) { if new.thinks, !works(mind) { quietly { mind = new } } }

    private(set) var work: (service: Service, model: String)? = UserDefaults.own.string(forKey: "workMind").flatMap(Service.init).map { ($0, UserDefaults.own.string(forKey: "workModel") ?? "") }

    func setWork(_ company: String, _ id: String) {
        work = Service(rawValue: company).flatMap { works($0) ? ($0, id) : nil }
        UserDefaults.own.set(work?.service.rawValue, forKey: "workMind")
        UserDefaults.own.set(work?.model, forKey: "workModel")
        onChoice?()
    }

    var accounts: [String: [String: String]] {
        Dictionary(uniqueKeysWithValues: Service.minds.filter(works).map { s in
            (s.rawValue, ["key": s == .chatgpt ? ChatGPTPlan.read()?.access ?? "" : Keychain.read(s.kept), "url": s == .own ? own.address : ""])
        })
    }

    func refused(_ service: Service) { saved[service] = nil; state[service] = .problem(KeyCheck.words(.refused, service)!, billing: false) }

    func signedOut(_ service: Service) { saved[service] = nil; state[service] = .problem("You’ve been signed out. Sign in again to go on.", billing: false) }

    func setUp(_ key: String, on account: RelaySetup.Account? = nil, take: Bool = false) {
        guard !relay.busy else { return }
        token = key
        relay = .setting(.account)
        Task {
            let its = make(key), before = RelaySetup.read(its.kept)
            do {
                try await its.run(on: account, take: take) { step in await MainActor.run { withAnimation(.fluid) { self.relay = .setting(step) } } }
                keepToken(key)
                relay = .ready
                took = take
                let anew = untold || before != RelaySetup.read(its.kept)
                untold = false
                onRelay?(anew)
            } catch RelaySetup.Failure.several(let all) { relay = .choosing(all) } catch RelaySetup.Failure.taken { relay = .taken(account) } catch {
                untold = untold || before != RelaySetup.read(its.kept)
                await failed(error, key)
                relay = .failed(error.localizedDescription)
            }
        }
    }

    func choose(_ account: RelaySetup.Account) { if let token { relay = .idle; setUp(token, on: account) } }

    func take(over account: RelaySetup.Account?) { if let token { setUp(token, on: account, take: true) } }

    var agentMinds: [Service] { Service.agents.filter(works) }
    var agentMind: Service? {
        let all = agentMinds
        return [UserDefaults.own.string(forKey: "agentMind").flatMap(Service.init), work?.service, mind].compactMap { $0 }.first(where: all.contains) ?? all.first
    }

    func agents(_ on: Bool, as chosen: Service? = nil, with given: String? = nil) {
        if let given { token = given }
        guard let token, !agentsBusy else { return }
        if let wrong = Service.mistake(token, for: .cloudflare) { self.token = nil; agentsProblem = wrong; return }
        var agent: RelaySetup.Agent?
        if on {
            guard let who = chosen ?? agentMind, case let key = Keychain.read(who.kept), !key.isEmpty else {
                agentsProblem = "Cloud agents need an AI that can search the web: Claude, OpenRouter, OpenAI, Gemini or Groq. Add one under Models and keys first."; return
            }
            agent = .init(mind: who, key: key, lead: work?.service == who ? work?.model ?? "" : "")
        }
        (agentsBusy, agentsProblem) = (true, nil)
        Task {
            defer { agentsBusy = false }
            let its = make(token), before = RelaySetup.read(its.kept)
            do { try await its.agents(agent); if let agent { UserDefaults.own.set(agent.mind.rawValue, forKey: "agentMind") }; keepToken(token); onRelay?(true) } catch { await failed(error, token); agentsProblem = error.localizedDescription; if before != RelaySetup.read(its.kept) { onRelay?(true) } }
        }
    }

    private func say(_ text: String) {
        moved = text
        Task { try? await Task.sleep(for: .seconds(5)); if moved == text { moved = nil } }
    }

    func pretend(_ mind: Service, _ speech: Service) { let then = onChoice; onChoice = nil; (self.mind, self.speech) = (mind, speech); onChoice = then }
    func show(_ states: [Service: State], relay: Relay = .idle) { (state, saved, self.relay) = (states, states.filter { if case .works = $0.value { true } else { false } }, relay) }
}
