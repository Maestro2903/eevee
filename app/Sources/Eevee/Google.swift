import AppKit
import CryptoKit
import Foundation

struct GoogleAccess: Codable, Equatable {
    var client, secret, refresh, lock, address: String

    static let making = URL(string: "https://console.cloud.google.com/auth/overview/personal")!
    static let turningOn = URL(string: "https://console.cloud.google.com/flows/enableapi?apiid=gmail.googleapis.com,calendar-json.googleapis.com")!
    static let scopes = ["https://www.googleapis.com/auth/gmail.readonly", "https://www.googleapis.com/auth/gmail.send", "https://www.googleapis.com/auth/calendar.events"]
    private static let tokens = URL(string: "https://oauth2.googleapis.com/token")!

    static func read() -> GoogleAccess? { UserDefaults.demo ? nil : try? JSONDecoder().decode(GoogleAccess.self, from: Data(Keychain.read(.google).utf8)) }
    @discardableResult func keep() -> Bool { (try? JSONEncoder().encode(self)).map { Keychain.write(.google, String(decoding: $0, as: UTF8.self)) } ?? false }

    static func wrong(client: String) -> String? {
        if client.isEmpty { return nil }
        if client.hasPrefix("GOCSPX-") { return "That’s the Client secret. It goes in the other box." }
        return client.wholeMatch(of: #/[A-Za-z0-9._-]+\.apps\.googleusercontent\.com/#) == nil ? "A Client ID ends in .apps.googleusercontent.com. Copy the whole of it." : nil
    }

    static func wrong(secret: String) -> String? {
        if secret.isEmpty { return nil }
        if secret.contains(".apps.googleusercontent.com") { return "That’s the Client ID. It goes in the other box." }
        return secret.count < 16 || secret.contains(where: \.isWhitespace) ? "That’s too short for a Client secret. Copy the whole of it." : nil
    }

    static func mistake(client: String, secret: String) -> String? {
        client.isEmpty || secret.isEmpty ? "Both codes are needed." : wrong(client: client) ?? wrong(secret: secret)
    }

    static func codes(in text: String) -> (client: String?, secret: String?) {
        if let file = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any], let inside = (file["installed"] ?? file["web"]) as? [String: Any] ?? (file["client_id"] == nil ? nil : file) {
            return (inside["client_id"] as? String, inside["client_secret"] as? String)
        }
        return (text.firstMatch(of: #/[A-Za-z0-9_-]+\.apps\.googleusercontent\.com/#).map { String($0.output) }, text.firstMatch(of: #/GOCSPX-[A-Za-z0-9_-]+/#).map { String($0.output) })
    }

    static func asks(_ proof: Proof, client: String, back: String) -> URL {
        var ask = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        ask.queryItems = [
            .init(name: "client_id", value: client), .init(name: "redirect_uri", value: back), .init(name: "response_type", value: "code"), .init(name: "scope", value: scopes.joined(separator: " ")),
            .init(name: "access_type", value: "offline"), .init(name: "prompt", value: "consent"), .init(name: "state", value: proof.state),
            .init(name: "code_challenge", value: proof.challenge), .init(name: "code_challenge_method", value: "S256"),
        ]
        return ask.url!
    }

    static func signIn(client: String, secret: String, _ session: URLSession = .shared, open: @MainActor (URL) -> Void) async throws -> GoogleAccess {
        let proof = Proof(), door = Doorbell(path: "/google", to: "Google")
        defer { door.close() }
        let back = "http://127.0.0.1:\(try await door.open())/google"
        await open(asks(proof, client: client, back: back))
        let said = try await door.ring()
        guard said["state"] == proof.state else { throw SignInProblem.odd("The answer didn’t belong to this sign-in, so it wasn’t used. Try again.") }
        guard said["error"] == nil, let code = said["code"], !code.isEmpty else { throw SignInProblem.declined }
        var r = URLRequest(url: tokens, timeoutInterval: 30)
        r.httpMethod = "POST"
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var form = URLComponents()
        form.queryItems = [.init(name: "grant_type", value: "authorization_code"), .init(name: "client_id", value: client), .init(name: "client_secret", value: secret),
                           .init(name: "code", value: code), .init(name: "code_verifier", value: proof.secret), .init(name: "redirect_uri", value: back)]
        r.httpBody = Data((form.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B").utf8)
        let (data, reply) = try await session.data(for: r)
        let given = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard (reply as? HTTPURLResponse)?.statusCode == 200, let refresh = given["refresh_token"] as? String else {
            throw SignInProblem.odd(given["error"] as? String == "invalid_client" ? "Google doesn’t know that Client ID and secret. Copy both again." : "Google couldn’t finish the sign-in. Try again.")
        }
        let allowed = Set((given["scope"] as? String ?? "").split(separator: " ").map(String.init))
        guard scopes.allSatisfy(allowed.contains) else { throw SignInProblem.odd("Eevee wasn’t allowed to use everything it needs. Try again and tick every box.") }
        return GoogleAccess(client: client, secret: secret, refresh: refresh, lock: Proof.random(32), address: "")
    }

    func sealed() throws -> String {
        guard let key = Data(web: lock) else { throw SignInProblem.odd("The lock is broken. Connect Google again.") }
        let inside = try JSONSerialization.data(withJSONObject: ["client": client, "secret": secret, "refresh": refresh])
        let box = try AES.GCM.seal(inside, using: SymmetricKey(data: key), authenticating: Data("eevee google 1".utf8))
        return (Data(box.nonce) + box.ciphertext + box.tag).web
    }
}

@MainActor @Observable
final class GoogleLink {
    enum State: Equatable { case idle, looking, busy(String), old, failed(String) }
    static let needs = 2, newest = 3
    private(set) var outdated = false
    private(set) var page: URL?
    private(set) var state = State.idle
    private(set) var access: GoogleAccess?
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private var waiting: GoogleAccess?
    @ObservationIgnored private var work: Task<Void, Never>?
    private let relay: () -> RelaySetup.Relay?
    private let session: URLSession

    init(session: URLSession = .shared, access: GoogleAccess? = nil, relay: @escaping () -> RelaySetup.Relay? = { RelaySetup.read(RelaySetup(token: "").kept) }) { (self.session, self.access, self.relay) = (session, access, relay) }

    var hasRelay: Bool { relay().map { !$0.url.isEmpty } ?? false }
    var canGoOn: Bool { waiting != nil }

    func connect(client: String, secret: String, open: @escaping @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) }) {
        let client = client.trimmingCharacters(in: .whitespacesAndNewlines), secret = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        if let wrong = GoogleAccess.mistake(client: client, secret: secret) { state = .failed(wrong); return }
        state = .busy("Waiting for your browser")
        work?.cancel()
        work = Task {
            defer { page = nil }
            do {
                waiting = try await GoogleAccess.signIn(client: client, secret: secret, session) { self.page = $0; open($0) }
                page = nil
                NSApp?.activate()
                await store()
            } catch is CancellationError {} catch { if !Task.isCancelled { state = .failed(error.localizedDescription) } }
        }
    }

    func openAgain() { if let page { NSWorkspace.shared.open(page) } }

    func goOn() { work?.cancel(); work = Task { await store() } }

    func cancel() { work?.cancel(); (waiting, page, state) = (nil, nil, .idle) }

    func again(_ access: GoogleAccess?) { self.access = access }
    func pretend(_ state: State) { self.state = state }

    func look() {
        guard hasRelay, access == nil, waiting == nil else { return }
        state = .looking
        work?.cancel()
        work = Task {
            let version = await version()
            guard !Task.isCancelled else { return }
            state = version.map { $0 < Self.needs } == true ? .old : version == nil ? .failed("Your relay couldn’t be reached. Check your connection.") : .idle
        }
    }

    func updated() {
        guard access == nil else {
            Task {
                for _ in 0..<30 {
                    if let there = await version(), there >= Self.newest { outdated = false; return }
                    try? await Task.sleep(for: .seconds(2))
                }
            }
            return
        }
        state = .looking
        work?.cancel()
        work = Task {
            for _ in 0..<30 {
                if let there = await version(), there >= Self.needs {
                    if waiting != nil { await store() } else { state = .idle }
                    return
                }
                try? await Task.sleep(for: .seconds(2))
                if Task.isCancelled { return }
            }
            state = .failed("Cloudflare is still putting the update in place. Try again in a minute.")
        }
    }

    private func version() async -> Int? {
        guard let relay = relay(), let url = URL(string: relay.url + "/health") else { return nil }
        let r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        guard let (data, _) = try? await session.data(for: r), let said = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return said["version"] as? Int
    }

    private func store() async {
        guard var new = waiting else { return }
        state = .busy("Locking it on your Cloudflare")
        do {
            _ = try await ask("PUT", new, ["sealed": new.sealed()])
            new.address = try await ask("POST", new, ["do": "me"])["address"] as? String ?? ""
            guard new.keep() else { throw SignInProblem.odd("The keychain didn’t take it. Unlock it, then try again.") }
            (access, waiting, state) = (new, nil, .idle)
            onChange?()
        } catch Old.relay { state = .old } catch { state = .failed(error.localizedDescription) }
    }

    func plans(from: Date, to: Date) async throws -> [Plan] {
        guard let access else { return [] }
        let clock = ISO8601DateFormatter()
        clock.timeZone = .current
        let said = try await ask("POST", access, ["do": "events", "from": clock.string(from: from), "to": clock.string(from: to)])
        return (said["items"] as? [[String: Any]] ?? []).compactMap(Plan.init(google:))
    }

    func add(_ title: String, start: Date, minutes: Int, place: String, guests: [String]) async throws -> Plan {
        guard let access else { throw SignInProblem.odd("Google isn’t connected. Connect it in Settings, under Accounts.") }
        let clock = ISO8601DateFormatter()
        clock.timeZone = .current
        let said = try await ask("POST", access, ["do": "event_add", "title": title, "start": clock.string(from: start), "end": clock.string(from: start.addingTimeInterval(Double(max(1, minutes)) * 60)),
                                                  "zone": TimeZone.current.identifier, "where": place, "guests": guests])
        guard let made = (said["event"] as? [String: Any]).flatMap(Plan.init(google:)) else { throw SignInProblem.odd("Google didn’t say whether it was added. Look in your calendar before trying again.") }
        return made
    }

    func check() {
        guard access != nil else { return }
        Task { if let there = await version() { outdated = there < Self.newest } }
    }

    func change(_ plan: Plan, _ edit: PlanEdit) async throws {
        guard let access else { throw SignInProblem.odd("Google isn’t connected any more, so change it in Google Calendar.") }
        if let there = await version(), there < Self.newest {
            outdated = true
            throw SignInProblem.odd("Your relay needs an update before Eevee can change events. It’s in Settings, under Accounts, Google.")
        }
        var what: [String: Any] = ["do": "event_edit", "id": plan.id]
        if edit.title != plan.title { what["title"] = edit.title }
        if edit.place != plan.place { what["where"] = edit.place }
        if edit.guests != plan.guests { what["guests"] = edit.guests }
        if edit.start != plan.start || edit.end != plan.end || edit.allDay != plan.allDay {
            let clock = ISO8601DateFormatter()
            clock.timeZone = .current
            if edit.allDay { clock.formatOptions = [.withFullDate] }
            what.merge(["start": clock.string(from: edit.start), "end": clock.string(from: edit.end), "zone": TimeZone.current.identifier]) { $1 }
        }
        _ = try await ask("POST", access, what)
    }

    func remove(_ plan: Plan) async throws {
        guard let access else { throw SignInProblem.odd("Google isn’t connected any more, so remove it in Google Calendar.") }
        _ = try await ask("POST", access, ["do": "event_delete", "id": plan.id])
    }

    func disconnect() {
        guard let old = access else { return }
        Keychain.write(.google, "")
        access = nil
        onChange?()
        Task {
            _ = try? await ask("DELETE", old, nil)
            var r = URLRequest(url: URL(string: "https://oauth2.googleapis.com/revoke")!, timeoutInterval: 20)
            r.httpMethod = "POST"
            r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            r.httpBody = Data("token=\(old.refresh.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")".utf8)
            _ = try? await session.data(for: r)
        }
    }

    private enum Old: Error { case relay }

    private func ask(_ method: String, _ access: GoogleAccess, _ body: [String: Any]?) async throws -> [String: Any] {
        guard let relay = relay(), let url = URL(string: relay.url + "/google") else { throw SignInProblem.odd("This needs your relay on Cloudflare. Set it up under iPhone first.") }
        var r = URLRequest(url: url, timeoutInterval: 40)
        r.httpMethod = method
        r.setValue("Bearer \(relay.mac)", forHTTPHeaderField: "Authorization")
        r.setValue(access.lock, forHTTPHeaderField: "X-Eevee-Key")
        if let body { r.httpBody = try JSONSerialization.data(withJSONObject: body) }
        let data: Data, reply: URLResponse
        do { (data, reply) = try await session.data(for: r) } catch is CancellationError { throw CancellationError() } catch { throw SignInProblem.odd("Your relay couldn’t be reached. Check your connection, then try again.") }
        let given = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], status = (reply as? HTTPURLResponse)?.statusCode ?? 0
        if status == 404, given == nil { throw Old.relay }
        guard (200..<300).contains(status) else { throw SignInProblem.odd(given?["problem"] as? String ?? "Your relay refused that. Set it up again, under iPhone.") }
        return given ?? [:]
    }
}
