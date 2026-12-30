import AppKit
import CoreAudio

enum Quiet {
    enum Moment: String {
        case free
        case busy
        case locked
    }

    static var now: Moment { locked ? .locked : othersListening ? .busy : .free }

    private static var locked: Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return true }
        return session["CGSSessionScreenIsLocked"] as? Bool == true || session[kCGSessionOnConsoleKey as String] as? Bool == false || CGDisplayIsAsleep(CGMainDisplayID()) != 0
    }

    private static var othersListening: Bool {
        processes.contains(where: listens)
    }

    static func listens(_ id: AudioObjectID) -> Bool {
        var running: UInt32 = 0
        guard read(id, kAudioProcessPropertyIsRunningInput, &running), running != 0, pid(id) != getpid() else { return false }
        let name = bundle(id).lowercased()
        return !["corespeech", "com.apple.siri", "assistantd"].contains { name.contains($0) }
    }

    static func pid(_ id: AudioObjectID) -> pid_t {
        var pid: pid_t = 0
        return read(id, kAudioProcessPropertyPID, &pid) ? pid : 0
    }

    static var sounding: Bool {
        processes.contains { id in
            var running: UInt32 = 0, pid: pid_t = 0
            return read(id, kAudioProcessPropertyIsRunningOutput, &running) && running != 0 && read(id, kAudioProcessPropertyPID, &pid) && pid != getpid()
        }
    }

    static func address(_ what: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: what, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    private static func read<T>(_ id: AudioObjectID, _ what: AudioObjectPropertySelector, _ value: inout T) -> Bool {
        var at = address(what), size = UInt32(MemoryLayout<T>.size)
        return withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(id, &at, 0, nil, &size, $0) } == noErr
    }

    static func bundle(_ id: AudioObjectID) -> String {
        var at = address(kAudioProcessPropertyBundleID), size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size), value: Unmanaged<CFString>?
        guard withUnsafeMutablePointer(to: &value, { AudioObjectGetPropertyData(id, &at, 0, nil, &size, $0) }) == noErr else { return "" }
        return value?.takeRetainedValue() as String? ?? ""
    }

    static var processes: [AudioObjectID] {
        var at = address(kAudioHardwarePropertyProcessObjectList), size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &at, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &at, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }
}
