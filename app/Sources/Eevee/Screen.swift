import AppKit
import ScreenCaptureKit

struct Shot {
    let id: Int
    let image: String
    let width, height: Int
    let screen: NSScreen
    let area: CGRect
    let circled: Bool

    func place(_ box: [Int]) -> (from: CGPoint, to: CGPoint)? {
        guard box.count == 4, width > 0, height > 0 else { return nil }
        let x = area.width / CGFloat(width), y = area.height / CGFloat(height)
        return (CGPoint(x: area.minX + CGFloat(box[0]) * x, y: area.minY + CGFloat(box[1]) * y),
                CGPoint(x: area.minX + CGFloat(box[2]) * x, y: area.minY + CGFloat(box[3]) * y))
    }
}

enum Screen {
    struct NotAllowed: LocalizedError {
        var errorDescription: String? {
            "Eevee isn't allowed to see the screen. Turn it on in System Settings, Privacy & Security, Screen & System Audio Recording, then reopen Eevee."
        }
    }

    @MainActor private static var count = 0

    static func fit(_ width: CGFloat, _ height: CGFloat) -> (width: Int, height: Int) {
        func fits(_ w: Int, _ h: Int) -> Bool {
            let across = (w + 27) / 28, down = (h + 27) / 28
            return across * 28 <= 2576 && down * 28 <= 2576 && across * down <= 4784
        }
        var scale = min(1, 2576 / max(width, height))
        while scale > 0.01 {
            let w = max(1, Int(width * scale)), h = max(1, Int(height * scale))
            if fits(w, h) { return (w, h) }
            scale *= 0.99
        }
        return (1, 1)
    }

    @MainActor static func capture(circled: (screen: NSScreen, area: CGRect)? = nil) async throws -> Shot {
        count += 1
        let id = count
        guard let here = circled?.screen ?? NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { throw NotAllowed() }
        let whole = CGRect(origin: .zero, size: here.frame.size), area = circled.map { $0.area.intersection(whole) } ?? whole
        if UserDefaults.demo {
            return Shot(id: id, image: "aGk=", width: 1280, height: 800, screen: here, area: area, circled: circled != nil)
        }
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else { throw NotAllowed() }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let number = here.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        guard let display = content.displays.first(where: { $0.displayID == number }) else { throw NotAllowed() }
        let mine = content.applications.filter { $0.processID == getpid() }
        let filter = SCContentFilter(display: display, excludingApplications: mine, exceptingWindows: [])
        let config = SCStreamConfiguration()
        let size = fit(area.width * here.backingScaleFactor, area.height * here.backingScaleFactor)
        config.sourceRect = area
        config.width = size.width
        config.height = size.height
        config.showsCursor = circled == nil
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        guard let jpeg = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.8]) else { throw NotAllowed() }
        return Shot(id: id, image: jpeg.base64EncodedString(), width: image.width, height: image.height, screen: here, area: area, circled: circled != nil)
    }

    @MainActor static func capture(only app: NSRunningApplication, area: CGRect? = nil, on screen: NSScreen? = nil) async throws -> Shot {
        count += 1
        let id = count
        guard let first = NSScreen.screens.first, let main = NSScreen.main else { throw NotAllowed() }
        if UserDefaults.demo { return Shot(id: id, image: "aGk=", width: 1280, height: 800, screen: main, area: CGRect(origin: .zero, size: main.frame.size), circled: false) }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let its = content.applications.filter { $0.processID == app.processIdentifier || $0.bundleIdentifier == "com.apple.appkit.xpc.openAndSavePanelService" }
        guard its.contains(where: { $0.processID == app.processIdentifier }) else { throw Hands.Refused(errorDescription: "That app has no window open.") }
        let largest = content.windows.filter { $0.owningApplication?.processID == app.processIdentifier && $0.isOnScreen }.max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
        let middle = largest.map { CGPoint(x: $0.frame.midX, y: first.frame.maxY - $0.frame.midY) }
        let here = screen ?? middle.flatMap { m in NSScreen.screens.first { $0.frame.contains(m) } } ?? main
        let number = here.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        guard let display = content.displays.first(where: { $0.displayID == number }) else { throw NotAllowed() }
        let whole = CGRect(origin: .zero, size: here.frame.size), part = area?.intersection(whole) ?? whole
        guard part.width >= 4, part.height >= 4 else { throw Hands.Refused(errorDescription: "That isn't a place on the screen.") }
        let config = SCStreamConfiguration(), scale = min(here.backingScaleFactor, 1568 / max(part.width, part.height))
        config.sourceRect = part
        config.width = Int(part.width * scale)
        config.height = Int(part.height * scale)
        config.showsCursor = false
        let image = try await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(display: display, including: its, exceptingWindows: []), configuration: config)
        guard let jpeg = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.8]) else { throw NotAllowed() }
        return Shot(id: id, image: jpeg.base64EncodedString(), width: image.width, height: image.height, screen: here, area: part, circled: false)
    }
}

enum Exactly {
    static var allowed: Bool { AXIsProcessTrusted() }

    @MainActor static func ask() { _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) }

    @MainActor static func control(near box: CGRect, on screen: NSScreen) -> CGRect? {
        guard allowed, let first = NSScreen.screens.first else { return nil }
        let shift = CGPoint(x: screen.frame.minX, y: first.frame.maxY - screen.frame.maxY)
        let at = CGPoint(x: box.midX + shift.x, y: box.midY + shift.y)
        guard let owner = owner(at: at) else { return nil }
        let app = AXUIElementCreateApplication(owner)
        AXUIElementSetMessagingTimeout(app, 0.4)
        var found: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app, Float(at.x), Float(at.y), &found) == .success, let found, let frame = frame(found) else { return nil }
        let local = frame.offsetBy(dx: -shift.x, dy: -shift.y)
        return alike(local, box) ? local : nil
    }

    static func alike(_ found: CGRect, _ seen: CGRect) -> Bool {
        guard found.width > 4, found.height > 4 else { return false }
        return found.width <= max(seen.width * 2.5, 60) && found.height <= max(seen.height * 2.5, 48) && found.insetBy(dx: -6, dy: -6).contains(CGPoint(x: seen.midX, y: seen.midY))
    }

    static func owner(at p: CGPoint) -> pid_t? {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        for w in windows {
            guard let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid != getpid(), (w[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let bounds = w[kCGWindowBounds as String] as? NSDictionary, let rect = CGRect(dictionaryRepresentation: bounds), rect.contains(p) else { continue }
            return pid
        }
        return nil
    }

    private static func frame(_ e: AXUIElement) -> CGRect? {
        var at: CFTypeRef?, size: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, kAXPositionAttribute as CFString, &at) == .success, AXUIElementCopyAttributeValue(e, kAXSizeAttribute as CFString, &size) == .success,
              let at, let size, CFGetTypeID(at) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var p = CGPoint.zero, s = CGSize.zero
        guard AXValueGetValue(at as! AXValue, .cgPoint, &p), AXValueGetValue(size as! AXValue, .cgSize, &s) else { return nil }
        return CGRect(origin: p, size: s)
    }
}
