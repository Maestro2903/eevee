import Foundation

extension UserDefaults {
    static let demo = ProcessInfo.processInfo.environment["EEVEE_DEMO"] == "1"

    nonisolated(unsafe) static let own = demo ? UserDefaults(suiteName: "com.eevee.app.demo")! : .standard
}
