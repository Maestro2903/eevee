import AppKit
import IOKit.ps
import IOKit.pwr_mgt

enum StayAwake: String, CaseIterable, Identifiable {
    case off = "Never", plugged = "When plugged in", always = "Always"
    var id: String { rawValue }

    func holds(paired: Bool, connected: Bool, plugged: Bool) -> Bool {
        guard paired, self != .off else { return false }
        return connected || self == .always || plugged
    }
}

@MainActor @Observable
final class Awake {
    private(set) var pause: LidPause?
    private(set) var lidHeld = false
    @ObservationIgnored var onSleep: (() -> Void)?
    @ObservationIgnored var onWake: (() -> Void)?
    @ObservationIgnored var onHold: (() -> Void)?
    @ObservationIgnored private(set) var held = false
    @ObservationIgnored private var hold = IOPMAssertionID(0)
    @ObservationIgnored private var want = (mode: StayAwake.plugged, paired: false, connected: false, lid: false)
    @ObservationIgnored private var watching: [NSObjectProtocol] = []
    @ObservationIgnored private var started = false
    @ObservationIgnored private var keeper: (process: Process, line: Pipe)?
    @ObservationIgnored private var lidPort: IONotificationPortRef?
    @ObservationIgnored private var lidNote: io_object_t = IO_OBJECT_NULL
    @ObservationIgnored private var darkening: Task<Void, Never>?
    @ObservationIgnored private var beat: Timer?
    private static let kept = "lidHeld"
    private static let lidMoved: UInt32 = 0xE003_4100

    func start() {
        guard !started else { return }
        started = true
        if UserDefaults.own.bool(forKey: Self.kept) {
            LidSwitch.release()
            UserDefaults.own.set(false, forKey: Self.kept)
        }
        let me = Unmanaged.passUnretained(self).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource({ me in
            guard let me else { return }
            let awake = Unmanaged<Awake>.fromOpaque(me).takeUnretainedValue()
            MainActor.assumeIsolated { awake.settle() }
        }, me)?.takeRetainedValue() { CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes) }
        let spaces = NSWorkspace.shared.notificationCenter, center = NotificationCenter.default
        watching = [
            spaces.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.onSleep?() } },
            spaces.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.onWake?(); self?.settle() } },
            center.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.settle() } },
            center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.settle() } },
        ]
        watchLid(me)
        settle()
    }

    func update(_ mode: StayAwake, paired: Bool, connected: Bool, lid: Bool) {
        want = (mode, paired, connected, lid)
        settle()
    }

    func stop() {
        want.lid = false
        want.mode = .off
        settle()
    }

    private func settle() {
        guard started else { return }
        let power = Power.now
        pause = want.lid ? LidPause.of(power, heat: ProcessInfo.processInfo.thermalState, closed: LidSwitch.closed == true, before: pause) : nil
        let lid = want.lid && pause == nil
        setIdle(lid || want.mode.holds(paired: want.paired, connected: want.connected, plugged: power.plugged))
        setLid(lid)
        beat?.invalidate()
        beat = want.lid ? .scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.settle() } } : nil
    }

    private func setIdle(_ on: Bool) {
        guard on != held else { return }
        if on {
            held = IOPMAssertionCreateWithName(kIOPMAssertPreventUserIdleSystemSleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "Eevee keeps this Mac awake" as CFString, &hold) == kIOReturnSuccess
        } else {
            IOPMAssertionRelease(hold)
            held = false
        }
        onHold?()
    }

    private func setLid(_ on: Bool) {
        if !on {
            guard let keeper else { return }
            self.keeper = nil
            keeper.process.terminationHandler = nil
            try? keeper.line.fileHandleForWriting.close()
            keeper.process.waitUntilExit()
            LidSwitch.release()
            lidHeld = false
            UserDefaults.own.set(false, forKey: Self.kept)
            return
        }
        guard keeper == nil, let me = Bundle.main.executableURL else { return }
        let process = Process(), line = Pipe()
        process.executableURL = me
        process.arguments = [LidGuard.argument]
        process.standardInput = line
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { [weak self] _ in Task { @MainActor in self?.keeperEnded(process) } }
        UserDefaults.own.set(true, forKey: Self.kept)
        guard (try? process.run()) != nil else { UserDefaults.own.set(false, forKey: Self.kept); return }
        keeper = (process, line)
        lidHeld = true
    }

    private func keeperEnded(_ process: Process) {
        guard keeper?.process === process else { return }
        keeper = nil
        lidHeld = false
        LidSwitch.release()
        Task {
            try? await Task.sleep(for: .seconds(5))
            settle()
        }
    }

    private func watchLid(_ me: UnsafeMutableRawPointer) {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard service != IO_OBJECT_NULL, let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        defer { IOObjectRelease(service) }
        IONotificationPortSetDispatchQueue(port, .main)
        lidPort = port
        IOServiceAddInterestNotification(port, service, kIOGeneralInterest, { me, _, kind, _ in
            guard kind == Awake.lidMoved, let me else { return }
            let awake = Unmanaged<Awake>.fromOpaque(me).takeUnretainedValue()
            MainActor.assumeIsolated { awake.lidChanged() }
        }, me, &lidNote)
    }

    private func lidChanged() {
        settle()
        darkening?.cancel()
        guard lidHeld, LidSwitch.closed == true, !LidSwitch.otherDisplay else { return }
        darkening = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, lidHeld, LidSwitch.closed == true, !LidSwitch.otherDisplay else { return }
            LidSwitch.screenOff()
        }
    }
}

extension Awake {
    static func lightUp() {
        guard !UserDefaults.demo, NSClassFromString("XCTestCase") == nil else { return }
        var id = IOPMAssertionID(0)
        IOPMAssertionDeclareUserActivity("Eevee shows something" as CFString, kIOPMUserActiveLocal, &id)
    }

    static var isLocked: Bool { (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool == true }
}
