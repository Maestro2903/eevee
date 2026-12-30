import AppKit
import AVFoundation

@MainActor @Observable
final class Allowed {
    enum Answer: Equatable {
        case on, off
        case reopen
    }

    enum Kind: String, CaseIterable {
        case microphone = "Microphone", calendar = "Calendar", screen = "ScreenCapture", accessibility = "Accessibility", disk = "AllFiles"
    }

    private(set) var answers: [Kind: Answer] = [:]
    @ObservationIgnored private var asking = false

    var count: Int { answers.values.count { $0 != .off } }

    func refresh() {
        var now: [Kind: Answer] = [
            .microphone: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized ? .on : .off,
            .calendar: Planner.allowed ? .on : .off,
            .accessibility: Exactly.allowed ? .on : .off,
            .disk: Self.readsAnyFile() ? .on : .off,
        ]
        if CGPreflightScreenCaptureAccess() { now[.screen] = .on } else {
            now[.screen] = answers[.screen] ?? .off
            askAgain()
        }
        if now != answers { answers = now }
    }

    private func askAgain() {
        guard !asking, !UserDefaults.demo, let me = Bundle.main.executableURL else { return }
        asking = true
        let p = Process()
        p.executableURL = me
        p.arguments = [Self.question]
        p.terminationHandler = { [weak self] done in
            let yes = done.terminationReason == .exit && done.terminationStatus == 0
            Task { @MainActor in
                self?.asking = false
                let now: Answer = yes ? .reopen : .off
                if self?.answers[.screen] != now, !CGPreflightScreenCaptureAccess() { self?.answers[.screen] = now }
            }
        }
        do { try p.run() } catch { asking = false }
    }

    nonisolated static let question = "--can-see-screen"

    func turnOn(_ kind: Kind, model: EeveeModel) {
        let key = "asked-\(kind.rawValue)", first = !UserDefaults.own.bool(forKey: key)
        UserDefaults.own.set(true, forKey: key)
        switch kind {
        case .microphone where AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { _ in Task { @MainActor in self.refresh() } }
            return
        case .calendar where Planner.undecided: model.allowCalendar(); return
        case .screen where first: if CGRequestScreenCaptureAccess() { refresh() }; return
        case .accessibility where first: Exactly.ask(); return
        default: break
        }
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(kind == .calendar ? "Calendars" : kind.rawValue)")!)
    }

    static func reopen() {
        let p = Process()
        p.executableURL = URL(filePath: "/bin/sh")
        p.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.1; done; open \"$2\"", "reopen", String(getpid()), Bundle.main.bundlePath]
        guard (try? p.run()) != nil else { return }
        NSApp.terminate(nil)
    }

    private static func readsAnyFile() -> Bool {
        let probe = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support/com.apple.TCC/TCC.db")
        guard let file = try? FileHandle(forReadingFrom: probe) else { return false }
        try? file.close()
        return true
    }
}
