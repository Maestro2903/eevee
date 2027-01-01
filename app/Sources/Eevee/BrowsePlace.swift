import Foundation
import Observation

@MainActor @Observable
final class BrowsePlace {
    enum State: Equatable { case none, checking, on(Int?), problem(String) }

    private(set) var state = State.none
    private(set) var trouble: String?
    var cloud: Bool { didSet { store.set(cloud, forKey: "browsesInCloud"); onChange?() } }
    @ObservationIgnored var onChange: (() -> Void)?
    var spot: String { !cloud ? "mac" : key.isEmpty ? "cloud_without_key" : "cloud" }
    var stays: Bool { didSet { store.set(stays, forKey: "browseStays"); Task { if !stays { await forget() }; onChange?() } } }
    @ObservationIgnored private var key: String
    @ObservationIgnored private let store: UserDefaults
    @ObservationIgnored private let base: URL
    @ObservationIgnored private let write: (String) -> Void
    var hasKey: Bool { state != .none }

    func lent() async -> [String: Any] {
        guard !key.isEmpty else { return ["key": "", "context": ""] }
        let made = stays ? try? await context(CloudBrowser(key: key, base: base)) : nil
        return ["key": key, "context": stays ? made ?? "" : ""]
    }

    init(key: String, store: UserDefaults = .own, base: URL = CloudBrowser.home, write: @escaping (String) -> Void) {
        (self.key, self.store, self.base, self.write) = (key, store, base, write)
        (cloud, stays) = (store.bool(forKey: "browsesInCloud"), store.bool(forKey: "browseStays"))
        if !key.isEmpty { state = .on(nil) }
    }

    func take(_ new: String) async {
        let old = key
        trouble = nil
        state = .checking
        do {
            let used = try await CloudBrowser(key: new, base: base).minutes()
            if new != old { store.removeObject(forKey: "browseContext"); write(new) }
            key = new
            state = .on(used)
            onChange?()
        } catch { state = .problem(error.localizedDescription) }
    }

    func look() async { if !key.isEmpty, let used = try? await CloudBrowser(key: key, base: base).minutes(), !key.isEmpty { state = .on(used) } }

    func again(_ key: String) { self.key = key; state = key.isEmpty ? .none : .on(nil); onChange?() }

    func remove() async {
        guard await forget() else { return }
        (key, state, cloud) = ("", .none, false)
        write("")
    }

    @discardableResult private func forget() async -> Bool {
        guard let old = store.string(forKey: "browseContext") else { return true }
        do { try await CloudBrowser(key: key, base: base).forget(context: old); store.removeObject(forKey: "browseContext"); return true } catch { state = .on(nil); trouble = "Your sign-ins couldn’t be deleted at Browserbase. Try again when you’re online."; return false }
    }

    @ObservationIgnored private var making: Task<String, Error>?

    private func context(_ it: CloudBrowser) async throws -> String {
        if let have = store.string(forKey: "browseContext") { return have }
        if let making { return try await making.value }
        let one = Task { try await it.newContext() }
        making = one
        defer { making = nil }
        let made = try await one.value
        if stays { store.set(made, forKey: "browseContext") }
        return made
    }

    func hire() async throws -> CloudBrowser? {
        guard cloud else { return nil }
        guard !key.isEmpty else { throw CloudBrowser.Trouble(words: "Add your Browserbase key in Settings, under Connectors, or browse on this Mac.") }
        let it = CloudBrowser(key: key, base: base)
        try await it.begin(context: stays ? try await context(it) : nil)
        return it
    }
}
