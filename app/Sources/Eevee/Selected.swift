import AppKit
import Carbon.HIToolbox
import Observation
import SwiftUI

@MainActor @Observable
final class Selected {
    enum Way: String, CaseIterable { case shorter, clearer, fix, english, explain
        var name: String { switch self { case .shorter: "Shorter"; case .clearer: "Clearer"; case .fix: "Fix mistakes"; case .english: "To English"; case .explain: "Explain" } }
    }
    enum State: Equatable { case choosing, working(String), done(String, replaces: Bool), failed(String) }

    private(set) var text = ""
    private(set) var state = State.choosing
    var ask = ""
    @ObservationIgnored private var app: NSRunningApplication?
    @ObservationIgnored private var last: (Way?, String)?
    @ObservationIgnored private var asking = ""
    @ObservationIgnored private var panel: NSPanel?
    @ObservationIgnored private var escape: HotKey?
    @ObservationIgnored private var outside: Any?
    @ObservationIgnored var send: ([String: Any]) -> Void = { _ in }
    @ObservationIgnored var report: (String) -> Void = { _ in }

    private final class Panel: NSPanel { override var canBecomeKey: Bool { true } }

    func begin() async {
        if panel != nil { close(); return }
        guard let front = NSWorkspace.shared.frontmostApplication else { return }
        if let why = Self.refuses(front.bundleIdentifier ?? "", trusted: Exactly.allowed) {
            if !Exactly.allowed { Exactly.ask() }
            report(why)
            return
        }
        switch await Self.grab(from: front) {
        case .secret: report("That’s a password box, so Eevee stays out of it.")
        case .nothing: report("Select some text first, then press \(HotKey.selectLabel).")
        case .found(let found):
            app = front
            open(with: found)
        }
    }

    static func refuses(_ bundle: String, trusted: Bool) -> String? {
        if bundle.lowercased() != "com.eevee.app", Hands.blocked(bundle) { return "Eevee doesn’t read from password apps, System Settings or Terminal." }
        return trusted ? nil : "Eevee needs Accessibility to read what’s selected. Turn it on in Settings, This Mac, then try again."
    }

    func open(with found: String) {
        (text, state, ask, last) = (found, .choosing, "", nil)
        let panel = Panel(contentRect: CGRect(x: 0, y: 0, width: SelectedView.width, height: 100), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.collectionBehavior = Everywhere.behavior
        (panel.isOpaque, panel.backgroundColor, panel.hasShadow, panel.hidesOnDeactivate, panel.isReleasedWhenClosed) = (false, .clear, true, false, false)
        panel.title = "Eevee selected text"
        let host = NSHostingView(rootView: SelectedView(it: self).font(.ui(14)).tint(.ink))
        host.sizingOptions = [.preferredContentSize]
        panel.contentView = host
        self.panel = panel
        let size = host.fittingSize, mouse = NSEvent.mouseLocation, room = (NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main)?.visibleFrame ?? .zero
        panel.setContentSize(size)
        panel.setFrameTopLeftPoint(Self.place(size, near: mouse, in: room))
        guard !UserDefaults.demo else { panel.level = .normal; panel.setFrameTopLeftPoint(CGPoint(x: 1 - size.width, y: 500)); panel.orderBack(nil); return }
        panel.makeKeyAndOrderFront(nil)
        escape = HotKey(.escape) { [weak self] in self?.close() }
        outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in MainActor.assumeIsolated { self?.close() } }
    }

    static func place(_ size: CGSize, near mouse: CGPoint, in room: CGRect) -> CGPoint {
        let most: CGFloat = 430
        let x = min(max(mouse.x - 40, room.minX + 12), room.maxX - size.width - 12)
        let below = mouse.y - 18, y = below - most < room.minY + 12 ? min(room.maxY - 12, room.minY + 12 + most) : below
        return CGPoint(x: x, y: y)
    }

    func close() {
        panel?.orderOut(nil)
        (panel, escape, asking) = (nil, nil, "")
        if let outside { NSEvent.removeMonitor(outside) }
        outside = nil
    }

    func want(_ way: Way?) {
        let words = ask.trimmingCharacters(in: .whitespacesAndNewlines)
        guard way != nil || !words.isEmpty else { return }
        last = (way, words)
        asking = UUID().uuidString
        withAnimation(.fluid) { state = .working(way?.name ?? words) }
        send(["id": asking, "text": text, "way": way?.rawValue ?? "", "ask": words])
    }

    func again() { if let last { ask = last.1; want(last.0) } }
    func back() { withAnimation(.fluid) { state = .choosing } }

    func came(_ e: [String: Any]) {
        guard panel != nil, !asking.isEmpty, e["id"] as? String == asking else { return }
        asking = ""
        withAnimation(.fluid) {
            if let new = e["text"] as? String { state = .done(new, replaces: last?.0 != .explain) } else { state = .failed(e["problem"] as? String ?? "That didn’t work. Try again.") }
        }
    }

    func copy() {
        guard case .done(let new, _) = state else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(new, forType: .string)
        close()
    }

    func replace() {
        guard case .done(let new, true) = state, let app, !app.isTerminated else { return }
        close()
        Task {
            if !app.isActive { app.activate() }
            for _ in 0..<20 where !app.isActive { try? await Task.sleep(for: .milliseconds(50)) }
            guard app.isActive, NSWorkspace.shared.frontmostApplication == app, Self.focus(in: app)?.secret != true else {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(new, forType: .string)
                report("\(app.localizedName ?? "The app") isn’t in front any more, so the new text is copied. Paste it with ⌘V.")
                return
            }
            await Self.lending { board in
                let item = NSPasteboardItem()
                item.setString(new, forType: .string)
                for mark in Self.passing { item.setData(Data(), forType: mark) }
                board.writeObjects([item])
                let mine = board.changeCount
                Self.press(Keyboard.code("v") ?? kVK_ANSI_V)
                try? await Task.sleep(for: .milliseconds(500))
                return mine
            }
        }
    }

    enum Grabbed: Equatable { case nothing, secret, found(String) }

    private static func focus(in app: NSRunningApplication) -> (secret: Bool, text: String)? {
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.5)
        var found: CFTypeRef?
        guard AXUIElementCopyAttributeValue(root, kAXFocusedUIElementAttribute as CFString, &found) == .success, let found, CFGetTypeID(found) == AXUIElementGetTypeID() else { return nil }
        let e = found as! AXUIElement
        func read(_ name: String) -> String { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v as? String ?? "" : "" }
        return (read(kAXSubroleAttribute) == kAXSecureTextFieldSubrole, read(kAXSelectedTextAttribute))
    }

    private static func grab(from app: NSRunningApplication) async -> Grabbed {
        let focus = focus(in: app)
        if focus?.secret == true || IsSecureEventInputEnabled() { return .secret }
        if let text = focus?.text, !text.isEmpty { return .found(text) }
        var text = ""
        await lending { board in
            let before = board.changeCount
            for _ in 0..<20 where CGEventSource.flagsState(.combinedSessionState).intersection([.maskControl, .maskAlternate]) != [] { try? await Task.sleep(for: .milliseconds(25)) }
            press(Keyboard.code("c") ?? kVK_ANSI_C)
            for _ in 0..<20 where board.changeCount == before { try? await Task.sleep(for: .milliseconds(25)) }
            if board.changeCount != before { text = board.string(forType: .string) ?? "" }
            return board.changeCount
        }
        return text.isEmpty ? .nothing : .found(text)
    }

    private static let passing = ["org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType"].map { NSPasteboard.PasteboardType(rawValue: $0) }

    static func lending(_ board: NSPasteboard = .general, _ use: (NSPasteboard) async -> Int) async {
        let kept = (board.pasteboardItems ?? []).map { old in
            let new = NSPasteboardItem()
            for type in old.types { if let data = old.data(forType: type) { new.setData(data, forType: type) } }
            for mark in passing where !old.types.contains(mark) { new.setData(Data(), forType: mark) }
            return new
        }
        board.clearContents()
        guard await use(board) == board.changeCount else { return }
        board.clearContents()
        if !kept.isEmpty { board.writeObjects(kept) }
    }

    private static func press(_ key: Int) {
        let source = CGEventSource(stateID: .privateState)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(key), keyDown: down)
            e?.flags = .maskCommand
            e?.post(tap: .cghidEventTap)
        }
    }
}

struct SelectedView: View {
    static let width: CGFloat = 420
    @Bindable var it: Selected

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 8) {
                Text(it.text.trimmingCharacters(in: .whitespacesAndNewlines)).font(.ui(13)).foregroundStyle(.secondary).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                IconButton("dismiss", "Close", size: 14) { it.close() }
            }
            switch it.state {
            case .choosing:
                FlowRow { ForEach(Selected.Way.allCases, id: \.self) { way in Button(way.name) { it.want(way) }.buttonStyle(QuietButton()) } }
                InputBox(label: "What to do with it", prompt: "Or say what to do", text: $it.ask, showsLabel: false) { it.want(nil) }
            case .working(let what):
                HStack(spacing: 10) { ProgressView().controlSize(.small); Text(what).lineLimit(1) }.frame(minHeight: 40)
            case .done(let new, let replaces):
                ScrollView { Text(new).textSelection(.enabled).lineSpacing(3).frame(maxWidth: .infinity, alignment: .leading) }.frame(maxHeight: 220).fixedSize(horizontal: false, vertical: new.count < 420)
                HStack(spacing: 8) {
                    if replaces { Button("Replace") { it.replace() }.buttonStyle(InkButton()).keyboardShortcut(.defaultAction) }
                    Button("Copy") { it.copy() }.buttonStyle(QuietButton())
                    Spacer(minLength: 0)
                    IconButton("arrow_clockwise", "Try again", size: 16) { it.again() }
                    IconButton("chevron_left", "Something else", size: 16) { it.back() }
                }
            case .failed(let why):
                Text(why).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) { Button("Try again") { it.again() }.buttonStyle(QuietButton()); Button("Something else") { it.back() }.buttonStyle(QuietButton()) }
            }
        }
        .padding(16).frame(width: Self.width).background(Color.page, in: .rect(cornerRadius: 24, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color.hairline) }.foregroundStyle(Color.ink)
    }
}

struct FlowRow: Layout {
    var gap: CGFloat = 8
    var trailing = false
    private func rows(_ width: CGFloat, _ parts: Subviews) -> [(at: CGPoint, size: CGSize)] {
        var x: CGFloat = 0, y: CGFloat = 0, tall: CGFloat = 0
        return parts.map { p in
            let s = p.sizeThatFits(.unspecified)
            if x > 0, x + s.width > width { (x, y, tall) = (0, y + tall + gap, 0) }
            defer { x += s.width + gap; tall = max(tall, s.height) }
            return (CGPoint(x: x, y: y), s)
        }
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let r = rows(proposal.width ?? .infinity, subviews)
        return CGSize(width: proposal.width ?? r.map { $0.at.x + $0.size.width }.max() ?? 0, height: r.map { $0.at.y + $0.size.height }.max() ?? 0)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let all = rows(bounds.width, subviews)
        for (p, r) in zip(subviews, all) {
            let room = trailing ? bounds.width - (all.filter { $0.at.y == r.at.y }.map { $0.at.x + $0.size.width }.max() ?? 0) : 0
            p.place(at: CGPoint(x: bounds.minX + room + r.at.x, y: bounds.minY + r.at.y), proposal: .init(r.size))
        }
    }
}
