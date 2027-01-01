import AppKit
import Carbon.HIToolbox

enum Keyboard {
    static func code(_ letter: Character, command: Bool = true) -> Int? {
        for source in [TISCopyCurrentKeyboardLayoutInputSource(), TISCopyCurrentASCIICapableKeyboardLayoutInputSource()] {
            guard let source = source?.takeRetainedValue(), let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { continue }
            if let code = code(letter, in: Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data, command: command) { return code }
        }
        return nil
    }

    static func code(_ letter: Character, in layout: Data, command: Bool = true) -> Int? {
        layout.withUnsafeBytes { bytes in
            guard let keys = bytes.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return nil }
            return (0..<50).first { code in
                var dead: UInt32 = 0, count = 0, said = [UniChar](repeating: 0, count: 4)
                guard UCKeyTranslate(keys, UInt16(code), UInt16(kUCKeyActionDown), command ? UInt32(cmdKey >> 8) : 0, UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, 4, &count, &said) == noErr, count == 1 else { return false }
                return String(utf16CodeUnits: said, count: count).lowercased() == String(letter)
            }
        }
    }
}

struct Combo: Equatable {
    let code: Int, with: Int, cap: String

    var caps: [String] { [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")].filter { with & $0.0 != 0 }.map(\.1) + [cap] }
    var label: String { caps.joined() }
    var kept: String { "\(code) \(with) \(cap)" }

    init(_ code: Int, _ with: Int, _ cap: String) { (self.code, self.with, self.cap) = (code, with, cap) }

    init?(kept: String?) {
        let parts = (kept ?? "").split(separator: " ", maxSplits: 2).map(String.init)
        guard parts.count == 3, let code = Int(parts[0]), let with = Int(parts[1]), (0..<128).contains(code), with & (controlKey | optionKey | cmdKey) != 0 else { return nil }
        self.init(code, with, parts[2])
    }

    init?(_ event: NSEvent) {
        let flags = event.modifierFlags, code = Int(event.keyCode)
        let with = (flags.contains(.control) ? controlKey : 0) | (flags.contains(.option) ? optionKey : 0) | (flags.contains(.shift) ? shiftKey : 0) | (flags.contains(.command) ? cmdKey : 0)
        let named = [kVK_Space: "Space", kVK_Return: "Return", kVK_Tab: "Tab", kVK_Delete: "⌫", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓"]
        guard with & (controlKey | optionKey | cmdKey) != 0, let cap = named[code] ?? event.charactersIgnoringModifiers?.uppercased(), !cap.isEmpty, cap.unicodeScalars.allSatisfy({ $0.value > 32 && !(0xF700...0xF8FF).contains($0.value) }) else { return nil }
        self.init(code, with, cap)
    }
}

@MainActor
final class HotKey {
    enum Keys: UInt32 {
        case talk = 1, draw, escape, select, dictate
        private var name: String { switch self { case .talk: "keyTalk"; case .draw: "keyDraw"; case .escape: "keyEscape"; case .select: "keySelect"; case .dictate: "keyDictate" } }
        var usual: Combo {
            switch self {
            case .talk: Combo(kVK_ANSI_E, controlKey | optionKey, "E")
            case .draw: Combo(kVK_ANSI_D, controlKey | optionKey, "D")
            case .select: Combo(kVK_ANSI_S, controlKey | optionKey, "S")
            case .dictate: Combo(kVK_ANSI_W, controlKey | optionKey, "W")
            case .escape: Combo(kVK_Escape, 0, "esc")
            }
        }
        var combo: Combo { self == .escape ? usual : Combo(kept: UserDefaults.own.string(forKey: name)) ?? usual }
        func keep(_ new: Combo) { UserDefaults.own.set(new == usual ? nil : new.kept, forKey: name) }
    }

    static var label: String { Keys.talk.combo.label }
    static var selectLabel: String { Keys.select.combo.label }
    static var onChange: (() -> Void)?
    private static var actions: [UInt32: () -> Void] = [:]
    private static var ends: [UInt32: () -> Void] = [:]
    private static var listening = false
    private var ref: EventHotKeyRef?
    private static var escapes: [(mark: Int, action: () -> Void)] = []
    private static var escape: EventHotKeyRef?
    private static var marks = 0
    private var mark: Int?

    static var onPause: (() -> Void)?

    static func refuses(_ new: Combo) -> String? {
        let command = new.with & cmdKey != 0, option = new.with & optionKey != 0, control = new.with & controlKey != 0
        guard [command, option, control].count(where: \.self) > 1 || !command && new.code == kVK_Space, !["⌥⌘H", "⌥⌘M", "⌥⌘V", "⌥⌘W"].contains(new.label) else { return "Apps use \(new.label) themselves. Use ⌃ with ⌥ or ⌘." }
        var list: Unmanaged<CFArray>?
        if ["⌃⌘S", "⌃⌘F", "⌃⌘Q"].contains(new.label) || CopySymbolicHotKeys(&list) == noErr && (list?.takeRetainedValue() as? [[String: Any]] ?? []).contains(where: {
            $0[kHISymbolicHotKeyEnabled as String] as? Bool == true && $0[kHISymbolicHotKeyCode as String] as? Int == new.code && ($0[kHISymbolicHotKeyModifiers as String] as? Int ?? 0) & 0x1F00 == new.with
        }) { return "\(new.label) is already used by macOS or Eevee." }
        return free(new) ? nil : "Another app already uses \(new.label)."
    }

    static func press(_ keys: Keys) { actions[keys.rawValue]?() }

    static func free(_ combo: Combo) -> Bool {
        var ref: EventHotKeyRef?
        guard RegisterEventHotKey(UInt32(combo.code), UInt32(combo.with), EventHotKeyID(signature: OSType(0x45564945), id: 99), GetApplicationEventTarget(), 0, &ref) == noErr, let ref else { return false }
        UnregisterEventHotKey(ref)
        return true
    }

    static func taken(_ keys: [Keys]) -> String? {
        guard !keys.isEmpty else { return nil }
        return "Another app already uses \(keys.map(\.combo.label).formatted(.list(type: .and))). Choose other keys in Settings, under Shortcuts."
    }

    init?(_ keys: Keys = .talk, released: (() -> Void)? = nil, action: @escaping () -> Void) {
        if !Self.listening {
            Self.listening = true
            var spec = [kEventHotKeyPressed, kEventHotKeyReleased].map { EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0)) }
            InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
                var id = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
                let key = id.id, up = GetEventKind(event) == UInt32(kEventHotKeyReleased)
                MainActor.assumeIsolated { (up ? HotKey.ends : HotKey.actions)[key]?() }
                return noErr
            }, spec.count, &spec, nil, nil)
        }
        let id = EventHotKeyID(signature: OSType(0x45564945), id: keys.rawValue), combo = keys.combo
        if keys == .escape {
            if Self.escape == nil { guard RegisterEventHotKey(UInt32(combo.code), UInt32(combo.with), id, GetApplicationEventTarget(), 0, &Self.escape) == noErr else { return nil } }
            Self.marks += 1
            mark = Self.marks
            Self.escapes.append((Self.marks, action))
            Self.actions[keys.rawValue] = { HotKey.escapes.last?.action() }
            return
        }
        guard RegisterEventHotKey(UInt32(combo.code), UInt32(combo.with), id, GetApplicationEventTarget(), 0, &ref) == noErr else { return nil }
        Self.actions[keys.rawValue] = action
        Self.ends[keys.rawValue] = released
    }

    isolated deinit {
        if let ref { UnregisterEventHotKey(ref) }
        guard let mark else { return }
        Self.escapes.removeAll { $0.mark == mark }
        if Self.escapes.isEmpty, let old = Self.escape { UnregisterEventHotKey(old); Self.escape = nil }
    }
}
