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

    private let company: String

    init(path: String, to company: String) { (self.path, self.company) = (path, company) }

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
            let body = found.map { Self.page(self.company, worked: $0["error"] == nil && $0["code"] != nil) } ?? "Not found"
            let head = "HTTP/1.1 \(found == nil ? "404 Not Found" : "200 OK")\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nContent-Security-Policy: default-src 'none'; style-src 'unsafe-inline'; img-src data:; base-uri 'none'; form-action 'none'; frame-ancestors 'none'\r\nX-Content-Type-Options: nosniff\r\nConnection: close\r\n\r\n"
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

    static func page(_ company: String, worked: Bool) -> String {
        let title = worked ? "Signed in to \(company)" : "You’re not signed in"
        let text = worked ? "Eevee is finishing on your Mac.<br>You can close this tab." : "\(company) didn’t let Eevee in, so nothing changed.<br>Go back to Eevee to try again."
        return """
        <!doctype html><html lang=en><meta charset=utf-8><meta name=viewport content="width=device-width"><meta name=color-scheme content="light dark"><title>\(title)</title>
        <link rel=icon href="data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='-90 -90 180 180'%3E%3Cg fill='%23cfb2f0'%3E%3Ccircle r='85'/%3E%3C/g%3E%3Ccircle cx='-29' r='19'/%3E%3Ccircle cx='29' r='19'/%3E%3C/svg%3E">
        <style>
        :root{--page:#fff;--ink:#171717;--soft:#6b6b6b;--line:#e8e8e8}
        @media(prefers-color-scheme:dark){:root{--page:#0e0e0e;--ink:#f2f2f2;--soft:#a0a0a0;--line:#2a2a2a}}
        *{box-sizing:border-box;margin:0}
        body{min-height:100vh;display:grid;place-items:center;padding:48px 24px;background:var(--page);color:var(--ink);font:16px/1.55 -apple-system,BlinkMacSystemFont,system-ui,sans-serif;text-align:center;-webkit-font-smoothing:antialiased}
        main{display:grid;justify-items:center;margin-top:-6vh}
        .eevee{width:132px;height:132px;overflow:visible}
        .eyes{fill:none;stroke:#141114;stroke-width:6.4;stroke-linecap:round;stroke-linejoin:round;transform-origin:0 -2px}
        h1{margin-top:30px;font-size:30px;line-height:1.2;font-weight:600;letter-spacing:-.022em;text-wrap:balance}
        p{margin-top:12px;color:var(--soft);text-wrap:balance}
        @media(prefers-reduced-motion:no-preference){
        .eevee{animation:in .6s cubic-bezier(.2,1.25,.4,1) both}
        h1,p{animation:up .5s .12s cubic-bezier(.2,.8,.2,1) both}p{animation-delay:.18s}
        .eyes{animation:blink 4.6s 1.4s infinite}
        @keyframes in{from{opacity:0;transform:scale(.72)}}
        @keyframes up{from{opacity:0;transform:translateY(8px)}}
        @keyframes blink{0%,4%,100%{transform:scaleY(1)}2%{transform:scaleY(.08)}}}
        </style>
        <main><svg class=eevee viewBox="-90 -90 180 180" role=img aria-label=Eevee><g fill="#cfb2f0"><circle r=62 /><circle cx="21.0" cy="-50.8" r="30"/><circle cx="50.8" cy="-21.0" r="30"/><circle cx="50.8" cy="21.0" r="30"/><circle cx="21.0" cy="50.8" r="30"/><circle cx="-21.0" cy="50.8" r="30"/><circle cx="-50.8" cy="21.0" r="30"/><circle cx="-50.8" cy="-21.0" r="30"/><circle cx="-21.0" cy="-50.8" r="30"/></g><g class=eyes><path d="M-46.8 -10.7L-29.0 -21.8L-23.1 -18.9L-46.8 -4.0L-48.0 3.3L-16.0 -16.8L-15.1 -10.7L-42.9 6.7L-42.4 13.0L-9.7 -7.5L-10.9 -0.2L-35.2 15.1L-28.8 17.7L-11.3 6.7"/><path d="M13.0 -11.8L27.1 -20.7L37.0 -20.3L9.1 -2.7L11.8 2.2L40.3 -15.7L46.3 -12.8L11.7 8.8L18.3 11.3L45.7 -5.8L49.3 -1.5L20.6 16.5L30.6 16.9L45.3 7.6"/></g></svg>
        <h1>\(title)</h1><p>\(text)</p></main></html>
        """
    }
}

enum OpenRouterSignIn {
    static func run(_ session: URLSession = .shared, open: @MainActor (URL) -> Void) async throws -> String {
        let proof = Proof(), path = "/callback/" + proof.state, door = Doorbell(path: path, to: "OpenRouter")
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
        let proof = Proof(), door = Doorbell(path: "/auth/callback", to: "ChatGPT"), host = hostID()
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
