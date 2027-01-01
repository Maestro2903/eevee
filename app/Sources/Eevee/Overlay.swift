import AppKit
import SwiftUI

@MainActor
final class Overlay {
    static let width: CGFloat = 496

    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { true }
    }

    private final class Host<Content: View>: NSHostingView<Content> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    private var panel: NSPanel
    private lazy var everywhere = Everywhere({ [weak self] in self?.panel }, replace: { [weak self] in self?.panel = $0 }, make: Self.make)
    private let touch = TouchAreas()
    private var monitors: [Any] = []
    private var screen: NSScreen?
    private let model: EeveeModel

    init(model: EeveeModel) {
        self.model = model
        panel = Self.make()
        let host = Host(rootView: OverlayView(model: model, touch: touch, drag: { [weak self] in self?.follow(drag: $0) }).font(.ui(14)).tint(.ink))
        host.sizingOptions = []
        panel.contentView = host
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(settle), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(settle), name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    private static func make() -> NSPanel {
        let panel = Panel(contentRect: CGRect(x: 0, y: 0, width: width, height: 600), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.collectionBehavior = Everywhere.behavior
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.title = "Eevee"
        return panel
    }

    @objc func settle() {
        guard panel.isVisible, let now = NSScreen.screens.first(where: { $0 == screen }) ?? NSScreen.main else { return }
        place(on: now)
    }

    func show() {
        guard !panel.isVisible else { return }
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        guard let screen else { return }
        place(on: screen)
        panel.ignoresMouseEvents = true
        if ProcessInfo.processInfo.environment["EEVEE_DEMO_QUIET"] == "1" {
            panel.level = .normal
            panel.setFrameOrigin(NSPoint(x: 1 - Self.width, y: 0))
            panel.orderBack(nil)
        } else { everywhere.show() }
        let moves: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseUp]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: moves, handler: { [weak self] _ in self?.follow() }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: moves, handler: { [weak self] e in self?.follow(); return e }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] e in
            guard let self, e.keyCode == 53, e.window === self.panel else { return e }
            self.model.closeLatest()
            return nil
        }) { monitors.append(m) }
        follow()
    }

    func orb(on screen: NSScreen) -> CGPoint? {
        guard panel.isVisible, self.screen == screen, model.phase != .asleep || model.typing else { return nil }
        if model.notched, let notch = model.notch { return CGPoint(x: screen.frame.width / 2 - notch.width / 2 - 24, y: notch.height / 2) }
        return CGPoint(x: panel.frame.minX - screen.frame.minX + model.orbAt.x, y: screen.frame.maxY - panel.frame.maxY + model.orbAt.y)
    }

    func takeKeys() { panel.makeKey() }

    private static func room(on screen: NSScreen) -> CGRect {
        let full = screen.frame, free = screen.visibleFrame
        let top = min(free.maxY, full.maxY - max(screen.safeAreaInsets.top, NSStatusBar.system.thickness))
        return CGRect(x: free.minX, y: free.minY, width: free.width, height: top - free.minY)
    }

    private func place(on screen: NSScreen) {
        self.screen = screen
        let area = Self.room(on: screen), half = OverlayView.space / 2
        model.notched = model.inNotch && (Notch.size(on: screen) != nil || UserDefaults.demo)
        if model.notched {
            model.orbAt = CGPoint(x: Self.width / 2, y: 0)
            panel.setFrame(CGRect(x: (screen.frame.midX - Self.width / 2).rounded(), y: area.minY, width: Self.width, height: area.height), display: true)
            return
        }
        let spot = UserDefaults.own.array(forKey: "orbSpot") as? [Double]
        let x = area.minX + min(max((spot?.first ?? 1) * area.width, half), area.width - half)
        let down = min(max((spot?.last ?? 0) * area.height, half), area.height - half)
        let left = min(max(x - Self.width / 2, area.minX), area.maxX - Self.width).rounded()
        model.orbAt = CGPoint(x: x - left, y: down)
        panel.setFrame(CGRect(x: left, y: area.minY, width: Self.width, height: area.height), display: true)
    }

    private func follow(drag done: Bool) {
        let p = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(p) }) else { return }
        let area = Self.room(on: screen)
        UserDefaults.own.set([(p.x - area.minX) / area.width, (area.maxY - p.y) / area.height].map { min(1, max(0, $0)) }, forKey: "orbSpot")
        model.orbMoved = true
        place(on: screen)
        if done { follow() }
    }

    func resetSpot() {
        UserDefaults.own.removeObject(forKey: "orbSpot")
        model.orbMoved = false
        if let screen { place(on: screen) }
    }

    func hide() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        panel.orderOut(nil)
    }

    private func follow() {
        guard NSEvent.pressedMouseButtons == 0 else { return }
        let p = panel.convertPoint(fromScreen: NSEvent.mouseLocation)
        let mine = touch.contains(CGPoint(x: p.x, y: panel.frame.height - p.y))
        if panel.ignoresMouseEvents == mine { panel.ignoresMouseEvents = !mine }
    }
}

final class TouchAreas {
    private var areas: [String: CGRect] = [:]
    func set(_ id: String, _ rect: CGRect?) { areas[id] = rect }
    func contains(_ p: CGPoint) -> Bool { areas.values.contains { $0.contains(p) } }
}

private extension View {
    func touchable(_ id: String, _ areas: TouchAreas) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { areas.set(id, $0) }
            .onDisappear { areas.set(id, nil) }
    }
}

struct OverlayView: View {
    let model: EeveeModel
    let touch: TouchAreas
    let drag: (_ done: Bool) -> Void
    @State private var height: CGFloat = 900
    @State private var nearOrb = false
    @Environment(\.accessibilityReduceMotion) private var still

    static let orb: CGFloat = 76
    static let space: CGFloat = 116

    private var present: Bool { !model.notched && (model.phase != .asleep || model.greeting || model.perked || model.using != nil || model.typing) }
    private var below: Bool { model.orbAt.y < height / 2 }
    private var side: HorizontalAlignment {
        model.orbAt.x > Overlay.width * 0.66 ? .trailing : model.orbAt.x < Overlay.width * 0.34 ? .leading : .center
    }
    private var reach: CGFloat { model.notched ? model.notchDepth + 14 : present ? Self.space / 2 - 6 : -Self.space / 2 + 12 }

    var body: some View {
        ZStack {
            VStack(alignment: side, spacing: 12) {
                if below { said; bubble; cards } else { cards; said; bubble }
            }
            .padding(.horizontal, 20)
            .padding(.top, below ? model.orbAt.y + reach : 0)
            .padding(.bottom, below ? 0 : height - model.orbAt.y + reach)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: Alignment(horizontal: side, vertical: below ? .top : .bottom))
            if present {
                presence.position(model.orbAt).transition(.scale(scale: 0.4, anchor: UnitPoint(x: model.orbAt.x / Overlay.width, y: model.orbAt.y / max(1, height))).combined(with: .opacity))
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .animation(still ? .easeOut(duration: 0.2) : .spring(duration: 0.5, bounce: 0.18), value: present)
        .animation(still ? .easeOut(duration: 0.2) : .spring(duration: 0.45, bounce: 0.12), value: model.floating)
        .animation(still ? .easeOut(duration: 0.2) : .spring(duration: 0.38, bounce: 0.2), value: model.typing)
        .animation(.easeOut(duration: 0.16), value: model.line)
        .animation(.fluid, value: model.notchDepth)
    }

    @ViewBuilder private var said: some View {
        if let caption = model.line, !model.typing, !model.notched {
            Text(caption)
                .font(.ui(15, .medium)).lineSpacing(3)
                .lineLimit(3).truncationMode(.head).textSelection(.enabled)
                .contentTransition(.opacity)
                .padding(.horizontal, 18).padding(.vertical, 11)
                .glass(22)
                .frame(maxWidth: 400, alignment: Alignment(horizontal: side, vertical: .center))
                .transition(.opacity)
                .accessibilityAddTraits(.updatesFrequently)
        }
    }

    @ViewBuilder private var bubble: some View {
        if model.typing {
            ChatBubble(model: model).touchable("bubble", touch)
                .transition(.fluid(from: 0.7, anchor: UnitPoint(x: model.orbAt.x / Overlay.width, y: below ? 0 : 1)))
        }
    }

    private var presence: some View {
        Button { model.phase == .speaking ? model.interrupt() : model.toggleTalk() } label: {
            Orb(phase: model.using != nil && model.phase == .asleep ? .working : (model.greeting || model.perked) && model.phase == .asleep ? .listening : model.phase, audio: model.audio, shape: model.bodyShape, tint: model.bodyColor, feeling: model.feeling)
                .frame(width: Self.orb, height: Self.orb).frame(width: Self.space, height: Self.space).contentShape(.rect(cornerRadius: 24).inset(by: 16))
        }
        .buttonStyle(.plain)
        .simultaneousGesture(DragGesture(minimumDistance: 6).onChanged { _ in drag(false) }.onEnded { _ in drag(true) })
        .accessibilityLabel(model.phase == .speaking ? "Interrupt Eevee" : model.phase == .asleep ? "Talk to Eevee" : "Stop talking")
        .accessibilityActions {
            Button(model.typing ? "Close chat" : "Type to Eevee") { if model.typing { model.stopTyping() } else { model.startTyping() } }
            if model.track != nil { Button("Show the player") { model.showPlayer() } }
            Button("Open Eevee’s window") { model.openWindow() }
            Button("Close Eevee and its panels") { model.leave() }
        }
        .overlay(alignment: model.orbAt.x > Overlay.width / 2 ? .leading : .trailing) {
            HStack(spacing: 8) {
                side("chat", model.typing ? "Close chat" : "Type to Eevee") {
                    if model.typing { model.stopTyping() } else { model.startTyping() }
                }
                if model.track != nil { side("music_note_2", "Show the player") { model.showPlayer() } }
                side("window", "Open Eevee’s window") { model.openWindow() }
                side("dismiss", "Close Eevee and its panels") { model.leave() }
            }
            .fixedSize()
            .touchable("controls", touch)
            .opacity(nearOrb ? 1 : 0)
            .alignmentGuide(.leading) { $0[.trailing] + 2 }.alignmentGuide(.trailing) { $0[.leading] - 2 }
        }
        .onHover { nearOrb = $0 }
        .animation(.easeOut(duration: 0.15), value: nearOrb)
        .touchable("orb", touch)
    }

    private func side(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Icon(icon, size: 16).frame(width: 34, height: 34)
                .glassEffect(.regular.interactive(), in: .circle).contentShape(.circle)
        }
        .buttonStyle(.plain).accessibilityLabel(label).help(label)
    }

    private var cards: some View {
        let taken = (below ? model.orbAt.y : height - model.orbAt.y) + max(0, reach) + 110
        let room = max(200, height - taken), count = CGFloat(max(1, model.floating.count))
        return VStack(spacing: 12) {
            if !below { closeAll }
            ForEach(below ? model.floating.reversed() : model.floating, id: \.self) { id in
                if let card = model.cards[id] {
                    FloatingCard(model: model, card: card, limit: (room - 46 - 12 * count) / count)
                        .touchable(id, touch)
                        .transition(.asymmetric(
                            insertion: AnyTransition(.fluid(from: 0.86, anchor: below ? .top : .bottom)).combined(with: .offset(y: below ? -28 : 28)),
                            removal: AnyTransition(.fluid(from: 0.94, anchor: below ? .top : .bottom))))
                }
            }
            if below { closeAll }
        }
        .frame(maxHeight: room, alignment: below ? .top : .bottom)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var closeAll: some View {
        if model.floating.count > 1 {
            Button("Close all") { model.closeAll() }.buttonStyle(QuietButton())
                .touchable("close-all", touch).transition(.opacity)
        }
    }
}

private struct ChatBubble: View {
    let model: EeveeModel
    @State private var text = ""
    @State private var natural: CGFloat = 0
    @State private var listing = false
    @FocusState private var focused: Bool

    private struct Line: Identifiable { let id: Int; let text: String; let mine: Bool; var old = false }

    private var lines: [Line] {
        model.moments.suffix(40).compactMap {
            switch $0.kind {
            case .user(let t): Line(id: $0.id, text: t, mine: true)
            case .eevee(let t): Line(id: $0.id, text: t, mine: false, old: $0.old)
            case .card, .given, .failed: nil
            }
        }
    }

    private var title: String { model.talks.first { $0.id == model.currentTalk }?.title ?? "New chat" }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                Button { listing.toggle() } label: {
                    HStack(spacing: 6) {
                        Text(listing ? "Recent chats" : title).font(.ui(13, .medium)).lineLimit(1)
                        Icon("chevron_down", size: 14).rotationEffect(.degrees(listing ? 180 : 0)).foregroundStyle(.secondary)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain).disabled(model.talks.isEmpty).accessibilityLabel("Recent chats")
                Spacer(minLength: 8)
                IconButton("compose", "New chat", size: 16) { model.newChat(); listing = false }
                IconButton("dismiss", "Close chat", size: 16) { model.stopTyping() }
            }
            .padding(.leading, 16).padding(.trailing, 8).frame(height: 44)

            if listing { chats } else if !lines.isEmpty { talk }

            if model.correcting != nil {
                HStack(spacing: 7) {
                    Icon("edit", size: 14)
                    Text("Fix what was misheard").font(.ui(13))
                    Spacer(minLength: 0)
                    IconButton("dismiss", "Stop editing", size: 12) { model.correcting = nil; text = "" }
                }
                .foregroundStyle(.secondary).padding(.leading, 16).padding(.trailing, 10)
            }
            HStack(alignment: .bottom, spacing: 2) {
                TextField("Type to Eevee", text: $text, axis: .vertical)
                    .textFieldStyle(.plain).font(.ui(15)).lineLimit(1...6)
                    .focused($focused).onSubmit(send)
                    .padding(.leading, 14).padding(.vertical, 12)
                Button(action: send) {
                    Icon("arrow_up", size: 18).foregroundStyle(Color.onMarker).frame(width: 32, height: 32)
                        .background(Color.marker, in: .circle).opacity(text.isEmpty ? 0.4 : 1).contentShape(.circle)
                }
                .buttonStyle(.plain).disabled(text.isEmpty).accessibilityLabel("Send").padding(6)
            }
            .background(.primary.opacity(0.07), in: .rect(cornerRadius: 18, style: .continuous))
            .padding(8)
        }
        .frame(maxWidth: .infinity)
        .glass(24)
        .animation(.fluid, value: listing).animation(ChatMotion.spring, value: lines.count)
        .onExitCommand { if listing { listing = false } else { model.stopTyping() } }
        .onAppear { focused = true }
    }

    private var talk: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(lines) { line in
                    if line.mine { UserBubble(text: line.text) { model.correct(line.text); text = line.text; model.composing = ""; focused = true }.transition(.sent) }
                    else { ArrivingText(text: line.text, old: line.old).font(.ui(14)).lineSpacing(4).frame(maxWidth: .infinity, alignment: .leading).transition(.came) }
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 6)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { natural = $0 }
        }
        .defaultScrollAnchor(.bottom, for: .initialOffset).defaultScrollAnchor(.bottom, for: .sizeChanges).scrollBounceBehavior(.basedOnSize).scrollIndicators(.never)
        .frame(height: min(natural, 300))
    }

    private var chats: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(model.talks.prefix(20)) { talk in
                    PillRow(selected: talk.id == model.currentTalk) { model.resume(talk); listing = false; focused = true } content: {
                        Text(talk.title).lineLimit(1)
                        Spacer(minLength: 8)
                        if talk.pinned { Icon("pin_filled", size: 12).opacity(0.6) }
                        Text(talk.started, format: Calendar.current.isDateInToday(talk.started) ? .dateTime.hour().minute() : .dateTime.day().month())
                            .font(.ui(13)).opacity(0.6)
                    }
                }
            }
            .padding(.horizontal, 8)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(CGFloat(min(20, model.talks.count)) * 34, 272))
    }

    private func send() {
        let said = text
        text = ""
        model.type(said, overScreen: true)
    }
}

private struct FloatingCard: View {
    let model: EeveeModel
    let card: Card
    let limit: CGFloat
    @State private var natural: CGFloat?

    private var pinned: Bool { model.pinned.contains(card.id) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                if case .browse(let url) = card.content {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 20, height: 20).padding(.trailing, 7)
                } else { Icon(card.heading.icon, size: 16).foregroundStyle(.primary.opacity(0.8)).padding(.trailing, 7) }
                Text(card.heading.title).font(.ui(13, .medium)).foregroundStyle(.primary.opacity(0.8)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                if case .browse(let url) = card.content {
                    IconButton("chevron_left", "Up one folder", size: 16) { model.browse(url.deletingLastPathComponent()) }
                    IconButton("window", "Open in Eevee’s window", size: 16) {
                        model.openWindow()
                        model.show(url)
                    }
                }
                if card.isShown { IconButton("chat", "Open in the chat", size: 16) { model.openInChat(card.id) } }
                IconButton(pinned ? "pin_off" : "pin", pinned ? "Unpin" : "Keep on screen", size: 16) { model.pin(card.id) }
                IconButton("dismiss", "Close", size: 16) { model.close(card.id) }
            }
            .padding(.leading, 16).padding(.trailing, 8).frame(height: 44)
            .accessibilityElement(children: .contain)
            ScrollView {
                CardView(model: model, card: card, floating: true).environment(\.place, card.id)
                    .padding(.top, -6)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { natural = $0 }
            }
            .frame(height: min(natural ?? 60, max(120, limit - 44)))
            .scrollBounceBehavior(.basedOnSize)
        }
        .clipShape(.rect(cornerRadius: 24, style: .continuous))
        .glass(24)
        .onHover { model.hold($0) }
    }
}

struct BrowseCard: View {
    let model: EeveeModel
    let url: URL
    @State private var items: [FileItem] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if FileItem(url)?.isFolder == true {
                if items.isEmpty {
                    Text("This folder is empty.").foregroundStyle(.secondary).padding(.horizontal, 18).padding(.bottom, 18)
                } else {
                    let pictures = items.filter { Photos.isPhoto($0.url) }, others = items.filter { !Photos.isPhoto($0.url) }
                    ScrollView {
                        VStack(spacing: 10) {
                            let mostly = pictures.count >= others.count
                            if mostly && !pictures.isEmpty { PhotoGrid(photos: pictures.map(\.url), columns: 4) { model.browse($0) } }
                            if !others.isEmpty {
                                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
                                    ForEach(others) { item in
                                        RowButton(radius: 12) { model.browse(item.url) } content: { Tile(item: item) }
                                            .onDrag { NSItemProvider(contentsOf: item.url) ?? NSItemProvider() }
                                    }
                                }
                            }
                            if !mostly && !pictures.isEmpty { PhotoGrid(photos: pictures.map(\.url), columns: 4) { model.browse($0) } }
                        }
                        .padding(.horizontal, 10).padding(.bottom, 10)
                    }
                    .frame(height: min(360, CGFloat((others.count + 3) / 4) * 132 + CGFloat((pictures.count + 3) / 4) * 112 + 20))
                }
            } else if Photos.isPhoto(url) {
                PhotoViewer(url: url) { model.browse($0) }
            } else {
                QuickLook(url: url).frame(height: 400)
                OpenBar(url: url)
            }
        }
        .task(id: url) { items = (try? FileItem.contents(of: url)) ?? [] }
    }
}
