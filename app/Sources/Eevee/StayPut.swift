import AppKit

@MainActor
final class StayPut {
    static let shared = StayPut()
    private var watcher: Any?
    private var ending: Task<Void, Never>?
    private var left = 0

    func keep(_ id: String, for secs: Double = 14) {
        guard !UserDefaults.demo, NSClassFromString("XCTestCase") == nil else { return }
        stop()
        guard let front = NSWorkspace.shared.frontmostApplication, front.bundleIdentifier != id else { return }
        let hidden = NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.isHidden ?? true
        left = 2
        watcher = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let came = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            MainActor.assumeIsolated {
                guard let self, let came, let app = NSRunningApplication(processIdentifier: came), app.bundleIdentifier == id else { return }
                if hidden { app.hide() }
                front.activate()
                self.left -= 1
                if self.left == 0 { self.stop() }
            }
        }
        ending = Task { [weak self] in try? await Task.sleep(for: .seconds(secs)); if !Task.isCancelled { self?.stop() } }
    }

    private func stop() {
        ending?.cancel()
        if let watcher { NSWorkspace.shared.notificationCenter.removeObserver(watcher) }
        watcher = nil
    }
}
