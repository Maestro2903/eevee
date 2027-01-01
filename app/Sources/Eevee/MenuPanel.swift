import AppKit
import SwiftUI

@MainActor
final class MenuBar: NSObject, NSPopoverDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let popover = NSPopover()
    private let model: EeveeModel

    init(model: EeveeModel) {
        self.model = model
        super.init()
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
        let host = NSHostingController(rootView: MenuPanel(model: model) { [weak self] in self?.popover.performClose(nil) }.tint(.ink))
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        item.button?.target = self
        item.button?.action = #selector(toggle)
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        show()
    }

    var visible: Bool {
        get { item.isVisible }
        set {
            if !newValue { popover.performClose(nil) }
            item.isVisible = newValue
        }
    }

    private func show() {
        withObservationTracking {
            let awake = model.phase != .asleep, off = model.micDenied || !model.wakeEnabled || model.micWith != nil
            item.button?.image = MenuBarIcon.image(awake ? .awake : off ? .off : .resting)
            item.button?.setAccessibilityLabel(awake ? "Eevee, listening" : "Eevee")
        } onChange: { [weak self] in
            Task { @MainActor in self?.show() }
        }
    }

    @objc func toggle() {
        guard let button = item.button else { return }
        if popover.isShown { popover.performClose(nil); return }
        popover.appearance = NSApp.appearance
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        button.highlight(true)
    }

    func popoverDidClose(_ notification: Notification) { item.button?.highlight(false) }
}

struct MenuPanel: View {
    @Bindable var model: EeveeModel
    let close: () -> Void

    private var status: String {
        if model.setup != .ready { return "Needs setting up" }
        return switch model.phase {
        case .listening: "Listening"
        case .thinking, .working: "Thinking"
        case .speaking: "Speaking"
        case .asleep: model.micDenied ? "The microphone is off" : model.micWith != nil ? "Quiet while \(model.micWith ?? "") uses the microphone" : model.wakeEnabled ? "Say “Eevee” to start" : "Press \(HotKey.label) to start"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 11) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 42, height: 42).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Eevee").font(.ui(17, .medium))
                    Text(status).font(.ui(13)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                IconButton("settings", "Settings") { go { model.openWindow(.settings) } }
            }

            HStack(spacing: 8) {
                tile(model.phase == .asleep ? "mic_filled" : "stop_filled", model.phase == .asleep ? "Talk" : "Stop", main: true) { model.toggleTalk() }
                tile("chat", "Type") { model.startTyping() }
            }
            .disabled(model.setup != .ready)

            if let track = model.track {
                MiniPlayer(model: model, track: track) { go { model.openWindow(.music) } }
            }

            ForEach(model.timers) { t in
                HStack(spacing: 10) {
                    Icon("clock")
                    Text(t.title).lineLimit(1)
                    Spacer(minLength: 0)
                    if t.end > .now { Text(timerInterval: Date.now...t.end, countsDown: true).monospacedDigit().foregroundStyle(.secondary).fixedSize() }
                    IconButton("dismiss", "Cancel \(t.title)", size: 14) { model.cancelTimer(t.id) }
                }
                .padding(.leading, 10)
            }

            HStack(spacing: 10) {
                Icon("device_eq", size: 18)
                Text("Wake when I say “Eevee”")
                Spacer(minLength: 0)
                Toggle("Wake when I say “Eevee”", isOn: $model.wakeEnabled).labelsHidden().toggleStyle(InkToggle()).controlSize(.small)
            }
            .padding(.horizontal, 10)

            HStack(spacing: 10) {
                Icon("desktop", size: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Awake with lid closed").lineLimit(1)
                    if model.lidAwake, let pause = model.awake.pause {
                        Text(pause == .battery ? "Paused. The battery is low" : "Paused. The Mac is hot").font(.ui(12)).foregroundStyle(.secondary).transition(.opacity)
                    }
                }
                Spacer(minLength: 0)
                Toggle("Stay awake with the lid closed", isOn: $model.lidAwake).labelsHidden().toggleStyle(InkToggle()).controlSize(.small)
            }
            .padding(.horizontal, 10)
            .animation(.fluid, value: model.awake.pause)

            Divider()

            VStack(spacing: 0) {
                row("edit", "Circle something to ask about") { model.board.draw() }
                if !model.floating.isEmpty { row("dismiss", "Close all panels") { model.closeAll() } }
                row("window", "Open Eevee") { model.openWindow() }
                row("power", "Quit Eevee") { NSApp.terminate(nil) }
            }
        }
        .font(.ui(14))
        .padding(12)
        .frame(width: 300)
    }

    private func go(_ action: () -> Void) {
        close()
        action()
    }

    private func tile(_ icon: String, _ name: String, main: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button { go(action) } label: {
            HStack(spacing: 8) { Icon(icon); Text(name).fontWeight(.medium) }
                .frame(maxWidth: .infinity).frame(height: 42)
                .foregroundStyle(main ? AnyShapeStyle(Color.onMarker) : AnyShapeStyle(.primary))
                .background(main ? AnyShapeStyle(Color.marker) : AnyShapeStyle(.primary.opacity(0.08)), in: .capsule).contentShape(.capsule)
        }
        .buttonStyle(Press())
    }

    private func row(_ icon: String, _ name: String, _ action: @escaping () -> Void) -> some View {
        PillRow { go(action) } content: { Icon(icon, size: 18); Text(name); Spacer(minLength: 0) }
    }
}
