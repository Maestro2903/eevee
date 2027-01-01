import AppKit
import SwiftUI

@MainActor @Observable
final class Board {
    struct Lesson: Equatable {
        var step: Int
        var text: String
        var finished = false
        var looking = false
    }

    private(set) var marks: [Mark] = []
    private(set) var trip: Trip?
    private(set) var lesson: Lesson?
    private(set) var drawing = false
    var ink: [CGPoint] = []
    private(set) var circled: (screen: NSScreen, area: CGRect)?

    @ObservationIgnored var acted: () -> Void = {}
    @ObservationIgnored var stopped: () -> Void = {}
    @ObservationIgnored var drew: () -> Void = {}
    @ObservationIgnored var home: (NSScreen) -> CGPoint? = { _ in nil }

    @ObservationIgnored private var panel: NSPanel?
    @ObservationIgnored private lazy var everywhere = Everywhere({ [weak self] in self?.panel }, replace: { [weak self] in self?.panel = $0 }, make: { [unowned self] in make() })
    @ObservationIgnored private let touch = TouchAreas()
    @ObservationIgnored private var monitors: [Any] = []
    @ObservationIgnored private var showing: Task<Void, Never>?
    @ObservationIgnored private var leaving: Task<Void, Never>?
    @ObservationIgnored private var escape: HotKey?
    @ObservationIgnored private var landed = Date.distantPast
    @ObservationIgnored private unowned let model: EeveeModel

    private final class Host<Content: View>: NSHostingView<Content> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    init(model: EeveeModel) { self.model = model }

    var isEmpty: Bool { marks.isEmpty && trip == nil && lesson == nil && !drawing && ink.isEmpty }
    private var still: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    func show(_ new: [Mark], on screen: NSScreen, lesson next: Lesson? = nil) {
        guard !drawing else { return }
        showing?.cancel()
        leaving?.cancel()
        open(on: screen)
        withAnimation(.easeOut(duration: 0.2)) { marks = []; lesson = next }
        showing = Task {
            for mark in new {
                let from = trip?.at(.now).point ?? home(screen) ?? CGPoint(x: screen.frame.width / 2, y: screen.frame.height * 0.7)
                let flight = Trip.between(from, mark.tip, still: still)
                trip = flight
                try? await Task.sleep(for: .seconds(max(0.02, flight.lasts - 0.06)))
                if Task.isCancelled { return }
                marks.append(mark)
                landed = .now
                if new.count > 1 { try? await Task.sleep(for: .seconds(0.75)) }
                if Task.isCancelled { return }
            }
            if next == nil { leave(after: 30) } else if next?.finished == true { leave(after: 5) }
        }
    }

    func isShown() async -> Bool {
        for _ in 0..<20 {
            try? await Task.sleep(for: .seconds(0.1))
            if !marks.isEmpty, let panel, panel.isVisible, panel.alphaValue > 0 { return true }
        }
        return false
    }

    func clear() {
        if lesson.map({ !$0.finished }) == true { stopped() }
        wipe()
        circled = nil
        ink = []
    }

    func lessonOver() { if lesson != nil && lesson?.finished != true { wipe() } }

    func talkEnded() {
        guard circled != nil, !drawing else { return }
        circled = nil
        withAnimation(.easeOut(duration: 0.5)) { ink = [] }
        closeSoon()
    }

    func next() { act() }

    private func act() {
        guard var now = lesson, !now.finished, !now.looking else { return }
        now.looking = true
        withAnimation(.easeOut(duration: 0.2)) { lesson = now; marks = [] }
        acted()
    }

    private func wipe() {
        showing?.cancel()
        leaving?.cancel()
        withAnimation(.easeOut(duration: 0.28)) { marks = []; trip = nil; lesson = nil }
        closeSoon()
    }

    private func leave(after seconds: Double) {
        leaving?.cancel()
        leaving = Task {
            try? await Task.sleep(for: .seconds(seconds))
            while !Task.isCancelled && model.phase == .speaking { try? await Task.sleep(for: .seconds(1.5)) }
            if !Task.isCancelled { wipe() }
        }
    }

    func draw() {
        if drawing { stopDrawing(); return }
        clear()
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        guard let screen else { return }
        open(on: screen)
        withAnimation(.easeOut(duration: 0.18)) { drawing = true }
        panel?.ignoresMouseEvents = false
        escape = HotKey(.escape) { [weak self] in self?.stopDrawing() }
    }

    func stopDrawing() {
        drawing = false
        ink = []
        escape = nil
        panel?.ignoresMouseEvents = true
        closeSoon()
    }

    func finishDrawing(in size: CGSize) {
        guard drawing, let screen = panel?.screen ?? NSScreen.main, let area = Self.area(of: ink, in: size) else { stopDrawing(); return }
        withAnimation(.easeOut(duration: 0.25)) { drawing = false }
        escape = nil
        panel?.ignoresMouseEvents = true
        circled = (screen, area)
        drew()
    }

    static func area(of ink: [CGPoint], in size: CGSize) -> CGRect? {
        guard let first = ink.first else { return nil }
        var r = CGRect(origin: first, size: .zero)
        for p in ink { r = r.union(CGRect(origin: p, size: .zero)) }
        r = r.width < 24 && r.height < 24 ? r.insetBy(dx: -170, dy: -110) : r.insetBy(dx: -max(14, r.width * 0.08), dy: -max(14, r.height * 0.08))
        return r.intersection(CGRect(origin: .zero, size: size)).integral
    }

    private func open(on screen: NSScreen) {
        if panel == nil {
            let new = make()
            fill(new)
            panel = new
        }
        guard let panel else { return }
        panel.setFrame(screen.frame, display: true)
        if ProcessInfo.processInfo.environment["EEVEE_DEMO_QUIET"] == "1", ProcessInfo.processInfo.environment["EEVEE_DEMO_BOARD"] != "real" {
            panel.level = .normal
            panel.setFrameOrigin(NSPoint(x: 1 - screen.frame.width, y: 0))
            panel.orderBack(nil)
        } else { everywhere.show() }
        guard monitors.isEmpty else { return }
        let moves: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseUp]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: moves, handler: { [weak self] e in self?.saw(e, ours: false) }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: moves, handler: { [weak self] e in self?.saw(e, ours: e.window === self?.panel); return e }) { monitors.append(m) }
    }

    private func make() -> NSPanel {
        let p = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.level = .popUpMenu + 1
        p.collectionBehavior = Everywhere.behavior
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.animationBehavior = .none
        p.ignoresMouseEvents = true
        p.title = "Eevee board"
        return p
    }

    private func fill(_ p: NSPanel) {
        let host = Host(rootView: BoardView(board: self, model: model, touch: touch).font(.ui(14)).tint(.ink))
        host.sizingOptions = []
        p.contentView = host
    }

    private func saw(_ e: NSEvent, ours: Bool) {
        guard let panel, !drawing else { return }
        if NSEvent.pressedMouseButtons == 0 {
            let p = panel.convertPoint(fromScreen: NSEvent.mouseLocation)
            panel.ignoresMouseEvents = !touch.contains(CGPoint(x: p.x, y: panel.frame.height - p.y))
        }
        guard e.type == .leftMouseUp, !ours else { return }
        if lesson != nil { act() } else if !marks.isEmpty && Date.now.timeIntervalSince(landed) > 4 { leave(after: 0.4) }
    }

    private func closeSoon() {
        Task {
            try? await Task.sleep(for: .seconds(0.7))
            guard isEmpty else { return }
            monitors.forEach(NSEvent.removeMonitor)
            monitors = []
            panel?.orderOut(nil)
        }
    }
}

private struct BoardView: View {
    let board: Board
    let model: EeveeModel
    let touch: TouchAreas

    var body: some View {
        GeometryReader { room in
            let size = room.size
            ZStack(alignment: .topLeading) {
                if board.drawing { slate(size) }
                if board.ink.count > 1 { ink.transition(.opacity) }
                ForEach(board.marks) { mark in
                    Stroke_(mark: mark, tint: model.bodyColor).transition(.opacity)
                    if mark.kind == .step { Number(mark: mark, tint: model.bodyColor).transition(.fluid(from: 0.4)) }
                    if !mark.label.isEmpty && !(mark.kind == .point && board.lesson != nil) {
                        Placed(at: { Self.tag($0, for: mark, in: size) }) { Tag(text: mark.label) }.transition(.fluid(from: 0.8, anchor: .topLeading))
                    }
                }
                if let trip = board.trip { Flying(trip: trip, tint: model.bodyColor).transition(.opacity) }
                if let lesson = board.lesson {
                    Placed(at: { Self.bubble($0, beside: board.marks.last?.rect ?? board.trip.map { CGRect(origin: $0.to, size: .zero) }, in: size) }) {
                        LessonBubble(lesson: lesson, next: board.next, stop: board.clear)
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { touch.set("lesson", $0) }
                            .onDisappear { touch.set("lesson", nil) }
                    }
                    .transition(.fluid(from: 0.86))
                }
            }
            .animation(.spring(duration: 0.4, bounce: 0.12), value: board.marks).animation(.fluid, value: board.lesson)
        }
        .ignoresSafeArea()
    }

    static func tag(_ tag: CGSize, for mark: Mark, in room: CGSize) -> CGPoint {
        let r = mark.rect
        var p: CGPoint
        switch mark.kind {
        case .point:
            p = CGPoint(x: mark.tip.x + 30 + tag.width / 2, y: mark.tip.y + 42 + tag.height / 2)
            if p.x + tag.width / 2 > room.width - 10 { p.x = mark.tip.x - 12 - tag.width / 2 }
            if p.y + tag.height / 2 > room.height - 10 { p.y = r.minY - 14 - tag.height / 2 }
        case .arrow: p = CGPoint(x: (mark.from.x + mark.to.x) / 2, y: (mark.from.y + mark.to.y) / 2 - 30)
        case .underline: p = CGPoint(x: r.minX + tag.width / 2, y: r.maxY + 16 + tag.height / 2)
        case .circle, .box, .step:
            p = CGPoint(x: r.minX + tag.width / 2 + (mark.kind == .step ? 22 : 0), y: r.minY - (mark.kind == .circle ? 22 : 15) - tag.height / 2)
            if p.y - tag.height / 2 < 8 { p.y = r.maxY + (mark.kind == .circle ? 22 : 15) + tag.height / 2 }
        }
        return keep(p, tag, in: room)
    }

    static func bubble(_ size: CGSize, beside r: CGRect?, in room: CGSize) -> CGPoint {
        guard let r else { return CGPoint(x: room.width / 2, y: room.height - 90 - size.height / 2) }
        let below = r.maxY + 56 + size.height / 2
        let y = below + size.height / 2 < room.height - 16 ? below : r.minY - 22 - size.height / 2
        return keep(CGPoint(x: r.midX + 30 + size.width / 2, y: y), size, in: room)
    }

    private static func keep(_ p: CGPoint, _ s: CGSize, in room: CGSize) -> CGPoint {
        CGPoint(x: min(max(p.x, s.width / 2 + 10), max(s.width / 2 + 10, room.width - s.width / 2 - 10)), y: min(max(p.y, s.height / 2 + 10), max(s.height / 2 + 10, room.height - s.height / 2 - 10)))
    }

    private var ink: some View {
        let line = Path { p in p.addLines(board.ink) }, style = StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round)
        return ZStack {
            line.stroke(.black.opacity(0.5), style: StrokeStyle(lineWidth: 11, lineCap: .round, lineJoin: .round)).blur(radius: 2.5)
            line.stroke(.white, style: StrokeStyle(lineWidth: 9, lineCap: .round, lineJoin: .round))
            line.stroke(model.bodyColor.color, style: style)
        }
        .allowsHitTesting(false)
    }

    private func slate(_ size: CGSize) -> some View {
        Color.black.opacity(0.16).contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .onChanged { board.ink.append($0.location) }
                .onEnded { _ in board.finishDrawing(in: size) })
            .pointerStyle(.rectSelection)
            .overlay(alignment: .top) {
                HStack(spacing: 11) {
                    Icon("edit", size: 18)
                    Text("Circle something, then ask about it").fontWeight(.medium)
                    Text("Esc to cancel").foregroundStyle(.secondary)
                }
                .font(.ui(15)).padding(.horizontal, 20).frame(height: 48).glass(24).padding(.top, 64).allowsHitTesting(false)
            }
            .transition(.opacity)
    }
}

private struct Flying: View {
    let trip: Trip
    let tint: BodyColor
    @State private var moving = true

    var body: some View {
        TimelineView(.animation(paused: !moving)) { time in
            let now = trip.at(time.date)
            Pointer(tint: tint)
                .rotationEffect(.degrees(now.lean), anchor: .topLeading)
                .offset(x: now.point.x - 3, y: now.point.y - 3)
        }
        .task(id: trip) {
            moving = true
            try? await Task.sleep(for: .seconds(trip.lasts + 0.1))
            if !Task.isCancelled { moving = false }
        }
        .allowsHitTesting(false)
    }
}

private struct Placed<Content: View>: View {
    let at: (CGSize) -> CGPoint
    @ViewBuilder let content: Content
    @State private var size = CGSize.zero

    var body: some View {
        content.fixedSize(horizontal: true, vertical: true)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .opacity(size == .zero ? 0 : 1)
            .position(at(size))
    }
}

private struct Tag: View {
    let text: String
    var body: some View {
        Text(text).font(.ui(14, .semibold)).foregroundStyle(.white).lineLimit(1)
            .padding(.horizontal, 12).frame(height: 30)
            .background(.black.opacity(0.84), in: .capsule)
            .overlay { Capsule().strokeBorder(.white.opacity(0.16)) }
            .shadow(color: .black.opacity(0.25), radius: 6, y: 3)
    }
}

private struct Number: View {
    let mark: Mark
    let tint: BodyColor
    var body: some View {
        Text(mark.number, format: .number).font(.ui(16, .bold)).foregroundStyle(tint.edge)
            .frame(width: 32, height: 32).background(tint.color, in: .circle)
            .overlay { Circle().strokeBorder(.white, lineWidth: 2.5) }
            .shadow(color: .black.opacity(0.3), radius: 6, y: 2)
            .position(x: mark.rect.minX - 5, y: mark.rect.minY - 5)
    }
}

private struct LessonBubble: View {
    let lesson: Board.Lesson
    let next: () -> Void
    let stop: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text(lesson.finished ? "Finished" : "Step \(lesson.step)").font(.ui(13)).foregroundStyle(.secondary).contentTransition(.numericText())
                Spacer(minLength: 0)
                IconButton("dismiss", lesson.finished ? "Close" : "Stop the lesson", size: 16, action: stop)
            }
            .frame(height: 20)
            Text(lesson.text).font(.ui(16, .medium)).lineSpacing(3).fixedSize(horizontal: false, vertical: true).contentTransition(.opacity)
                .opacity(lesson.looking ? 0.45 : 1)
            if !lesson.finished {
                HStack(spacing: 9) {
                    if lesson.looking {
                        ProgressView().controlSize(.small)
                        Text("Looking").foregroundStyle(.secondary)
                    } else {
                        Button("Next", action: next).buttonStyle(QuietButton())
                        Text("or just do it").font(.ui(13)).foregroundStyle(.secondary)
                    }
                }
                .frame(height: 34)
            }
        }
        .padding(.leading, 18).padding(.trailing, 12).padding(.vertical, 14).frame(width: 310, alignment: .leading)
        .glass(22)
    }
}

private func + (level: NSWindow.Level, by: Int) -> NSWindow.Level { NSWindow.Level(rawValue: level.rawValue + by) }
