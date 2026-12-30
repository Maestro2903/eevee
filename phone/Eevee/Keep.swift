import Foundation
import Security

enum Keep {
    private static let place: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "com.eevee.phone", kSecAttrAccount: "pairing"]

    static func read() -> Pairing? {
        var q = place
        q[kSecReturnData] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return try? JSONDecoder().decode(Pairing.self, from: data)
    }

    static func write(_ pairing: Pairing?) {
        SecItemDelete(place as CFDictionary)
        guard let pairing, let data = try? JSONEncoder().encode(pairing) else { return }
        var q = place
        q[kSecValueData] = data
        q[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }
}
