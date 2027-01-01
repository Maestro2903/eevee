import PhotosUI
import SwiftUI
import VisionKit

struct TalkView: View {
    @Bindable var model: PhoneModel
    let covered: Bool
    let menu: () -> Void
    let show: (Root.Sheet) -> Void
    @State private var text = ""
    @Namespace private var space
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
            .onChange(of: model.page) { more = 0 }
            .safeAreaInset(edge: .top, spacing: 0) { bar }
            .safeAreaInset(edge: .bottom, spacing: 0) { foot }
            .animation(.fluid, value: empty)
            .onChange(of: model.browsing) { if model.browsing { writing = false } }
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
                .accessibilityValue(model.waiting.isEmpty ? "" : model.waiting.count == 1 ? "One thing is waiting for you" : "\(model.waiting.count) things are waiting for you")
                .overlay(alignment: .topTrailing) { if !model.waiting.isEmpty { Circle().fill(Color.marker).frame(width: 12, height: 12).overlay { Circle().stroke(Color.page, lineWidth: 2) }.offset(x: -1, y: 1) } }
            Spacer(minLength: 0)
            GlassGroup {
                HStack(spacing: 8) {
                    if !model.talking { RoundButton("device_eq", "Talk to Eevee", melting: ("voice", space)) { writing = false; model.talk() }.disabled(!model.canTalk).transition(.scale(scale: 0.6).combined(with: .opacity)) }
                    if !empty { RoundButton("compose", "New chat", melting: ("new", space)) { writing = false; Haptic.picked.play(); model.newTalk() }.transition(.scale(scale: 0.6).combined(with: .opacity)) }
                }
            }
            .animation(.fluid, value: empty).animation(.fluid, value: model.talking)
        }
        .overlay { middle.padding(.horizontal, model.talking || empty ? 56 : 108) }
        .padding(.horizontal, 16).padding(.vertical, 6).background { fade(.top) }.animation(.fluid, value: model.link).animation(.fluid, value: title)
    }

    private var middle: some View {
        Group {
            if !model.ready {
                HStack(spacing: 8) {
                    if model.link == .connecting || model.link == .off { ProgressView().controlSize(.mini) } else { Circle().fill(model.alone ? Color.allowed : .secondary.opacity(0.6)).frame(width: 7, height: 7) }
                    Text(model.status.title).font(.ui(14, .medium)).lineLimit(1).minimumScaleFactor(0.8).contentTransition(.opacity)
                }
                .padding(.horizontal, 12).frame(height: 36).floating(.capsule).transition(.scale(scale: 0.9).combined(with: .opacity))
            } else if let title { Text(title).font(.ui(16, .medium)).lineLimit(1).transition(.opacity) }
        }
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
                Text(model.talking ? model.muted ? "Muted" : model.phase.words : greeting).font(.ui(30, .semibold)).multilineTextAlignment(.center).contentTransition(.opacity).padding(.top, 22)
                Group {
                    if model.talking { Text(model.live ?? " ").foregroundStyle(.secondary) }
                    else if model.eager { Text("I’ll listen as soon as I’m connected.").foregroundStyle(.secondary) }
                    else if model.link == .refused || model.link == .waitingForMac && model.pairs { VStack(spacing: 16) { Text(model.whyAway).foregroundStyle(.secondary); Button("Scan a new code") { model.unpair() }.buttonStyle(InkButton()) } }
                    else if model.link == .offline { EmptyView() }
                    else if model.alone { Text("\(model.link == .unreachable ? "Your relay can’t be reached" : "Your Mac is asleep"), so I’m on my own here. \(model.earReady ? "Say “Eevee”, or tap me." : "Tap me to talk.")").foregroundStyle(.secondary).contentTransition(.opacity) }
                    else if model.macAway { Text("\(model.whyAway)\(model.inCloud ? " Until then, you can type something for a cloud agent to look up." : "")").foregroundStyle(.secondary) }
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
            Orb(phase: model.phase, audio: model.audio, shape: prefs.shape, tint: prefs.tint, feeling: model.feeling, resting: model.phase == .asleep && model.canTalk, paused: covered || model.letter != nil).frame(width: size, height: size)
        }
        .buttonStyle(Press()).accessibilityLabel(model.phase == .speaking ? "Interrupt" : model.talking ? "Stop talking" : "Talk to Eevee")
    }

    private static let part = 80
    @State private var more = 0
    private var hidden: Int { max(0, model.moments.prefix(while: \.old).count - Self.part - more) }

    private var conversation: some View {
        ChatStream(seen: Seen(moments: model.moments, cards: model.cards, thinking: busy), mine: model.moments.last?.mine == true, jump: jump, earlier: hidden > 0 ? { more += Self.part } : nil, atEnd: $atEnd) {
            VStack(alignment: .leading, spacing: 20) {
                ForEach(model.moments.dropFirst(hidden)) { moment in
                    if moment.old { said(moment).transition(.identity) } else if moment.mine { said(moment).transition(.sent) } else { said(moment).transition(.came) }
                }
                if busy, !model.talking { Thinking().transition(.asymmetric(insertion: AnyTransition(.came).animation(ChatMotion.spring.delay(0.18)), removal: .opacity.animation(.easeOut(duration: 0.12)))) }
            }
            .padding(.horizontal, Space.page).padding(.top, 14).padding(.bottom, 10)
        }
        .scrollDismissesKeyboard(.interactively)
        .overlay(alignment: .bottom) {
            if !atEnd { RoundButton("arrow_down", "Go to the latest") { jump += 1 }.padding(.bottom, 10).transition(.scale(scale: 0.7).combined(with: .opacity)) }
        }
        .animation(.quick, value: atEnd)
        .onChange(of: model.suggested) { if let words = model.suggested { (text, writing, model.suggested) = (words, true, nil) } }
    }

    private struct Seen: Equatable { let moments: [Moment]; let cards: [String: Card]; let thinking: Bool }

    @ViewBuilder private func said(_ moment: Moment) -> some View {
        switch moment.kind {
        case .user(let words):
            VStack(alignment: .trailing, spacing: 0) {
                Text(words).lineSpacing(3).opacity(model.isLive(moment.id) ? 0.65 : 1).animation(.quick, value: model.isLive(moment.id)).padding(.horizontal, 17).padding(.vertical, 12)
                    .background(Color.soft, in: .rect(cornerRadius: 22, style: .continuous)).contentShape(.contextMenuPreview, .rect(cornerRadius: 22, style: .continuous))
                    .accessibilityLabel("You: \(words)")
                    .contextMenu { copy(words); edit(moment, words); if moment.sent == .failed { discard(moment) } }
                    .accessibilityActions { copy(words); edit(moment, words); if moment.sent == .failed { discard(moment) } }
                if moment.sent == .failed { NotSent { model.sendAgain(moment.id) }.transition(.opacity) }
            }
                .animation(.quick, value: moment.sent).padding(.leading, 52).frame(maxWidth: .infinity, alignment: .trailing)
        case .eevee(let words):
            Group { if Words.isPlain(words) { ArrivingText(text: words, old: moment.old).lineSpacing(5).accessibilityLabel("Eevee: \(words)") } else { Words(text: words).accessibilityElement(children: .contain).accessibilityLabel("Eevee") } }.font(.ui(17)).frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 12)
                .contextMenu { copy(words); ShareLink(item: words) { Label { Text("Share") } icon: { Image("open") } } }
                .accessibilityActions { copy(words) }
        case .failed(let why, let credit): FailedRow(why: why, credit: credit) { model.askAgain() }
        case .photo(let picture):
            Image(uiImage: picture).resizable().scaledToFill().frame(width: 190, height: 190).clipShape(.rect(cornerRadius: 22, style: .continuous))
                .frame(maxWidth: .infinity, alignment: .trailing).accessibilityLabel("The picture you gave Eevee")
        case .card(let id): if let card = model.cards[id] { CardView(model: model, card: card) }
        }
    }

    private func copy(_ words: String) -> some View {
        Button { UIPasteboard.general.string = words; Haptic.picked.play() } label: { Label { Text("Copy") } icon: { Image("copy") } }
    }

    private func edit(_ moment: Moment, _ words: String) -> some View {
        Button { if moment.sent == .failed { model.rewrite(moment.id) } else { text = words; writing = true } } label: { Label { Text("Edit and send again") } icon: { Image("edit") } }
    }

    private func discard(_ moment: Moment) -> some View {
        Button(role: .destructive) { model.discard(moment.id) } label: { Label { Text("Delete") } icon: { Image("delete") } }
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
    @State private var switching = false
    @State private var scanning = false
    @State private var canPaste = UIPasteboard.general.hasImages
    @State private var picked: [PhotosPickerItem] = []
    @State private var items: [Attached] = []
    @State private var before: String?
    @State private var ending = false
    let browse: () -> Void

    private var typed: Bool { !items.isEmpty || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var mayAttach: Bool { model.canTalk && items.count < Attached.most }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
        if !items.isEmpty { AttachedRow(items: $items) }
        if model.dictating { dictation.transition(.opacity) } else {
        TextField(model.inCloud && !model.alone ? "Something to look up" : "Ask anything", text: $text, axis: .vertical).lineLimit(1...6).taps(text).focused(writing).font(.ui(17))
            .padding(.horizontal, 18).padding(.top, 15).padding(.bottom, 6).frame(maxWidth: .infinity, minHeight: 46)
            .background { Color.clear.contentShape(.rect).onTapGesture { writing.wrappedValue = true } }
        HStack(spacing: 0) {
            Menu {
                Button { camera = true } label: { Label { Text("Camera") } icon: { Image("camera") } }
                Button { choosing = true } label: { Label { Text("Photos") } icon: { Image("image") } }
                if canPaste { Button(action: paste) { Label { Text("Paste picture") } icon: { Image("paste") } } }
                if VNDocumentCameraViewController.isSupported { Button { scanning = true } label: { Label { Text("Scan a document") } icon: { Image("scan") } } }
                Button { filing = true } label: { Label { Text("Files on this iPhone") } icon: { Image("document") } }
                if model.ready, model.given.contains("files") {
                    Divider()
                    Button(action: browse) { Label { Text("Your Mac’s files") } icon: { Image("desktop") } }
                }
            } label: { Icon("add", size: 24).frame(width: 48, height: 48).contentShape(.rect) }
                .disabled(!mayAttach).opacity(mayAttach ? 1 : 0.35).accessibilityLabel("Add a photo or file")
                .fileImporter(isPresented: $filing, allowedContentTypes: [.item], allowsMultipleSelection: true) { if case .success(let urls) = $0 { take(urls) } }
            if !model.inCloud || model.alone, !model.thinksWith.model.isEmpty { modelButton }
            Spacer(minLength: 0)
            HStack(spacing: -4) {
                if PhoneModel.canDictate, !(typed && model.busy) {
                    Button(action: dictate) { Icon("mic", size: 24).foregroundStyle(.secondary).frame(width: 42, height: 42).padding(5).contentShape(.circle) }
                        .buttonStyle(Press()).disabled(!model.canType).accessibilityLabel("Dictate").transition(.scale(scale: 0.6).combined(with: .opacity))
                }
                if model.busy { round("stop_filled", "Stop", 17, main: !typed) { model.interrupt() }.modifier(Settled()).transition(.scale(scale: 0.6).combined(with: .opacity)) }
                if typed { round("arrow_up", "Send", 22, main: true, action: send).transition(.scale(scale: 0.6).combined(with: .opacity)) }
            }
            .animation(.quick, value: model.busy)
        }
        }
        }
        .floating(.rect(cornerRadius: Space.field)).animation(.fluid, value: model.dictating).animation(.quick, value: typed)
        .task(id: model.sharedIn) {
            guard let given = model.sharedIn else { return }
            if model.dictating { model.cutDictation() }
            items = Array((items + given.items).prefix(Attached.most))
            text = [text, given.text].filter { !$0.isEmpty }.joined(separator: "\n")
            if given.asks { for _ in 0..<60 where !model.canTalk { try? await Task.sleep(for: .milliseconds(100)) } }
            guard !Task.isCancelled else { return }
            model.tookShared()
            if given.asks, model.canTalk { send() } else { writing.wrappedValue = true }
        }
        .onChange(of: Heard(on: model.dictating, words: model.dictated)) { _, now in
            if let before { text = Written.join(before, now.words) }
            if !now.on { before = nil }
        }.animation(.fluid, value: items)
        .photosPicker(isPresented: $choosing, selection: $picked, maxSelectionCount: Attached.most, matching: .images)
        .fullScreenCover(isPresented: $scanning) { Scan { pages, more in pages.forEach(give); if more { model.notice = "Only the first \(Attached.most) could be added." }; scanning = false }.ignoresSafeArea() }
        .onReceive(NotificationCenter.default.publisher(for: UIPasteboard.changedNotification).merge(with: NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification))) { _ in canPaste = UIPasteboard.general.hasImages }
        .fullScreenCover(isPresented: $camera) { Shot { if let picture = $0 { give(picture) }; camera = false }.ignoresSafeArea() }
        .onChange(of: picked) {
            let chosen = picked
            guard !chosen.isEmpty else { return }
            picked = []
            Task { for one in chosen { if let data = try? await one.loadTransferable(type: Data.self), let picture = UIImage(data: data) { give(picture) } else { model.notice = "That picture couldn’t be opened." } } }
        }
    }

    private struct Heard: Equatable { let on: Bool, words: String }

    private var dictation: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !text.isEmpty {
                Text(text).font(.ui(17)).lineSpacing(3).lineLimit(7).truncationMode(.head).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18).padding(.top, 15).padding(.bottom, 2).contentTransition(.opacity).accessibilityLabel("Heard so far: \(text)")
            }
            HStack(spacing: -4) {
                Button { (text, before) = (before ?? "", nil); Haptic.picked.play(); model.cutDictation() } label: { Icon("dismiss", size: 20).foregroundStyle(.secondary).frame(width: 46, height: 52).contentShape(.rect) }
                    .buttonStyle(Press()).accessibilityLabel("Cancel dictation")
                Waves { model.loudness }.frame(maxWidth: .infinity).frame(height: 26).padding(.leading, 6).padding(.trailing, 12)
                round("checkmark", "Done dictating", 20, main: false) { end(sending: false) }
                round("arrow_up", "Send", 22, main: true) { end(sending: true) }
            }
            .disabled(ending).opacity(ending ? 0.6 : 1)
        }
        .animation(.quick, value: text)
    }

    private func dictate() {
        writing.wrappedValue = false
        (before, ending) = (text, false)
        model.dictate()
    }

    private func end(sending: Bool) {
        guard !ending else { return }
        ending = true
        Task {
            let words = await model.endDictation()
            if let before { text = Written.join(before, words) }
            (before, ending) = (nil, false)
            if sending { send() }
        }
    }

    private func round(_ icon: String, _ label: String, _ size: CGFloat, main: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Icon(icon, size: size).foregroundStyle(main ? Color.onMarker : .marker).frame(width: 42, height: 42)
                .background(main ? Color.marker : .soft, in: .circle).padding(5).contentShape(.circle)
        }
        .buttonStyle(Press()).accessibilityLabel(label)
    }

    private var modelButton: some View {
        Button { writing.wrappedValue = false; switching = true } label: {
            HStack(spacing: 4) { Text(model.thinksWith.label).lineLimit(1).contentTransition(.opacity); Icon("chevron_down", size: 12) }
                .font(.ui(13, .medium)).foregroundStyle(.secondary).padding(.horizontal, 8).frame(height: 44).contentShape(.rect)
        }
        .buttonStyle(Press()).accessibilityLabel("Model, \(model.thinksWith.label)")
        .sheet(isPresented: $switching) {
            ModelBook(companies: model.shelves, now: model.thinksWith, used: model.used, offersAuto: !model.alone, pick: { model.choose($0, $1); switching = false }, makeFirst: model.alone ? nil : { model.makeDefault($0, $1); switching = false }, weigh: model.weigh)
                .padding(.top, 14).background(Color.page).presentationDetents([.fraction(0.82)]).presentationDragIndicator(.visible).task { model.lookUpModels() }
        }
    }

    private func send() {
        guard typed else { return }
        guard model.canType || model.connects else { model.notice = model.whyAway; return }
        if !items.isEmpty, !model.canTalk, !model.connects { model.notice = "Cloud agents can’t take photos or files. Your Mac has to be awake for that."; return }
        if items.isEmpty { model.type(text) } else { model.type(text, with: items) }
        (text, items) = ("", [])
    }

    private func paste() {
        let pictures = UIPasteboard.general.images ?? []
        if pictures.isEmpty { model.notice = "There’s no picture to paste." }
        pictures.prefix(Attached.most).forEach(give)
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

private struct Scan: UIViewControllerRepresentable {
    let done: ([UIImage], Bool) -> Void
    func makeCoordinator() -> Taker { Taker(done) }
    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let c = VNDocumentCameraViewController()
        c.delegate = context.coordinator
        return c
    }
    func updateUIViewController(_ c: VNDocumentCameraViewController, context: Context) {}
    final class Taker: NSObject, VNDocumentCameraViewControllerDelegate {
        let done: ([UIImage], Bool) -> Void
        init(_ done: @escaping ([UIImage], Bool) -> Void) { self.done = done }
        func documentCameraViewController(_ c: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            done((0..<min(scan.pageCount, Attached.most)).map(scan.imageOfPage), scan.pageCount > Attached.most)
        }
        func documentCameraViewControllerDidCancel(_ c: VNDocumentCameraViewController) { done([], false) }
        func documentCameraViewController(_ c: VNDocumentCameraViewController, didFailWithError error: any Error) { done([], false) }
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
        VStack(spacing: 0) {
            if !big {
                Orb(phase: model.phase, audio: model.audio, shape: prefs.shape, tint: prefs.tint, feeling: model.feeling).frame(width: 84, height: 84).accessibilityHidden(true)
                Text(model.muted ? "Muted" : model.phase.words).font(.ui(15, .medium)).foregroundStyle(.secondary).contentTransition(.opacity).padding(.top, 10)
            }
            sound.frame(width: 72, height: 28).padding(.top, big ? 0 : 10).padding(.bottom, 20)
            HStack(alignment: .top, spacing: 0) {
                button("keyboard", "Type", says: "Type instead", action: type)
                button(model.muted ? "mic_off_filled" : "mic_filled", model.muted ? "Unmute" : "Mute", size: 26, fill: model.muted ? .soft : .marker, ink: model.muted ? .marker : .onMarker, level: model.muted ? nil : { model.loudness }) { model.mute() }
                button("stop_filled", "Stop", ink: model.busy ? .marker : .ink) { model.interrupt() }
                    .disabled(!model.busy).opacity(model.busy ? 1 : 0.35)
                button("dismiss", "End", says: "End the conversation", fill: .ink, ink: .page) { model.stop() }
            }
            .frame(maxWidth: 380)
        }
        .frame(maxWidth: .infinity).animation(.quick, value: model.phase).animation(.quick, value: model.muted)
    }

    @ViewBuilder private var sound: some View {
        ZStack {
            switch model.phase {
            case .thinking, .working: Thinking().transition(.opacity)
            case .speaking: Level { model.voice }.transition(.opacity)
            default: Level { model.muted ? 0 : model.loudness }.opacity(model.muted ? 0.4 : 1).transition(.opacity)
            }
        }
    }

    private func button(_ icon: String, _ word: String, says: String? = nil, size: CGFloat = 24, fill: Color? = nil, ink: Color = .ink, level: (() -> Float)? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Swap(name: icon, size: size).foregroundStyle(ink).frame(width: 60, height: 60)
                    .background { if let fill { Circle().fill(fill) } else { Color.clear.floating(.circle) } }
                    .background { if let level { Halo(level: level) } }
                Text(word).font(.ui(13, .medium)).foregroundStyle(.secondary).lineLimit(1).contentTransition(.opacity)
            }
            .frame(maxWidth: .infinity).contentShape(.rect)
        }
        .buttonStyle(Press()).accessibilityLabel(says ?? word)
    }
}
