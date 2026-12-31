import Foundation
import Security

enum Keychain {
    enum Key: String, CaseIterable { case deepgram, anthropic, spotify, gmail, phones, plugs, openrouter, chatgpt, openai, gemini, nvidia, groq, opencode, own, elevenlabs, google, browserbase, vault, chats, logins, cloudflare }
    nonisolated(unsafe) static var vault: VaultValues?

    private static func query(_ key: Key, in service: String = "com.eevee.app") -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword,
         kSecAttrService: service,
         kSecAttrAccount: key.rawValue]
    }

    nonisolated(unsafe) private static var tried: Set<Key> = []

    private static let demo = ProcessInfo.processInfo.environment["EEVEE_DEMO"] == "1"

    static func read(_ key: Key) -> String {
        if demo { return "demo" }
        return vault?.read(key) ?? kept(key)
    }

    static func here(_ key: Key) -> String { value(query(key)) }

    static func kept(_ key: Key) -> String {
        let found = value(query(key))
        guard found.isEmpty, tried.insert(key).inserted else { return found }
        let old = query(key, in: Moving.oldID), kept = value(old)
        if !kept.isEmpty && keep(key, kept) { SecItemDelete(old as CFDictionary) }
        return kept
    }

    private static func value(_ query: [CFString: Any]) -> String {
        var q = query
        q[kSecReturnData] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    @discardableResult
    static func write(_ key: Key, _ value: String) -> Bool {
        if demo { return true }
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if let vault, vault.on, key.box != nil { return vault.hold(key, value) }
        return keep(key, value)
    }

    static func keep(_ key: Key, _ value: String) -> Bool {
        SecItemDelete(query(key) as CFDictionary)
        guard !value.isEmpty else { return true }
        var q = query(key)
        q[kSecValueData] = Data(value.utf8)
        q[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }
}
