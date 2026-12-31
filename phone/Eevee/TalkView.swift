import PhotosUI
import SwiftUI

struct TalkView: View {
    @Bindable var model: PhoneModel
    let menu: () -> Void
    let show: (Root.Sheet) -> Void
    @State private var text = ""
    @State private var atEnd = true
    @State private var jump = 0
    @FocusState private var writing: Bool
    private let prefs = Prefs.shared

    private var empty: Bool { model.moments.isEmpty }
    private var busy: Bool { model.phase == .thinking || model.phase == .working }

    var body: some View {
        ZStack {
            if model.turning { ProgressView().controlSize(.large).transition(.opacity.animation(.easeIn(duration: 0.2).delay(0.25))) }
            else if empty { welcome.transition(.opacity) } else { conversation.id(model.page).transition(.opacity) }
        }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaInset(edge: .top, spacing: 0) { bar }
            .safeAreaInset(edge: .bottom, spacing: 0) { foot }
            .animation(.fluid, value: empty)
            .sheet(item: $model.letter) { letter in Page(title: "Email") { LetterPage(model: model, letter: letter) } }
            .overlay(alignment: .top) { NoticeView(model: model) }
            .alert("Run your shortcut?", isPresented: .init(get: { model.shortcut != nil }, set: { if !$0, model.shortcut != nil { model.answer(shortcut: false) } }), presenting: model.shortcut) { _ in
                Button("Run") { model.answer(shortcut: true) }
                Button("Cancel", role: .cancel) { model.answer(shortcut: false) }
            } message: { Text($0.name) }
    }

    private var bar: some View {
        HStack(spacing: 8) {
            RoundButton("panel_left", "Chats and settings", action: menu)
                .overlay(alignment: .topTrailing) { if !model.waiting.isEmpty { Circle().fill(Color.marker).frame(width: 12, height: 12).overlay { Circle().stroke(Color.page, lineWidth: 2) }.offset(x: -1, y: 1) } }
            Spacer(minLength: 0)
            if !model.ready {
                HStack(spacing: 8) {
                    if model.link == .connecting || model.link == .off { ProgressView().controlSize(.mini) } else { Circle().fill(model.alone ? Color.allowed : .secondary.opacity(0.6)).frame(width: 7, height: 7) }
                    Text(model.status.title).font(.ui(14, .medium)).contentTransition(.opacity)
                }
                .padding(.horizontal, 14).frame(height: 36).floating(.capsule).transition(.scale(scale: 0.9).combined(with: .opacity))
            } else if let title { Text(title).font(.ui(16, .medium)).lineLimit(1).transition(.opacity) }
            Spacer(minLength: 0)
            RoundButton("compose", "New chat") { writing = false; Haptic.picked.play(); model.newTalk() }.opacity(empty ? 0 : 1).disabled(empty)
        }
        .padding(.horizontal, 16).padding(.vertical, 6).background { fade(.top) }.animation(.fluid, value: model.link).animation(.fluid, value: title)
    }

    private var title: String? { empty ? nil : model.talks.first { $0.id == model.here }?.title }

    private func fade(_ edge: Edge.Set) -> some View {
        LinearGradient(stops: [.init(color: .page, location: 0), .init(color: .page, location: 0.72), .init(color: .page.opacity(0), location: 1)], startPoint: edge == .top ? .top : .bottom, endPoint: edge == .top ? .bottom : .top)
            .padding(edge == .top ? .bottom : .top, -18).ignoresSafeArea().allowsHitTesting(false)
    }

    private var greeting: String {
        switch Calendar.current.component(.hour, from: .now) { case 5..<12: "Good morning"; case 12..<17: "Good afternoon"; default: "Good evening" }
    }

    private var welcome: some View {
        Tall {
            VStack(spacing: 0) {
                Spacer(minLength: 12)
                face(model.talking ? 208 : writing ? 104 : 164)
                Text(model.talking ? model.muted ? "Muted" : model.phase.words : greeting).font(.ui(30, .semibold)).contentTransition(.opacity).padding(.top, 22)
                Group {
                    if model.talking { Text(model.live ?? " ").foregroundStyle(.secondary) }
                    else if model.link == .refused { VStack(spacing: 16) { Text("Add it again in Eevee’s Settings on your Mac.").foregroundStyle(.secondary); Button("Scan a new code") { model.unpair() }.buttonStyle(InkButton()) } }
                    else if model.alone { Text("Your Mac is asleep, so I’m on my own here. \(model.earReady ? "Say “Eevee”, or tap me." : "Tap me to talk.")").foregroundStyle(.secondary).contentTransition(.opacity) }
                    else if model.link == .waitingForMac { Text("\(model.whyNoKeys ?? PhoneModel.howAlone)\(model.inCloud ? " Until then, you can type something for a cloud agent to look up." : "")").foregroundStyle(.secondary) }
                    else if model.waitingForName { Text(model.earReady ? "Say “Eevee”, or tap me" : "Getting ready to hear its name").foregroundStyle(.secondary).contentTransition(.opacity) }
                    else if let problem = model.earProblem, prefs.wake != .off { Text("Tap me to talk. I can’t listen for my name now. \(problem)").foregroundStyle(.secondary) }
                }
                .lineSpacing(3).multilineTextAlignment(.center).padding(.top, 8).frame(maxWidth: 320)
                Spacer(minLength: 24)
                if model.ready, !model.talking, !writing {
                    VStack(spacing: 10) {
                        if !model.waiting.isEmpty { suggestion("alert", model.waiting.count == 1 ? "One thing is waiting for you" : "\(model.waiting.count) things are waiting for you") { show(.waiting) } }
                        if let track = model.track { NowPlaying(model: model, track: track) { show(.music) } }
                        suggestion("calendar_ltr", "What’s on my calendar today?") { model.type("What’s on my calendar today?") }
                        suggestion("mail", "Read my latest email") { model.type("Read my latest email") }
                        suggestion("desktop", "How’s my Mac doing?") { model.type("How’s my Mac doing?") }
                    }
                    .transition(.offset(y: 16).combined(with: .opacity))
                }
            }
            .padding(.horizontal, Space.page).padding(.bottom, 12)
        }
        .animation(.fluid, value: model.talking).animation(.fluid, value: writing).animation(.fluid, value: model.ready).animation(.fluid, value: model.track == nil)
        .contentShape(.rect).onTapGesture { writing = false }
    }

    private func suggestion(_ icon: String, _ words: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) { Icon(icon, size: 20).foregroundStyle(Color.marker); Text(words).font(.ui(16)); Spacer(minLength: 0) }
                .padding(.horizontal, 18).frame(minHeight: 54).background(Color.panel, in: .rect(cornerRadius: 18, style: .continuous)).contentShape(.rect)
        }
        .buttonStyle(Press())
    }

    private func face(_ size: CGFloat) -> some View {
        Button { if model.phase == .speaking { model.interrupt() } else if model.talking { model.stop() } else { model.talk() } } label: {
            Orb(phase: model.phase, audio: model.audio, shape: prefs.shape, tint: prefs.tint, feeling: model.feeling, resting: model.phase == .asleep && model.canTalk).frame(width: size, height: size)
        }
        .buttonStyle(Press()).accessibilityLabel(model.phase == .speaking ? "Interrupt" : model.talking ? "Stop talking" : "Talk to Eevee")
    }

    private var conversation: some View {
        ChatStream(seen: Seen(moments: model.moments, cards: model.cards, thinking: busy), mine: model.moments.last?.mine == true, jump: jump, atEnd: $atEnd) {
            VStack(alignment: .leading, spacing: 20) {
                ForEach(model.moments) { moment in
                    if moment.old { said(moment).transition(.identity) } else if moment.mine { said(moment).transition(.sent) } else { said(moment).transition(.came) }
                }
                if busy { Thinking().transition(.asymmetric(insertion: AnyTransition(.came).animation(ChatMotion.spring.delay(0.18)), removal: .opacity.animation(.easeOut(duration: 0.12)))) }
            }
            .padding(.horizontal, Space.page).padding(.top, 14).padding(.bottom, 10)
        }
        .scrollDismissesKeyboard(.interactively)
        .overlay(alignment: .bottom) {
            if !atEnd { RoundButton("arrow_down", "Go to the latest") { jump += 1 }.padding(.bottom, 10).transition(.scale(scale: 0.7).combined(with: .opacity)) }
        }
        .animation(.quick, value: atEnd)
    }

    private struct Seen: Equatable { let moments: [Moment]; let cards: [String: Card]; let thinking: Bool }

    @ViewBuilder private func said(_ moment: Moment) -> some View {
        switch moment.kind {
        case .user(let words):
            Text(words).lineSpacing(3).padding(.horizontal, 17).padding(.vertical, 12)
                .background(Color.soft, in: .rect(cornerRadius: 22, style: .continuous)).contentShape(.contextMenuPreview, .rect(cornerRadius: 22, style: .continuous))
                .contextMenu { copy(words); Button { text = words; writing = true } label: { Label { Text("Edit and send again") } icon: { Image("edit") } } }
                .padding(.leading, 52).frame(maxWidth: .infinity, alignment: .trailing)
        case .eevee(let words):
            ArrivingText(text: words, old: moment.old).font(.ui(17)).lineSpacing(5).frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 12)
                .contextMenu { copy(words); ShareLink(item: words) { Label { Text("Share") } icon: { Image("open") } } }
        case .photo(let picture):
            Image(uiImage: picture).resizable().scaledToFill().frame(width: 190, height: 190).clipShape(.rect(cornerRadius: 22, style: .continuous))
                .frame(maxWidth: .infinity, alignment: .trailing).accessibilityLabel("The picture you gave Eevee")
        case .card(let id): if let card = model.cards[id] { CardView(model: model, card: card) }
        }
    }

    private func copy(_ words: String) -> some View {
        Button { UIPasteboard.general.string = words; Haptic.picked.play() } label: { Label { Text("Copy") } icon: { Image("copy") } }
    }

    private var away: [Card] {
        let near: [String] = atEnd ? model.moments.suffix(3).compactMap { (m: Moment) -> String? in if case .card(let id) = m.kind { id } else { nil } } : []
        return Array(model.running.filter { !near.contains($0.id) }.prefix(2))
    }

    private var foot: some View {
        VStack(spacing: 8) {
        ForEach(away, id: \.id) { RunningJob(model: model, card: $0).transition(.offset(y: 10).combined(with: .opacity)) }
        ZStack(alignment: .bottom) {
            if model.talking { VoiceBar(model: model, big: empty) { model.stop(); writing = true }.transition(.scale(scale: 0.96).combined(with: .opacity)) }
            else { Composer(model: model, text: $text, writing: $writing, browse: { show(.files) }).transition(.scale(scale: 0.96).combined(with: .opacity)) }
        }
        }
        .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 8).background { fade(.bottom) }.animation(.fluid, value: model.talking).animation(.fluid, value: away.map(\.id))
    }
}

extension Phase {
    var words: String {
        switch self { case .asleep: "Asleep"; case .listening: "I’m listening"; case .thinking: "Thinking"; case .working: "On it"; case .speaking: "Speaking" }
    }
}

private struct Thinking: View {
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        TimelineView(.animation(paused: still)) { now in
            let t = now.date.timeIntervalSinceReferenceDate
            HStack(spacing: 6) { ForEach(0..<3) { i in Circle().fill(Color.marker).frame(width: 7, height: 7).opacity(still ? 0.5 : 0.25 + 0.55 * max(0, sin(t * 5 - Double(i) * 0.7))) } }
        }
        .frame(height: 20).accessibilityLabel("Eevee is thinking")
    }
}

private struct Settled: ViewModifier {
    var after: Date?
    @State private var ready = false

    func body(content: Content) -> some View {
        content.allowsHitTesting(ready).task(id: after) {
            ready = false
            if after.map({ Date.now.timeIntervalSince($0) < 0.6 }) ?? true { try? await Task.sleep(for: .milliseconds(600)) }
            ready = !Task.isCancelled
        }
    }
}

private struct RunningJob: View {
    let model: PhoneModel
    let card: Card

    var body: some View {
        if case .job(let job) = card.content {
            HStack(spacing: 12) {
                ProgressView().controlSize(.small)
                VStack(alignment: .leading, spacing: 1) {
                    Text(job.title).font(.ui(15, .medium)).lineLimit(1)
                    Text(job.step.isEmpty ? "Working on it" : job.step).font(.ui(13)).foregroundStyle(.secondary).lineLimit(1).contentTransition(.opacity)
                }
                Spacer(minLength: 8)
                Button { model.cancelJob(card) } label: {
                    Icon("stop_filled", size: 14).foregroundStyle(Color.marker).frame(width: 34, height: 34).background(Color.soft, in: .circle).frame(width: 44, height: 44).contentShape(.rect)
                }
                .buttonStyle(Press()).accessibilityLabel("Stop \(job.title)")
            }
            .padding(.leading, 16).padding(.trailing, 6).frame(minHeight: 54).background(Color.panel, in: .rect(cornerRadius: 20, style: .continuous))
        }
    }
}

private struct Composer: View {
    let model: PhoneModel
    @Binding var text: String
    var writing: FocusState<Bool>.Binding
    @State private var choosing = false
    @State private var camera = false
    @State private var filing = false
    @State private var picked: [PhotosPickerItem] = []
    @State private var items: [Attached] = []
    @State private var stopped = Date.distantPast
    let browse: () -> Void

    private var typed: Bool { !items.isEmpty || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var mayAttach: Bool { model.canTalk && items.count < Attached.most }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
        if !items.isEmpty { AttachedRow(items: $items) }
        HStack(alignment: .bottom, spacing: 0) {
            Menu {
                Button { camera = true } label: { Label { Text("Camera") } icon: { Image("camera") } }
                Button { choosing = true } label: { Label { Text("Photos") } icon: { Image("image") } }
                Button { filing = true } label: { Label { Text("Files on this iPhone") } icon: { Image("document") } }
                if model.ready, model.given.contains("files") {
                    Divider()
                    Button(action: browse) { Label { Text("Your Mac’s files") } icon: { Image("desktop") } }
                }
            } label: { Icon("add", size: 23).frame(width: 46, height: 52).contentShape(.rect) }
                .disabled(!mayAttach).opacity(mayAttach ? 1 : 0.35).accessibilityLabel("Add a photo or file")
                .fileImporter(isPresented: $filing, allowedContentTypes: [.item], allowsMultipleSelection: true) { if case .success(let urls) = $0 { take(urls) } }
            TextField(model.inCloud && !model.alone ? "Something to look up" : "Ask anything", text: $text, axis: .vertical).lineLimit(1...6).taps(text).focused(writing).font(.ui(17))
                .padding(.vertical, 15).frame(maxWidth: .infinity, minHeight: 52)
                .background { Color.clear.contentShape(.rect).onTapGesture { writing.wrappedValue = true } }
            HStack(spacing: -4) {
                if model.busy { round("stop_filled", "Stop", 18, main: !typed) { model.interrupt() }.modifier(Settled()).transition(.scale(scale: 0.6).combined(with: .opacity)) }
                if typed { round("arrow_up", "Send", 21, main: true, action: send).transition(.scale(scale: 0.6).combined(with: .opacity)) }
                if !typed, !model.busy { round("mic_filled", "Talk to Eevee", 21, main: true) { model.talk() }.modifier(Settled(after: stopped)).transition(.scale(scale: 0.6).combined(with: .opacity)) }
            }
            .animation(.quick, value: model.busy).onChange(of: model.busy) { if !model.busy { stopped = .now } }
        }
        }
        .floating(.rect(cornerRadius: Space.field)).animation(.quick, value: typed).animation(.fluid, value: items)
        .photosPicker(isPresented: $choosing, selection: $picked, maxSelectionCount: Attached.most, matching: .images)
        .fullScreenCover(isPresented: $camera) { Shot { if let picture = $0 { give(picture) }; camera = false }.ignoresSafeArea() }
        .onChange(of: picked) {
            let chosen = picked
            guard !chosen.isEmpty else { return }
            picked = []
            Task { for one in chosen { if let data = try? await one.loadTransferable(type: Data.self), let picture = UIImage(data: data) { give(picture) } else { model.notice = "That picture couldn’t be opened." } } }
        }
    }

    private func round(_ icon: String, _ label: String, _ size: CGFloat, main: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Icon(icon, size: size).foregroundStyle(main ? Color.onMarker : .marker).frame(width: 42, height: 42)
                .background(main ? Color.marker : .soft, in: .circle).padding(5).contentShape(.circle)
        }
        .buttonStyle(Press()).accessibilityLabel(label)
    }

    private func send() {
        guard typed else { return }
        guard model.canType else { model.notice = model.link == .waitingForMac ? PhoneModel.howAlone : "Still connecting to your Mac. Try again in a moment."; return }
        if items.isEmpty { model.type(text) } else { model.type(text, with: items) }
        (text, items) = ("", [])
    }

    private func give(_ picture: UIImage) {
        if items.count < Attached.most { items.append(Attached(picture)) }
        writing.wrappedValue = true
    }

    private func take(_ urls: [URL]) {
        for url in urls where items.count < Attached.most { if let one = Attached(copying: url) { items.append(one) } else { model.notice = "\(url.lastPathComponent) couldn’t be opened." } }
        writing.wrappedValue = true
    }
}

private struct Shot: UIViewControllerRepresentable {
    let done: (UIImage?) -> Void
    func makeCoordinator() -> Taker { Taker(done) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let c = UIImagePickerController()
        c.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        c.delegate = context.coordinator
        return c
    }
    func updateUIViewController(_ c: UIImagePickerController, context: Context) {}
    final class Taker: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let done: (UIImage?) -> Void
        init(_ done: @escaping (UIImage?) -> Void) { self.done = done }
        func imagePickerController(_ c: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) { done(info[.originalImage] as? UIImage) }
        func imagePickerControllerDidCancel(_ c: UIImagePickerController) { done(nil) }
    }
}

private struct VoiceBar: View {
    let model: PhoneModel
    let big: Bool
    let type: () -> Void
    private let prefs = Prefs.shared

    var body: some View {
        VStack(spacing: 14) {
            if !big {
                Button { if model.phase == .speaking { model.interrupt() } } label: {
                    Orb(phase: model.phase, audio: model.audio, shape: prefs.shape, tint: prefs.tint, feeling: model.feeling).frame(width: 96, height: 96)
                }
                .buttonStyle(Press()).accessibilityLabel(model.phase == .speaking ? "Interrupt" : model.phase.words)
                Text(model.muted ? "Muted" : model.phase.words).font(.ui(15, .medium)).foregroundStyle(.secondary).contentTransition(.opacity).animation(.quick, value: model.phase)
            }
            HStack(spacing: 12) {
                button(model.muted ? "mic_off" : "mic", model.muted ? "Unmute" : "Mute", on: model.muted) { model.mute() }
                button("keyboard", "Type instead", on: false, action: type)
                ZStack {
                    if model.busy {
                        Button { model.interrupt() } label: {
                            HStack(spacing: 10) { Icon("stop_filled", size: 17); Text(model.phase == .speaking ? "Interrupt" : "Stop").font(.ui(17, .semibold)).lineLimit(1).contentTransition(.opacity) }
                                .foregroundStyle(Color.onMarker).frame(maxWidth: .infinity, minHeight: 58).background(Color.marker, in: .capsule).contentShape(.capsule)
                        }
                        .buttonStyle(Press()).modifier(Settled()).transition(.scale(scale: 0.8).combined(with: .opacity))
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 58)
                button("dismiss", "End the conversation", on: false) { model.stop() }
            }
        }
        .animation(.fluid, value: model.busy)
    }

    private func button(_ icon: String, _ label: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Icon(icon, size: 24).foregroundStyle(on ? Color.onMarker : .ink).frame(width: 58, height: 58)
                .background { if on { Circle().fill(Color.marker) } }.floating(.circle).contentShape(.circle)
        }
        .buttonStyle(Press()).accessibilityLabel(label)
    }
}
