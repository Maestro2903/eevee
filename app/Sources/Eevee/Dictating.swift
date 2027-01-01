import AppKit
import AVFoundation
import Carbon.HIToolbox
import SwiftUI

struct Hold: Equatable {
    enum Act: Equatable { case none, start, finish }
    static let long = 0.35
    private(set) var on = false
    private(set) var locked = false
    private var at = 0.0

    mutating func down(at now: Double) -> Act {
        if !on { (on, locked, at) = (true, false, now); return .start }
        guard locked else { return .none }
        on = false
        return .finish
    }

    mutating func up(at now: Double) -> Act {
        guard on, !locked else { return .none }
        if now - at < Self.long { locked = true; return .none }
        on = false
        return .finish
    }

    mutating func end() { on = false }
}

final class SoundTap: @unchecked Sendable {
    private let lock = NSLock()
    private var to: (@Sendable (AVAudioPCMBuffer) -> Void)?
    private var _level: Float = 0

    var level: Float { lock.withLock { _level } }
    func lead(to new: (@Sendable (AVAudioPCMBuffer) -> Void)?) { lock.withLock { to = new; _level = 0 } }

    func took(_ buffer: AVAudioPCMBuffer) -> Bool {
        guard let to = lock.withLock({ to }) else { return false }
        var sum: Float = 0
        if let data = buffer.int16ChannelData?[0] { for i in 0..<Int(buffer.frameLength) { let v = Float(data[i]) / 32768; sum += v * v } }
        let loud = AudioIO.loudness(rms: (sum / Float(max(1, buffer.frameLength))).squareRoot())
        lock.withLock { _level += (loud - _level) * (loud > _level ? 0.75 : 0.35) }
        to(buffer)
        return true
    }
}

@MainActor @Observable
final class Dictating {
    enum State: Equatable { case off, hearing, writing }
    static let most = 600.0, tail = 0.2, patience = 6.0

    private(set) var state = State.off
    private(set) var words = ""
    private(set) var last = ""
    var tidies = UserDefaults.own.bool(forKey: "dictationTidies") { didSet { UserDefaults.own.set(tidies, forKey: "dictationTidies") } }

    @ObservationIgnored let tap = SoundTap()
    @ObservationIgnored private var hold = Hold()
    @ObservationIgnored private var ear: Dictation?
    @ObservationIgnored private var opening: Task<Void, Error>?
    @ObservationIgnored private var limit: Task<Void, Never>?
    @ObservationIgnored private var mic: PlainMic?
    @ObservationIgnored private var escape: HotKey?
    @ObservationIgnored private var panel: NSPanel?
    @ObservationIgnored private var tidying: (id: String, answer: CheckedContinuation<String?, Never>)?
    @ObservationIgnored private let queue = DispatchQueue(label: "eevee.dictation", qos: .userInitiated)

    @ObservationIgnored var language: () -> String = { "en-US" }
    @ObservationIgnored var known: () -> [(heard: String, meant: String)] = { [] }
    @ObservationIgnored var makeWay: () -> Bool = { false }
    @ObservationIgnored var over: () -> Void = {}
    @ObservationIgnored var send: (([String: Any]) -> Bool) = { _ in false }
    private(set) var note = ""
    @ObservationIgnored private var noting: Task<Void, Never>?

    var on: Bool { state != .off }

    func pressed() { act(hold.down(at: CACurrentMediaTime())) }
    func released() { act(hold.up(at: CACurrentMediaTime())) }

    private func act(_ what: Hold.Act) {
        switch what {
        case .none: break
        case .start: if state == .off { begin() } else { hold.end() }
        case .finish: if state == .hearing { Task { await finish() } }
        }
    }

    private func begin() {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: break
        case .notDetermined:
            hold.end()
            Task { _ = await AVCaptureDevice.requestAccess(for: .audio) }
            return
        default: hold.end(); report("Turn on the microphone for Eevee in System Settings to dictate."); return
        }
        if let front = NSWorkspace.shared.frontmostApplication, Self.secret(in: front) { hold.end(); report("That’s a password box, so Eevee stays out of it."); return }
        noting?.cancel()
        (state, words, note) = (.hearing, "", "")
        let ear = Dictation(onWords: { [weak self] now in Task { @MainActor in self?.heard(now) } }, onFail: { [weak self] in Task { @MainActor in self?.broke() } })
        self.ear = ear
        tap.lead { ear.hear($0) }
        if !makeWay() {
            let mic = PlainMic(), tap = tap
            mic.onSound = { _ = tap.took($0) }
            self.mic = mic
            queue.async { [weak self] in do { try mic.start() } catch { Task { @MainActor in self?.broke(error.localizedDescription) } } }
        }
        let language = language(), names = known().map(\.meant)
        opening = Task { try await ear.start(in: language, expecting: names) }
        let opening = opening
        Task { do { try await opening?.value } catch { if self.ear === ear { broke() } } }
        limit = Task { try? await Task.sleep(for: .seconds(Self.most)); if !Task.isCancelled { await finish() } }
        escape = HotKey(.escape) { [weak self] in self?.cancel() }
        show()
    }

    private func report(_ why: String) {
        note = why
        show()
        AccessibilityNotification.Announcement(why).post()
        noting?.cancel()
        noting = Task {
            try? await Task.sleep(for: .seconds(max(4, Double(why.count) / 14)))
            guard !Task.isCancelled else { return }
            note = ""
            leave()
        }
    }

    private func leave() {
        Task { try? await Task.sleep(for: .milliseconds(260)); if state == .off, note.isEmpty { panel?.orderOut(nil); panel = nil } }
    }

    private func heard(_ now: String) { if state == .hearing { words = now } }

    private func stopSound() {
        limit?.cancel()
        limit = nil
        tap.lead(to: nil)
        if let mic { queue.async { mic.stop() } }
        mic = nil
        hold.end()
    }

    private func finish() async {
        guard state == .hearing, let ear else { return }
        state = .writing
        hold.end()
        try? await Task.sleep(for: .seconds(Self.tail))
        guard self.ear === ear else { return }
        stopSound()
        over()
        let front = NSWorkspace.shared.frontmostApplication
        let slow = Task { try? await Task.sleep(for: .seconds(1.5)); if !Task.isCancelled, self.ear === ear { note = Dictation.fetching } }
        let well: Void? = try? await opening?.value
        slow.cancel()
        guard self.ear === ear else { return }
        if note == Dictation.fetching { note = "" }
        guard well != nil else { end(); report("Your Mac couldn’t get ready to hear you. Check your connection, then try again."); return }
        let said = await ear.finish()
        guard self.ear === ear else { return }
        var text = Tidy.light(said, words: known()) { Self.isWord($0) }
        if tidies, text.split(separator: " ").count > 3, let better = await tidied(text) { text = better }
        guard self.ear === ear else { return }
        guard !text.isEmpty else { end(); return }
        last = text
        await write(text, in: front)
        if self.ear === ear { end() }
    }

    private func write(_ text: String, in front: NSRunningApplication?) async {
        guard let front, !front.isTerminated, NSWorkspace.shared.frontmostApplication == front else { copy(text, "You changed apps, so what you said is copied. Paste it with ⌘V."); return }
        guard Exactly.allowed else {
            Exactly.ask()
            copy(text, "What you said is copied. Turn on Accessibility for Eevee, and it’s written for you.")
            return
        }
        guard !Self.secret(in: front) else { copy(text, "That’s a password box, so what you said is only copied."); return }
        let bundle = front.bundleIdentifier ?? ""
        let fitted = Tidy.fitted(text, after: Self.before(in: front), oneLine: Self.runsLines(bundle))
        if await Handing.paste(fitted, press: { await Handing.command(Keyboard.code("v") ?? kVK_ANSI_V, in: front, $0) }) == .left {
            report("\(front.localizedName ?? "The app") didn’t take it, so what you said is copied. Paste it with ⌘V.")
        }
    }

    private func copy(_ text: String, _ why: String) { Clip.put(text); report(why) }

    func copyLast() { if !last.isEmpty { Clip.put(last) } }

    func cancel() {
        guard on else { return }
        let old = ear
        note = ""
        stopSound()
        over()
        end()
        Task { await old?.cancel() }
    }

    private func broke(_ why: String = "") {
        guard state == .hearing else { return }
        let had = words
        cancel()
        if !had.isEmpty { last = had }
        report(had.isEmpty ? "Eevee couldn’t hear you. \(why)".trimmingCharacters(in: .whitespaces) : "Listening stopped. What you said so far is in Eevee’s menu, under Copy what I said.")
    }

    private func end() {
        (ear, escape) = (nil, nil)
        opening = nil
        answer(nil)
        withAnimation(.fluid) { state = .off }
        leave()
    }

    private func tidied(_ text: String) async -> String? {
        let id = "dictated-" + UUID().uuidString
        guard send(["id": id, "text": text, "way": "dictated", "ask": ""]) else { return nil }
        let clock = Task { try? await Task.sleep(for: .seconds(Self.patience)); if !Task.isCancelled, tidying?.id == id { answer(nil) } }
        defer { clock.cancel() }
        return await withCheckedContinuation { tidying = (id, $0) }
    }

    private func answer(_ text: String?) {
        let waiting = tidying
        tidying = nil
        waiting?.answer.resume(returning: text)
    }

    func came(_ e: [String: Any]) -> Bool {
        guard let id = e["id"] as? String, id.hasPrefix("dictated-") else { return false }
        if tidying?.id == id { answer((e["text"] as? String).flatMap { $0.isEmpty ? nil : $0 }) }
        return true
    }

    static func isWord(_ word: String) -> Bool { NSSpellChecker.shared.checkSpelling(of: word, startingAt: 0).location == NSNotFound }

    static func runsLines(_ bundle: String) -> Bool {
        ["com.apple.terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp.", "net.kovidgoyal.kitty", "org.alacritty", "io.alacritty", "com.github.wez.wezterm", "co.zeit.hyper", "org.tabby"].contains { bundle.lowercased().hasPrefix($0) }
    }

    private static func secret(in app: NSRunningApplication) -> Bool {
        guard Exactly.allowed, let focus = Selected.focus(in: app) else { return IsSecureEventInputEnabled() && !runsLines(app.bundleIdentifier ?? "") }
        return focus.secret
    }

    private static func before(in app: NSRunningApplication) -> Character? {
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.3)
        var found: CFTypeRef?, at: CFTypeRef?, text: CFTypeRef?
        guard AXUIElementCopyAttributeValue(root, kAXFocusedUIElementAttribute as CFString, &found) == .success, let found, CFGetTypeID(found) == AXUIElementGetTypeID() else { return nil }
        let box = found as! AXUIElement
        guard AXUIElementCopyAttributeValue(box, kAXSelectedTextRangeAttribute as CFString, &at) == .success, let at, CFGetTypeID(at) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(at as! AXValue, .cfRange, &range), range.location > 0 else { return nil }
        var one = CFRange(location: range.location - 1, length: 1)
        guard let want = AXValueCreate(.cfRange, &one), AXUIElementCopyParameterizedAttributeValue(box, kAXStringForRangeParameterizedAttribute as CFString, want, &text) == .success else { return nil }
        return (text as? String)?.last
    }

    private func show() {
        guard panel == nil else { return }
        let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: DictationPill.width, height: 76), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.collectionBehavior = Everywhere.behavior
        (panel.isOpaque, panel.backgroundColor, panel.hasShadow, panel.hidesOnDeactivate, panel.isReleasedWhenClosed, panel.ignoresMouseEvents) = (false, .clear, false, false, false, true)
        panel.title = "Eevee dictation"
        panel.contentView = NSHostingView(rootView: DictationPill(it: self))
        let mouse = NSEvent.mouseLocation, room = (NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main)?.visibleFrame ?? .zero
        panel.setFrameOrigin(CGPoint(x: room.midX - DictationPill.width / 2, y: room.minY + 14))
        self.panel = panel
        panel.orderFrontRegardless()
    }

    func pose(_ said: String, writing: Bool = false) { (state, words) = (writing ? .writing : .hearing, said); show() }
}

struct DictationPill: View {
    static let width: CGFloat = 460
    let it: Dictating
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var still
    private var seen: Bool { it.on || !it.note.isEmpty }

    var body: some View {
        HStack(spacing: 10) {
            if !it.on { Text(it.note).font(.ui(14)).lineLimit(2).fixedSize(horizontal: it.note.count < 56, vertical: true) } else {
            if it.state == .writing { ProgressView().controlSize(.small).frame(width: 26) } else { LevelBars(level: { [tap = it.tap] in tap.level }).frame(width: 26, height: 18) }
            if !it.note.isEmpty { Text(it.note).font(.ui(14)).lineLimit(2).fixedSize(horizontal: it.note.count < 56, vertical: true) } else if !it.words.isEmpty { Text(it.words).font(.ui(14)).lineLimit(1).truncationMode(.head).frame(maxWidth: 340, alignment: .leading).fixedSize(horizontal: it.words.count < 44, vertical: false) }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 44)
        .background(Color.page, in: .rect(cornerRadius: 22, style: .continuous)).overlay { RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.hairline) }
        .shadow(color: .black.opacity(0.22), radius: 14, y: 5)
        .foregroundStyle(Color.ink)
        .opacity(shown && seen ? 1 : 0).scaleEffect(still || shown && seen ? 1 : 0.92, anchor: .bottom)
        .frame(width: Self.width, height: 76)
        .animation(.fluid, value: it.words.isEmpty).animation(.fluid, value: it.state).animation(.fluid, value: it.note)
        .onAppear { withAnimation(.fluid) { shown = true } }
        .accessibilityElement(children: .ignore).accessibilityLabel(!it.on ? it.note : it.state == .writing ? "Writing what you said" : "Dictating")
    }
}

struct LevelBars: View {
    let level: () -> Float
    @State private var ease = Ease()

    @MainActor final class Ease {
        private var now: CGFloat = 0
        func to(_ next: Float) -> CGFloat {
            let next = CGFloat(min(1, max(0, next))).squareRoot()
            now += (next - now) * (next > now ? 0.45 : 0.16)
            return now
        }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { at in
            Canvas { context, size in
                let loud = ease.to(level()), t = at.date.timeIntervalSinceReferenceDate, wide: CGFloat = 3, gap: CGFloat = 2.5
                for (i, share) in [0.45, 0.8, 1, 0.8, 0.45].enumerated() {
                    let sway = 0.8 + 0.2 * sin(t * 9 + Double(i) * 1.7), tall = max(wide, size.height * loud * share * sway)
                    context.fill(Capsule().path(in: CGRect(x: size.width / 2 + (CGFloat(i) - 2) * (wide + gap) - wide / 2, y: (size.height - tall) / 2, width: wide, height: tall)), with: .color(.marker))
                }
            }
        }
        .accessibilityHidden(true)
    }
}
