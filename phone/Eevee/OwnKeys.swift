import Foundation
import Security

struct OwnKeys: Codable, Equatable {
    let mind, key, url, speech, speechKey, voice, language, prompt: String
    var model: String
    let answers: Bool?, callsYou: String?

    static let places = [
        "claude": "https://api.anthropic.com", "openrouter": "https://openrouter.ai/api/v1", "openai": "https://api.openai.com/v1", "gemini": "https://generativelanguage.googleapis.com/v1beta/openai",
        "nvidia": "https://integrate.api.nvidia.com/v1", "groq": "https://api.groq.com/openai/v1", "opencode": "https://opencode.ai/inference/openai/v1",
    ]
    static let names = ["claude": "Claude", "openrouter": "OpenRouter", "openai": "OpenAI", "gemini": "Gemini", "nvidia": "NVIDIA", "groq": "Groq", "opencode": "OpenCode", "own": "your own AI", "deepgram": "Deepgram", "elevenlabs": "ElevenLabs"]

    init?(_ d: [String: Any]) {
        func text(_ key: String) -> String { d[key] as? String ?? "" }
        (mind, key, model) = (text("mind"), text("key"), text("model"))
        (speech, speechKey, voice, language, prompt) = (text("speech"), text("speech_key"), text("voice"), text("language"), text("prompt"))
        (answers, callsYou) = (d["answers"] as? Bool ?? false, String(text("calls_you").prefix(24)))
        if mind == "own" {
            guard let own = URL(string: text("url")), own.scheme == "https", own.host() != nil, own.user() == nil else { return nil }
            url = own.absoluteString.trimmingCharacters(in: ["/"])
        } else {
            guard let place = Self.places[mind], !key.isEmpty else { return nil }
            url = place
        }
        guard !model.isEmpty, ["deepgram", "elevenlabs"].contains(speech), !speechKey.isEmpty, voice.wholeMatch(of: #/[A-Za-z0-9-]{3,60}/#) != nil, language.wholeMatch(of: #/[a-z]{2}-[A-Z]{2}/#) != nil else { return nil }
    }

    var thinks: String { Self.names[mind] ?? mind }
    var speaks: String { Self.names[speech] ?? speech }
}

extension Keep {
    private static let safe: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "com.eevee.phone", kSecAttrAccount: "keys", kSecAttrSynchronizable: false]

    static func readKeys() -> OwnKeys? {
        var q = safe
        q[kSecReturnData] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return try? JSONDecoder().decode(OwnKeys.self, from: data)
    }

    @discardableResult
    static func writeKeys(_ keys: OwnKeys?) -> Bool {
        SecItemDelete(safe as CFDictionary)
        guard let keys, let data = try? JSONEncoder().encode(keys) else { return keys == nil }
        var q = safe
        q[kSecValueData] = data
        #if targetEnvironment(simulator)
        q[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        #else
        q[kSecAttrAccessible] = kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly
        #endif
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }
}

final class Straight: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? { nil }

    static func session(_ classes: [AnyClass] = []) -> URLSession {
        let c = URLSessionConfiguration.ephemeral
        (c.urlCache, c.httpCookieStorage, c.httpShouldSetCookies, c.urlCredentialStorage) = (nil, nil, false, nil)
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.tlsMinimumSupportedProtocolVersion = .TLSv12
        c.timeoutIntervalForRequest = 60
        if !classes.isEmpty { c.protocolClasses = classes }
        return URLSession(configuration: c, delegate: Straight(), delegateQueue: nil)
    }
}
