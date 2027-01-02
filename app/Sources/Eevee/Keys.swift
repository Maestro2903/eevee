import Foundation

enum Service: String, CaseIterable, Identifiable {
    case claude, openrouter, chatgpt, openai, gemini, nvidia, groq, opencode, own
    case deepgram, elevenlabs, mac
    case cloudflare
    var id: String { rawValue }

    static let minds: [Service] = [.claude, .openrouter, .chatgpt, .openai, .gemini, .nvidia, .groq, .opencode, .own]
    static let speakers: [Service] = [.deepgram, .elevenlabs, .mac]
    var thinks: Bool { Self.minds.contains(self) }
    static let agents: [Service] = [.claude, .openrouter, .openai, .gemini, .groq]
    var speaks: Bool { Self.speakers.contains(self) }
    func travels(_ address: String) -> Bool { self != .chatgpt && (self != .own || address.hasPrefix("https://")) }
    var signsIn: Bool { self == .openrouter || self == .chatgpt }
    var kept: Keychain.Key { switch self { case .claude: .anthropic; case .cloudflare, .mac: .phones; default: Keychain.Key(rawValue: rawValue)! } }
    var takesKey: Bool { self != .chatgpt && self != .own && self != .mac }

    var name: String {
        switch self {
        case .claude: "Claude"
        case .openrouter: "OpenRouter"
        case .chatgpt: "ChatGPT plan"
        case .openai: "OpenAI"
        case .gemini: "Gemini"
        case .nvidia: "NVIDIA"
        case .groq: "Groq"
        case .opencode: "OpenCode"
        case .own: "Your own address"
        case .deepgram: "Deepgram"
        case .elevenlabs: "ElevenLabs"
        case .mac: "This Mac"
        case .cloudflare: "Cloudflare"
        }
    }
    var logo: String { switch self { case .chatgpt: "openai"; case .own: "ollama"; default: rawValue } }

    var about: String {
        switch self {
        case .claude: "Eevee was made for it, and only Claude can click and type in your apps."
        case .openrouter: "One account for Claude, GPT, Gemini and hundreds more. Some are free."
        case .chatgpt: "Uses the ChatGPT plan you already pay for. This is new at OpenAI and may change."
        case .openai: "GPT models, paid by use."
        case .gemini: "Google’s models. There’s a free tier with limits."
        case .nvidia: "Open models, free to try. It can’t search the web."
        case .groq: "Open models, very fast. It can’t see pictures or your screen, and its free plan is too small for Eevee."
        case .opencode: "GPT, Claude, Gemini and open models on one bill, paid by use. It can’t search the web."
        case .own: "Ollama, LM Studio, or any service that speaks OpenAI’s format. It can’t search the web."
        case .deepgram: "Hears you, and gives Eevee its voice."
        case .elevenlabs: "Hears you, and speaks in any voice from your ElevenLabs account."
        case .mac: "Hears you and speaks without a key. Free, and the sound never leaves your Mac."
        case .cloudflare: "Keeps your keys, locked, and joins your phone to this Mac. Free."
        }
    }

    var steps: String {
        switch self {
        case .claude: "Sign in, choose Create Key, and copy it. Add a few dollars of credit under Billing, or it can’t answer."
        case .openrouter: "Sign in and approve Eevee. There’s nothing to copy. Add a little credit there, unless you choose a free model."
        case .chatgpt: "Sign in and allow Eevee to use your plan. You can set a limit, or stop it, in ChatGPT’s own settings."
        case .openai: "Sign in, choose Create new secret key, and copy it. It needs credit of its own. A ChatGPT plan doesn’t pay for it."
        case .gemini: "Sign in with Google, choose Create API key, and copy it."
        case .nvidia: "Sign up, choose Generate API Key, and copy it."
        case .groq: "Sign up, choose Create API Key, and copy it."
        case .opencode: "Sign in, add credit under Billing, then create an API key and copy it."
        case .own: "Start the server first, then put its address here. For Ollama that’s http://localhost:11434/v1."
        case .deepgram: "Sign up, choose Create a New API Key, and copy it. New accounts come with free credit."
        case .elevenlabs: "Sign up, choose Create Key, and copy it. Allow Text to Speech, Speech to Text and reading Voices."
        case .mac: ""
        case .cloudflare: "Everything is filled in already. Choose Continue to summary, then Create Token, and copy it."
        }
    }

    var page: URL {
        switch self {
        case .claude: URL(string: "https://platform.claude.com/settings/keys")!
        case .openrouter: URL(string: "https://openrouter.ai/settings/keys")!
        case .chatgpt: URL(string: "https://chatgpt.com/settings/usage")!
        case .openai: URL(string: "https://platform.openai.com/api-keys")!
        case .gemini: URL(string: "https://aistudio.google.com/apikey")!
        case .nvidia: URL(string: "https://build.nvidia.com/settings/api-keys")!
        case .groq: URL(string: "https://console.groq.com/keys")!
        case .opencode: URL(string: "https://opencode.ai/console")!
        case .own: URL(string: "https://docs.ollama.com/api/openai-compatibility")!
        case .deepgram: URL(string: "https://console.deepgram.com/project/default/keys")!
        case .elevenlabs: URL(string: "https://elevenlabs.io/app/settings/api-keys")!
        case .mac: URL(string: "https://support.apple.com/guide/mac-help/mchlp2290/mac")!
        case .cloudflare: Self.tokenPage
        }
    }
    var billing: URL? {
        switch self {
        case .claude: URL(string: "https://platform.claude.com/settings/billing")
        case .openrouter: URL(string: "https://openrouter.ai/settings/credits")
        case .chatgpt: URL(string: "https://chatgpt.com/settings/usage")
        case .openai: URL(string: "https://platform.openai.com/settings/organization/billing")
        case .gemini: URL(string: "https://aistudio.google.com/billing")
        case .groq: URL(string: "https://console.groq.com/settings/billing")
        case .opencode: URL(string: "https://opencode.ai/console")
        case .deepgram: URL(string: "https://console.deepgram.com/project/default/billing")
        case .elevenlabs: URL(string: "https://elevenlabs.io/app/subscription")
        case .nvidia, .own, .mac, .cloudflare: nil
        }
    }

    var address: String {
        switch self {
        case .claude: "https://api.anthropic.com/v1"
        case .openrouter: "https://openrouter.ai/api/v1"
        case .chatgpt, .openai: "https://api.openai.com/v1"
        case .gemini: "https://generativelanguage.googleapis.com/v1beta/openai"
        case .nvidia: "https://integrate.api.nvidia.com/v1"
        case .groq: "https://api.groq.com/openai/v1"
        case .opencode: "https://opencode.ai/inference/openai/v1"
        default: ""
        }
    }
    var usual: String {
        switch self {
        case .claude: "claude-haiku-5-5"
        case .openrouter: "anthropic/claude-haiku-5.5"
        case .chatgpt: "gpt-6.2-sol"
        case .openai: "gpt-6-luna"
        case .gemini: "gemini-3.5-flash-lite"
        case .nvidia: "nvidia/nemotron-3.5-super-vl-120b-a12b"
        case .groq: "openai/gpt-oss-120b"
        case .opencode: "claude-haiku-5-5"
        default: ""
        }
    }

    private static let tokenPage: URL = {
        var c = URLComponents(string: "https://dash.cloudflare.com/profile/api-tokens")!
        c.queryItems = [.init(name: "permissionGroupKeys", value: #"[{"key":"workers_scripts","type":"edit"},{"key":"account_settings","type":"read"}]"#),
                        .init(name: "accountId", value: "*"), .init(name: "zoneId", value: "all"), .init(name: "name", value: "Eevee")]
        return c.url!
    }()

    static func whose(_ key: String) -> Service? {
        if key.hasPrefix("sk-ant-") { return .claude }
        if key.hasPrefix("sk-or-") { return .openrouter }
        if key.wholeMatch(of: #/sk_[0-9a-f]{40,64}/#) != nil { return .elevenlabs }
        if key.hasPrefix("sk-") { return .openai }
        if key.hasPrefix("AIza") { return .gemini }
        if key.hasPrefix("nvapi-") { return .nvidia }
        if key.hasPrefix("gsk_") { return .groq }
        if key.hasPrefix("cfut_") || key.hasPrefix("cfat_") { return .cloudflare }
        if key.wholeMatch(of: #/[0-9a-f]{40}/#) != nil { return .deepgram }
        return nil
    }

    static func mistake(_ key: String, for service: Service) -> String? {
        if key.isEmpty { return "There’s no key yet. Copy it first, then paste it here." }
        if key.hasPrefix("cfk_") { return "That’s your Global API Key, which can do anything on your account. Eevee needs a token that can’t. Use the button to make one." }
        if key.hasPrefix("sk-ant-admin") { return "That’s an admin key, which can’t talk to Claude. Make an ordinary one." }
        if key.hasPrefix("sk-ant-oat") { return "That’s from a Claude Pro or Max plan. Anthropic doesn’t let other apps use those, so make an API key with the button." }
        if key.contains(where: \.isWhitespace) || key.count < 20 || key.count > 400 { return "That doesn’t look like a key. Copy the whole of it, and nothing else." }
        if let whose = whose(key), whose != service, !(service == .opencode && whose == .openai) { return "That’s a \(whose.name) key, and this needs a \(service.name) one." }
        if service == .claude, whose(key) != .claude { return "That isn’t a Claude key. Those begin with sk-ant-." }
        return nil
    }

    static func hint(_ key: String) -> String { key.count > 12 ? "…" + key.suffix(4) : "" }

    static func safeAddress(_ text: String) -> URL? {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), let host = url.host()?.lowercased(), url.user() == nil, url.query() == nil, url.fragment() == nil else { return nil }
        if url.scheme == "https" { return url }
        let near = host == "localhost" || host.hasSuffix(".local") || host.wholeMatch(of: #/(127|10)(\.\d{1,3}){3}|192\.168(\.\d{1,3}){2}|172\.(1[6-9]|2\d|3[01])(\.\d{1,3}){2}/#) != nil
        return url.scheme == "http" && near ? url : nil
    }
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
        case .openrouter, .gemini, .nvidia, .groq, .opencode:
            r = URLRequest(url: URL(string: service.address + "/chat/completions")!)
            r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            r.httpBody = try? JSONSerialization.data(withJSONObject: ["model": service.usual, "max_tokens": 16, "messages": [["role": "user", "content": "Hi"]]] as [String: Any])
        case .openai:
            r = URLRequest(url: URL(string: service.address + "/responses")!)
            r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            r.httpBody = try? JSONSerialization.data(withJSONObject: ["model": service.usual, "input": "Hi", "max_output_tokens": 16, "store": false] as [String: Any])
        case .elevenlabs:
            r = URLRequest(url: URL(string: "https://api.elevenlabs.io/v1/text-to-speech/\(Voices.usual)?output_format=pcm_16000")!)
            r.setValue(key, forHTTPHeaderField: "xi-api-key")
            r.httpBody = try? JSONSerialization.data(withJSONObject: ["text": "Hi", "model_id": "eleven_flash_v2_5"])
        case .cloudflare, .chatgpt, .own, .mac: return .works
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
        case 200..<300: return .works
        case 402: return .noCredit
        case _ where said.contains("insufficient_quota") || said.contains("quota_exceeded") || said.contains("insufficient credits"): return .noCredit
        case 429: return .works
        case _ where said.contains("credit balance") || said.contains("insufficient") && said.contains("credit") || said.contains("payment_required"): return .noCredit
        case 401: return .refused
        case 403: return .notAllowed
        case 400: return said.contains("api key") || said.contains("x-api-key") || said.contains("api_key") || said.contains("credentials") ? .refused : .works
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
