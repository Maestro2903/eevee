import AppKit
import Carbon.HIToolbox

@MainActor
final class HotKey {
    enum Keys: UInt32 {
        case talk = 1, draw, escape, select
        fileprivate var code: Int { switch self { case .talk: kVK_ANSI_E; case .draw: kVK_ANSI_D; case .escape: kVK_Escape; case .select: kVK_ANSI_S } }
        fileprivate var with: Int { self == .escape ? 0 : controlKey | optionKey }
    }

    static let label = "⌃⌥E"
    static let drawLabel = "⌃⌥D"
    static let selectLabel = "⌃⌥S"
    private static var actions: [UInt32: () -> Void] = [:]
    private static var listening = false
    private nonisolated(unsafe) var ref: EventHotKeyRef?

    init?(_ keys: Keys = .talk, action: @escaping () -> Void) {
        if !Self.listening {
            Self.listening = true
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
                var id = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
                let pressed = id.id
                MainActor.assumeIsolated { HotKey.actions[pressed]?() }
                return noErr
            }, 1, &spec, nil, nil)
        }
        let id = EventHotKeyID(signature: OSType(0x45564945), id: keys.rawValue)
        guard RegisterEventHotKey(UInt32(keys.code), UInt32(keys.with), id, GetApplicationEventTarget(), 0, &ref) == noErr else { return nil }
        Self.actions[keys.rawValue] = action
    }

    deinit { if let ref { UnregisterEventHotKey(ref) } }
}
