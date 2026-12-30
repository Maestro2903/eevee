import AppKit
import CryptoKit
import Foundation
import Network

enum SignInProblem: LocalizedError, Equatable {
    case declined, tooLate, noPort, odd(String)
    var errorDescription: String? {
        switch self {
        case .declined: "It wasn’t allowed there, so nothing changed."
        case .tooLate: "The sign-in took too long. Try again."
        case .noPort: "Eevee couldn’t wait for the browser. Try again."
        case .odd(let what): what
        }
    }
}

struct Proof {
    let secret = Proof.random(48), state = Proof.random(24), nonce = Proof.random(24)
    var challenge: String { Data(SHA256.hash(data: Data(secret.utf8))).web }

    static func random(_ bytes: Int) -> String { SymmetricKey(size: .init(bitCount: bytes * 8)).withUnsafeBytes { Data($0) }.web }
}

extension Data {
    var web: String { base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }
    init?(web: String) {
        let text = web.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        self.init(base64Encoded: text + String(repeating: "=", count: (4 - text.count % 4) % 4))
    }
}

final class Doorbell: @unchecked Sendable {
    private let queue = DispatchQueue(label: "eevee.signin")
    private let path: String
    private var listener: NWListener?
    private var waiting: CheckedContinuation<[String: String], Error>?
    private var rung: Result<[String: String], Error>?

    init(path: String) { self.path = path }

    func open() async throws -> UInt16 {
        let how = NWParameters.tcp
        how.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        guard let made = try? NWListener(using: how) else { throw SignInProblem.noPort }
        listener = made
        made.newConnectionHandler = { [weak self] in self?.answer($0) }
        let port: UInt16 = try await withCheckedThrowingContinuation { ready in
            nonisolated(unsafe) var done = false
            made.stateUpdateHandler = { state in
                guard !done else { return }
                switch state {
                case .ready: done = true; ready.resume(returning: made.port?.rawValue ?? 0)
                case .failed, .cancelled: done = true; ready.resume(throwing: SignInProblem.noPort)
                default: break
                }
            }
            made.start(queue: queue)
        }
        return port
    }

    func ring(within secs: Double = 600) async throws -> [String: String] {
        queue.asyncAfter(deadline: .now() + secs) { [weak self] in self?.settle(.failure(SignInProblem.tooLate)) }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { given in
                queue.async { [self] in if let rung { given.resume(with: rung) } else { waiting = given } }
            }
        } onCancel: { queue.async { [weak self] in self?.settle(.failure(CancellationError())) } }
    }

    func close() { queue.async { [self] in listener?.cancel(); listener = nil; settle(.failure(CancellationError())) } }

    private func settle(_ result: Result<[String: String], Error>) {
        guard rung == nil else { return }
        rung = result
        waiting?.resume(with: result)
        waiting = nil
    }

    private func answer(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, _, _ in
            guard let self, let data else { connection.cancel(); return }
            let found = Self.query(String(decoding: data, as: UTF8.self), at: path)
            let body = found == nil ? "Not found" : Self.page
            let head = "HTTP/1.1 \(found == nil ? "404 Not Found" : "200 OK")\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nContent-Security-Policy: default-src 'none'; style-src 'unsafe-inline'\r\nConnection: close\r\n\r\n"
            connection.send(content: Data((head + body).utf8), completion: .contentProcessed { _ in connection.cancel() })
            if let found { settle(.success(found)) }
        }
    }

    static func query(_ request: String, at path: String) -> [String: String]? {
        let first = request.prefix { !$0.isNewline }.split(separator: " ")
        guard first.count == 3, first[0] == "GET", var parts = URLComponents(string: String(first[1])), parts.path == path else { return nil }
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%20")
        return (parts.queryItems ?? []).reduce(into: [:]) { $0[$1.name] = $0[$1.name] ?? $1.value }
    }

    private static let page = "<!doctype html><meta charset=utf-8><title>Eevee</title><style>body{font:17px -apple-system;display:grid;place-items:center;height:90vh;color-scheme:light dark}</style><p>You’re signed in. Go back to Eevee."
}

enum OpenRouterSignIn {
    static func run(_ session: URLSession = .shared, open: @MainActor (URL) -> Void) async throws -> String {
        let proof = Proof(), path = "/callback/" + proof.state, door = Doorbell(path: path)
        defer { door.close() }
        let port = try await door.open()
        var ask = URLComponents(string: "https://openrouter.ai/auth")!
        ask.queryItems = [.init(name: "callback_url", value: "http://localhost:\(port)\(path)"), .init(name: "code_challenge", value: proof.challenge), .init(name: "code_challenge_method", value: "S256"), .init(name: "key_label", value: "Eevee")]
        await open(ask.url!)
        guard let code = try await door.ring()["code"], !code.isEmpty else { throw SignInProblem.declined }
        var r = URLRequest(url: URL(string: "https://openrouter.ai/api/v1/auth/keys")!, timeoutInterval: 30)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: ["code": code, "code_verifier": proof.secret, "code_challenge_method": "S256"])
        let (data, _) = try await session.data(for: r)
        guard let key = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["key"] as? String, key.hasPrefix("sk-or-") else { throw SignInProblem.odd("OpenRouter didn’t give a key. Try again.") }
        return key
    }
}

struct ChatGPTPlan: Codable, Equatable {
    var client: String
    var host: String
    var access: String
    var refresh: String
    var email: String
    var until: Date

    static let issuer = "https://auth.openai.com", needs = "chatgpt.tokens.use.direct", resource = "https://api.openai.com/v1"
    private static let tokens = URL(string: "https://auth.openai.com/api/accounts/oauth/token")!

    static func read() -> ChatGPTPlan? { try? JSONDecoder().decode(ChatGPTPlan.self, from: Data(Keychain.read(.chatgpt).utf8)) }
    @discardableResult func keep() -> Bool { (try? JSONEncoder().encode(self)).map { Keychain.write(.chatgpt, String(decoding: $0, as: UTF8.self)) } ?? false }

    static func asks(_ proof: Proof, host: String, back: String) -> URL {
        var ask = URLComponents(string: issuer + "/api/accounts/authorize")!
        ask.queryItems = [
            .init(name: "client_id", value: "dynamic_agent_client"), .init(name: "agent_name_hint", value: "Eevee"), .init(name: "ext_agent_host_id", value: host),
            .init(name: "response_type", value: "code"), .init(name: "redirect_uri", value: back), .init(name: "scope", value: "openid profile email offline_access resource.invoke \(needs)"),
            .init(name: "resource", value: resource), .init(name: "state", value: proof.state), .init(name: "nonce", value: proof.nonce),
            .init(name: "code_challenge_method", value: "S256"), .init(name: "code_challenge", value: proof.challenge),
        ]
        return ask.url!
    }

    static func signIn(_ session: URLSession = .shared, open: @MainActor (URL) -> Void) async throws -> ChatGPTPlan {
        let proof = Proof(), door = Doorbell(path: "/auth/callback"), host = hostID()
        defer { door.close() }
        let back = "http://127.0.0.1:\(try await door.open())/auth/callback"
        await open(asks(proof, host: host, back: back))
        let said = try await door.ring()
        guard said["state"] == proof.state else { throw SignInProblem.odd("The answer didn’t belong to this sign-in, so it wasn’t used. Try again.") }
        guard said["error"] == nil, let code = said["code"], let client = said["client_id"], client != "dynamic_agent_client" else { throw SignInProblem.declined }
        let given = try await trade(["grant_type": "authorization_code", "client_id": client, "code": code, "code_verifier": proof.secret, "redirect_uri": back, "resource": resource], session)
        guard (given["scope"] as? String ?? "").split(separator: " ").contains(Substring(needs)) else { throw SignInProblem.odd("You’re signed in, but Eevee may not use your plan. Try again and allow it.") }
        let who = try claims(given["id_token"] as? String ?? "", client: client, nonce: proof.nonce)
        guard let made = made(given, client: client, host: host, email: who["email"] as? String ?? "") else { throw SignInProblem.odd("OpenAI’s answer was incomplete. Try again.") }
        return made
    }

    func renewed(_ session: URLSession = .shared) async throws -> ChatGPTPlan {
        let given = try await Self.trade(["grant_type": "refresh_token", "client_id": client, "refresh_token": refresh, "resource": Self.resource], session)
        guard let made = Self.made(given, client: client, host: host, email: email) else { throw SignInProblem.odd("OpenAI’s answer was incomplete.") }
        return made
    }

    static func claims(_ token: String, client: String, nonce: String, now: Date = .now) throws -> [String: Any] {
        let parts = token.split(separator: ".")
        guard parts.count == 3, let data = Data(web: String(parts[1])), let said = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              said["iss"] as? String == issuer, said["aud"] as? String == client || (said["aud"] as? [String])?.contains(client) == true,
              said["nonce"] as? String == nonce, let until = said["exp"] as? Double, until > now.timeIntervalSince1970 else { throw SignInProblem.odd("The sign-in couldn’t be checked, so it wasn’t used. Try again.") }
        return said
    }

    private static func made(_ given: [String: Any], client: String, host: String, email: String) -> ChatGPTPlan? {
        guard let access = given["access_token"] as? String, let refresh = given["refresh_token"] as? String else { return nil }
        return ChatGPTPlan(client: client, host: host, access: access, refresh: refresh, email: email, until: .now.addingTimeInterval(given["expires_in"] as? Double ?? 3600))
    }

    private static func trade(_ form: [String: String], _ session: URLSession) async throws -> [String: Any] {
        var r = URLRequest(url: tokens, timeoutInterval: 30)
        r.httpMethod = "POST"
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var body = URLComponents()
        body.queryItems = form.map { URLQueryItem(name: $0, value: $1) }
        r.httpBody = Data((body.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B").utf8)
        let (data, reply) = try await session.data(for: r)
        let given = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard (reply as? HTTPURLResponse)?.statusCode == 200 else {
            if given["error"] as? String == "invalid_grant" { throw SignInProblem.declined }
            throw SignInProblem.odd("OpenAI couldn’t finish the sign-in. Try again.")
        }
        return given
    }

    private static func hostID() -> String {
        if let known = UserDefaults.own.string(forKey: "chatgptHost") { return known }
        let made = "urn:uuid:" + UUID().uuidString.lowercased()
        UserDefaults.own.set(made, forKey: "chatgptHost")
        return made
    }
}
