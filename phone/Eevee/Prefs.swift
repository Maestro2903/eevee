import LocalAuthentication
import SwiftUI
import UIKit

@MainActor @Observable
final class Prefs {
    static let shared = Prefs()

    enum Look: Int, CaseIterable {
        case system, light, dark
        var name: String { ["Automatic", "Light", "Dark"][rawValue] }
        var scheme: ColorScheme? { [nil, .light, .dark][rawValue] }
    }

    enum Check: Int, CaseIterable {
        case never, commands, always
        var name: String { ["Never", "For commands", "Always"][rawValue] }
        func covers(_ verb: String) -> Bool { self == .always || self == .commands && ["run", "control", "press", "tool"].contains(verb) }
    }

    enum Wake: Int, CaseIterable {
        case off, open, always
        var name: String { ["Off", "While it’s open", "Always"][rawValue] }
    }

    var wake: Wake { didSet { keep(wake.rawValue, "wake") } }
    var staysTalking: Bool { didSet { keep(staysTalking, "staysTalking") } }
    enum Shows: Int, CaseIterable {
        case never, talking, always
        var name: String { ["Off", "While talking", "Always"][rawValue] }
    }

    var island: Shows { didSet { keep(island.rawValue, "islandShows") } }
    var standalone: Bool { didSet { keep(standalone, "standalone") } }
    var locksFiles: Bool { didSet { keep(locksFiles, "locksFiles") } }
    var look: Look { didSet { keep(look.rawValue, "look") } }
    var shape: BodyShape { didSet { keep(shape.rawValue, "shape") } }
    var tint: BodyColor { didSet { keep(tint.rawValue, "tint") } }
    var check: Check { didSet { keep(check.rawValue, "check") } }
    var reminds: Bool { didSet { keep(reminds, "reminds") } }
    var haptics: Bool { didSet { keep(haptics, "haptics") } }
    var playsHere: Bool { didSet { keep(playsHere, "playsHere") } }
    var typing: Bool { didSet { keep(typing, "typing") } }
    var staysOn: Bool { didSet { keep(staysOn, "staysOn") } }
    var readsAloud: Bool { didSet { keep(readsAloud, "readsAloud") } }
    var effort: String { didSet { keep(effort, "effort") } }
    var startsListening: Bool { didSet { keep(startsListening, "startsListening") } }

    private init() {
        let d = UserDefaults.standard
        func number(_ key: String, _ usual: Int) -> Int { d.object(forKey: key) as? Int ?? usual }
        func on(_ key: String, _ usual: Bool) -> Bool { d.object(forKey: key) as? Bool ?? usual }
        look = Look(rawValue: number("look", 0)) ?? .system
        effort = d.string(forKey: "effort") ?? "low"
        shape = BodyShape(rawValue: number("shape", BodyShape.flower.rawValue)) ?? .flower
        tint = BodyColor(rawValue: number("tint", BodyColor.lavender.rawValue)) ?? .lavender
        check = Check(rawValue: number("check", 1)) ?? .commands
        let chosen = Wake(rawValue: number("wake", 1)) ?? .open
        let settled = on("leavingEndsListening", false)
        wake = chosen == .always && !settled ? .open : chosen
        reminds = on("reminds", true)
        staysTalking = on("staysTalking", false)
        island = on("island", true) ? Shows(rawValue: number("islandShows", 2)) ?? .always : .never
        (standalone, locksFiles) = (on("standalone", false), on("locksFiles", true))
        (typing, playsHere) = (on("typing", false), on("playsHere", true))
        (haptics, staysOn, readsAloud, startsListening) = (on("haptics", true), on("staysOn", true), on("readsAloud", false), on("startsListening", false))
        if !settled { keep(true, "leavingEndsListening"); keep(wake.rawValue, "wake") }
    }

    private func keep(_ value: Any, _ key: String) { UserDefaults.standard.set(value, forKey: key) }
}

@MainActor
struct TypingTaps: ViewModifier {
    let text: String
    @State private var tap = UIImpactFeedbackGenerator(style: .light)

    nonisolated static func isKey(_ old: String, _ new: String) -> Bool { old != new && abs(new.count - old.count) <= 1 }

    func body(content: Content) -> some View {
        content.onChange(of: text) { old, new in
            guard Prefs.shared.haptics, Prefs.shared.typing, Self.isKey(old, new) else { return }
            tap.impactOccurred(intensity: 0.7)
            tap.prepare()
        }
    }
}

extension View { func taps(_ text: String) -> some View { modifier(TypingTaps(text: text)) } }

@MainActor
enum Haptic {
    case sent, began, ended, picked, asks, done, failed

    func play() {
        guard Prefs.shared.haptics else { return }
        switch self {
        case .sent: UIImpactFeedbackGenerator(style: .light).impactOccurred()
        case .began: UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.9)
        case .ended: UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.5)
        case .picked: UISelectionFeedbackGenerator().selectionChanged()
        case .asks: UINotificationFeedbackGenerator().notificationOccurred(.warning)
        case .done: UINotificationFeedbackGenerator().notificationOccurred(.success)
        case .failed: UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
    }
}

enum Owner {
    static func prove(_ reason: String) async -> Bool? {
        #if DEBUG && targetEnvironment(simulator)
        return true
        #else
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return nil }
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
        #endif
    }

    static func confirm(_ reason: String) async -> Bool {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return true }
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }
}
