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

    var body: some View {
        ZStack { if empty { welcome.transition(.opacity) } else { conversation.transition(.opacity) } }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaInset(edge: .top, spacing: 0) { bar }
            .safeAreaInset(edge: .bottom, spacing: 0) { foot }
            .animation(.fluid, value: empty)
            .sheet(item: $model.letter) { letter in Page(title: "Email") { LetterPage(model: model, letter: letter) } }
            .overlay(alignment: .top) { notice }.animation(.fluid, value: model.notice)
    }

    private var bar: some View {
        HStack(spacing: 8) {
            RoundButton("panel_left", "Chats and settings", action: menu)
                .overlay(alignment: .topTrailing) { if !model.waiting.isEmpty { Circle().fill(Color.ink).frame(width: 12, height: 12).overlay { Circle().stroke(Color.page, lineWidth: 2) }.offset(x: -1, y: 1) } }
            Spacer(minLength: 0)
            if !model.ready {
                HStack(spacing: 8) {
                    if model.link == .connecting || model.link == .off { ProgressView().controlSize(.mini) } else { Circle().fill(model.alone || model.inCloud ? Color.allowed : .secondary.opacity(0.6)).frame(width: 7, height: 7) }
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

    @ViewBuilder private var notice: some View {
        if let notice = model.notice {
            Text(notice).font(.ui(15, .medium)).lineSpacing(2).padding(.horizontal, 18).padding(.vertical, 13).floating(.rect(cornerRadius: 24)).padding(.horizontal, 20).padding(.top, 58)
                .transition(.move(edge: .top).combined(with: .opacity)).onTapGesture { model.notice = nil }.accessibilityAddTraits(.isStaticText)
                .task(id: notice) {
                    AccessibilityNotification.Announcement(notice).post()
                    try? await Task.sleep(for: .seconds(5)); if !Task.isCancelled { model.notice = nil }
                }
        }
    }

    private var greeting: String {
        switch Calendar.current.component(.hour, from: .now) { case 5..<12: "Good morning"; case 12..<17: "Good afternoon"; default: "Good evening" }
    }

    private var welcome: some View {
        ScrollView {
            VStack(spacing: 0) {
                Spacer(minLength: 12)
                face(model.talking ? 208 : writing ? 104 : 164)
                Text(model.talking ? model.phase.words : greeting).font(.ui(30, .semibold)).contentTransition(.opacity).padding(.top, 22)
                Group {
                    if model.talking { Text(model.live ?? " ").foregroundStyle(.secondary) }
                    else if model.link == .refused { VStack(spacing: 16) { Text("Add it again in Eevee’s Settings on your Mac.").foregroundStyle(.secondary); Button("Scan a new code") { model.unpair() }.buttonStyle(InkButton()) } }
                    else if model.alone { Text("Your Mac is asleep, so I’m on my own here. \(model.earReady ? "Say “Eevee”, or tap me." : "Tap me to talk.")").foregroundStyle(.secondary).contentTransition(.opacity) }
                    else if model.inCloud { Text("Your Mac is asleep, but an agent in the cloud can look things up on the web. Type what you want to know.").foregroundStyle(.secondary) }
                    else if model.waitingForName { Text(model.earReady ? "Say “Eevee”, or tap me" : "Getting ready to hear its name").foregroundStyle(.secondary).contentTransition(.opacity) }
                    else if let problem = model.earProblem, prefs.wake != .off { Text("Tap me to talk. I can’t listen for my name now. \(problem)").foregroundStyle(.secondary) }
                    else if model.link == .waitingForMac { Text("Your Mac is asleep. This connects by itself when it wakes. To talk to me even then, open Eevee’s Settings there, then iPhone, and turn on Works without this Mac.").foregroundStyle(.secondary) }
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
            .padding(.horizontal, Space.page).padding(.bottom, 12).containerRelativeFrame(.vertical, alignment: .center) { h, _ in h }
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize).scrollIndicators(.hidden)
        .animation(.fluid, value: model.talking).animation(.fluid, value: writing).animation(.fluid, value: model.ready).animation(.fluid, value: model.track == nil)
        .contentShape(.rect).onTapGesture { writing = false }
    }

    private func suggestion(_ icon: String, _ words: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) { Icon(icon, size: 20).foregroundStyle(.secondary); Text(words).font(.ui(16)); Spacer(minLength: 0) }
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
        ChatStream(seen: Seen(moments: model.moments, cards: model.cards, thinking: model.phase == .thinking), mine: model.moments.last?.mine == true, jump: jump, atEnd: $atEnd) {
            VStack(alignment: .leading, spacing: 20) {
                ForEach(model.moments) { moment in
                    if moment.mine { said(moment).transition(.sent) } else { said(moment).transition(.came) }
                }
                if model.phase == .thinking { Thinking().transition(.asymmetric(insertion: AnyTransition(.came).animation(ChatMotion.spring.delay(0.18)), removal: .opacity.animation(.easeOut(duration: 0.12)))) }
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
                .background(Color.panel, in: .rect(cornerRadius: 22, style: .continuous)).contentShape(.contextMenuPreview, .rect(cornerRadius: 22, style: .continuous))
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

    private var foot: some View {
        ZStack(alignment: .bottom) {
            if model.talking { VoiceBar(model: model, big: empty) { model.stop(); writing = true }.transition(.scale(scale: 0.96).combined(with: .opacity)) }
            else { Composer(model: model, text: $text, writing: $writing).transition(.scale(scale: 0.96).combined(with: .opacity)) }
        }
        .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 8).background { fade(.bottom) }.animation(.fluid, value: model.talking)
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
            HStack(spacing: 6) { ForEach(0..<3) { i in Circle().fill(Color.ink).frame(width: 7, height: 7).opacity(still ? 0.5 : 0.25 + 0.55 * max(0, sin(t * 5 - Double(i) * 0.7))) } }
        }
        .frame(height: 20).accessibilityLabel("Eevee is thinking")
    }
}

private struct Composer: View {
    let model: PhoneModel
    @Binding var text: String
    var writing: FocusState<Bool>.Binding
    @State private var choosing = false
    @State private var camera = false
    @State private var filing = false
    @State private var picked: PhotosPickerItem?

    private var typed: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var works: Bool { typed ? model.canType : model.canTalk || !model.inCloud }

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            Menu {
                Button { camera = true } label: { Label { Text("Take a photo") } icon: { Image("camera") } }
                Button { choosing = true } label: { Label { Text("Choose a photo") } icon: { Image("image") } }
                Button { filing = true } label: { Label { Text("Send a file to your Mac") } icon: { Image("document") } }
            } label: { Icon("add", size: 23).frame(width: 46, height: 52).contentShape(.rect) }
                .disabled(!model.ready).opacity(model.ready ? 1 : 0.35).accessibilityLabel("Add a photo or file")
                .fileImporter(isPresented: $filing, allowedContentTypes: [.item], allowsMultipleSelection: true) { if case .success(let urls) = $0 { model.hand(urls) } }
            TextField(model.inCloud && !model.alone ? "Ask a cloud agent" : "Ask anything", text: $text, axis: .vertical).lineLimit(1...6).focused(writing).font(.ui(17))
                .padding(.vertical, 15).frame(minHeight: 52)
            Button { typed ? send() : model.talk() } label: {
                ZStack {
                    Shading(round: true, width: 6, seed: 6)
                    Icon(typed ? "arrow_up" : "mic_filled", size: 21).foregroundStyle(Color.onMarker).id(typed).transition(.scale(scale: 0.5).combined(with: .opacity))
                }
                .frame(width: 42, height: 42).padding(5).contentShape(.circle)
            }
            .buttonStyle(Press()).disabled(!works).opacity(works ? 1 : 0.35).accessibilityLabel(typed ? "Send" : "Talk to Eevee")
        }
        .floating(.rect(cornerRadius: Space.field)).animation(.quick, value: typed)
        .photosPicker(isPresented: $choosing, selection: $picked, matching: .images)
        .fullScreenCover(isPresented: $camera) { Shot { if let picture = $0 { give(picture) }; camera = false }.ignoresSafeArea() }
        .onChange(of: picked) {
            guard let item = picked else { return }
            picked = nil
            Task { if let data = try? await item.loadTransferable(type: Data.self), let picture = UIImage(data: data) { give(picture) } else { model.notice = "That picture couldn’t be opened." } }
        }
    }

    private func send() { guard typed, model.canType else { return }; model.type(text); text = "" }
    private func give(_ picture: UIImage) { model.give(picture); writing.wrappedValue = true }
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
            HStack(spacing: 14) {
                button(model.muted ? "mic_off" : "mic", model.muted ? "Unmute" : "Mute", on: model.muted) { model.mute() }
                Button { model.stop() } label: {
                    HStack(spacing: 10) { Icon("stop_filled", size: 19); Text("End").font(.ui(17, .semibold)) }
                        .foregroundStyle(Color.onMarker).frame(maxWidth: .infinity, minHeight: 58).background { Shading(width: 8, seed: 5) }.contentShape(.rect)
                }
                .buttonStyle(Press()).accessibilityLabel("End the conversation")
                button("keyboard", "Type instead", on: false, action: type)
            }
        }
    }

    private func button(_ icon: String, _ label: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Icon(icon, size: 24).foregroundStyle(on ? Color.onMarker : .ink).frame(width: 58, height: 58)
                .background { if on { Circle().fill(Color.ink) } }.floating(.circle).contentShape(.circle)
        }
        .buttonStyle(Press()).accessibilityLabel(label)
    }
}
