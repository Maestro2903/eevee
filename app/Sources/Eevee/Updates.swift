import AppKit
import CryptoKit
import Observation
import Security

struct Release: Equatable {
    static let place = "https://github.com/Maestro2903/eevee/releases/download/"
    let version: String, zip: URL, sha: String

    init?(_ d: [String: Any]) {
        guard d["draft"] as? Bool != true, d["prerelease"] as? Bool != true, let tag = d["tag_name"] as? String, tag.wholeMatch(of: #/v\d+(\.\d+){1,3}/#) != nil else { return nil }
        version = String(tag.dropFirst())
        let name = "Eevee-\(version)-arm64.zip"
        guard let file = (d["assets"] as? [[String: Any]])?.first(where: { $0["name"] as? String == name }),
              let digest = file["digest"] as? String, digest.wholeMatch(of: #/sha256:[0-9a-f]{64}/#) != nil,
              let address = file["browser_download_url"] as? String, address == "\(Self.place)\(tag)/\(name)", let url = URL(string: address) else { return nil }
        (zip, sha) = (url, String(digest.dropFirst(7)))
    }

    static func newer(_ a: String, than b: String) -> Bool {
        let a = a.split(separator: ".").map { Int($0) ?? 0 }, b = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }
}

@MainActor @Observable
final class Updates {
    enum State: Equatable { case resting, checking, newest, found(Release), getting(String), failed(String) }

    struct Wrong: LocalizedError { let errorDescription: String?; init(_ text: String) { errorDescription = text } }

    private(set) var state = State.resting
    var itself = UserDefaults.own.object(forKey: "updatesItself") as? Bool ?? true { didSet { UserDefaults.own.set(itself, forKey: "updatesItself") } }

    @ObservationIgnored private let app: URL
    @ObservationIgnored private let session: URLSession
    @ObservationIgnored let version: String
    @ObservationIgnored let rule: String?
    @ObservationIgnored private var watching: Task<Void, Never>?
    @ObservationIgnored private var asked = Date.distantPast

    init(app: URL = Bundle.main.bundleURL, version: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0", rule: String? = Updates.ownRule(), session: URLSession = .shared) {
        (self.app, self.version, self.rule, self.session) = (app, version, rule, session)
    }

    nonisolated static func misplaced(_ app: URL) -> Bool { app.path.hasPrefix("/Volumes/") || app.path.contains("/AppTranslocation/") }

    var canInstall: Bool { rule != nil && FileManager.default.isWritableFile(atPath: app.path) && FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path) }

    nonisolated static func ownRule() -> String? {
        var code: SecCode?, whole: SecStaticCode?, rule: SecRequirement?, text: CFString?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code, SecCodeCopyStaticCode(code, [], &whole) == errSecSuccess, let whole,
              SecCodeCopyDesignatedRequirement(whole, [], &rule) == errSecSuccess, let rule, SecRequirementCopyString(rule, [], &text) == errSecSuccess, let text = text as String? else { return nil }
        return text.hasPrefix("identifier \"com.eevee.app\" and certificate leaf = H\"") ? text : nil
    }

    func begin(idle: @escaping @MainActor () -> Bool, close: @escaping @MainActor () -> Void) {
        watching?.cancel()
        watching = Task {
            try? await Task.sleep(for: .seconds(40))
            while !Task.isCancelled {
                if Date.now.timeIntervalSince(asked) > 12 * 3600 { await check() }
                if itself, canInstall, case .found = state, idle() { await install(close: close) }
                try? await Task.sleep(for: .seconds(300))
            }
        }
    }

    func check() async {
        if case .getting = state { return }
        state = .checking
        asked = .now
        var ask = URLRequest(url: URL(string: "https://api.github.com/repos/Maestro2903/eevee/releases/latest")!)
        ask.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        guard let (data, answer) = try? await session.data(for: ask), (answer as? HTTPURLResponse)?.statusCode == 200, let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            state = .failed("GitHub couldn’t be reached. Eevee tries again later.")
            return
        }
        guard let release = Release(d) else { state = .failed("The newest release isn’t complete yet. Eevee tries again later."); return }
        state = Release.newer(release.version, than: version) ? .found(release) : .newest
    }

    func install(close: @MainActor () -> Void) async {
        guard case .found(let release) = state else { return }
        state = .getting(release.version)
        do {
            try await replace(with: release)
            try reopen()
            Brain.note("updated to \(release.version), and opening again")
            close()
        } catch {
            Brain.note("the update to \(release.version) failed: \(error.localizedDescription)")
            state = .failed(error.localizedDescription)
        }
    }

    func replace(with release: Release) async throws {
        guard let rule, canInstall else { throw Wrong("This copy can’t update itself. Get the new one from GitHub.") }
        let room = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        defer { try? FileManager.default.removeItem(at: room) }
        let zip = room.appending(path: "new.zip"), out = room.appending(path: "new")
        let (came, answer) = try await session.download(from: release.zip)
        try FileManager.default.moveItem(at: came, to: zip)
        guard (answer as? HTTPURLResponse)?.statusCode == 200 else { throw Wrong("The update couldn’t be downloaded. Eevee tries again later.") }
        try await Self.open(zip, into: out, sha: release.sha)
        let new = out.appending(path: "Eevee.app")
        try await Self.trust(new, rule: rule, version: release.version)
        _ = try FileManager.default.replaceItemAt(app, withItemAt: new)
    }

    @concurrent private nonisolated static func open(_ zip: URL, into out: URL, sha: String) async throws {
        let found = SHA256.hash(data: try Data(contentsOf: zip, options: .mappedIfSafe)).map { String(format: "%02x", $0) }.joined()
        guard found == sha else { throw Wrong("The update was damaged on the way, so it wasn’t used.") }
        let ditto = Process()
        ditto.executableURL = URL(filePath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", zip.path, out.path]
        try ditto.run()
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else { throw Wrong("The update couldn’t be opened.") }
    }

    @concurrent nonisolated static func trust(_ new: URL, rule: String, version: String) async throws {
        var code: SecStaticCode?, must: SecRequirement?
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        guard SecRequirementCreateWithString(rule as CFString, [], &must) == errSecSuccess, let must, SecStaticCodeCreateWithPath(new as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, flags, must) == errSecSuccess else { throw Wrong("The update isn’t signed by the people who made this copy, so it wasn’t used.") }
        let info = NSDictionary(contentsOf: new.appending(path: "Contents/Info.plist"))
        guard info?["CFBundleShortVersionString"] as? String == version else { throw Wrong("The update isn’t the version it says it is, so it wasn’t used.") }
        let needs = (info?["LSMinimumSystemVersion"] as? String ?? "0").split(separator: ".").map { Int($0) ?? 0 } + [0, 0]
        guard ProcessInfo.processInfo.isOperatingSystemAtLeast(.init(majorVersion: needs[0], minorVersion: needs[1], patchVersion: 0)) else { throw Wrong("Version \(version) needs a newer macOS.") }
    }

    private func reopen() throws {
        let waiting = Process()
        waiting.executableURL = URL(filePath: "/bin/sh")
        waiting.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; exec /usr/bin/open \"$2\"", "sh", String(ProcessInfo.processInfo.processIdentifier), app.path]
        try waiting.run()
    }

    func welcome() -> String? {
        let before = UserDefaults.own.string(forKey: "lastVersion")
        UserDefaults.own.set(version, forKey: "lastVersion")
        guard let before, Release.newer(version, than: before) else { return nil }
        return "Eevee was updated to \(version)."
    }
}
