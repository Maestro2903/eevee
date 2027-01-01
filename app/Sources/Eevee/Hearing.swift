import Network
import SwiftUI

@MainActor
struct Hearing: Equatable {
    var away = false
    var denied = false
    var other: String?
    var wanted = true
    var ready = false
    var broken = false

    var calls: Bool { !away && !denied && other == nil && wanted && ready }

    var short: String {
        if away { return "Keys can’t be reached" }
        if denied { return "Microphone is off" }
        if let other { return "\(other) has the microphone" }
        if !wanted || broken { return "Press \(HotKey.label)" }
        return ready ? "Say “Eevee”" : "Getting ready"
    }

    var whole: String {
        if away { return "Your keys can’t be reached" }
        if denied { return "The microphone is off" }
        if let other { return "Quiet while \(other) uses the microphone" }
        if !wanted { return "Press \(HotKey.label) to start" }
        if broken { return "Can’t hear its name right now. Press \(HotKey.label)" }
        return ready ? "Say “Eevee” to start" : "Getting ready to hear its name"
    }

    nonisolated static func pause(after tries: Int) -> Double { min(300, 3 * pow(2, Double(min(tries, 10)))) }
}

@MainActor @Observable
final class Reading {
    static let shared = Reading()
    static let steps: [Double] = [0.85, 1, 1.15, 1.3, 1.5, 1.75]

    var step: Int { didSet { store.set(step, forKey: "textSize") } }
    @ObservationIgnored private let store: UserDefaults

    init(store: UserDefaults = .own) {
        self.store = store
        step = min(max(store.object(forKey: "textSize") as? Int ?? 1, 0), Self.steps.count - 1)
    }

    var scale: Double { Self.steps[step] }
    var canGrow: Bool { step < Self.steps.count - 1 }
    var canShrink: Bool { step > 0 }
    func grow() { if canGrow { step += 1 } }
    func shrink() { if canShrink { step -= 1 } }
}

enum Signal {
    static func change(within seconds: Double) async {
        let (news, tell) = AsyncStream.makeStream(of: Void.self)
        let monitor = NWPathMonitor()
        let wasUp = Once()
        monitor.pathUpdateHandler = { path in
            if wasUp.first(path.status == .satisfied) { tell.yield() }
        }
        monitor.start(queue: .global(qos: .utility))
        let clock = Task { try? await Task.sleep(for: .seconds(seconds)); tell.finish() }
        for await _ in news { break }
        clock.cancel()
        monitor.cancel()
    }

    final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var up: Bool?
        func first(_ now: Bool) -> Bool { lock.withLock { defer { up = now }; return up == false && now } }
    }
}
