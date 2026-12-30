import Foundation

enum Service: String, CaseIterable, Identifiable {
    case claude, deepgram, cloudflare
    var id: String { rawValue }

    var name: String { switch self { case .claude: "Claude"; case .deepgram: "Deepgram"; case .cloudflare: "Cloudflare" } }
    var icon: String { switch self { case .claude: "brain"; case .deepgram: "mic"; case .cloudflare: "phone" } }

    var about: String {
        switch self {
        case .claude: "Thinks. It understands you, writes and decides what to do."
        case .deepgram: "Hears you, and gives Eevee its voice."
        case .cloudflare: "Joins your iPhone to this Mac, wherever you are. Free."
        }
    }

    var steps: String {
        switch self {
        case .claude: "Sign in, choose Create Key, and copy it. Add a few dollars of credit under Billing, or it can’t answer."
        case .deepgram: "Sign up, choose Create a New API Key, and copy it. New accounts come with free credit."
        case .cloudflare: "Everything is filled in already. Choose Continue to summary, then Create Token, and copy it."
        }
    }

    var page: URL {
        switch self {
        case .claude: URL(string: "https://platform.claude.com/settings/keys")!
        case .deepgram: URL(string: "https://console.deepgram.com/project/default/keys")!
        case .cloudflare: Self.tokenPage
        }
    }
    var billing: URL? { switch self { case .claude: URL(string: "https://platform.claude.com/settings/billing"); case .deepgram: URL(string: "https://console.deepgram.com/project/default/billing"); case .cloudflare: nil } }

    private static let tokenPage: URL = {
        var c = URLComponents(string: "https://dash.cloudflare.com/profile/api-tokens")!
        c.queryItems = [.init(name: "permissionGroupKeys", value: #"[{"key":"workers_scripts","type":"edit"},{"key":"account_settings","type":"read"}]"#),
                        .init(name: "accountId", value: "*"), .init(name: "zoneId", value: "all"), .init(name: "name", value: "Eevee")]
        return c.url!
    }()

    static func whose(_ key: String) -> Service? {
        if key.hasPrefix("sk-ant-") { return .claude }
        if key.hasPrefix("cfut_") || key.hasPrefix("cfat_") { return .cloudflare }
        if key.wholeMatch(of: #/[0-9a-f]{40}/#) != nil { return .deepgram }
        return nil
    }

    static func mistake(_ key: String, for service: Service) -> String? {
        if key.isEmpty { return "Nothing was copied. Copy the key first, then choose Paste." }
        if key.hasPrefix("cfk_") { return "That’s your Global API Key, which can do anything on your account. Eevee needs a token that can’t. Use the button to make one." }
        if key.hasPrefix("sk-ant-admin") { return "That’s an admin key, which can’t talk to Claude. Make an ordinary one." }
        if key.contains(where: \.isWhitespace) || key.count < 20 || key.count > 400 { return "That doesn’t look like a key. Copy the whole of it, and nothing else." }
        if let whose = whose(key), whose != service { return "That’s a \(whose.name) key, and this needs a \(service.name) one." }
        if service == .claude, whose(key) != .claude { return "That isn’t a Claude key. Those begin with sk-ant-." }
        return nil
    }

    static func hint(_ key: String) -> String { key.count > 12 ? "…" + key.suffix(4) : "" }
}

struct KeyCheck: Sendable {
    enum Result: Equatable, Sendable { case works, refused, noCredit, notAllowed, unreachable }

    var session = URLSession.shared

    func check(_ service: Service, _ key: String) async -> Result {
        var r: URLRequest
        switch service {
        case .claude:
            r = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
            r.setValue(key, forHTTPHeaderField: "x-api-key")
            r.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            r.httpBody = try? JSONSerialization.data(withJSONObject: ["model": "claude-haiku-5-5", "max_tokens": 1, "thinking": ["type": "disabled"], "messages": [["role": "user", "content": "Hi"]]] as [String: Any])
        case .deepgram:
            r = URLRequest(url: URL(string: "https://api.deepgram.com/v1/speak?model=aura-2-thalia-en&encoding=linear16&sample_rate=8000")!)
            r.setValue("Token \(key)", forHTTPHeaderField: "Authorization")
            r.httpBody = try? JSONSerialization.data(withJSONObject: ["text": "Hi"])
        case .cloudflare: return .works
        }
        r.httpMethod = "POST"
        r.timeoutInterval = 20
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        guard let (data, reply) = try? await session.data(for: r), let code = (reply as? HTTPURLResponse)?.statusCode else { return .unreachable }
        return Self.meaning(code, String(decoding: data.prefix(2000), as: UTF8.self))
    }

    static func meaning(_ code: Int, _ body: String) -> Result {
        let said = body.lowercased()
        switch code {
        case 200..<300, 429: return .works
        case 402: return .noCredit
        case _ where said.contains("credit balance") || said.contains("insufficient") && said.contains("credit") || said.contains("payment_required"): return .noCredit
        case 401: return .refused
        case 403: return .notAllowed
        case 400: return said.contains("api key") || said.contains("x-api-key") || said.contains("credentials") ? .refused : .works
        default: return .unreachable
        }
    }

    static func words(_ result: Result, _ service: Service) -> String? {
        switch result {
        case .works: nil
        case .refused: "\(service.name) doesn’t know this key. It may be cut off, or deleted. Make a new one and paste it."
        case .noCredit: "The key is right, but there’s no credit on your \(service.name) account. Add some, then check again."
        case .notAllowed: "This key isn’t allowed to do what Eevee needs. Make one with the usual permissions."
        case .unreachable: "\(service.name) couldn’t be reached. Check your connection, then try again."
        }
    }
}
