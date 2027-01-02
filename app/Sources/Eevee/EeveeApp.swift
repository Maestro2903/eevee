import SwiftUI

@main
enum Main {
    static func main() {
        if CommandLine.arguments.contains(Allowed.question) {
            exit(CGPreflightScreenCaptureAccess() ? 0 : 1)
        } else if CommandLine.arguments.contains(LidGuard.argument) {
            LidGuard.run()
        } else if CommandLine.arguments.contains(Films.argument) {
            Films.run()
        } else if CommandLine.arguments.contains("--import-keys") {
            let saved = Keychain.write(.deepgram, readLine() ?? "") && Keychain.write(.anthropic, readLine() ?? "")
            print(saved ? "Keys saved in the keychain." : "The keychain refused the keys.")
        } else {
            Moving.bringSettings()
            EeveeApp.main()
        }
    }
}

struct EeveeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    private var model: EeveeModel { delegate.model }

    var body: some Scene {
        Settings { EmptyView() }
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { model.openWindow(.settings) }.keyboardShortcut(",")
            }
            CommandGroup(replacing: .newItem) {
                Button("New chat") { model.newChat(); model.showWindow?() }.keyboardShortcut("n")
                Button("Search") { model.openWindow(); model.searching = true }
                Button("Open Eevee") { model.openWindow() }
            }
            CommandGroup(after: .toolbar) {
                Button("Bigger text") { Reading.shared.grow() }.keyboardShortcut("+").disabled(!Reading.shared.canGrow)
                Button("Smaller text") { Reading.shared.shrink() }.keyboardShortcut("-").disabled(!Reading.shared.canShrink)
                Button("Usual text size") { Reading.shared.step = 1 }.keyboardShortcut("0")
            }
            CommandMenu("Go") {
                ForEach(Array(Sidebar.places.enumerated()), id: \.offset) { i, p in
                    Button(p.2) { model.openWindow(p.0) }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)"))).disabled(model.setup != .ready)
                }
            }
            CommandMenu("Talk") {
                Button(model.phase == .asleep ? "Talk to Eevee" : "Stop talking") { model.toggleTalk() }.keyboardShortcut("t")
                Button("Circle something on the screen") { model.board.draw() }.disabled(model.setup != .ready)
                Button("Stop what Eevee’s doing") { model.interrupt() }.keyboardShortcut(".").disabled(![.thinking, .working, .speaking].contains(model.phase))
            }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let model = EeveeModel()
    private func setKeys() {
        (hotKey, drawKey, selectKey, dictateKey) = (nil, nil, nil, nil)
        hotKey = HotKey { [weak self] in self?.model.toggleTalk() }
        selectKey = HotKey(.select) { [weak self] in if let model = self?.model, model.setup == .ready { Task { await model.selected.begin() } } }
        dictateKey = HotKey(.dictate, released: { [weak self] in self?.model.dictating.released() }) { [weak self] in self?.model.dictating.pressed() }
        drawKey = HotKey(.draw) { [weak self] in if self?.model.setup == .ready { self?.model.board.draw() } }
    }

    private var hotKey: HotKey?
    private var drawKey: HotKey?
    private var selectKey: HotKey?
    private var dictateKey: HotKey?
    private var menuBar: MenuBar?

    static func plainWindow() -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1120, height: 760),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: true)
        w.title = "Eevee"
        w.collectionBehavior = [.fullScreenPrimary]
        return w
    }

    private var triedAgain = false

    private lazy var window: NSWindow = {
        let w = Self.plainWindow()
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.isOpaque = false
        w.backgroundColor = .clear
        w.toolbar = NSToolbar()
        w.toolbarStyle = .unified
        w.isReleasedWhenClosed = false
        w.contentMinSize = NSSize(width: 400, height: 540)
        let host = NSHostingView(rootView: ContentView(model: model).defaultAppStorage(.own))
        host.sizingOptions = []
        w.contentView = host
        w.initialFirstResponder = host
        w.center()
        if !UserDefaults.demo {
            w.setFrameAutosaveName("Eevee window")
            let seen = NSScreen.screens.contains { let part = $0.visibleFrame.intersection(w.frame); return part.width > 200 && part.height > 200 }
            if !seen { w.center() }
        }
        w.delegate = self
        return w
    }()

    func applicationWillFinishLaunching(_ notification: Notification) {
        if !model.inDock && !UserDefaults.demo || ProcessInfo.processInfo.environment["EEVEE_DEMO_FULL"] == "over" { NSApp.setActivationPolicy(.accessory) }
    }

    private func settleIcons() {
        menuBar?.visible = model.inMenuBar || !model.inDock
        let policy: NSApplication.ActivationPolicy = model.inDock || !model.inMenuBar ? .regular : .accessory
        guard NSApp.activationPolicy() != policy else { return }
        let front = window.isVisible && NSApp.isActive
        NSApp.setActivationPolicy(policy)
        guard front else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(60))
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            window.orderFrontRegardless()
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if ProcessInfo.processInfo.environment["EEVEE_DEMO"] != "1", let id = Bundle.main.bundleIdentifier,
           let other = NSRunningApplication.runningApplications(withBundleIdentifier: id).first(where: { $0 != .current && $0.bundleURL == Bundle.main.bundleURL && $0.activationPolicy != .prohibited }) {
            other.activate()
            exit(0)
        }
        model.overlay = Overlay(model: model)
        model.home = Notch(model: model)
        model.showWindow = { [weak self] in
            self?.window.makeKeyAndOrderFront(nil)
            if !UserDefaults.demo { self?.window.orderFrontRegardless() }
        }
        model.windowIsOpen = { [weak self] in self.map { $0.window.isVisible && !$0.window.isMiniaturized } ?? false }
        model.closeWindow = { [weak self] anywhere in
            guard let window = self?.window, window.isVisible, !window.isMiniaturized, anywhere || window.isOnActiveSpace else { return false }
            window.orderOut(nil)
            NSApp.deactivate()
            return true
        }
        model.inWindow = { [weak self] in
            if ProcessInfo.processInfo.environment["EEVEE_DEMO_TALK"] == "1" { return true }
            guard let self else { return false }
            return NSApp.isActive && self.window.isVisible && !self.window.isMiniaturized && self.window.isOnActiveSpace
        }
        menuBar = MenuBar(model: model)
        model.settleIcons = { [weak self] in self?.settleIcons() }
        if !UserDefaults.demo { settleIcons() }
        model.watchTimers()
        setKeys()
        model.theme.wear()
        HotKey.onChange = { [weak self] in self?.setKeys() }
        HotKey.onPause = { [weak self] in if let self { (hotKey, drawKey, selectKey, dictateKey) = (nil, nil, nil, nil) } }
        let env = ProcessInfo.processInfo.environment
        Task {
            await model.launch()
            if let taken = HotKey.taken([(hotKey, HotKey.Keys.talk), (drawKey, .draw), (selectKey, .select), (dictateKey, .dictate)].filter { $0.0 == nil }.map(\.1)) { model.report(taken) }
            if env["EEVEE_DEMO"] == "1", let place = env["EEVEE_DEMO_PLACE"] {
                openForDemo(place, env)
            } else if model.setup == .ready { model.greet() } else { model.openWindow() }
            if !UserDefaults.demo {
                if Updates.misplaced(Bundle.main.bundleURL) { model.report("Move Eevee to your Applications folder and open it from there, or it can’t update itself.") } else if let news = model.updates.welcome() { model.report(news) }
                model.updates.begin(idle: { [model] in model.idle && !NSApp.isActive }) { NSApp.terminate(nil) }
            }
        }
    }

    func windowWillEnterFullScreen(_ notification: Notification) {
        window.toolbar = nil
        model.fullScreen = true
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        triedAgain = false
        Task {
            try? await Task.sleep(for: .milliseconds(150))
            guard window.styleMask.contains(.fullScreen), !window.isOnActiveSpace else { return }
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
        }
    }

    func windowDidFailToEnterFullScreen(_ window: NSWindow) {
        model.fullScreen = false
        dressed()
        guard !triedAgain else { triedAgain = false; return }
        triedAgain = true
        Task { try? await Task.sleep(for: .milliseconds(700)); if window.isVisible, !model.fullScreen, !window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) } }
    }

    func windowWillExitFullScreen(_ notification: Notification) { model.fullScreen = false }

    func windowDidExitFullScreen(_ notification: Notification) { dressed() }

    private func dressed() {
        window.toolbar = NSToolbar()
        window.toolbarStyle = .unified
    }

    private func openForDemo(_ place: String, _ env: [String: String]) {
        let places: [String: Place] = ["mail": .mail, "music": .music, "files": .files, "routines": .routines, "settings": .settings, "past": .past(1)]
        if place == "menu" { menuBar?.toggle(); return }
        if let way = env["EEVEE_DEMO_SELECT"] {
            model.selected.open(with: "Would you perhaps like to have lunch with me on Friday, if you happen to be free and it isn’t too much trouble?")
            if let way = Selected.Way(rawValue: way) { model.selected.want(way) }
        }
        if let command = env["EEVEE_DEMO_TOOLS"] {
            Task {
                try? await Task.sleep(for: .seconds(2))
                if let made = try? Plug.read(command, name: "LinkedIn") { model.plugs.add(made) }
                for one in Skill.ideas.prefix(2) { model.save(skill: one); try? await Task.sleep(for: .seconds(0.3)) }
            }
        }
        if let what = env["EEVEE_DEMO_ROUTINES"] {
            Task {
                try? await Task.sleep(for: .seconds(2))
                if what != "none" { for one in Routine.examples.prefix(3) where !model.routines.contains(where: { $0.name == one.routine.name }) { model.save(routine: one.routine); try? await Task.sleep(for: .seconds(0.4)) } }
                if ["run", "open"].contains(what), let one = model.routines.first { model.run(routine: one) }
                if what == "edit" { model.editingRoutine = Routine(name: "Week ahead", what: Routine.examples[4].routine.what, kind: .chosen, days: [6], at: 19) }
            }
        }
        if env["EEVEE_DEMO_QUIET"] == "1" {
            NSApp.setActivationPolicy(.accessory)
            model.place = places[place] ?? .chat
            window.orderBack(nil)
            model.searching = env["EEVEE_DEMO_SEARCH"] == "1"
            if env["EEVEE_DEMO_MODELS"] != nil {
                model.ring.pretend([Company(id: "claude", name: "Claude", models: [Model(id: "claude-opus-5-6", name: "Claude Opus 5.6", about: "$4 in, $20 out", room: 1_000_000), Model(id: "claude-sonnet-5-6", name: "Claude Sonnet 5.6", about: "$2 in, $10 out", room: 1_000_000), Model(id: "claude-haiku-5-5", name: "Claude Haiku 5.5", about: "$0.1 in, $0.5 out", room: 1_000_000)]),
                                    Company(id: "openrouter", name: "OpenRouter", models: [Model(id: "moonshotai/kimi-k3.2-flash", name: "MoonshotAI: Kimi K3.2 Flash", about: "$0.3 in, $1.2 out", room: 1_048_576)]), Company(id: "groq", name: "Groq", models: [Model(id: "openai/gpt-oss-120b", name: "openai/gpt-oss-120b", room: 131_072)])])
            }
            if let lines = env["EEVEE_DEMO_TYPE"] {
                Task { for line in lines.split(separator: "|") { model.type(String(line)); try? await Task.sleep(for: .seconds(5)) } }
            }
            if let part = env["EEVEE_DEMO_PART"].flatMap(SettingsPart.init) { model.settingsPart = part }
            if env["EEVEE_DEMO_TALK"] == "1" { Task { try? await Task.sleep(for: .seconds(2)); model.toggleTalk() } }
            if env["EEVEE_DEMO_NEWS"] == "1" { Task { try? await Task.sleep(for: .seconds(4)); model.demoNews() } }
            if env["EEVEE_DEMO_STAY"] == "1" { Task { try? await Task.sleep(for: .seconds(4)); await model.demoStay() } }
            if let given = env["EEVEE_DEMO_GIVE"] { Task { try? await Task.sleep(for: .seconds(6)); model.give(given.split(separator: "|").map { URL(filePath: String($0)) }); if env["EEVEE_DEMO_SENDS"] == "1" { model.type("What do you see?", with: model.giving); model.giving = Array(model.giving.prefix(2)) } } }
            if env["EEVEE_DEMO_NEWS"] == "offer" { Task { try? await Task.sleep(for: .seconds(4)); model.demoOffer() } }
            if env["EEVEE_DEMO_NEWS"] == "unsend" { Task { try? await Task.sleep(for: .seconds(4)); model.demoUnsend() } }
            if env["EEVEE_DEMO_NEWS"] == "settings" { model.news = .all; model.newsAsks = true; model.explicit = true }
            if env["EEVEE_DEMO_INSTAGRAM"] == "1" { Task { try? await Task.sleep(for: .seconds(4)); model.instagram = .init(connected: true, name: "you"); model.whatsapp = .init(connected: true, linked: true, name: "You") } }
            if env["EEVEE_DEMO_WHATSAPP"] == "1" { Task { try? await Task.sleep(for: .seconds(4)); model.whatsapp = .init(code: "2@" + String(repeating: "made-up-", count: 28)) } }
            if let path = env["EEVEE_DEMO_HAND"] { Task { try? await Task.sleep(for: .seconds(2)); model.hand([URL(filePath: path)]) } }
            if env["EEVEE_DEMO_CHOICES"] == "1" {
                Task {
                    @MainActor func say(_ what: String) async {
                        try? await Task.sleep(for: .seconds(1))
                        NSLog("choice %@: dock %d, menu bar %d, notch %d, over the screen in the notch %d", what, NSApp.activationPolicy() == .regular ? 1 : 0, menuBar?.visible == true ? 1 : 0,
                              NSApp.windows.contains { $0.title == "Eevee notch" && $0.isVisible } ? 1 : 0, model.notched ? 1 : 0)
                    }
                    try? await Task.sleep(for: .seconds(2))
                    settleIcons(); await say("start")
                    model.inDock = false; await say("no dock")
                    model.inMenuBar = false; await say("neither")
                    model.inDock = true; await say("no menu bar")
                    model.inMenuBar = true; await say("both")
                    model.inNotch = false; await say("floating")
                    model.inNotch = true; await say("notch again")
                }
            }
            if env["EEVEE_DEMO_FULL_LOOK"] == "1" { model.fullScreen = true }
            if let look = env["EEVEE_DEMO_CARD"] {
                Task {
                    try? await Task.sleep(for: .seconds(2))
                    let day = Calendar.current.startOfDay(for: .now), tea = Plan(id: "1", kind: .event, title: "Tea with Asha", start: day.addingTimeInterval(61_200), end: day.addingTimeInterval(64_800), place: "Blue Door Café", google: true, guests: ["asha@example.com"], calendar: "Google")
                    @MainActor func ask(_ verb: String, _ fields: [String: String]) { model.pretend(Card(id: "demo", content: .approval(Approval(verb: verb, fields: fields, status: .waiting, note: "")))) }
                    switch look {
                    case "draft": ask("send", ["to": "asha@example.com", "cc": env["EEVEE_DEMO_CC"] ?? "", "bcc": "", "subject": "Friday", "body": "Hi Asha,\n\nHere’s the plan for Friday. Let me know if six works.\n\nThanks", "attached": "/System/Library/CoreServices/DefaultDesktop.heic\n/System/Library/Fonts/Geneva.ttf"])
                    case "change": ask("change_event", tea.fields)
                    case "delete": ask("delete_event", ["what": "New Year’s Day, Friday, January 1, all day, Home\nNew Year’s Day, Friday, January 1, all day, Work", "guests": ""])
                    default: model.pretend(Card(id: "agenda", content: .agenda([tea, Plan(id: "2", kind: .event, title: "New Year’s Day", start: day.addingTimeInterval(86_400), allDay: true, calendar: "Holidays", canChange: false), Plan(id: "3", kind: .event, title: "Gym", start: day.addingTimeInterval(97_200), end: day.addingTimeInterval(100_800), calendar: "Home", repeats: true)])))
                    }
                }
            }
            if let look = env["EEVEE_DEMO_RING"] {
                let done: [Service: KeyRing.State] = [.claude: .works("…x7Qa"), .openrouter: .works("…k29d"), .chatgpt: .works("asha@example.com"), .own: .works("http://localhost:11434/v1"), .deepgram: .works("…91fe"), .elevenlabs: .works("…b40c")]
                Task {
                    try? await Task.sleep(for: .seconds(2.5))
                    model.phones = Phones(["ready": ["code", "added"].contains(look), "items": look == "added" ? [["id": "a", "name": "iPhone", "on": true]] : []])
                    if look == "code" { model.phoneCode = "eevee://pair?u=https%3A%2F%2Feevee-link.example.workers.dev&a=made-up-made-up-made-up-made-up-00&i=0011223344556677&k=bWFkZS11cC1tYWRlLXVwLW1hZGUtdXAtbWFkZS11cDA&n=Mac" }
                    if let mind = env["EEVEE_DEMO_MIND"].flatMap(Service.init) { model.ring.pretend(mind, env["EEVEE_DEMO_SPEECH"].flatMap(Service.init) ?? .deepgram) }
                    switch look {
                    case "empty": model.ring.show([:])
                    case "checking": model.ring.show([.claude: .works("…x7Qa"), .deepgram: .checking])
                    case "problem": model.ring.show([.claude: .problem(KeyCheck.words(.noCredit, .claude)!, billing: true), .deepgram: .problem(KeyCheck.words(.refused, .deepgram)!, billing: false)])
                    case "relay": model.ring.show(done, relay: .setting(.upload))
                    case "choose": model.ring.show(done, relay: .choosing([.init(id: "1", name: "Personal"), .init(id: "2", name: "The studio")]))
                    case "refused": model.ring.show(done, relay: .failed(RelaySetup.Failure.cantChange.localizedDescription))
                    default: model.ring.show(done)
                    }
                }
                model.introducing = place == "setup"
                if let step = env["EEVEE_DEMO_STEP"].flatMap(SetupStep.init) { if step != .cloud || look == "joined" { model.vault.pretend() }; model.setupStep = step }
            }
            if place == "mail" && env["EEVEE_DEMO_KEYS"] == nil { Task { try? await Task.sleep(for: .seconds(3)); if let first = model.letters.first { model.read(first) } } }
            if env["EEVEE_DEMO_CIRCLE"] == "1" {
                Task {
                    try? await Task.sleep(for: .seconds(2))
                    model.board.draw()
                    try? await Task.sleep(for: .seconds(1))
                    for i in 0...70 { let a = Double(i) / 70 * 6.7 - 2; model.board.ink.append(CGPoint(x: 1080 + 170 * cos(a) + Double(i) * 0.3, y: 470 + 105 * sin(a) + Double(i) * 0.15)) }
                    try? await Task.sleep(for: .seconds(1.5))
                    model.board.finishDrawing(in: NSScreen.main?.frame.size ?? .zero)
                }
            }
            if let keys = env["EEVEE_DEMO_KEYS"] {
                Task {
                    try? await Task.sleep(for: .seconds(3))
                    for code in keys.split(separator: ",").compactMap({ UInt16($0) }) {
                        if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.function, .numericPad], timestamp: ProcessInfo.processInfo.systemUptime,
                                                    windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code) { NSApp.postEvent(e, atStart: false) }
                        try? await Task.sleep(for: .seconds(0.4))
                        NSLog("chosen %@", (place == "mail" ? model.letter?.from : model.chosen?.lastPathComponent) ?? "nothing")
                    }
                }
            }
            if env["EEVEE_DEMO_TOUR"] == "1" {
                Task { for next in [Place.music, .chat, .settings, .mail, .chat, .music] { try? await Task.sleep(for: .seconds(1.4)); model.place = next } }
            }
            if place == "overlay" {
                if env["EEVEE_DEMO_BUBBLE"] == "1" { model.startTyping(); model.type("How far is the moon", overScreen: true) }
                if let path = env["EEVEE_DEMO_OPEN"] { model.browse(URL(filePath: path)) }
                if env["EEVEE_DEMO_PLAYER"] == "1" { Task { try? await Task.sleep(for: .seconds(2)); model.showPlayer() } }
            } else if let path = env["EEVEE_DEMO_OPEN"] { model.show(URL(filePath: path)) }
        } else { model.openWindow(places[place] ?? .chat) }
        if let width = env["EEVEE_DEMO_WIDTH"].flatMap(Double.init) {
            window.setContentSize(NSSize(width: width, height: env["EEVEE_DEMO_HEIGHT"].flatMap(Double.init) ?? 720))
        }
        if env["EEVEE_DEMO_QUIET"] == "1" { window.setFrameOrigin(NSPoint(x: -9000, y: 0)) }
        if env["EEVEE_DEMO_FULL"] == "1" { window.toggleFullScreen(nil) }
        if env["EEVEE_DEMO_FULL"] == "over" {
            Task {
                try? await Task.sleep(for: .seconds(1))
                NSApp.activate()
                window.makeKeyAndOrderFront(nil)
                window.orderFrontRegardless()
                try? await Task.sleep(for: .seconds(2))
                window.standardWindowButton(.zoomButton)?.performClick(nil)
            }
        }
    }

    func applicationDidResignActive(_ notification: Notification) { model.leftWindow() }
    func applicationDidBecomeActive(_ notification: Notification) { model.lookAtMicrophone(); if model.inWindow() { model.enteredWindow() } }
    func windowDidBecomeKey(_ notification: Notification) { if model.inWindow() { model.enteredWindow() } }
    func windowWillClose(_ notification: Notification) { Tube.shared.stop(in: Tube.chat); model.leftWindow() }
    func windowWillStartLiveResize(_ notification: Notification) { Dragging.on = true }
    func windowDidEndLiveResize(_ notification: Notification) { Dragging.on = false }
    func windowDidMiniaturize(_ notification: Notification) { model.leftWindow() }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !window.isVisible { model.openWindow() }
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Brain.note("Eevee is closing, " + Self.asked())
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) { model.quit() }

    private static func asked() -> String {
        guard let event = NSAppleEventManager.shared().currentAppleEvent, event.eventID == AEEventID(kAEQuitApplication) else { return "from its own menu or a restart it began" }
        let pid = event.attributeDescriptor(forKeyword: AEKeyword(keySenderPIDAttr))?.int32Value ?? 0
        let reason = event.attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason))?.typeCodeValue ?? 0
        return "asked by \(NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "process \(pid)"), reason \(reason)"
    }
}
