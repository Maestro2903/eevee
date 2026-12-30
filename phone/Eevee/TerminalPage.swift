import SwiftTerm
import SwiftUI
import UIKit

struct TerminalPage: View {
    let model: PhoneModel
    @State private var stage = Stage.locked
    @State private var asking = false
    @State private var left = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene

    private enum Stage { case locked, open, noPasscode }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button("Done") { dismiss() }.fontWeight(.semibold).frame(minWidth: 60, minHeight: 44, alignment: .leading)
                VStack(spacing: 0) { Text("Terminal").font(.ui(16, .semibold)); Text(model.pairing?.mac ?? "").font(.ui(12)).foregroundStyle(.secondary) }.frame(maxWidth: .infinity)
                Menu {
                    Button("Clear") { model.shell.type([12]) }
                    Button("Close this shell", role: .destructive) { model.shell.end() }
                } label: { Icon("more_horizontal").frame(minWidth: 60, minHeight: 44, alignment: .trailing) }.disabled(stage != .open).accessibilityLabel("More")
            }
            .padding(.horizontal, 18).padding(.bottom, 4)
            SwiftUI.Color.hairline.frame(height: 1)
            ZStack {
                if stage == .open {
                    Screen(shell: model.shell).padding(.leading, 8).opacity(scene == .active ? 1 : 0)
                    if model.link != .on { note("Reconnecting to your Mac. What’s running goes on.") }
                    else if model.shell.ended { VStack(spacing: 14) { Text("The shell has ended.").foregroundStyle(.secondary); Button("Open a new one") { model.shell.open() }.buttonStyle(QuietButton()) } }
                } else {
                    Blank(icon: "lock_closed", title: stage == .noPasscode ? "This iPhone has no passcode" : "Locked", text: stage == .noPasscode ? "A terminal can do anything on your Mac, so set a passcode in the iPhone’s Settings first." : "What you type here runs on your Mac at once.") {
                        if stage == .locked { Button("Unlock") { unlock() }.buttonStyle(InkButton()) }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .font(.ui(16)).tint(SwiftUI.Color.ink).background(SwiftUI.Color.page)
        .task { unlock() }
        .onChange(of: scene) {
            if scene == .background { left = true; model.shell.leave(); if stage == .open { stage = .locked } }
            else if scene == .active, left { left = false; if stage == .locked { unlock() } }
        }
        .onChange(of: model.link) { if model.link == .on, stage == .open { model.shell.open() } }
        .onChange(of: model.given) { if !model.given.contains("shell") { dismiss() } }
        .onDisappear { model.shell.leave() }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.ui(14)).padding(.horizontal, 16).frame(minHeight: 40).floating(.capsule).padding(14).frame(maxHeight: .infinity, alignment: .top)
    }

    private func unlock() {
        guard !asking, stage != .open else { return }
        asking = true
        Task {
            let known = await Owner.prove("Open a terminal on your Mac")
            asking = false
            stage = known.map { $0 ? .open : .locked } ?? .noPasscode
        }
    }
}

@MainActor @Observable
final class ShellLine {
    private(set) var ended = false
    @ObservationIgnored private let line: Link
    @ObservationIgnored fileprivate var draw: ((ArraySlice<UInt8>) -> Void)?
    @ObservationIgnored fileprivate var size = (columns: 80, rows: 24)
    @ObservationIgnored private var drawn = 0
    @ObservationIgnored private var told = 0
    @ObservationIgnored private var resizing: Task<Void, Never>?

    init(line: Link) { self.line = line }

    func open() {
        ended = false
        (drawn, told) = (0, 0)
        draw?(Array("\u{1b}c".utf8)[...])
        line.say(["shell": "open", "columns": size.columns, "rows": size.rows])
        #if DEBUG
        if let typed = ProcessInfo.processInfo.environment["EEVEE_TYPE"] { Task { try? await Task.sleep(for: .seconds(1)); for l in typed.split(separator: "|") { type(Array((l + "\r").utf8)); try? await Task.sleep(for: .seconds(0.4)) } } }
        #endif
    }

    func type(_ bytes: [UInt8]) { line.type(Data(bytes)) }
    func leave() { line.say(["shell": "leave"]) }
    func end() { line.say(["shell": "end"]) }
    func said(_ word: String) { if word == "closed" { ended = true } }

    func came(_ data: Data) {
        draw?(Array(data)[...])
        drawn += data.count
        if drawn - told > 48 * 1024 { told = drawn; line.say(["shell": "drawn", "n": drawn]) }
    }

    fileprivate func resized(_ columns: Int, _ rows: Int) {
        guard columns > 1, rows > 1, (columns, rows) != size else { return }
        size = (columns, rows)
        resizing?.cancel()
        resizing = Task { try? await Task.sleep(for: .milliseconds(120)); if !Task.isCancelled { line.say(["shell": "size", "columns": columns, "rows": rows]) } }
    }
}

private struct Screen: UIViewRepresentable {
    let shell: ShellLine
    @SwiftUI.Environment(\.colorScheme) private var scheme

    func makeUIView(context: Context) -> TerminalView {
        let view = TerminalView(frame: CGRect(x: 0, y: 0, width: 390, height: 600), font: Keys.font)
        let keys = context.coordinator
        keys.view = view
        view.terminalDelegate = keys
        view.inputAccessoryView = KeyBar(keys: keys)
        view.allowMouseReporting = false
        view.addGestureRecognizer(UIPinchGestureRecognizer(target: keys, action: #selector(Keys.pinched)))
        shell.draw = { [weak view] in view?.feed(byteArray: $0) }
        let terminal = view.getTerminal()
        shell.size = (terminal.cols, terminal.rows)
        shell.open()
        DispatchQueue.main.async { _ = view.becomeFirstResponder() }
        return view
    }

    func updateUIView(_ view: TerminalView, context: Context) {
        let dark = scheme == .dark
        view.installColors(Self.colours(dark))
        view.nativeBackgroundColor = UIColor(white: dark ? 0.045 : 1, alpha: 1)
        view.nativeForegroundColor = UIColor(white: dark ? 0.93 : 0.09, alpha: 1)
        view.caretColor = UIColor(white: dark ? 0.93 : 0.09, alpha: 1)
        view.keyboardAppearance = dark ? .dark : .light
        view.backgroundColor = view.nativeBackgroundColor
    }

    private static func colours(_ dark: Bool) -> [SwiftTerm.Color] {
        let hex: [UInt32] = dark
            ? [0x3A3A40, 0xFF6B6B, 0x5FD48A, 0xE8C35A, 0x7FB0FF, 0xCDA6FF, 0x5CD1D6, 0xD6D6DB, 0x7C7C86, 0xFF8F8F, 0x86E5A8, 0xF5D886, 0xA6C8FF, 0xE0C6FF, 0x8BE4E8, 0xFFFFFF]
            : [0x17161A, 0xC42B2B, 0x147A41, 0x8A6200, 0x1F5FCC, 0x7B3FC4, 0x0B7078, 0x5E5E66, 0x7C7C86, 0xD94848, 0x1C8F4F, 0xA07400, 0x3D79E0, 0x9158D6, 0x158790, 0x3A3A40]
        return hex.map { SwiftTerm.Color(red: UInt16($0 >> 16 & 255) * 257, green: UInt16($0 >> 8 & 255) * 257, blue: UInt16($0 & 255) * 257) }
    }

    static func dismantleUIView(_ view: TerminalView, coordinator: Keys) { coordinator.shell.draw = nil }
    func makeCoordinator() -> Keys { Keys(shell: shell) }
}

@MainActor
final class Keys: NSObject, @preconcurrency TerminalViewDelegate {
    fileprivate let shell: ShellLine
    fileprivate weak var view: TerminalView?
    var control = false { didSet { onControl?(control) } }
    var onControl: ((Bool) -> Void)?
    private var began: CGFloat = 13

    fileprivate init(shell: ShellLine) { self.shell = shell }

    static var font: UIFont { .monospacedSystemFont(ofSize: min(24, max(8, UserDefaults.standard.object(forKey: "terminal size") as? CGFloat ?? 13)), weight: .regular) }

    @objc func pinched(_ pinch: UIPinchGestureRecognizer) {
        if pinch.state == .began { began = Self.font.pointSize }
        let size = min(24, max(8, (began * pinch.scale).rounded()))
        guard size != view?.font.pointSize else { return }
        UserDefaults.standard.set(size, forKey: "terminal size")
        view?.font = Self.font
    }

    func press(_ key: KeyBar.Key) {
        let arrows = view?.getTerminal().applicationCursor == true ? "\u{1b}O" : "\u{1b}["
        switch key {
        case .control: control.toggle(); return
        case .escape: shell.type([27])
        case .tab: shell.type([9])
        case .stop: shell.type([3])
        case .up: shell.type(Array((arrows + "A").utf8))
        case .down: shell.type(Array((arrows + "B").utf8))
        case .right: shell.type(Array((arrows + "C").utf8))
        case .left: shell.type(Array((arrows + "D").utf8))
        case .text(let t): shell.type(Array(t.utf8))
        case .paste:
            guard let text = UIPasteboard.general.string else { return }
            let plain = text.replacingOccurrences(of: "\u{1b}", with: "")
            shell.type(Array((view?.getTerminal().bracketedPasteMode == true ? "\u{1b}[200~" + plain + "\u{1b}[201~" : plain).utf8))
        case .hide: _ = view?.resignFirstResponder()
        }
        control = false
    }

    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        var bytes = Array(data)
        if control, bytes.count == 1, let b = bytes.first {
            if b >= 64, b < 128 { bytes = [b & 31] } else if b == 32 { bytes = [0] }
            control = false
        }
        shell.type(bytes)
    }

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) { shell.resized(newCols, newRows) }
    func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
        if let url = URL(string: link), ["https", "http"].contains(url.scheme?.lowercased()) { UIApplication.shared.open(url) }
    }
    func bell(source: TerminalView) { Haptic.picked.play() }
    func setTerminalTitle(source: TerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func scrolled(source: TerminalView, position: Double) {}
    func clipboardCopy(source: TerminalView, content: Data) {}
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
}

final class KeyBar: UIInputView {
    enum Key { case control, escape, tab, stop, up, down, left, right, text(String), paste, hide }
    private weak var keys: Keys?
    private var again: Timer?

    init(keys: Keys) {
        self.keys = keys
        super.init(frame: CGRect(x: 0, y: 0, width: 390, height: 52), inputViewStyle: .keyboard)
        allowsSelfSizing = false
        let scroll = UIScrollView(), row = UIStackView(), end = UIStackView()
        for stack in [row, end] { (stack.spacing, stack.alignment, stack.translatesAutoresizingMaskIntoConstraints) = (6, .center, false) }
        (scroll.showsHorizontalScrollIndicator, scroll.alwaysBounceHorizontal, scroll.translatesAutoresizingMaskIntoConstraints) = (false, true, false)
        scroll.addSubview(row)
        addSubview(scroll)
        addSubview(end)
        let control = button("ctrl", nil, "Control", .control)
        keys.onControl = { [weak control] on in control?.isSelected = on; control?.configuration = Self.look("ctrl", nil, on) }
        [button("esc", nil, "Escape", .escape), control, button("tab", nil, "Tab", .tab), button("^C", nil, "Stop the command", .stop),
         button(nil, "arrow.left", "Left", .left, repeats: true), button(nil, "arrow.down", "Down", .down, repeats: true), button(nil, "arrow.up", "Up", .up, repeats: true), button(nil, "arrow.right", "Right", .right, repeats: true),
         button("/", nil, "Slash", .text("/")), button("-", nil, "Dash", .text("-")), button("|", nil, "Pipe", .text("|")), button("~", nil, "Tilde", .text("~"))].forEach(row.addArrangedSubview)
        [button(nil, "doc.on.clipboard", "Paste", .paste), button(nil, "keyboard.chevron.compact.down", "Hide the keyboard", .hide)].forEach(end.addArrangedSubview)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: 8), scroll.trailingAnchor.constraint(equalTo: end.leadingAnchor, constant: -6),
            scroll.topAnchor.constraint(equalTo: topAnchor), scroll.heightAnchor.constraint(equalToConstant: 52),
            row.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor), row.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            row.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor), row.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor), row.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
            end.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -8), end.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { nil }

    private static func look(_ title: String?, _ icon: String?, _ on: Bool = false) -> UIButton.Configuration {
        var c = UIButton.Configuration.filled()
        c.cornerStyle = .capsule
        c.baseBackgroundColor = on ? .label : .secondarySystemFill
        c.baseForegroundColor = on ? .systemBackground : .label
        if let title { c.attributedTitle = AttributedString(title, attributes: .init([.font: UIFont.monospacedSystemFont(ofSize: 15, weight: .medium)])) }
        if let icon { c.image = UIImage(systemName: icon, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .medium)) }
        c.contentInsets = .init(top: 8, leading: 13, bottom: 8, trailing: 13)
        return c
    }

    private func button(_ title: String?, _ icon: String?, _ name: String, _ key: Key, repeats: Bool = false) -> UIButton {
        let b = UIButton(configuration: Self.look(title, icon))
        b.accessibilityLabel = name
        b.setContentHuggingPriority(.required, for: .horizontal)
        b.setContentCompressionResistancePriority(.required, for: .horizontal)
        NSLayoutConstraint.activate([b.widthAnchor.constraint(greaterThanOrEqualToConstant: 44), b.heightAnchor.constraint(equalToConstant: 40)])
        b.addAction(UIAction { [weak self] _ in
            UIDevice.current.playInputClick()
            self?.keys?.press(key)
            guard repeats else { return }
            self?.again?.invalidate()
            let began = Date.now
            self?.again = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { _ in MainActor.assumeIsolated { if Date.now.timeIntervalSince(began) > 0.4 { self?.keys?.press(key) } } }
        }, for: .touchDown)
        b.addAction(UIAction { [weak self] _ in self?.again?.invalidate() }, for: [.touchUpInside, .touchUpOutside, .touchCancel])
        return b
    }
}

extension KeyBar: UIInputViewAudioFeedback { var enableInputClicksWhenVisible: Bool { true } }
