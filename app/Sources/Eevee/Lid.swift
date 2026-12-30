import CoreGraphics
import Foundation
import IOKit
import IOKit.ps

enum LidSwitch {
    private static let setClamshellSleepState: UInt32 = 12

    @discardableResult
    static func keepAwake(_ on: Bool) -> Bool {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard service != IO_OBJECT_NULL else { return false }
        defer { IOObjectRelease(service) }
        var connection: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS else { return false }
        defer { IOServiceClose(connection) }
        var input: UInt64 = on ? 1 : 0
        return IOConnectCallScalarMethod(connection, setClamshellSleepState, &input, 1, nil, nil) == KERN_SUCCESS
    }

    @discardableResult
    static func release() -> Bool { macOSNeedsIt ? true : keepAwake(false) }

    static var closed: Bool? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard service != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(service) }
        return IORegistryEntryCreateCFProperty(service, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool
    }

    static var otherDisplay: Bool {
        var displays = [CGDirectDisplayID](repeating: 0, count: 16), count: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &displays, &count) == .success else { return false }
        return displays.prefix(Int(count)).contains { CGDisplayIsBuiltin($0) == 0 }
    }

    private static var macOSNeedsIt: Bool { otherDisplay && Power.now.plugged }

    static func screenOff() {
        let p = Process()
        p.executableURL = URL(filePath: "/usr/bin/pmset")
        p.arguments = ["displaysleepnow"]
        try? p.run()
    }
}

struct Power: Equatable {
    var plugged = true
    var percent: Int?

    static var now: Power {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return Power() }
        for source in list {
            guard let about = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any], about[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
            let most = about[kIOPSMaxCapacityKey] as? Int ?? 100
            return Power(plugged: about[kIOPSPowerSourceStateKey] as? String != kIOPSBatteryPowerValue, percent: (about[kIOPSCurrentCapacityKey] as? Int).map { most > 0 ? $0 * 100 / most : $0 })
        }
        return Power()
    }
}

enum LidPause: Equatable {
    case battery, heat

    static let low = 20, enough = 25

    static func of(_ power: Power, heat: ProcessInfo.ThermalState, closed: Bool, before: LidPause?) -> LidPause? {
        if heat == .critical || heat == .serious && (closed && !power.plugged || before == .heat) { return .heat }
        if !power.plugged, let left = power.percent, left <= (before == .battery ? enough : low) { return .battery }
        return nil
    }
}

enum LidGuard {
    static let argument = "--awake-with-lid-closed"
    static let again: Int32 = 5_000

    static func run() -> Never {
        for s in [SIGTERM, SIGINT, SIGHUP] { signal(s) { _ in LidSwitch.release(); _exit(0) } }
        let parent = getppid()
        guard parent > 1, LidSwitch.keepAwake(true) else { exit(1) }
        var input = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
        while true {
            let n = poll(&input, 1, again)
            if n > 0 {
                var byte: UInt8 = 0
                if read(STDIN_FILENO, &byte, 1) <= 0 { break }
            } else if n == 0 {
                if getppid() != parent { break }
                LidSwitch.keepAwake(true)
            }
        }
        LidSwitch.release()
        exit(0)
    }
}
