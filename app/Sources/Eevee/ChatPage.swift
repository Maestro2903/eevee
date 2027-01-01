import SwiftUI
import UniformTypeIdentifiers

struct ChatPage: View {
    @Bindable var model: EeveeModel
    @Environment(\.column) private var column
    @Namespace private var slide
    @State private var atEnd = true

    private var home: Bool { model.moments.isEmpty && !model.talking }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                if home {
                    VStack(spacing: 0) {
                        Header(title: "")
                        Home(model: model, slide: slide)
                    }
                    .transition(.fluid)
                } else {
                    VStack(spacing: 0) {
                        Header(title: "")
                        if !model.moments.isEmpty { stream.transition(.fluid) }
                        if model.talking { Presence(model: model, slide: slide).transition(.opacity) }
                    }
                    .transition(.fluid)
                }
            }
            .animation(.fluid, value: home).animation(.fluid, value: model.moments.isEmpty).animation(.fluid, value: model.talking)
            Composer(model: model) { model.toggleTalk() }.padding(.bottom, 10)
        }
        .onExitCommand { if model.calling { model.toggleTalk() } else if model.writing { model.interrupt() } }
    }

    private static let part = 80
    @State private var more = 0
    private var hidden: Int { max(0, model.moments.prefix(while: \.old).count - Self.part - more) }

    private var stream: some View {
        ChatStream(seen: Seen(moments: model.moments, cards: model.cards, talking: model.talking, phase: model.phase), mine: { if case .user = model.moments.last?.kind { true } else { false } }(), earlier: hidden > 0 ? { more += Self.part } : nil, atEnd: $atEnd) {
            VStack(alignment: .leading, spacing: 20) {
                ForEach(model.moments.dropFirst(hidden)) { moment in
                    Group {
                        switch moment.kind {
                        case .user(let text): UserBubble(text: text) { model.correct(text) }
                        case .eevee(let text): EeveeText(model: model, text: text, old: moment.old)
                        case .card(let id): if let card = model.cards[id] { CardView(model: model, card: card) }
                        case .given(let urls): GivenRow(urls: urls)
                        case .failed(let why, let credit): FailedRow(model: model, why: why, credit: credit)
                        }
                    }
                    .transition({ if moment.old { AnyTransition(.identity) } else if moment.mine { AnyTransition(.sent) } else { AnyTransition(.came) } }())
                }
                if !model.talking { Presence(model: model, slide: slide).transition(.opacity) }
            }
            .frame(maxWidth: column).padding(.horizontal, 24).padding(.vertical, 16)
        }
        .id(model.page)
        .onChange(of: model.page) { more = 0 }
        .fadedEdges()
    }

    private struct Seen: Equatable { let moments: [Moment]; let cards: [String: Card]; let talking: Bool; let phase: Phase }
}

extension EnvironmentValues {
    @Entry var column: CGFloat = 764
    @Entry var tight = false
}

enum Column {
    static func width(in page: CGFloat) -> CGFloat { min(920, max(764, (page * 0.54 / 20).rounded() * 20)) }
}

struct UserBubble: View {
    let text: String
    var correct: (() -> Void)?
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 4) {
            Spacer(minLength: correct == nil ? 64 : 0)
            if let correct {
                CopyButton(text: text).opacity(hovering ? 1 : 0)
                IconButton("edit", "Put it right and send again", size: 16, action: correct).opacity(hovering ? 1 : 0)
            }
            Text(text).font(.ui(14 * Reading.shared.scale)).lineSpacing(3).textSelection(.enabled)
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(Color.soft, in: .rect(cornerRadius: 18, style: .continuous))
                .accessibilityLabel("You: \(text)")
        }
        .contentShape(.rect).onHover { hovering = $0 }
        .accessibilityElement(children: .contain).accessibilityActions {
            if let correct { Button("Copy") { Clip.put(text) }; Button("Put it right and send again", action: correct) }
        }
        .animation(.easeOut(duration: 0.14), value: hovering)
    }
}

enum Clip {
    @MainActor static func put(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

private struct CopyButton: View {
    let text: String
    @State private var copied = false

    var body: some View {
        IconButton(copied ? "checkmark" : "copy", copied ? "Copied" : "Copy", size: 16) {
            Clip.put(text)
            copied = true
        }
        .task(id: copied) { if copied { try? await Task.sleep(for: .seconds(1.5)); copied = false } }
    }
}

struct EeveeText: View {
    let model: EeveeModel
    let text: String
    var old = true
    @State private var hovering = false

    var body: some View {
        Group { if Words.isPlain(text) { ArrivingText(text: text, old: old).lineSpacing(6) } else { Words(text: text) } }.font(.ui(16 * Reading.shared.scale))
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel("Eevee: \(text)")
            .accessibilityActions {
                Button("Copy") { Clip.put(text) }
                if !model.calling { Button(model.reading == text ? "Stop reading" : "Read aloud") { model.readAloud(text) } }
            }
            .padding(.trailing, 62)
            .overlay(alignment: .topTrailing) {
                let reads = model.reading == text
                HStack(spacing: 0) {
                    if !model.calling { IconButton(reads ? "stop_filled" : "speaker_2", reads ? "Stop reading" : "Read aloud", size: 16) { model.readAloud(text) } }
                    CopyButton(text: text)
                }
                .opacity(hovering || reads ? 1 : 0).offset(y: -5)
            }
            .contentShape(.rect).onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.14), value: hovering)
    }
}

struct FailedRow: View {
    let model: EeveeModel
    let why: String
    let credit: Service?
    @Environment(\.openURL) private var open

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Icon("error_circle", size: 16).foregroundStyle(.red).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
            Text(why).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if let billing = credit?.billing { Button("Add credit") { open(billing) }.buttonStyle(QuietButton()) }
            Button("Try again") { model.askAgain() }.buttonStyle(QuietButton())
        }
        .font(.ui(14))
    }
}

struct GivenRow: View {
    let urls: [URL]
    var remove: ((URL) -> Void)?

    var body: some View {
        FlowRow(trailing: remove == nil) {
            ForEach(urls, id: \.self) { url in
                Group {
                    if EeveeModel.isPicture(url) { Thumb(url: url, points: 160).frame(width: remove == nil ? 132 : 64, height: remove == nil ? 132 : 64) } else {
                        HStack(spacing: 9) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 28, height: 28)
                            Text(url.lastPathComponent).font(.ui(13, .medium)).lineLimit(2)
                        }
                        .padding(.leading, 12).padding(.trailing, remove == nil ? 14 : 30).frame(maxWidth: 220).frame(height: 64).background(Color.soft)
                    }
                }
                .clipShape(.rect(cornerRadius: 12, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    if let remove {
                        Button { remove(url) } label: {
                            Icon("dismiss", size: 12).foregroundStyle(.white).frame(width: 20, height: 20).background(.black.opacity(0.65), in: .circle).padding(4).contentShape(.rect)
                        }
                        .buttonStyle(Press()).accessibilityLabel("Take off \(url.lastPathComponent)")
                    }
                }
                .onTapGesture { if remove == nil { QuickLookPanel.shared.toggle(url, among: urls) } }
                .accessibilityElement(children: .contain).accessibilityLabel(url.lastPathComponent)
                .accessibilityAction(named: remove == nil ? "Quick Look" : "Take off") { if let remove { remove(url) } else { QuickLookPanel.shared.toggle(url, among: urls) } }
                .transition(.scale(scale: 0.8).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, alignment: remove == nil ? .trailing : .leading)
    }
}

struct Composer: View {
    @Bindable var model: EeveeModel
    let talk: () -> Void
    @Environment(\.column) private var column
    @State private var choosing = false
    @State private var pasting: Any?
    @State private var switching = ProcessInfo.processInfo.environment["EEVEE_DEMO_MODELS"] == "open"
    @FocusState private var focused: Bool

    private var awake: Bool { model.calling }

    var body: some View {
        VStack(spacing: 0) {
            if model.correcting != nil {
                HStack(spacing: 8) {
                    Icon("edit", size: 14)
                    Text("Fix what Eevee misheard").lineLimit(1)
                    Spacer(minLength: 0)
                    IconButton("dismiss", "Stop editing", size: 14) { model.correcting = nil; model.composing = "" }
                }
                .font(.ui(13)).foregroundStyle(.secondary).padding(.leading, 18).padding(.trailing, 10).padding(.top, 8)
            }
            if !model.giving.isEmpty { GivenRow(urls: model.giving) { url in withAnimation(.quick) { model.giving.removeAll { $0 == url } } }.padding(.horizontal, 12).padding(.top, 12) }
            HStack(spacing: 6) {
                IconButton("add", "Add a picture or file") { choosing = true }
                    .fileImporter(isPresented: $choosing, allowedContentTypes: [.item], allowsMultipleSelection: true) { if case .success(let urls) = $0 { model.give(urls); focused = true } }
                TextField(prompt, text: $model.composing, axis: .vertical)
                    .textFieldStyle(.plain).font(.ui(16)).lineLimit(1...8)
                    .focused($focused).onSubmit(send)
                    .accessibilityLabel("Message Eevee")
                if !model.thinksWith.model.isEmpty { modelButton }
                if !model.composing.isEmpty || !model.giving.isEmpty {
                    round("arrow_up", "Send", send)
                } else if awake {
                    if [.thinking, .working, .speaking].contains(model.phase) { Button { model.interrupt() } label: { HStack(spacing: 7) { Icon("stop_filled", size: 12); Text(model.phase == .speaking ? "Interrupt" : "Stop") } }.buttonStyle(QuietButton()).transition(.opacity) }
                    round("dismiss", "End the conversation", talk)
                } else if model.writing {
                    round("stop_filled", "Stop", model.interrupt)
                } else {
                    round("device_eq", "Talk to Eevee", talk)
                }
            }
            .padding(8)
        }
        .background(Color.panel.opacity(0.6), in: .rect(cornerRadius: 24, style: .continuous))
        .glass(26)
        .contentShape(.rect)
        .onTapGesture { focused = true }
        .frame(maxWidth: column).padding(.horizontal, 24)
        .animation(.fluid, value: awake).animation(.fluid, value: model.correcting)
        .animation(.quick, value: model.composing.isEmpty).animation(.fluid, value: model.giving)
        .onAppear(perform: watchPaste).onDisappear { if let pasting { NSEvent.removeMonitor(pasting) }; pasting = nil }
        .onChange(of: model.correcting) { if model.correcting != nil { focused = true } }
        .safeAreaInset(edge: .bottom, spacing: 8) {
            if model.keysAway {
                HStack(spacing: 6) {
                    Text("Your keys are on your Cloudflare, which can’t be reached.").foregroundStyle(.secondary)
                    Button(model.retrying ? "Trying" : "Try again") { model.retry() }.buttonStyle(.link).disabled(model.retrying)
                }
                .font(.ui(13))
            } else if model.micDenied {
                HStack(spacing: 6) {
                    Text("Eevee can’t use the microphone.").foregroundStyle(.secondary)
                    Button("Turn it on") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
                    }
                    .buttonStyle(.link)
                }
                .font(.ui(13))
            }
        }
    }

    private var modelButton: some View {
        Button { switching = true } label: {
            HStack(spacing: 5) { Text(model.thinksWith.label).lineLimit(1); Icon("chevron_down", size: 12) }
                .font(.ui(13)).foregroundStyle(.secondary).padding(.horizontal, 10).frame(height: 32).contentShape(.capsule)
        }
        .buttonStyle(Press()).fixedSize().help("Change the model").accessibilityLabel("Model, \(Model.short(model.thinksWith.model))")
        .popover(isPresented: $switching, arrowEdge: .top) {
            ModelBook(companies: model.ring.companies, now: model.thinksWith, used: model.used, pick: { model.think($0, $1); switching = false }, makeFirst: { model.ring.choose($0, $1); switching = false }, weigh: model.weigh, add: { switching = false; model.settingsPart = .keys; model.openWindow(.settings) })
                .frame(width: 360, height: 500).task { await model.ring.stock() }
        }
    }

    private var prompt: String { model.wakeReady ? "Ask, or say “Eevee”" : "Ask Eevee" }

    private func round(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Icon(icon, size: 18).foregroundStyle(Color.onMarker).frame(width: 36, height: 36)
                .background(Color.marker, in: .circle).contentShape(.circle)
        }
        .buttonStyle(Press()).accessibilityLabel(label).help(label)
    }

    private func watchPaste() {
        guard pasting == nil else { return }
        pasting = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            guard focused, e.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting(.capsLock) == .command, e.charactersIgnoringModifiers == "v" else { return e }
            return model.paste() ? nil : e
        }
    }

    private func send() {
        guard !model.needsKeys() else { return }
        let text = model.composing, given = model.giving
        (model.composing, model.giving) = ("", [])
        model.type(text, with: given)
    }
}
