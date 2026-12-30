import Foundation

enum Moving {
    static let oldID = "com.evie.app"
    private static let renamed = ["evieShape": "eeveeShape", "evieColor": "eeveeColor", "NSWindow Frame Evie window": "NSWindow Frame Eevee window"]

    static func settings(from old: [String: Any], over new: [String: Any]) -> [String: Any] {
        var moved: [String: Any] = [:]
        for (key, value) in old {
            let name = renamed[key] ?? key
            if new[name] == nil && (renamed[key] == nil || old[name] == nil) { moved[name] = value }
        }
        return moved
    }

    static func bringSettings() {
        let defaults = UserDefaults.standard
        guard !UserDefaults.demo, let id = Bundle.main.bundleIdentifier, id != oldID, let old = defaults.persistentDomain(forName: oldID) else { return }
        for (key, value) in settings(from: old, over: defaults.persistentDomain(forName: id) ?? [:]) { defaults.set(value, forKey: key) }
        defaults.removePersistentDomain(forName: oldID)
    }
}
