import AppKit
import Carbon.HIToolbox

@MainActor
final class Hands {
    enum Verdict: Equatable {
        case go
        case ask(String)
        case unsure
        case no(String)
    }

    struct Thing: Equatable {
        var role = "", kind = "", label = ""
        var id = ""
        var page = false
        var secret: Bool { kind == "AXSecureTextField" }
        var writes: Bool { ["AXTextField", "AXTextArea", "AXComboBox"].contains(role) }
    }

    private(set) var app: NSRunningApplication?
    private var shot: Shot?
    private var stopped = false
    private var waiting = false
    private var monitors: [Any] = []
    private var escape: HotKey?
    private var strayed: (distance: CGFloat, at: Date) = (0, .distantPast)
    var onStop: () -> Void = {}

    private static let mine: Int64 = 0x4545_5645
    private let source = CGEventSource(stateID: .privateState)

    static func blocked(_ bundle: String) -> Bool {
        let b = bundle.lowercased()
        let whole = ["com.apple.systempreferences", "com.apple.terminal", "com.apple.keychainaccess", "com.apple.passwords", "com.apple.scripteditor2", "com.apple.automator",
                     "com.apple.activitymonitor", "com.apple.diskutility", "com.apple.migrateassistant", "com.eevee.app"]
        let part = ["1password", "agilebits", "bitwarden", "lastpass", "dashlane", "keepass", "enpass", "protonpass", "proton.pass", "nordpass", "strongbox", "callpod", "keepersecurity", "outercorner.secrets", "roboform", "siber", "passwordmanager", "authy", "authenticator", "iterm", "warp", "ghostty", "alacritty", "wezterm", "kitty", "hyper", "terminal"]
        return whole.contains(b) || part.contains { b.contains($0) }
    }

    static func vault(_ name: String) -> Bool { name.range(of: #"password|passwort|nordpass|proton pass|bitwarden|lastpass|dashlane|strongbox|enpass|keepass|roboform"#, options: [.regularExpression, .caseInsensitive]) != nil }

    struct Refused: LocalizedError { let errorDescription: String? }

    func begin(_ name: String) async throws -> String {
        end()
        guard let path = Self.path(name) else { throw Refused(errorDescription: "There's no app called \(name).") }
        let id = Bundle(path: path)?.bundleIdentifier ?? ""
        guard !id.isEmpty, !Self.blocked(id), !Self.vault(name) else { throw Refused(errorDescription: "Eevee doesn't use \(name). It stays out of password apps, System Settings and Terminal.") }
        if UserDefaults.demo { app = .current; return name }
        guard Exactly.allowed else {
            Exactly.ask()
            throw Refused(errorDescription: "Eevee needs Accessibility to click and type. Turn it on in Settings, This Mac, then ask again.")
        }
        guard CGPreflightScreenCaptureAccess() else { throw Screen.NotAllowed() }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        let opened = try await NSWorkspace.shared.openApplication(at: URL(filePath: path), configuration: config)
        for _ in 0..<50 where !(opened.isFinishedLaunching && opened.isActive) { try? await Task.sleep(for: .milliseconds(100)) }
        guard opened.isActive || opened.activate() else { throw Refused(errorDescription: "\(name) didn't come to the front.") }
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(opened.processIdentifier), "AXManualAccessibility" as CFString, kCFBooleanTrue)
        app = opened
        watch()
        return opened.localizedName ?? name
    }

    private static func path(_ name: String) -> String? {
        guard !name.isEmpty, !name.contains("/") else { return nil }
        if let open = NSWorkspace.shared.runningApplications.first(where: { $0.activationPolicy == .regular && $0.localizedName?.localizedCaseInsensitiveCompare(name) == .orderedSame }) { return open.bundleURL?.path }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["/Applications", "/System/Applications", "/System/Applications/Utilities", "/Applications/Utilities", home + "/Applications", "/System/Cryptexes/App/System/Applications"]
            .map { "\($0)/\(name).app" }.first(where: FileManager.default.fileExists(atPath:))
    }

    func end() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        escape = nil
        app = nil
        shot = nil
        (stopped, waiting) = (false, false)
    }

    private func watch() {
        let any: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDown, .rightMouseDown, .scrollWheel, .keyDown]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: any, handler: { [weak self] in self?.felt($0) }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: any, handler: { [weak self] in self?.felt($0); return $0 }) { monitors.append(m) }
        escape = HotKey(.escape) { [weak self] in self?.stop() }
    }

    private func felt(_ e: NSEvent) {
        guard app != nil, !waiting, !stopped, e.cgEvent?.getIntegerValueField(.eventSourceUserData) != Self.mine else { return }
        if e.type == .mouseMoved {
            strayed = (Date.now.timeIntervalSince(strayed.at) < 0.6 ? strayed.distance + hypot(e.deltaX, e.deltaY) : 0, .now)
            guard strayed.distance > 160 else { return }
        }
        stop()
    }

    func stop() {
        guard app != nil, !stopped else { return }
        stopped = true
        onStop()
    }

    func see(_ region: [Int]?) async throws -> Shot {
        guard let app, !stopped else { throw CancellationError() }
        waiting = false
        if let region, let shot, let part = shot.place(region) {
            return try await Screen.capture(only: app, area: CGRect(x: part.from.x, y: part.from.y, width: part.to.x - part.from.x, height: part.to.y - part.from.y), on: shot.screen)
        }
        let new = try await Screen.capture(only: app)
        shot = new
        return new
    }

    func act(_ action: String, _ input: [String: Any], sure: String?) async -> [String: Any] {
        guard let app, !stopped else { return ["stopped": true] }
        waiting = false
        if UserDefaults.demo { return ["done": true] }
        if !app.isActive {
            app.activate()
            try? await Task.sleep(for: .milliseconds(350))
        }
        guard app.isActive else { return ["problem": "The app isn't in front."] }
        switch action {
        case "key": return await press(input, sure)
        case "type": return await type(input["text"] as? String ?? "", sure)
        default: return await point(action, input, sure)
        }
    }

    private func answer(_ verdict: Verdict, _ sure: String?, at p: CGPoint? = nil) async -> [String: Any]? {
        switch verdict {
        case .go: return nil
        case .no(let why): return ["problem": why]
        case .ask(let what):
            if sure == what { return nil }
            waiting = true
            return ["confirm": what, "was": what]
        case .unsure:
            let what = "something without a name"
            if sure == what { return nil }
            var near = ""
            if let p, let app, let screen = shot?.screen {
                let part = CGRect(x: p.x - 130, y: p.y - 70, width: 260, height: 140).intersection(CGRect(origin: .zero, size: screen.frame.size))
                near = (try? await Screen.capture(only: app, area: part, on: screen))?.image ?? ""
            }
            waiting = true
            return ["unsure": true, "was": what, "image": near]
        }
    }

    private func point(_ action: String, _ input: [String: Any], _ sure: String?) async -> [String: Any] {
        guard let shot, let app else { return ["problem": "Take a screenshot first."] }
        func place(_ key: String) -> CGPoint? {
            guard let c = (input[key] as? [NSNumber])?.map(\.intValue), c.count == 2, (0...shot.width).contains(c[0]), (0...shot.height).contains(c[1]) else { return nil }
            return shot.place([c[0], c[1], c[0], c[1]])?.from
        }
        guard let to = place("coordinate") else { return ["problem": "That isn't a place in the picture."] }
        let from = action == "left_click_drag" ? place("start_coordinate") : nil
        if action == "left_click_drag" && from == nil { return ["problem": "That isn't a place in the picture."] }
        guard let main = NSScreen.screens.first else { return ["problem": "There's no screen."] }
        let shift = CGPoint(x: shot.screen.frame.minX, y: main.frame.maxY - shot.screen.frame.maxY)
        func real(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + shift.x, y: p.y + shift.y) }
        for p in [from, to].compactMap(\.self) {
            guard Self.belongs(real(p), to: app) else { return ["problem": "Another app is there. Only \(app.localizedName ?? "the approved app") can be used."] }
        }
        guard let flags = Self.flags(input["text"] as? String ?? "") else { return ["problem": "Those aren't modifier keys."] }
        if ["left_click", "double_click", "triple_click", "left_click_drag"].contains(action) {
            let spot = from ?? to
            if let reply = await answer(Self.judge(click: Self.thing(at: real(spot), in: app)), sure, at: spot) { return reply }
        }
        switch action {
        case "mouse_move": move(real(to))
        case "scroll":
            move(real(to))
            let n = Int32(min(30, max(1, (input["scroll_amount"] as? NSNumber)?.intValue ?? 3))) * 3, way = input["scroll_direction"] as? String ?? "down"
            let e = CGEvent(scrollWheelEvent2Source: source, units: .line, wheelCount: 2, wheel1: way == "up" ? n : way == "down" ? -n : 0, wheel2: way == "left" ? n : way == "right" ? -n : 0, wheel3: 0)
            e?.flags = flags
            post(e)
        case "left_click_drag":
            guard let from else { break }
            move(real(from))
            await pause(80)
            mouse(.leftMouseDown, real(from), flags)
            for i in 1...12 {
                if stopped { break }
                let t = CGFloat(i) / 12
                mouse(.leftMouseDragged, real(CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)), flags)
                await pause(16)
            }
            mouse(.leftMouseUp, real(to), flags)
        case "right_click":
            move(real(to))
            await pause(60)
            mouse(.rightMouseDown, real(to), flags, button: .right)
            mouse(.rightMouseUp, real(to), flags, button: .right)
        default:
            move(real(to))
            await pause(60)
            for n in 1...(action == "triple_click" ? 3 : action == "double_click" ? 2 : 1) {
                mouse(.leftMouseDown, real(to), flags, count: Int64(n))
                mouse(.leftMouseUp, real(to), flags, count: Int64(n))
                await pause(40)
            }
        }
        await pause(120)
        return stopped ? ["stopped": true] : ["done": true]
    }

    private func press(_ input: [String: Any], _ sure: String?) async -> [String: Any] {
        guard let app else { return ["stopped": true] }
        let text = input["text"] as? String ?? "", times = min(50, max(1, (input["repeat"] as? NSNumber)?.intValue ?? 1))
        guard let (code, flags) = Self.key(text) else { return ["problem": "There's no key called \(text)."] }
        if let reply = await answer(Self.judge(key: code, flags, on: Self.focused(in: app), in: app.bundleIdentifier ?? ""), sure) { return reply }
        guard let here = Self.place(of: code, command: flags.contains(.maskCommand)) else { return ["problem": "This keyboard has no key for \(text) by itself. Use a menu or a button."] }
        for _ in 0..<times {
            guard !stopped, app.isActive else { break }
            tap(here, flags)
            await pause(30)
        }
        await pause(80)
        return stopped ? ["stopped": true] : ["done": true]
    }

    private func type(_ text: String, _ sure: String?) async -> [String: Any] {
        guard let app else { return ["stopped": true] }
        let focus = Self.focused(in: app)
        if focus.secret || IsSecureEventInputEnabled() { return ["problem": "That's a password field. Eevee never types in one."] }
        guard text.count <= 5000 else { return ["problem": "That's too much to type at once."] }
        if text.contains(where: \.isNewline), let reply = await answer(Self.judge(key: kVK_Return, [], on: focus, in: app.bundleIdentifier ?? ""), sure) { return reply }
        for (i, line) in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
            if i > 0 { tap(kVK_Return, []) }
            var rest = Array(String(line).utf16)[...]
            while !rest.isEmpty {
                guard !stopped else { return ["stopped": true] }
                guard app.isActive, !IsSecureEventInputEnabled() else { return ["problem": "The keyboard went somewhere else, so only part of it was typed."] }
                var n = min(16, rest.count)
                if n < rest.count, UTF16.isLeadSurrogate(rest[rest.startIndex + n - 1]) { n -= 1 }
                let piece = Array(rest.prefix(n))
                for down in [true, false] {
                    let e = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down)
                    e?.flags = []
                    e?.keyboardSetUnicodeString(stringLength: piece.count, unicodeString: piece)
                    post(e)
                }
                rest = rest.dropFirst(n)
                await pause(14)
            }
        }
        await pause(80)
        return stopped ? ["stopped": true] : ["done": true]
    }

    static func serious(_ label: String) -> Bool { Browser.serious(label) }

    static func judge(click thing: Thing) -> Verdict {
        if thing.secret { return .no("That's a password field. Eevee never uses one.") }
        if thing.writes || thing.kind == "AXSearchField" { return .go }
        let label = thing.label.trimmingCharacters(in: .whitespacesAndNewlines)
        if serious(thing.id) && !serious(label) { return .ask("“\(label.isEmpty ? thing.id.prefix(60).description : label.prefix(60).description)”") }
        guard label.contains(where: { $0.isASCII && $0.isLetter || $0.isNumber }) else { return .unsure }
        return serious(label) ? .ask("“\(label.prefix(60))”") : .go
    }

    private static let writers: Set<String> = ["com.apple.TextEdit", "com.apple.Notes", "com.apple.iWork.Pages", "com.microsoft.Word", "com.apple.dt.Xcode"]

    private static let browsers: Set<String> = ["com.apple.Safari", "com.apple.SafariTechnologyPreview", "com.google.Chrome", "com.google.Chrome.beta", "com.microsoft.edgemac", "org.mozilla.firefox", "com.brave.Browser", "company.thebrowser.Browser", "company.thebrowser.dia", "com.operasoftware.Opera", "com.vivaldi.Vivaldi", "app.zen-browser.zen", "com.duckduckgo.macos.browser", "com.kagi.kagimacOS", "org.chromium.Chromium"]

    static func judge(key code: Int, _ flags: CGEventFlags, on thing: Thing, in bundle: String) -> Verdict {
        let command = flags.contains(.maskCommand), control = flags.contains(.maskControl)
        if command && [kVK_Tab, kVK_Space, kVK_Escape].contains(code) || control && [kVK_UpArrow, kVK_DownArrow, kVK_LeftArrow, kVK_RightArrow, kVK_Space].contains(code) || command && control && code == kVK_ANSI_Q {
            return .no("That leaves the app.")
        }
        if thing.secret && !command && code != kVK_Tab && code != kVK_Escape { return .no("That's a password field. Eevee never types in one.") }
        switch code {
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if !command {
                let finds = thing.kind == "AXSearchField" || thing.role != "AXTextArea" && thing.writes && thing.label.range(of: thing.page || !browsers.contains(bundle) ? "search|find|filter" : "search|address|find|url|filter", options: [.regularExpression, .caseInsensitive]) != nil
                if finds || thing.role == "AXTextArea" && writers.contains(bundle) { return .go }
            }
            return .ask("Return, which may send or submit it")
        case kVK_Delete, kVK_ForwardDelete: return command ? .ask("Delete") : thing.writes || thing.role == "AXWebArea" ? .go : .ask("Delete")
        case kVK_Space:
            if thing.writes || thing.role == "AXWebArea" { return .go }
            if serious(thing.label) || serious(thing.id) { return .ask("“\((thing.label.isEmpty ? thing.id : thing.label).prefix(60))”") }
            return !thing.role.isEmpty && thing.label.contains(where: { $0.isASCII && $0.isLetter || $0.isNumber }) ? .go : .ask("Space, where Eevee can’t see what it presses")
        case kVK_ANSI_Q where command: return .ask("Quit")
        case kVK_Tab, kVK_Escape, kVK_UpArrow, kVK_DownArrow, kVK_LeftArrow, kVK_RightArrow, kVK_Home, kVK_End, kVK_PageUp, kVK_PageDown: return .go
        default:
            guard command || control else { return .go }
            let shift = flags.contains(.maskShift), option = flags.contains(.maskAlternate)
            if command != control, !option, (command ? shift ? again : plain : shift ? [] : inText).contains(code) { return .go }
            return .ask("a shortcut, \(control ? "⌃" : "")\(option ? "⌥" : "")\(shift ? "⇧" : "")\(command ? "⌘" : "")\(letter(code))")
        }
    }

    private static let plain: Set<Int> = [kVK_ANSI_A, kVK_ANSI_B, kVK_ANSI_C, kVK_ANSI_F, kVK_ANSI_G, kVK_ANSI_I, kVK_ANSI_K, kVK_ANSI_L, kVK_ANSI_N, kVK_ANSI_O, kVK_ANSI_R, kVK_ANSI_S, kVK_ANSI_T, kVK_ANSI_U, kVK_ANSI_V, kVK_ANSI_W, kVK_ANSI_X, kVK_ANSI_Z,
                                           kVK_ANSI_Equal, kVK_ANSI_Minus, kVK_ANSI_LeftBracket, kVK_ANSI_RightBracket, kVK_ANSI_Comma, kVK_ANSI_0, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
    private static let again: Set<Int> = [kVK_ANSI_Z, kVK_ANSI_G, kVK_ANSI_Equal, kVK_ANSI_LeftBracket, kVK_ANSI_RightBracket]
    private static let inText: Set<Int> = [kVK_ANSI_A, kVK_ANSI_E, kVK_ANSI_K]
    private static func letter(_ code: Int) -> String { names.filter { $0.value == code }.map(\.key).min { ($0.count, $0) < ($1.count, $1) }?.uppercased() ?? "key \(code)" }

    private static let letterKeys = [kVK_ANSI_A, kVK_ANSI_B, kVK_ANSI_C, kVK_ANSI_D, kVK_ANSI_E, kVK_ANSI_F, kVK_ANSI_G, kVK_ANSI_H, kVK_ANSI_I, kVK_ANSI_J, kVK_ANSI_K, kVK_ANSI_L, kVK_ANSI_M,
                                     kVK_ANSI_N, kVK_ANSI_O, kVK_ANSI_P, kVK_ANSI_Q, kVK_ANSI_R, kVK_ANSI_S, kVK_ANSI_T, kVK_ANSI_U, kVK_ANSI_V, kVK_ANSI_W, kVK_ANSI_X, kVK_ANSI_Y, kVK_ANSI_Z]
    private static let signs: [Int: Character] = Dictionary(uniqueKeysWithValues: zip(letterKeys, "abcdefghijklmnopqrstuvwxyz"))
        .merging([kVK_ANSI_Minus: "-", kVK_ANSI_Equal: "=", kVK_ANSI_Comma: ",", kVK_ANSI_Period: ".", kVK_ANSI_Slash: "/", kVK_ANSI_LeftBracket: "[", kVK_ANSI_RightBracket: "]"]) { $1 }

    static func place(of code: Int, command: Bool, in layout: Data? = nil) -> Int? {
        guard let sign = signs[code] else { return code }
        return layout.map { Keyboard.code(sign, in: $0, command: command) } ?? Keyboard.code(sign, command: command)
    }

    private static let names: [String: Int] = {
        var k: [String: Int] = [
            "return": kVK_Return, "enter": kVK_Return, "kp_enter": kVK_ANSI_KeypadEnter, "tab": kVK_Tab, "space": kVK_Space, "backspace": kVK_Delete, "delete": kVK_ForwardDelete,
            "escape": kVK_Escape, "esc": kVK_Escape, "up": kVK_UpArrow, "down": kVK_DownArrow, "left": kVK_LeftArrow, "right": kVK_RightArrow,
            "home": kVK_Home, "end": kVK_End, "page_up": kVK_PageUp, "pageup": kVK_PageUp, "prior": kVK_PageUp, "page_down": kVK_PageDown, "pagedown": kVK_PageDown, "next": kVK_PageDown,
            "minus": kVK_ANSI_Minus, "-": kVK_ANSI_Minus, "equal": kVK_ANSI_Equal, "=": kVK_ANSI_Equal, "plus": kVK_ANSI_Equal, "comma": kVK_ANSI_Comma, ",": kVK_ANSI_Comma, "period": kVK_ANSI_Period, ".": kVK_ANSI_Period,
            "slash": kVK_ANSI_Slash, "/": kVK_ANSI_Slash, "bracketleft": kVK_ANSI_LeftBracket, "[": kVK_ANSI_LeftBracket, "bracketright": kVK_ANSI_RightBracket, "]": kVK_ANSI_RightBracket,
        ]
        for (c, code) in zip("abcdefghijklmnopqrstuvwxyz", letterKeys) { k[String(c)] = code }
        for (i, code) in [kVK_ANSI_0, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9].enumerated() { k[String(i)] = code }
        return k
    }()

    static func flags(_ text: String) -> CGEventFlags? {
        var f: CGEventFlags = []
        for part in text.lowercased().split(separator: "+") {
            switch part {
            case "cmd", "command", "super", "meta", "win": f.insert(.maskCommand)
            case "ctrl", "control": f.insert(.maskControl)
            case "alt", "option", "opt": f.insert(.maskAlternate)
            case "shift": f.insert(.maskShift)
            default: return nil
            }
        }
        return f
    }

    static func key(_ text: String) -> (Int, CGEventFlags)? {
        let parts = text.split(separator: "+").map(String.init)
        guard let last = parts.last, let code = names[last.lowercased()], var f = flags(parts.dropLast().joined(separator: "+")) else { return nil }
        if last.count == 1, last != last.lowercased() || last.lowercased() == "plus" { f.insert(.maskShift) }
        return (code, f)
    }

    private func pause(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }

    private func post(_ e: CGEvent?) {
        guard !stopped || e?.type == .leftMouseUp || e?.type == .keyUp else { return }
        e?.setIntegerValueField(.eventSourceUserData, value: Self.mine)
        e?.post(tap: .cghidEventTap)
    }

    private func move(_ p: CGPoint) { mouse(.mouseMoved, p, []) }

    private func mouse(_ kind: CGEventType, _ p: CGPoint, _ flags: CGEventFlags, button: CGMouseButton = .left, count: Int64 = 1) {
        let e = CGEvent(mouseEventSource: source, mouseType: kind, mouseCursorPosition: p, mouseButton: button)
        e?.flags = flags
        if kind != .mouseMoved { e?.setIntegerValueField(.mouseEventClickState, value: count) }
        post(e)
    }

    private func tap(_ code: Int, _ flags: CGEventFlags) {
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: down)
            e?.flags = flags
            post(e)
        }
    }

    private static func belongs(_ p: CGPoint, to app: NSRunningApplication) -> Bool {
        guard let pid = Exactly.owner(at: p) else { return false }
        return pid == app.processIdentifier || NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == "com.apple.appkit.xpc.openAndSavePanelService"
    }

    private static func thing(at p: CGPoint, in app: NSRunningApplication) -> Thing {
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.6)
        var found: AXUIElement?
        guard AXUIElementCopyElementAtPosition(root, Float(p.x), Float(p.y), &found) == .success, var e = found else { return Thing() }
        var thing = read(e)
        let controls = ["AXButton", "AXLink", "AXMenuItem", "AXMenuButton", "AXPopUpButton", "AXCheckBox", "AXRadioButton", "AXTab"]
        for _ in 0..<4 where !thing.writes && !controls.contains(thing.role) {
            guard let up = attribute(e, kAXParentAttribute), CFGetTypeID(up) == AXUIElementGetTypeID() else { break }
            e = up as! AXUIElement
            let outer = read(e)
            if ["AXWindow", "AXScrollArea", "AXWebArea", "AXApplication", "AXSplitGroup"].contains(outer.role) { break }
            guard controls.contains(outer.role) else { continue }
            thing = Thing(role: outer.role, kind: outer.kind, label: [thing.label, outer.label].filter { !$0.isEmpty }.joined(separator: " "), id: outer.id)
        }
        return thing
    }

    private static func focused(in app: NSRunningApplication) -> Thing {
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.6)
        guard let e = attribute(root, kAXFocusedUIElementAttribute), CFGetTypeID(e) == AXUIElementGetTypeID() else { return Thing() }
        var thing = read(e as! AXUIElement)
        if thing.writes { thing.page = onPage(e as! AXUIElement) }
        return thing
    }

    private static func onPage(_ e: AXUIElement) -> Bool {
        var one = e
        for _ in 0..<80 {
            guard let up = attribute(one, kAXParentAttribute), CFGetTypeID(up) == AXUIElementGetTypeID() else { return true }
            one = up as! AXUIElement
            switch attribute(one, kAXRoleAttribute) as? String {
            case "AXWebArea": return true
            case "AXWindow", "AXApplication", "AXSheet": return false
            default: continue
            }
        }
        return true
    }

    private static func read(_ e: AXUIElement) -> Thing {
        func text(_ name: String) -> String { (attribute(e, name) as? String) ?? "" }
        var thing = Thing(role: text(kAXRoleAttribute), kind: text(kAXSubroleAttribute), id: text(kAXIdentifierAttribute))
        var words = [text(kAXTitleAttribute), text(kAXDescriptionAttribute), text(kAXHelpAttribute), text("AXPlaceholderValue")]
        if !thing.writes { words.append(text(kAXValueAttribute)) }
        if words.allSatisfy(\.isEmpty), let inside = attribute(e, kAXChildrenAttribute) as? [AXUIElement] {
            words = inside.prefix(4).flatMap { c in [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute].compactMap { attribute(c, $0) as? String } }
        }
        thing.label = words.filter { !$0.isEmpty }.joined(separator: " ").prefix(200).description
        return thing
    }

    private static func attribute(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, name as CFString, &value) == .success ? value : nil
    }
}
