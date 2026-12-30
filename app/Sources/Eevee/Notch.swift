import AppKit
import SwiftUI

@MainActor
final class Notch {
    static let room = CGSize(width: 760, height: 460)

    private var panel: NSPanel
    private lazy var everywhere = Everywhere({ [weak self] in self?.panel }, replace: { [weak self] in self?.panel = $0 }, make: Self.make)
    private let touch = TouchAreas()
    private let model: EeveeModel
    private var monitors: [Any] = []
    private var seenDrag = NSPasteboard(name: .drag).changeCount

    private final class Host<Content: View>: NSHostingView<Content> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var safeAreaInsets: NSEdgeInsets { NSEdgeInsets() }
    }

    static func size(width: CGFloat, left: CGFloat?, right: CGFloat?, top: CGFloat) -> CGSize? {
        guard let left, let right, top > 0, width - left - right > 40 else { return nil }
        return CGSize(width: width - left - right, height: top)
    }

    static func size(on screen: NSScreen) -> CGSize? {
        size(width: screen.frame.width, left: screen.auxiliaryTopLeftArea?.width, right: screen.auxiliaryTopRightArea?.width, top: screen.safeAreaInsets.top)
    }

    static var screen: NSScreen? { NSScreen.screens.first { size(on: $0) != nil } }

    init(model: EeveeModel) {
        self.model = model
        panel = Self.make()
        NotificationCenter.default.addObserver(self, selector: #selector(settle), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        settle()
    }

    private static func make() -> NSPanel {
        let panel = NSPanel(contentRect: CGRect(origin: .zero, size: room), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        panel.collectionBehavior = Everywhere.behavior
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.ignoresMouseEvents = true
        panel.title = "Eevee notch"
        return panel
    }

    @objc func settle() {
        let demo = ProcessInfo.processInfo.environment["EEVEE_DEMO_NOTCH"]
        let real = demo == nil || demo == "real"
        let screen = real ? Self.screen : NSScreen.main
        let size = real ? screen.flatMap(Self.size(on:)) : CGSize(width: 208, height: 38)
        model.notch = size
        guard model.inNotch, let screen, let size else { leave(); return }
        let host = Host(rootView: NotchView(model: model, bar: size, touch: touch).font(.ui(14)).tint(.white).environment(\.colorScheme, .dark))
        host.sizingOptions = []
        panel.contentView = host
        panel.setFrame(CGRect(x: (screen.frame.midX - Self.room.width / 2).rounded(), y: screen.frame.maxY - Self.room.height, width: Self.room.width, height: Self.room.height), display: true)
        if demo != "real" && ProcessInfo.processInfo.environment["EEVEE_DEMO_QUIET"] == "1" {
            panel.level = .normal
            panel.setFrameOrigin(NSPoint(x: 1 - Self.room.width, y: 0))
            panel.orderBack(nil)
        } else { everywhere.show() }
        guard monitors.isEmpty else { return }
        let moves: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseUp]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: moves, handler: { [weak self] _ in self?.follow() }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: moves, handler: { [weak self] e in self?.follow(); return e }) { monitors.append(m) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDragged, handler: { [weak self] _ in self?.carried() }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDragged, handler: { [weak self] e in self?.carried(); return e }) { monitors.append(m) }
    }

    private func leave() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        panel.orderOut(nil)
        panel.contentView = nil
    }

    private func carried() {
        let board = NSPasteboard(name: .drag)
        guard board.changeCount != seenDrag, model.setup == .ready, board.availableType(from: [.fileURL]) != nil else { return }
        let p = NSEvent.mouseLocation, f = panel.frame
        let reach: CGFloat = model.filesNear ? 230 : 90
        let near = abs(p.x - f.midX) < (model.filesNear ? 340 : 220) && f.maxY - p.y < reach
        guard near != model.filesNear else { return }
        model.filesNear = near
        model.nearNotch = near
        panel.ignoresMouseEvents = !near
    }

    private func follow() {
        guard NSEvent.pressedMouseButtons == 0 else { return }
        seenDrag = NSPasteboard(name: .drag).changeCount
        if model.filesNear {
            Task { try? await Task.sleep(for: .seconds(0.3)); model.filesNear = false }
            return
        }
        let p = panel.convertPoint(fromScreen: NSEvent.mouseLocation)
        let mine = touch.contains(CGPoint(x: p.x, y: max(0.5, panel.frame.height - p.y)))
        if panel.ignoresMouseEvents == mine { panel.ignoresMouseEvents = !mine }
        model.nearNotch = mine
    }
}

struct NotchShape: Shape {
    var flare: CGFloat
    var round: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(flare, round) }
        set { (flare, round) = (newValue.first, newValue.second) }
    }

    func path(in r: CGRect) -> Path {
        let left = r.minX + flare, right = r.maxX - flare
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        if flare > 0 { p.addArc(tangent1End: CGPoint(x: left, y: r.minY), tangent2End: CGPoint(x: left, y: r.maxY), radius: flare) }
        p.addArc(tangent1End: CGPoint(x: left, y: r.maxY), tangent2End: CGPoint(x: right, y: r.maxY), radius: round)
        p.addArc(tangent1End: CGPoint(x: right, y: r.maxY), tangent2End: CGPoint(x: right, y: r.minY), radius: round)
        if flare > 0 { p.addArc(tangent1End: CGPoint(x: right, y: r.minY), tangent2End: CGPoint(x: r.maxX, y: r.minY), radius: flare) }
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        p.closeSubpath()
        return p
    }
}

struct NotchView: View {
    let model: EeveeModel
    let bar: CGSize
    let touch: TouchAreas
    @State private var open = false
    @State private var ready = false
    @State private var words: CGFloat = 20
    @Environment(\.accessibilityReduceMotion) private var still

    private enum Look { case rest, wings, said, open }

    private var awake: Bool { model.using != nil || model.greeting || model.perked || model.typing || model.phase != .asleep && !model.talking && model.overlaid }
    private var timer: Countdown? { model.timers.min { $0.end < $1.end } }
    private var song: Track? { model.notchMusic ? model.track.flatMap { $0.playing ? $0 : nil } : nil }

    private var look: Look {
        if open { return .open }
        if awake && model.line != nil && !model.typing { return .said }
        return awake || timer != nil || song != nil ? .wings : .rest
    }

    private static let wing: CGFloat = 48, panel = CGSize(width: 640, height: 150), said: CGFloat = 430, face: CGFloat = 86, cover: CGFloat = 88

    private var size: CGSize {
        let near = model.nearNotch
        return switch look {
        case .rest: CGSize(width: bar.width + (near ? 16 : 0), height: bar.height + (near ? 6 : 0))
        case .wings: CGSize(width: bar.width + 2 * Self.wing + (timer != nil && !awake ? 28 : 0) + (near ? 10 : 0), height: bar.height + (near ? 5 : 0))
        case .said: CGSize(width: max(Self.said, bar.width + 2 * Self.wing), height: bar.height + words + 18)
        case .open: CGSize(width: Self.panel.width, height: bar.height + Self.panel.height)
        }
    }

    private var motion: Animation {
        if still { return .easeOut(duration: 0.15) }
        return switch look {
        case .open: .spring(response: 0.44, dampingFraction: 0.78)
        case .said: .spring(response: 0.4, dampingFraction: 0.86)
        case .wings, .rest: .spring(response: 0.42, dampingFraction: 1)
        }
    }

    private var side: CGFloat { bar.width / 2 + Self.wing / 2 + (timer != nil && !awake ? 7 : 0) }

    var body: some View {
        let size = size, opened = look == .open
        let shape = NotchShape(flare: opened ? 16 : look == .said ? 10 : 6, round: opened ? 32 : look == .said ? 22 : 12)
        ZStack(alignment: .top) {
            shape.fill(.black)
            ZStack(alignment: .top) {
                right
                caption
                if ready {
                    inside.frame(width: Self.panel.width, height: Self.panel.height).offset(y: bar.height)
                        .opacity(opened ? 1 : 0).blur(radius: opened || still ? 0 : 8).scaleEffect(opened || still ? 1 : 0.86, anchor: .top)
                        .allowsHitTesting(opened).accessibilityHidden(!opened).transition(.identity)
                    strip.frame(width: size.width, height: bar.height).transition(.identity)
                }
                character
                sleeve
            }
            .frame(width: size.width, height: size.height, alignment: .top)
            .clipShape(shape.inset())
        }
        .foregroundStyle(.white)
        .frame(width: size.width + shape.flare * 2, height: size.height, alignment: .top)
        .background { shape.fill(.black).shadow(color: .black.opacity(opened ? 0.45 : 0), radius: 20, y: 9) }
        .modifier(FrameLog(value: size.width))
        .contentShape(.rect)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { touch.set("notch", $0) }
        .onTapGesture { if !open { show(true) } }
        .dropDestination(for: URL.self) { urls, _ in
            show(false)
            model.hand(urls)
            return true
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Eevee")
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(motion, value: look).animation(motion, value: size)
        .task(id: model.nearNotch) {
            let near = model.nearNotch
            if near { ready = true }
            try? await Task.sleep(for: .milliseconds(near ? 130 : 160))
            guard !Task.isCancelled else { return }
            if !near || model.notchHover || model.filesNear { show(near) }
        }
        .task {
            try? await Task.sleep(for: .seconds(2))
            ready = true
        }
        .onChange(of: size.height) { model.notchDepth = max(0, size.height - bar.height) }
        .task {
            let demo = ProcessInfo.processInfo.environment["EEVEE_DEMO_NOTCH"]
            if demo == "open" { model.nearNotch = true }
            if demo == "drop" { model.filesNear = true; model.nearNotch = true }
            if demo == "tour" {
                try? await Task.sleep(for: .seconds(4))
                for _ in 0..<3 { model.nearNotch = true; try? await Task.sleep(for: .seconds(1.1)); model.nearNotch = false; try? await Task.sleep(for: .seconds(1.1)) }
            }
        }
    }

    private func show(_ on: Bool) {
        guard on != open else { return }
        if on { ready = true }
        open = on
        if on {
            model.refreshHome()
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
    }

    @ViewBuilder private var character: some View {
        if awake || look == .open {
            let opened = look == .open
            Button { model.toggleTalk() } label: {
                Orb(phase: model.using != nil && model.phase == .asleep ? .working : (model.greeting || model.perked || model.filesNear) && model.phase == .asleep ? .listening : model.phase, audio: model.audio, shape: model.bodyShape, tint: model.bodyColor,
                    feeling: model.feeling, resting: model.phase == .asleep)
                    .frame(width: Self.face, height: Self.face).contentShape(.circle)
            }
            .buttonStyle(Press()).allowsHitTesting(opened)
            .accessibilityLabel(model.phase == .asleep ? "Talk to Eevee" : "Stop talking").help(model.phase == .asleep ? "Talk to Eevee" : "Stop talking")
            .scaleEffect(opened ? 1 : 27 / Self.face)
            .offset(x: opened ? -Self.panel.width / 2 + 68 : -side, y: (opened ? bar.height + 70 : bar.height / 2) - Self.face / 2)
            .transition(.scale(scale: 0.4).combined(with: .opacity))
        }
    }

    @ViewBuilder private var sleeve: some View {
        if let track = model.track, !model.filesNear, look == .open || song != nil && !awake && timer == nil {
            let opened = look == .open, across: CGFloat = opened ? Self.cover : 24
            Cover(url: track.artwork, size: across, radius: opened ? 14 : 6)
                .offset(x: opened ? -Self.panel.width / 2 + 184 : -side, y: (opened ? bar.height + 70 : bar.height / 2) - across / 2)
                .transition(.scale(scale: 0.5).combined(with: .opacity))
        }
    }

    @ViewBuilder private var right: some View {
        ZStack {
            if look != .open {
                if awake { Sound(audio: model.audio, phase: model.phase, color: tint).transition(.fluid(from: 0.5)) }
                else if let timer {
                    Group { if timer.end > .now { Text(timerInterval: Date.now...timer.end, countsDown: true) } else { Text("0:00") } }
                        .font(.ui(13, .medium).monospacedDigit()).lineLimit(1).fixedSize().transition(.fluid(from: 0.5))
                } else if song != nil { Beat().transition(.fluid(from: 0.5)) }
            }
        }
        .frame(width: Self.wing + 28, height: bar.height).offset(x: side)
        if look != .open, !awake, timer != nil { Icon("timer", size: 18).frame(width: Self.wing, height: bar.height).offset(x: -side).transition(.fluid(from: 0.5)) }
    }

    private var caption: some View {
        let on = look == .said
        return Text(model.line ?? " ").font(.ui(15, .medium)).lineSpacing(2).lineLimit(3).truncationMode(.head).multilineTextAlignment(.center)
            .frame(width: max(Self.said, bar.width + 2 * Self.wing) - 48).fixedSize(horizontal: false, vertical: true)
            .contentTransition(.opacity).animation(.easeOut(duration: 0.18), value: model.line)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { words = $0 }
            .offset(y: bar.height + 3).opacity(on ? 1 : 0).blur(radius: on || still ? 0 : 6).accessibilityHidden(!on)
    }

    private var strip: some View {
        HStack {
            Text(status).font(.ui(13, .medium)).foregroundStyle(.white.opacity(0.7)).contentTransition(.opacity)
            Spacer()
            IconButton("settings", "Settings", size: 16) { show(false); model.openWindow(.settings) }
        }
        .lineLimit(1).fixedSize(horizontal: false, vertical: true).padding(.leading, 20).padding(.trailing, 12)
        .opacity(look == .open ? 1 : 0).allowsHitTesting(look == .open).accessibilityHidden(look != .open)
    }

    private var tint: Color { model.bodyColor == .black ? .white : model.bodyColor.color }

    private var status: String {
        model.phase != .asleep ? model.phase.status : model.micDenied ? "Microphone is off" : model.wakeEnabled ? "Say “Eevee”" : "Press \(HotKey.label)"
    }

    private var inside: some View {
        ZStack {
            controls.opacity(model.filesNear ? 0 : 1)
            if model.filesNear { landing.transition(.fluid(from: 0.94)) }
        }
        .animation(.fluid, value: model.filesNear)
    }

    private var landing: some View {
        HStack(spacing: 14) {
            Icon("document", size: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text("Drop to ask about it").font(.ui(17, .semibold))
                Text("The file stays where it is.").font(.ui(13)).foregroundStyle(.white.opacity(0.6))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.white.opacity(0.35), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])) }
        .padding(.leading, 126).padding(.trailing, 20).padding(.top, 8).padding(.bottom, 18)
    }

    private var controls: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: 124)
            Group { if let track = model.track { playing(track) } else { day } }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16)
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    round(model.phase == .asleep ? "mic" : "stop_filled", model.phase == .asleep ? "Talk" : "Stop") { model.toggleTalk() }
                    round("chat", "Type to Eevee") { model.startTyping() }
                }
                GridRow {
                    round("edit", "Circle something to ask about") { model.board.draw() }
                    round("window", "Open Eevee’s window") { model.openWindow() }
                }
            }
            .padding(.trailing, 20)
        }
        .padding(.bottom, 10)
    }

    private func playing(_ track: Track) -> some View {
        HStack(spacing: 14) {
            Color.clear.frame(width: Self.cover, height: Self.cover)
            VStack(alignment: .leading, spacing: 1) {
                Text(track.title).font(.ui(15, .semibold)).lineLimit(1)
                Text(track.artist).font(.ui(13)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                Scrubber(model: model, track: track, times: .none).padding(.top, 2)
                Controls(model: model, track: track, size: 32).frame(maxWidth: .infinity)
            }
        }
    }

    private var day: some View {
        let next = model.today.first { $0.allDay || $0.kind == .reminder || ($0.end ?? $0.start ?? .distantPast) > .now }
        return HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: -2) {
                Text(model.todayIs, format: .dateTime.weekday(.wide)).font(.ui(13, .medium)).foregroundStyle(.white.opacity(0.6))
                Text(model.todayIs, format: .dateTime.day()).font(.ui(40, .semibold)).tracking(-1)
            }
            if let next {
                RoundedRectangle(cornerRadius: 1.5).fill(tint).frame(width: 3, height: 42)
                VStack(alignment: .leading, spacing: 1) {
                    Text(next.title).font(.ui(15, .medium)).lineLimit(1)
                    Text(next.allDay || next.start == nil ? "All day" : next.start!.formatted(date: .omitted, time: .shortened)).font(.ui(13)).foregroundStyle(.white.opacity(0.6))
                }
            } else { Text(model.calendarAllowed ? "Nothing more today" : "").foregroundStyle(.white.opacity(0.6)) }
        }
    }

    private func round(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        NotchButton(icon: icon, label: label) { show(false); action() }
    }
}

private struct NotchButton: View {
    let icon: String
    let label: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            SwapIcon(name: icon, size: 18).frame(width: 46, height: 46).background(.white.opacity(hovering ? 0.22 : 0.12), in: .circle).contentShape(.circle)
        }
        .buttonStyle(Press()).onHover { hovering = $0 }.animation(.easeOut(duration: 0.14), value: hovering).accessibilityLabel(label).help(label)
    }
}

private extension NotchShape {
    func inset() -> NotchShape { NotchShape(flare: 0, round: round) }
}

private struct FrameLog: ViewModifier, Animatable {
    nonisolated var value: CGFloat
    nonisolated var animatableData: CGFloat {
        get { value }
        set {
            value = newValue
            if Self.on { NSLog("notch %.4f %.2f", CACurrentMediaTime(), newValue) }
        }
    }
    nonisolated private static let on = ProcessInfo.processInfo.environment["EEVEE_DEMO_NOTCH"] == "tour"
    func body(content: Content) -> some View { content }
}

private struct Sound: View {
    let audio: AudioIO
    let phase: Phase
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        TimelineView(.animation(minimumInterval: still ? 0.3 : 1 / 30)) { time in
            Canvas { context, size in
                let now = time.date.timeIntervalSinceReferenceDate, heard = CGFloat(phase == .speaking ? audio.outLevel : phase == .listening ? audio.micLevel : 0)
                for i in 0..<5 {
                    let sway = 0.5 + 0.5 * sin(now * (phase == .thinking || phase == .working ? 5 : 9) - Double(i) * 1.1), shape = [0.55, 0.85, 1, 0.8, 0.5][i]
                    let level = phase == .thinking || phase == .working ? 0.18 + 0.4 * sway : 0.12 + pow(heard, 1.6) * shape * (0.65 + 0.35 * sway)
                    let h = max(3.5, min(1, level) * size.height), w: CGFloat = 3.2, x = size.width / 2 + CGFloat(i - 2) * 5.4 - w / 2
                    context.fill(Path(roundedRect: CGRect(x: x, y: (size.height - h) / 2, width: w, height: h), cornerRadius: w / 2), with: .color(color))
                }
            }
        }
        .frame(width: 30, height: 20).accessibilityHidden(true)
    }
}

private struct Beat: NSViewRepresentable {
    @Environment(\.accessibilityReduceMotion) private var still

    final class Bars: NSView {
        var still = false { didSet { if still != oldValue { move() } } }
        private let bars = (0..<4).map { _ in CALayer() }

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            for (i, bar) in bars.enumerated() {
                bar.backgroundColor = .init(gray: 1, alpha: 0.85)
                bar.cornerRadius = 1.4
                bar.frame = CGRect(x: 2.4 + CGFloat(i) * 5.2, y: 1.5, width: 2.8, height: 15)
                layer?.addSublayer(bar)
            }
        }

        required init?(coder: NSCoder) { nil }
        override var intrinsicContentSize: NSSize { NSSize(width: 24, height: 18) }
        override func viewDidMoveToWindow() { if window != nil { move() } }

        private func move() {
            for (i, bar) in bars.enumerated() {
                bar.removeAllAnimations()
                bar.transform = CATransform3DMakeScale(1, [0.5, 0.85, 0.65, 0.4][i], 1)
                guard !still else { continue }
                let a = CAKeyframeAnimation(keyPath: "transform.scale.y")
                a.values = [[0.35, 0.9, 0.5, 1, 0.35], [0.8, 0.4, 1, 0.55, 0.8], [0.5, 1, 0.35, 0.8, 0.5], [0.9, 0.45, 0.75, 0.3, 0.9]][i]
                a.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: 4)
                a.duration = [1.5, 1.24, 1.72, 1.38][i]
                a.repeatCount = .infinity
                bar.add(a, forKey: "beat")
            }
        }
    }

    func makeNSView(context: Context) -> Bars { let v = Bars(); v.setAccessibilityElement(false); return v }
    func updateNSView(_ v: Bars, context: Context) { v.still = still }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Bars, context: Context) -> CGSize? { nsView.intrinsicContentSize }
}
