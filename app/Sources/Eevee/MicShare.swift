import AppKit
import CoreAudio

@MainActor
final class MicShare {
    struct User: Equatable { let id: AudioObjectID; let name: String }

    private(set) var users: [User] = []
    var onChange: (([User]) -> Void)?
    private var watched: [AudioObjectID: AudioObjectPropertyListenerBlock] = [:]
    private var list: AudioObjectPropertyListenerBlock?

    func start() {
        guard list == nil else { return }
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in MainActor.assumeIsolated { self?.look() } }
        var at = Quiet.address(kAudioHardwarePropertyProcessObjectList)
        guard AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &at, .main, block) == noErr else { return }
        list = block
        look()
    }

    private func look() {
        let all = Set(Quiet.processes)
        var at = Quiet.address(kAudioProcessPropertyIsRunningInput)
        for id in all where watched[id] == nil {
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in MainActor.assumeIsolated { self?.look() } }
            if AudioObjectAddPropertyListenerBlock(id, &at, .main, block) == noErr { watched[id] = block }
        }
        for id in watched.keys where !all.contains(id) { watched[id] = nil }
        let now = all.filter(Quiet.listens)
        let next = users.filter { now.contains($0.id) } + now.subtracting(users.map(\.id)).sorted().map { User(id: $0, name: Self.name(of: $0)) }
        guard next != users else { return }
        users = next
        onChange?(next)
    }

    private static func name(of id: AudioObjectID) -> String {
        let pid = Quiet.pid(id), bundle = Quiet.bundle(id)
        if let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy != .prohibited, let name = app.localizedName { return name }
        return owner(of: bundle, among: Dictionary(NSWorkspace.shared.runningApplications.compactMap { a in a.bundleIdentifier.flatMap { b in a.localizedName.map { (b, $0) } } }, uniquingKeysWith: { a, _ in a })) ?? "Another app"
    }

    nonisolated static func owner(of bundle: String, among running: [String: String]) -> String? {
        if bundle.hasPrefix("com.apple.WebKit") { return running["com.apple.Safari"] }
        var parts = bundle.split(separator: ".")
        while parts.count > 1 {
            if let name = running[parts.joined(separator: ".")] { return name }
            parts.removeLast()
        }
        return nil
    }
}
