import CryptoKit
import Foundation
import Security

struct OwnKeys: Codable, Equatable {
    struct Other: Codable, Equatable { let id, url: String, models: [String]; var key: String? }
    let speech, voice, language, prompt: String
    private(set) var mind, key, url, speechKey: String
    var model: String
    let answers: Bool?, callsYou: String?
    private(set) var vault: String?
    private(set) var all: [Other]?

    static let places = [
        "claude": "https://api.anthropic.com", "openrouter": "https://openrouter.ai/api/v1", "openai": "https://api.openai.com/v1", "gemini": "https://generativelanguage.googleapis.com/v1beta/openai",
        "nvidia": "https://integrate.api.nvidia.com/v1", "groq": "https://api.groq.com/openai/v1", "opencode": "https://opencode.ai/inference/openai/v1",
    ]
    static let names = ["claude": "Claude", "openrouter": "OpenRouter", "openai": "OpenAI", "gemini": "Gemini", "nvidia": "NVIDIA", "groq": "Groq", "opencode": "OpenCode", "own": "your own AI", "mac": "This iPhone", "deepgram": "Deepgram", "elevenlabs": "ElevenLabs"]

    static let billing = [
        "claude": "https://platform.claude.com/settings/billing", "openrouter": "https://openrouter.ai/settings/credits", "chatgpt": "https://chatgpt.com/settings/usage", "openai": "https://platform.openai.com/settings/organization/billing",
        "gemini": "https://aistudio.google.com/billing", "groq": "https://console.groq.com/settings/billing", "opencode": "https://opencode.ai/console", "deepgram": "https://console.deepgram.com/project/default/billing", "elevenlabs": "https://elevenlabs.io/app/subscription",
    ]

    init?(_ d: [String: Any]) {
        func text(_ key: String) -> String { d[key] as? String ?? "" }
        (mind, key, model) = (text("mind"), text("key"), text("model"))
        (speech, speechKey, voice, language, prompt) = (text("speech"), text("speech_key"), text("voice"), text("language"), text("prompt"))
        (answers, callsYou) = (d["answers"] as? Bool ?? false, String(text("calls_you").prefix(24)))
        let lock = text("vault")
        vault = lock.wholeMatch(of: #/[A-Za-z0-9_-]{43}/#) != nil ? lock : nil
        let locked = vault != nil, every = (d["all"] as? [[String: Any]] ?? []).compactMap { one -> Other? in
            guard let id = one["id"] as? String, Self.places[id] != nil || id == "own" && Self.safe(one["url"] as? String ?? "") != nil else { return nil }
            return Other(id: id, url: Self.places[id] ?? Self.safe(one["url"] as? String ?? "")!, models: (one["models"] as? [String] ?? []).filter { !$0.isEmpty }, key: locked ? nil : one["key"] as? String)
        }
        all = every.isEmpty ? nil : every.filter { locked || $0.id == "own" || $0.key?.isEmpty == false }
        if mind == "own" {
            guard let own = Self.safe(text("url")) else { return nil }
            url = own
        } else {
            guard let place = Self.places[mind], !key.isEmpty || vault != nil else { return nil }
            url = place
        }
        guard !model.isEmpty, speech == "mac" || ["deepgram", "elevenlabs"].contains(speech) && (!speechKey.isEmpty || vault != nil) && voice.wholeMatch(of: #/[A-Za-z0-9-]{3,60}/#) != nil, language.wholeMatch(of: #/[a-z]{2}-[A-Z]{2}/#) != nil else { return nil }
    }

    private static func safe(_ text: String) -> String? {
        guard let own = URL(string: text), own.scheme == "https", own.host() != nil, own.user() == nil else { return nil }
        return own.absoluteString.trimmingCharacters(in: ["/"])
    }

    private static let slots = ["claude": "anthropic"]
    var isWhole: Bool { (speech == "mac" || !speechKey.isEmpty) && (!key.isEmpty || mind == "own") }

    func filled(_ box: [String: String]) -> OwnKeys? {
        var new = self
        new.key = box[Self.slots[mind] ?? mind] ?? ""
        new.speechKey = box[speech] ?? ""
        return new.isWhole ? new : nil
    }

    func thinking(with company: String, _ id: String) -> OwnKeys? {
        if company == mind, !id.isEmpty { var new = self; new.model = id; return new }
        guard let one = all?.first(where: { $0.id == company }), let model = id.isEmpty ? one.models.first : id else { return nil }
        var new = self
        (new.mind, new.url, new.model, new.key) = (one.id, one.url, model, one.key ?? "")
        return new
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

struct CloudKeys {
    let pairing: Pairing, lock: String
    var session = Straight.session()

    static func open(_ sealed: String, _ lock: String) -> [String: String]? {
        func raw(_ text: String) -> Data? {
            let plain = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            return Data(base64Encoded: plain + String(repeating: "=", count: (4 - plain.count % 4) % 4))
        }
        guard let key = raw(lock), key.count == 32, let all = raw(sealed), all.count > 28, let box = try? AES.GCM.SealedBox(combined: all) else { return nil }
        return (try? AES.GCM.open(box, using: SymmetricKey(data: key), authenticating: Data("eevee keys 1".utf8))).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) }
    }

    func fetch() async throws -> [String: String] {
        guard let url = URL(string: pairing.url + "/keys/ai") else { throw CloudJobs.Problem(errorDescription: "The relay’s address is wrong.") }
        var r = URLRequest(url: url, timeoutInterval: 20)
        r.setValue("Bearer \(pairing.access)", forHTTPHeaderField: "Authorization")
        r.setValue("\(pairing.id).\(CloudJobs.pass(pairing.key))", forHTTPHeaderField: "X-Eevee-Phone")
        let data: Data, reply: URLResponse
        do { (data, reply) = try await session.data(for: r) } catch is CancellationError { throw CancellationError() } catch { throw CloudJobs.Problem(errorDescription: "Your Cloudflare couldn’t be reached for the keys. Check your connection.") }
        let said = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard (reply as? HTTPURLResponse)?.statusCode == 200, let sealed = said["sealed"] as? String else { throw CloudJobs.Problem(errorDescription: said["problem"] as? String ?? "Your Cloudflare couldn’t give the keys. Try again in a moment.") }
        guard let box = Self.open(sealed, lock) else { throw CloudJobs.Problem(errorDescription: "This iPhone can’t open the keys any more. Open Eevee on your Mac once, near this iPhone.") }
        return box
    }
}
