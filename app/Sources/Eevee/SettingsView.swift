import AVFoundation
import EventKit
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

struct Group_<Content: View>: View {
    var title = ""
    var aside = ""
    var note = ""
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if !title.isEmpty {
                HStack {
                    Text(title).font(.ui(14, .semibold))
                    Spacer(minLength: 8)
                    Text(aside).font(.ui(13).monospacedDigit()).foregroundStyle(.secondary).contentTransition(.numericText())
                }
                .padding(.horizontal, 15)
            }
            VStack(alignment: .leading, spacing: 0) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.panel.opacity(0.8), in: .rect(cornerRadius: 16, style: .continuous))
                .clipShape(.rect(cornerRadius: 16, style: .continuous))
            if !note.isEmpty {
                Text(note).font(.ui(13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 15)
            }
        }
    }
}

struct Setting<Control: View>: View {
    let title: String
    var detail = ""
    var icon = ""
    var logo = ""
    var lit = false
    @ViewBuilder let control: Control
    @Environment(\.tight) private var tight

    var body: some View {
        HStack(alignment: detail.count > 110 ? .top : .center, spacing: 14) {
            if !logo.isEmpty { KeyTile(logo: logo) } else if !icon.isEmpty {
                Icon(icon, size: 20).foregroundStyle(.secondary).frame(width: 20)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if !detail.isEmpty { Text(detail).font(.ui(13)).foregroundStyle(.secondary).lineSpacing(1.5).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: tight ? 6 : 16)
            control.fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, 15).padding(.vertical, 11).frame(minHeight: 56)
    }
}

private struct Disconnect: View {
    let name: String, meaning: String
    let action: () -> Void
    @State private var asking = false

    init(_ name: String, _ meaning: String, action: @escaping () -> Void) { (self.name, self.meaning, self.action) = (name, meaning, action) }

    var body: some View {
        Button("Disconnect") { asking = true }.buttonStyle(QuietButton()).accessibilityLabel("Disconnect \(name)")
            .confirmationDialog("Disconnect \(name)?", isPresented: $asking) { Button("Disconnect", role: .destructive, action: action) } message: { Text(meaning) }
    }
}

struct Rule: View {
    var inset: CGFloat = 15
    var body: some View { Color.hairline.frame(height: 1).padding(.leading, inset).padding(.trailing, 15) }
}

private struct ComputersForm: View {
    let model: EeveeModel
    @State private var name = ""
    @State private var address = ""
    @State private var wrong = false

    var body: some View {
        ForEach(model.computers) { c in
            Setting(title: c.name, detail: c.address) {
                Button("Remove") { model.removeComputer(c) }.buttonStyle(QuietButton()).accessibilityLabel("Remove \(c.name)")
            }
            Rule()
        }
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .bottom, spacing: 10) {
                field("Name", $name, "Home server")
                field("SSH address", $address, "user@host")
                Button("Add") {
                    wrong = !model.addComputer(name: name, address: address)
                    if !wrong { (name, address) = ("", "") }
                }
                .buttonStyle(QuietButton()).disabled(name.isEmpty || address.isEmpty)
            }
            if wrong { Text("Use a new name, and an address like user@host or user@host:22.").font(.ui(13)).foregroundStyle(.red) }
        }
        .padding(16)
    }

    private func field(_ label: String, _ text: Binding<String>, _ example: String) -> some View {
        InputBox(label: label, prompt: example, text: text)
    }
}

private struct WordsForm: View {
    let model: EeveeModel
    @State private var meant = ""
    @State private var heard = ""

    var body: some View {
        ForEach(model.vocabulary) { word in
            Setting(title: word.meant, detail: word.heard.isEmpty ? "" : "Was heard as “\(word.heard)”") {
                IconButton("delete", "Forget \(word.meant)", size: 16) { model.forgetWord(word) }
            }
            Rule()
        }
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .bottom, spacing: 10) {
                field("Right spelling", $meant, "Nachos")
                field("Heard as, if you know", $heard, "matches")
                Button("Add", action: add).buttonStyle(QuietButton()).disabled(meant.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(16)
    }

    private func add() {
        model.learnWord(meant, heard: heard)
        (meant, heard) = ("", "")
    }

    private func field(_ label: String, _ text: Binding<String>, _ example: String) -> some View {
        InputBox(label: label, prompt: example, text: text, onSubmit: add)
    }
}

enum SettingsPart: String, CaseIterable {
    case general = "General", look = "Appearance", voice = "Voice", memory = "Memory", keys = "Keys", accounts = "Accounts", tools = "Tools", skills = "Skills", spending = "Spending", phone = "iPhone", mac = "This Mac",
         shortcuts = "Shortcuts", privacy = "Privacy", about = "About"

    static let groups: [[SettingsPart]] = [[.general, .look, .voice, .shortcuts], [.keys, .memory, .skills], [.accounts, .tools, .phone, .mac], [.spending, .privacy, .about]]

    var name: String { [.keys: "Models and keys", .tools: "Connectors", .spending: "Usage", .phone: "Phone"][self] ?? rawValue }

    var icon: String {
        switch self {
        case .general: "settings"
        case .look: "paint_brush"
        case .voice: "device_eq"
        case .memory: "brain"
        case .keys: "key"
        case .accounts: "account"
        case .tools: "plug_connected"
        case .skills: "skill"
        case .spending: "usage"
        case .phone: "phone"
        case .mac: "desktop"
        case .shortcuts: "keyboard"
        case .privacy: "shield"
        case .about: "info"
        }
    }
}

struct SettingsView: View {
    @Bindable var model: EeveeModel
    @State private var room = Room(width: 900)
    @Namespace private var slide

    private var narrow: Bool { room.narrow }

    private struct Room: Equatable {
        let tight, narrow, large: Bool
        init(width: CGFloat) { (tight, narrow, large) = (width < 520, width < 720, width > 1300) }
    }

    var body: some View {
        VStack(spacing: 0) {
            Header(title: "Settings")
            if narrow {
                ScrollViewReader { strip in
                    ScrollView(.horizontal) { HStack(spacing: 2) { parts }.background { mark }.padding(.horizontal, 20) }
                        .scrollIndicators(.never).padding(.bottom, 6)
                        .onAppear { strip.scrollTo(model.settingsPart, anchor: .center) }
                        .onChange(of: model.settingsPart) { withAnimation(.fluid) { strip.scrollTo(model.settingsPart, anchor: .center) } }
                }
                page
            } else {
                HStack(alignment: .top, spacing: 0) {
                    VStack(spacing: 1) { parts }.background { mark }.frame(width: room.large ? 210 : 172).padding(.top, 14).padding(.leading, 14)
                    page
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onGeometryChange(for: Room.self) { Room(width: $0.size.width) } action: { room = $0 }
        .animation(.fluid, value: model.settingsPart).animation(.fluid, value: narrow).steadyWhileDragging()
    }

    private var parts: some View {
        ForEach(SettingsPart.groups.joined().map(\.self), id: \.self) { part in
            let here = model.settingsPart == part
            Button { model.settingsPart = part } label: {
                HStack(spacing: 10) {
                    Icon(part.icon, size: 18).foregroundStyle(here ? Color.marker : .primary)
                    Text(part.name).fontWeight(here ? .medium : .regular).lineLimit(1)
                    if !narrow { Spacer(minLength: 0) }
                }
                .foregroundStyle(.primary.opacity(here ? 1 : 0.72)).padding(.horizontal, 10).frame(height: 34).contentShape(.rect)
            }
            .buttonStyle(Press()).accessibilityAddTraits(here ? .isSelected : [])
            .matchedGeometryEffect(id: part, in: slide)
            .padding(.bottom, !narrow && part != .about && SettingsPart.groups.contains { $0.last == part } ? 14 : 0)
        }
    }

    private var mark: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.soft)
            .matchedGeometryEffect(id: model.settingsPart, in: slide, isSource: false)
    }

    private var page: some View {
        ZStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    Text(model.settingsPart.name).font(.ui(24, .semibold)).tracking(-0.4).accessibilityAddTraits(.isHeader)
                    switch model.settingsPart {
                    case .general: GeneralPart(model: model)
                    case .look: LookPart(model: model)
                    case .voice: VoicePart(model: model)
                    case .memory: MemoryView(model: model)
                    case .keys: KeysPart(model: model) { title, note, content in Group_(title: title, note: note) { content } }
                    case .accounts: AccountsPart(model: model)
                    case .spending: SpendingPage(model: model) { title, note, content in Group_(title: title, note: note) { content } }
                    case .phone: PhonePage(model: model) { title, note, content in Group_(title: title, note: note) { content } } line: { icon, title, detail, lit, control in Setting(title: title, detail: detail, icon: icon, lit: lit) { control } }
                    case .mac: MacPart(model: model)
                    case .tools: ToolsPart(model: model)
                    case .skills: SkillsPart(model: model)
                    case .shortcuts: ShortcutsPart()
                    case .privacy: PrivacyPart(model: model)
                    case .about: AboutPart(model: model)
                    }
                }
                .frame(maxWidth: room.large ? 720 : 600, alignment: .leading)
                .padding(.horizontal, narrow ? 24 : 32).padding(.top, 14).padding(.bottom, 40)
                .padding(.trailing, room.large ? 224 : 0)
                .frame(maxWidth: .infinity)
            }
            .id(model.settingsPart).transition(.fluid)
            .environment(\.tight, room.tight)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct GeneralPart: View {
    @Bindable var model: EeveeModel
    @State private var atLogin = SMAppService.mainApp.status == .enabled
    @Namespace private var slide

    var body: some View {
        Group_ {
            Setting(title: "Your name") {
                InputBox(label: "Your name", prompt: "No name", text: $model.name, showsLabel: false).frame(width: 200)
            }
        }
        Group_(title: "Talking") {
            Setting(title: "Wake when I say “Eevee”") {
                Toggle("Wake when I say Eevee", isOn: $model.wakeEnabled).labelsHidden().toggleStyle(InkToggle())
            }
            Rule()
            Setting(title: "Leave the microphone to other apps", detail: model.micWith.map { "\($0) is using it now." } ?? "") {
                Toggle("Leave the microphone to other apps", isOn: $model.sharesMic).labelsHidden().toggleStyle(InkToggle())
            }
            Rule()
            Setting(title: "Captions") {
                Toggle("Captions", isOn: $model.captions).labelsHidden().toggleStyle(InkToggle())
            }
        }
        Group_(title: "On this Mac") {
            Setting(title: "Open at login") {
                Toggle("Open at login", isOn: $atLogin).labelsHidden().toggleStyle(InkToggle())
            }
            .onChange(of: atLogin) {
                guard atLogin != (SMAppService.mainApp.status == .enabled) else { return }
                do { try atLogin ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister() } catch {
                    atLogin = SMAppService.mainApp.status == .enabled
                    model.report("macOS didn’t allow that. Try System Settings, General, Login Items.")
                }
            }
            Rule()
            Setting(title: "Show in the Dock", detail: model.inMenuBar ? "" : "Stays on while the menu bar icon is hidden.") {
                Toggle("Show in the Dock", isOn: $model.inDock).labelsHidden().toggleStyle(InkToggle()).disabled(!model.inMenuBar)
            }
            Rule()
            Setting(title: "Show in the menu bar", detail: model.inDock ? "" : "Stays on while the Dock icon is hidden.") {
                Toggle("Show in the menu bar", isOn: $model.inMenuBar).labelsHidden().toggleStyle(InkToggle()).disabled(!model.inDock)
            }
        }
        Group_(title: "Position") {
            if model.notch != nil {
                HStack(spacing: 12) {
                    home("In the notch", true)
                    home("Floating", false)
                }
                .padding(14)
                .accessibilityElement(children: .contain).accessibilityLabel("Position")
                Rule()
                if model.inNotch {
                    Setting(title: "Open when I point at it") {
                        Toggle("Open when I point at it", isOn: $model.notchHover).labelsHidden().toggleStyle(InkToggle())
                    }
                    Rule()
                    Setting(title: "Show music") {
                        Toggle("Show music in the notch", isOn: $model.notchMusic).labelsHidden().toggleStyle(InkToggle())
                    }
                    Rule()
                }
            }
            Setting(title: model.notch != nil && model.inNotch ? "Place on other displays" : "Place on screen", detail: model.orbMoved ? "" : "Drag Eevee to move it.") {
                if model.orbMoved { Button("Reset") { model.overlay?.resetSpot() }.buttonStyle(QuietButton()) }
            }
        }
        .animation(.fluid, value: model.inNotch)
    }

    private func home(_ name: String, _ notch: Bool) -> some View {
        let here = model.inNotch == notch
        return Button { model.inNotch = notch } label: {
            VStack(spacing: 9) {
                ZStack(alignment: .top) {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.primary.opacity(0.1))
                    Rectangle().fill(.primary.opacity(0.07)).frame(height: 13)
                    RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.primary.opacity(0.1)).padding(.horizontal, 44).padding(.top, 40).padding(.bottom, -8)
                    if notch {
                        NotchShape(flare: 3, round: 8).fill(.black).frame(width: 112, height: 26)
                        HStack { little(13); Spacer(); HStack(spacing: 2) { ForEach([5, 9, 7, 4], id: \.self) { Capsule().fill(.white.opacity(0.85)).frame(width: 2, height: $0) } } }
                            .padding(.horizontal, 12).frame(width: 112, height: 19)
                    } else {
                        VStack(alignment: .trailing, spacing: 4) {
                            little(20)
                            Capsule().fill(.black).frame(width: 46, height: 11)
                        }
                        .frame(maxWidth: .infinity, alignment: .trailing).padding(.top, 18).padding(.trailing, 10)
                    }
                }
                .frame(height: 92).clipShape(.rect(cornerRadius: 10, style: .continuous))
                .padding(4)
                .background { if here { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.marker, lineWidth: 2).matchedGeometryEffect(id: "home", in: slide) } }
                Text(name).font(.ui(13, here ? .semibold : .regular)).foregroundStyle(.primary.opacity(here ? 1 : 0.65))
            }
            .frame(maxWidth: .infinity).contentShape(.rect)
        }
        .buttonStyle(Press()).accessibilityLabel(name).accessibilityAddTraits(here ? .isSelected : [])
    }

    private func little(_ size: CGFloat) -> some View {
        Orb(phase: .listening, audio: model.audio, shape: model.bodyShape, tint: model.bodyColor, resting: true, saving: true).frame(width: size, height: size)
    }
}

private struct LookPart: View {
    @Bindable var model: EeveeModel
    @State private var act = Phase.listening
    @Namespace private var slide
    @Environment(\.tight) private var tight

    private static let acts: [(Phase, String)] = [(.listening, "Listening"), (.thinking, "Thinking"), (.working, "Working"), (.speaking, "Speaking"), (.asleep, "Asleep")]

    var body: some View {
        Group_ {
            VStack(spacing: 18) {
                Orb(phase: act, audio: model.audio, shape: model.bodyShape, tint: model.bodyColor, sample: true).frame(width: 148, height: 148)
                Segments("What Eevee is doing", act, Self.acts) { act = $0 }
            }
            .frame(maxWidth: .infinity).padding(.top, 26).padding(.bottom, 18)
            .animation(.fluid, value: act)
        }
        Group_ {
            Setting(title: "Text in the chat") {
                Choice("Text in the chat", Bindable(Reading.shared).step, zip(0..., ["Small", "Usual", "Large", "Larger", "Very large", "Largest"]).map { ($0, $1) })
            }
            Rule()
            Setting(title: "Theme") { Segments("Theme", model.theme, EeveeModel.Theme.allCases.map { ($0, $0.name) }) { model.theme = $0 } }
        }
        Group_(title: "Character") {
            Setting(title: "Shape") {
                HStack(spacing: 4) {
                    ForEach(BodyShape.allCases, id: \.self) { shape in
                        choice(shape.name, model.bodyShape == shape, "shape", shape) { model.bodyShape = shape } content: {
                            Orb(phase: .listening, audio: model.audio, shape: shape, tint: model.bodyColor, resting: true, saving: true).frame(width: 34, height: 34)
                        }
                    }
                }
            }
            Rule()
            Setting(title: "Colour") {
                HStack(spacing: tight ? 0 : 4) {
                    ForEach(BodyColor.allCases, id: \.self) { tint in
                        choice(tint.name, model.bodyColor == tint, "colour", tint) { model.bodyColor = tint } content: {
                            Circle().fill(tint.color).strokeBorder(Color.ink.opacity(0.35)).frame(width: 24, height: 24).frame(width: tight ? 28 : 34, height: 34)
                        }
                    }
                }
            }
        }
        .animation(.fluid, value: model.bodyShape).animation(.fluid, value: model.bodyColor)
    }

    private func choice(_ name: String, _ here: Bool, _ row: String, _ id: some Hashable, _ pick: @escaping () -> Void, @ViewBuilder content: () -> some View) -> some View {
        Button(action: pick) {
            content().padding(4)
                .background { if here { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.marker, lineWidth: 1.5).matchedGeometryEffect(id: row, in: slide) } }
                .contentShape(.rect)
        }
        .buttonStyle(Press()).accessibilityLabel(name).accessibilityAddTraits(here ? .isSelected : []).help(name)
    }
}

private struct VoicePart: View {
    @Bindable var model: EeveeModel

    @State private var mine: [Voices]?
    @State private var failed = false
    private var voices: [Voices] { switch model.ring.speech { case .elevenlabs: mine ?? []; case .mac: NearVoice.voices(for: model.english); default: Voices.deepgram } }

    var body: some View {
        Group_ {
            Setting(title: "Your accent") {
                Choice("Your accent", $model.english, [("en-IN", "Indian"), ("en-US", "American"), ("en-GB", "British"), ("en-AU", "Australian")])
            }
        }
        Group_(title: "Writing what you say") {
            Setting(title: "Tidy it with \(model.ring.mind.name)", detail: model.dictating.tidies ? "Your words are sent there, and appear about a second later." : "") {
                Toggle("Tidy it with \(model.ring.mind.name)", isOn: Bindable(model.dictating).tidies).labelsHidden().toggleStyle(InkToggle())
            }
        }
        Group_(title: "Answers") {
            Setting(title: "Answer out loud", detail: "To its name, and when something is done.") {
                Toggle("Answer out loud", isOn: $model.answersAloud).labelsHidden().toggleStyle(InkToggle())
            }
            if model.answersAloud {
                Rule()
                Setting(title: "Call me", detail: "As in “Yeah, boss?”") {
                    InputBox(label: "Call me", prompt: "Nothing", text: $model.callsYou, showsLabel: false).frame(width: 150)
                }
            }
        }
        .animation(.fluid, value: model.answersAloud)
        Group_(title: "Eevee’s voice", note: model.ring.speech == .elevenlabs ? "From your ElevenLabs account." : model.ring.speech == .mac ? "Better ones are free to download in System Settings, under Accessibility, Spoken Content." : "") {
            if model.ring.speech == .elevenlabs, mine == nil {
                HStack { if failed { Text("Your voices couldn’t be read. The key has to allow reading Voices.").foregroundStyle(.secondary) } else { ProgressView().controlSize(.small) } }.frame(maxWidth: .infinity).padding(20)
            }
            ForEach(voices) { voice in
                let here = model.voiceHere == voice.id
                if voice.id != voices[0].id { Rule(inset: 58) }
                HStack(spacing: 0) {
                    Button { model.hearVoice(voice.id) } label: {
                        Icon("play_filled", size: 14).frame(width: 32, height: 32).background(.primary.opacity(0.09), in: .circle).contentShape(.circle)
                    }
                    .buttonStyle(Press()).accessibilityLabel("Hear \(voice.name)").help("Hear \(voice.name)").padding(.leading, 13).padding(.trailing, 13)
                    Button { model.voiceHere = voice.id } label: {
                        HStack(spacing: 0) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(voice.name).fontWeight(here ? .medium : .regular)
                                if !voice.about.isEmpty { Text(voice.about).font(.ui(13)).foregroundStyle(.secondary).lineLimit(1) }
                            }
                            Spacer()
                            if here { Icon("checkmark", size: 18).transition(.fluid(from: 0.5)) }
                        }
                        .padding(.trailing, 16).frame(height: 52).contentShape(.rect)
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(here ? .isSelected : [])
                }
            }
        }
        .task(id: model.ring.speech) {
            guard model.ring.speech == .elevenlabs else { return }
            do { mine = try await Voices.elevenLabs(Keychain.read(.elevenlabs)); failed = false } catch { failed = true }
        }
        .animation(.quick, value: model.voiceHere)
        Group_(title: "Names and words", note: "Sent to \(model.ring.speech.name) and \(model.ring.mind.name) while you talk.") {
            Setting(title: "Expect names I use", detail: "People you message, music you play, and your folders.") {
                Toggle("Expect names I use", isOn: $model.expectsNames).labelsHidden().toggleStyle(InkToggle())
            }
            Rule()
            WordsForm(model: model)
        }
        .animation(.fluid, value: model.vocabulary)
    }
}

private struct AccountsPart: View {
    @Bindable var model: EeveeModel

    var body: some View {
        Group_ {
            GoogleRow(model: model)
            Rule(inset: 49)
            if model.google.access == nil { Setting(title: "Gmail", detail: model.mailAddress, logo: "gmail") {
                if model.mailAddress.isEmpty { Button("Connect") { model.place = .mail }.buttonStyle(QuietButton()) }
                else { OnBadge(text: "Connected"); Disconnect("Gmail", "Eevee forgets the password it uses. To connect again, you’d paste it again.") { model.disconnectMail() } }
            }
            Rule(inset: 49) }
            Setting(title: "Spotify", logo: "spotify") {
                if model.spotifyConnected { OnBadge(text: "Connected"); Disconnect("Spotify", "Eevee can’t search or queue music until you connect again.") { model.disconnectSpotify() } }
                else { Button("Connect") { model.connectSpotify() }.buttonStyle(QuietButton()) }
            }
            Rule(inset: 49)
            WhatsAppRow(model: model)
            Rule(inset: 49)
            InstagramRow(model: model)
            Rule(inset: 49)
            TextsRow(model: model)
        }
        .animation(.fluid, value: model.spotifyConnected).animation(.fluid, value: model.mailAddress)
        Group_(title: "New messages", note: model.news == .off ? "" : "Codes are never read out. What’s read aloud goes to \(model.ring.speech.name).") {
            Setting(title: "Tell me when one arrives", detail: model.whatsapp.connected || model.whatsapp.linked || model.instagram.connected || model.readsTexts ? "" : "Connect WhatsApp, Instagram or Messages first.") {
                Choice("Tell me when one arrives", $model.news, EeveeModel.News.allCases.map { ($0, $0.name) })
            }
            if model.news != .off {
                Rule()
                Setting(title: "Include groups", detail: "Not muted or archived ones.") {
                    Toggle("Include groups", isOn: $model.newsGroups).labelsHidden().toggleStyle(InkToggle())
                }
                Rule()
                Setting(title: "Ask how to answer", detail: "Nice, like me, or blunt.") {
                    Toggle("Ask how to answer", isOn: $model.newsAsks).labelsHidden().toggleStyle(InkToggle())
                }
                if model.instagram.connected {
                    Rule()
                    Setting(title: "Check Instagram too", detail: "Every 15 to 20 minutes. Riskier for your account.") {
                        Toggle("Check Instagram too", isOn: $model.newsInstagram).labelsHidden().toggleStyle(InkToggle())
                    }
                }
            }
        }
        .animation(.fluid, value: model.news)
        Group_(title: "How replies sound", note: "To steer it, add a file called “How I text.md” in Memory.") {
            Setting(title: "Explicit replies", detail: "Adds a mood that swears.") {
                Toggle("Explicit replies", isOn: $model.explicit).labelsHidden().toggleStyle(InkToggle())
            }
        }
    }
}

private struct Unofficial: View {
    let text: String, action: String
    let go: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(text).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            Button(action, action: go).buttonStyle(InkButton())
        }
        .padding(.leading, 49).padding(.trailing, 16).padding(.bottom, 18).transition(.fluid(from: 0.96, anchor: .top))
    }
}

struct GoogleRow: View {
    let model: EeveeModel
    @State private var open = UserDefaults.demo && ProcessInfo.processInfo.environment["EEVEE_DEMO_GOOGLE"] != nil
    @State private var client = ""
    @State private var secret = ""
    @State private var choosing = false
    @State private var over = false

    private var it: GoogleLink { model.google }
    private var busy: String? { if case .busy(let what) = it.state { what } else { nil } }
    private var failed: String? { if case .failed(let why) = it.state { why } else { nil } }
    private var whole: Bool { GoogleAccess.mistake(client: client, secret: secret) == nil }
    private var hasRelay: Bool { UserDefaults.demo || it.hasRelay }
    private var step: Int { !hasRelay || it.state == .old ? 1 : 2 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Setting(title: "Google", detail: it.access.map { $0.address.isEmpty ? "Gmail and calendar" : $0.address } ?? "Gmail and calendar", logo: "google") {
                if it.access != nil { OnBadge(text: "Connected"); Disconnect("Google", "Eevee can’t see your mail and calendar through Google until you sign in again. Nothing in them is deleted.") { it.disconnect() } }
                else { Button(open ? "Close" : "Connect") { open.toggle(); if open { it.look() } else { it.cancel() } }.buttonStyle(QuietButton()) }
            }
            if open, it.access == nil { form }
            if it.access != nil, it.outdated {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Update your relay").fontWeight(.medium)
                        Text("The newest one can also change events and copy people into emails. Your phone and Google stay connected.").font(.ui(13)).foregroundStyle(.secondary).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                    }
                    RelayRenewal(model: model)
                }
                .padding(.leading, 49).padding(.trailing, 16).padding(.top, 4).padding(.bottom, 20).transition(.fluid(from: 0.97, anchor: .top))
            }
        }
        .animation(.fluid, value: open).animation(.fluid, value: it.state).animation(.fluid, value: it.access).animation(.fluid, value: whole)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.json]) { if case .success(let url) = $0 { read(url) } }
        .onChange(of: model.ring.relay) { if it.state == .old || it.outdated, model.ring.relay == .ready { it.updated() } }
        .animation(.fluid, value: it.outdated)
        .onAppear {
            if open, !UserDefaults.demo { it.look() }
            it.check()
            guard UserDefaults.demo, let show = ProcessInfo.processInfo.environment["EEVEE_DEMO_GOOGLE"] else { return }
            if show == "old" { it.pretend(.old) }
            if show == "full" || show == "wrong" { (client, secret) = (show == "full" ? "123456789012-abc123def456.apps.googleusercontent.com" : "GOCSPX-made-up-made-up-made-up", "GOCSPX-made-up-made-up-made-up") }
            if show == "busy" { (client, secret) = ("123456789012-abc123def456.apps.googleusercontent.com", "GOCSPX-made-up-made-up-made-up"); it.pretend(.busy("Waiting for your browser")) }
        }
    }

    @ViewBuilder private var form: some View {
        VStack(alignment: .leading, spacing: 18) {
            if it.state == .looking { HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Looking at your relay").foregroundStyle(.secondary) } }
            else if step == 1 { relay } else { sign }
        }
        .padding(.leading, 49).padding(.trailing, 16).padding(.top, 4).padding(.bottom, 20).transition(.fluid(from: 0.97, anchor: .top))
    }

    @ViewBuilder private var relay: some View {
        if !hasRelay {
            Text("The sign-in is kept on your own Cloudflare account, so connect that first.").foregroundStyle(.secondary).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            Button("Connect Cloudflare") { if model.introducing { model.setupStep = .cloud } else { model.settingsPart = .keys } }.buttonStyle(InkButton())
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Text("First, update your relay").fontWeight(.medium)
                Text("The one on your Cloudflare is from before Eevee knew Google. Your phone stays paired.").font(.ui(13)).foregroundStyle(.secondary).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            }
            RelayRenewal(model: model)
        }
    }

    @ViewBuilder private var sign: some View {
        part(1, "Make your connection", "Google’s page opens. Choose Desktop app and create it. Only your account can use it.") { link("Open Google’s page", GoogleAccess.making) }
        part(2, "Turn on Gmail and Calendar", "At the top of that page, pick the project you just made. Then choose Next and Enable.") { link("Turn them on", GoogleAccess.turningOn) }
        part(3, "Bring the two codes here", "Paste them, or choose the file Google gave you. Either box takes both.") {
            VStack(alignment: .leading, spacing: 12) {
                InputBox(label: "Client ID", prompt: "…apps.googleusercontent.com", text: $client, code: true, problem: GoogleAccess.wrong(client: client), good: !client.isEmpty && GoogleAccess.wrong(client: client) == nil, onPaste: take, onSubmit: go)
                InputBox(label: "Client secret", prompt: "GOCSPX-…", text: $secret, secret: true, problem: GoogleAccess.wrong(secret: secret), good: !secret.isEmpty && GoogleAccess.wrong(secret: secret) == nil, onPaste: take, onSubmit: go)
                Button { choosing = true } label: { HStack(spacing: 6) { Icon("document", size: 14); Text("Choose the file") } }.buttonStyle(QuietButton())
            }
            .frame(maxWidth: 440, alignment: .leading)
            .padding(over ? 10 : 0).background(Color.marker.opacity(over ? 0.12 : 0), in: .rect(cornerRadius: 12, style: .continuous))
            .dropDestination(for: URL.self) { urls, _ in urls.first.map(read) ?? false } isTargeted: { over = $0 }
            .disabled(busy != nil).opacity(busy != nil ? 0.5 : 1)
        }
        part(4, "Sign in", "Your browser opens. Tick every box Google shows.") {
            VStack(alignment: .leading, spacing: 10) {
                if let busy {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text(busy).foregroundStyle(.secondary)
                        if it.page != nil { Button("Open it again") { it.openAgain() }.buttonStyle(QuietButton()) }
                        Button("Cancel") { it.cancel() }.buttonStyle(QuietButton())
                    }
                } else {
                    HStack(spacing: 8) {
                        if it.canGoOn { Button("Try again") { it.goOn() }.buttonStyle(InkButton()); Button("Sign in again", action: go).buttonStyle(QuietButton()).disabled(!whole) }
                        else { Button("Sign in with Google", action: go).buttonStyle(InkButton()).disabled(!whole) }
                    }
                }
                if let failed { Text(failed).foregroundStyle(.red).lineSpacing(2).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) }
                Text("It’s locked before it goes to your Cloudflare. Only this Mac, and phones you allow, hold the key.").font(.ui(13)).foregroundStyle(.secondary).lineSpacing(1.5).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func go() { if whole, busy == nil { it.connect(client: client, secret: secret) } }

    private func take(_ text: String) -> Bool {
        let found = GoogleAccess.codes(in: text)
        guard found.client != nil || found.secret != nil else { return false }
        if let new = found.client { client = new }
        if let new = found.secret { secret = new }
        return true
    }

    @discardableResult private func read(_ url: URL) -> Bool {
        let may = url.startAccessingSecurityScopedResource()
        defer { if may { url.stopAccessingSecurityScopedResource() } }
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 100_000, let text = try? String(contentsOf: url, encoding: .utf8) else { return false }
        return take(text)
    }

    private func part(_ n: Int, _ title: String, _ about: String, @ViewBuilder _ more: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(n)").font(.ui(13, .semibold)).monospacedDigit().frame(width: 24, height: 24).background(.primary.opacity(0.09), in: .circle)
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).fontWeight(.medium)
                    Text(about).font(.ui(13)).foregroundStyle(.secondary).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 2)
                more()
            }
        }
    }

    private func link(_ name: String, _ url: URL) -> some View {
        Button { NSWorkspace.shared.open(url) } label: { HStack(spacing: 5) { Text(name); Icon("arrow_up_right", size: 14) } }.buttonStyle(QuietButton())
    }
}

private struct TextsRow: View {
    @Bindable var model: EeveeModel
    @State private var asking = false

    var body: some View {
        Setting(title: "Messages", detail: model.readsTexts ? model.textsProblem : "Texts and iMessage.", icon: "chat") {
            if model.readsTexts, !model.textsProblem.isEmpty {
                Button("Open System Settings") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!) }.buttonStyle(QuietButton())
            }
            Toggle("Messages", isOn: .init(get: { model.readsTexts }, set: { if $0 { asking = true } else { model.readsTexts = false } })).labelsHidden().toggleStyle(InkToggle())
        }
        .confirmationDialog("Let Eevee read your texts?", isPresented: $asking) {
            Button("Turn on") { model.readsTexts = true }
        } message: { Text("macOS only allows this with Full Disk Access, which opens every file on this Mac to Eevee, not only Messages. Texts you ask about go to \(model.ring.mind.name). Codes are left out, and nothing is sent without your yes.") }
    }
}

private struct InstagramRow: View {
    let model: EeveeModel
    @State private var warning = false

    private var it: EeveeModel.Instagram { model.instagram }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Setting(title: "Instagram", detail: it.connected && !it.name.isEmpty ? "@" + it.name : it.problem, logo: "instagram") {
                if it.connected { OnBadge(text: "Connected"); Disconnect("Instagram", "Eevee can’t read or send messages there until you sign in again.") { model.disconnectInstagram() } }
                else if it.busy { ProgressView().controlSize(.small); Text("Signing in").foregroundStyle(.secondary) }
                else if warning { Button("Cancel") { warning = false }.buttonStyle(QuietButton()) }
                else { Button("Connect") { warning = true }.buttonStyle(QuietButton()) }
            }
            if warning && !it.connected && !it.busy {
                Unofficial(text: "This isn’t an official Instagram app. Instagram can lock or ban accounts that use one, and Eevee can’t undo that. You sign in on Instagram’s own page, so Eevee never sees your password. It looks only when you ask, and sends at most 10 messages an hour, each with your yes.",
                           action: "I understand, sign in") { warning = false; model.connectInstagram() }
            }
        }
        .animation(.fluid, value: it).animation(.fluid, value: warning)
    }
}

private struct WhatsAppRow: View {
    let model: EeveeModel
    @State private var warning = false

    private var it: EeveeModel.WhatsApp { model.whatsapp }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Setting(title: "WhatsApp", detail: it.connected ? it.name : it.problem, logo: "whatsapp") {
                if it.connected { OnBadge(text: "Connected"); Disconnect("WhatsApp", "To connect again, you’d scan the code with your phone again.") { model.disconnectWhatsApp() } }
                else if it.linked && it.problem.isEmpty { Text("Connecting").foregroundStyle(.secondary); Disconnect("WhatsApp", "To connect again, you’d scan the code with your phone again.") { model.disconnectWhatsApp() } }
                else if warning || it.asked || !it.code.isEmpty { Button("Cancel") { warning = false; model.whatsapp.asked = false; model.disconnectWhatsApp() }.buttonStyle(QuietButton()) }
                else { Button("Connect") { warning = true }.buttonStyle(QuietButton()) }
            }
            if !it.connected && (!it.linked || !it.problem.isEmpty) {
                if !it.code.isEmpty { scan.transition(.fluid(from: 0.96, anchor: .top)) }
                else if it.asked && it.problem.isEmpty {
                    HStack(spacing: 10) { ProgressView().controlSize(.small); Text("Asking WhatsApp for a code").foregroundStyle(.secondary) }.padding(.leading, 49).padding(.bottom, 18)
                } else if warning {
                    Unofficial(text: "This isn’t an official WhatsApp app. WhatsApp can restrict or ban accounts that use one, and Eevee can’t undo that. It never sends without your yes, and at most 30 messages an hour.",
                               action: "I understand, show the code") { warning = false; model.connectWhatsApp() }
                }
            }
        }
        .animation(.fluid, value: it).animation(.fluid, value: warning)
    }

    private var scan: some View {
        HStack(alignment: .top, spacing: 20) {
            if let image = Self.square(it.code) {
                Image(nsImage: image).interpolation(.none).resizable().frame(width: 190, height: 190).padding(12).background(.white, in: .rect(cornerRadius: 12, style: .continuous))
                    .accessibilityLabel("Code to scan with WhatsApp on your phone")
            }
            VStack(alignment: .leading, spacing: 9) {
                Text("On your phone").font(.ui(15, .semibold))
                Text("1.  Open WhatsApp\n2.  Go to Settings, Linked devices\n3.  Choose Link a device\n4.  Point it at this code").lineSpacing(7)
            }
            .padding(.top, 6)
        }
        .padding(.leading, 49).padding(.trailing, 16).padding(.bottom, 20)
    }

    private static func square(_ text: String) -> NSImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator", parameters: ["inputMessage": Data(text.utf8), "inputCorrectionLevel": "L"]), let made = filter.outputImage else { return nil }
        let rep = NSCIImageRep(ciImage: made), image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }
}

private struct MacPart: View {
    let model: EeveeModel
    @State private var allowed = Allowed()

    private static let all: [(Allowed.Kind, String, String, String)] = [
        (.microphone, "mic", "Microphone", "To hear you."),
        (.calendar, "calendar_ltr", "Calendar", "To show your day and add to it."),
        (.screen, "eye", "Screen", "To look when you ask “what’s this?”, and to point and teach."),
        (.accessibility, "cursor", "Accessibility", "To click and type for you when you allow it, and to point exactly."),
        (.disk, "folder", "Full Disk Access", "To read any file you ask about, except passwords and keys."),
    ]

    var body: some View {
        Group_(title: "Permissions", aside: "\(allowed.count) of \(Self.all.count) on") {
            ForEach(Self.all, id: \.0) { kind, icon, name, why in
                if kind != Self.all[0].0 { Rule(inset: 49) }
                row(kind, icon, name, why, allowed.answers[kind] ?? .off)
            }
        }
        .animation(.fluid, value: allowed.answers)
        .task {
            while !Task.isCancelled {
                allowed.refresh()
                try? await Task.sleep(for: .seconds(1.5))
            }
        }
        LidGroup(model: model) { title, note, content in Group_(title: title, note: note) { content } }
        Group_(title: "Other computers", note: "Sign in with an SSH key first.") { ComputersForm(model: model) }
            .animation(.fluid, value: model.computers)
    }

    private func row(_ kind: Allowed.Kind, _ icon: String, _ name: String, _ why: String, _ answer: Allowed.Answer) -> some View {
        Setting(title: name, detail: answer == .reopen ? "Allowed. Eevee can use it once it reopens." : why, icon: icon, lit: answer != .off) {
            switch answer {
            case .on: OnBadge().transition(.fluid(from: 0.7))
            case .reopen: Button("Reopen Eevee") { Allowed.reopen() }.buttonStyle(QuietButton()).transition(.fluid(from: 0.9))
            case .off: Button("Turn on") { allowed.turnOn(kind, model: model) }.buttonStyle(QuietButton()).transition(.fluid(from: 0.9))
            }
        }
        .accessibilityElement(children: .combine).accessibilityValue(answer == .off ? "Off" : "On")
    }
}

private struct OnBadge: View {
    var text = "On"
    @Environment(\.tight) private var tight

    var body: some View {
        Text(tight ? "" : text).foregroundStyle(.secondary).padding(.trailing, tight ? 0 : 4)
        .accessibilityElement(children: .ignore).accessibilityLabel(text)
    }
}

private struct ShortcutsPart: View {
    private static let groups: [(String, [(String, [String])])] = [
        ("In the window", [("Search everything", ["⌘", "K"]), ("New chat", ["⌘", "N"]), ("Talk to Eevee, or stop", ["⌘", "T"]), ("Stop what Eevee’s doing", ["⌘", "."]),
                           ("Home, Mail, Music, Files, Routines", ["⌘", "1–5"]), ("Show or hide the sidebar", ["⌃", "⌘", "S"]), ("Bigger or smaller text in the chat", ["⌘", "+ −"]), ("Settings", ["⌘", ","])]),
        ("In Files and Mail", [("Move through files", ["←", "→", "↑", "↓"]), ("Move through emails", ["↑", "↓"]), ("Quick Look at a file", ["Space"]), ("Open", ["Return"])]),
    ]

    private static let own: [(String, HotKey.Keys)] = [("Talk to Eevee, or stop", .talk), ("Circle something to ask about", .draw), ("Change or explain the selected text", .select), ("Write what I say, in any app", .dictate)]
    @State private var choosing: HotKey.Keys?
    @State private var problem: String?
    @State private var round = 0
    @State private var watching: Any?

    var body: some View {
        Group_(title: "Anywhere", note: "To write, hold the keys while you speak. Or press them once, and again when you’re done.") {
            ForEach(Self.own, id: \.0) { what, keys in
                if keys != .talk { Rule() }
                RowButton(radius: 0, action: { choosing == keys ? stop() : choose(keys) }) {
                    HStack(spacing: 4) {
                        Text(what)
                        Spacer(minLength: 12)
                        if choosing == keys { Text("Press the new keys").foregroundStyle(Color.marker) } else { ForEach(keys.combo.caps, id: \.self) { cap($0) }; Icon("edit", size: 16).foregroundStyle(.secondary).padding(.leading, 8) }
                    }
                    .padding(.horizontal, 15).frame(height: 46).contentShape(.rect)
                }
                .accessibilityLabel("\(what), \(keys.combo.label)").accessibilityHint("Changes the keys")
            }
            if let problem { Rule(); Text(problem).foregroundStyle(.red).padding(.horizontal, 15).frame(minHeight: 46) }
        }
        .id(round)
        .onDisappear { stop() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in stop() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in stop() }
        ForEach(Self.groups, id: \.0) { name, keys in
            Group_(title: name) {
                ForEach(keys, id: \.0) { what, caps in
                    if what != keys[0].0 { Rule() }
                    HStack(spacing: 4) {
                        Text(what)
                        Spacer(minLength: 12)
                        ForEach(caps, id: \.self) { cap($0) }
                    }
                    .padding(.horizontal, 15).frame(height: 46).accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func cap(_ name: String) -> some View {
        Text(name).font(.ui(13, .medium)).padding(.horizontal, 8).frame(minWidth: 26, minHeight: 25).background(.primary.opacity(0.1), in: .rect(cornerRadius: 6, style: .continuous))
    }

    private func choose(_ keys: HotKey.Keys) {
        stop()
        (choosing, problem) = (keys, nil)
        HotKey.onPause?()
        watching = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let taken: Bool = MainActor.assumeIsolated {
                if event.keyCode == 53 { stop(); return true }
                if ["w", "q"].contains(event.charactersIgnoringModifiers?.lowercased()), event.modifierFlags.intersection([.command, .control, .option]) == .command { stop(); return false }
                guard let new = Combo(event) else { problem = "Use ⌃, ⌥ or ⌘ with a key."; return true }
                if let other = Self.own.first(where: { $0.1 != keys && $0.1.combo.label == new.label }) { problem = "\(new.label) is already “\(other.0)”."; return true }
                if new != keys.combo, new != keys.usual, let why = HotKey.refuses(new) { problem = why; return true }
                keys.keep(new)
                stop()
                round += 1
                return true
            }
            return taken ? nil : event
        }
    }

    private func stop() {
        if let watching { NSEvent.removeMonitor(watching); HotKey.onChange?() }
        (watching, choosing, problem) = (nil, nil, nil)
    }
}

private struct PrivacyPart: View {
    let model: EeveeModel
    @State private var clearing = false

    var body: some View {
        Group_(title: "Leaves this Mac") {
            Setting(title: "To \(model.ring.speech.name)", detail: "Your voice after you say “Eevee”, what Eevee says back, and names to listen for: ones you taught it, and unless you turn that off in Voice, people you message, music you play and your folders.", icon: "device_eq") { EmptyView() }
            Rule(inset: 49)
            Setting(title: "To \(model.ring.mind.name)", detail: "The conversation, what Eevee remembers, how you write, and any file, email or screen you ask about.", icon: "chat") { EmptyView() }
        }
        Group_(title: "Stays on this Mac") {
            Setting(title: "Listening for its name", detail: "Nothing is sent until Eevee hears it.", icon: "mic") { EmptyView() }
            Rule(inset: 49)
            Setting(title: "Keys and passwords", detail: model.vault.on ? "Locked on your Cloudflare. Eevee never reads files that hold them." : "In your keychain. Eevee never reads files that hold them.", icon: "lock_closed") { EmptyView() }
            Rule(inset: 49)
            Setting(title: "Eevee’s own browser", detail: "Its sign-ins and history.", icon: "globe") {
                HStack(spacing: 8) {
                    Button("Open") { model.browser.show() }.buttonStyle(QuietButton()).accessibilityLabel("Open Eevee’s browser")
                    Button("Clear") { Task { await model.browser.clear(); model.say("Eevee’s browser is empty now.") } }.buttonStyle(QuietButton()).accessibilityLabel("Clear Eevee’s browser")
                }
            }
            Rule(inset: 49)
            Setting(title: model.moreTalks ? "More than \(model.talks.count) saved chats" : model.talks.count == 1 ? "1 saved chat" : "\(model.talks.count) saved chats", icon: "document_text") {
                Button("Delete all") { clearing = true }.buttonStyle(QuietButton()).disabled(model.talks.isEmpty)
            }
        }
        .confirmationDialog("Delete all chats?", isPresented: $clearing) {
            Button("Delete all chats", role: .destructive) { model.deleteAllTalks() }
        } message: { Text("You can’t undo this. Eevee’s memory of you stays.") }
        Link(destination: URL(string: "https://github.com/Maestro2903/eevee/blob/main/docs/privacy.md")!) { HStack(spacing: 6) { Text("Read more about privacy"); Icon("arrow_up_right", size: 14) } }.padding(.leading, 15)
            .foregroundStyle(.secondary).padding(.leading, 4)
    }
}

private struct AboutPart: View {
    let model: EeveeModel
    private static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""

    var body: some View {
        Group_ {
            HStack(spacing: 16) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Eevee").font(.ui(20, .semibold))
                    Text("Version \(Self.version)").foregroundStyle(.secondary).textSelection(.enabled)
                }
                Spacer(minLength: 0)
            }
            .padding(18)
        }
        Group_ {
            Setting(title: updates.0, detail: updates.1, icon: "arrow_download") {
                switch model.updates.state {
                case .checking, .getting: ProgressView().controlSize(.small)
                case .found where model.updates.canInstall: Button("Update now") { Task { await model.updates.install { NSApp.terminate(nil) } } }.buttonStyle(InkButton()).disabled(!model.idle)
                case .found: Button("Get it") { NSWorkspace.shared.open(URL(string: "https://github.com/Maestro2903/eevee/releases/latest")!) }.buttonStyle(QuietButton())
                default: Button("Check") { Task { await model.updates.check() } }.buttonStyle(QuietButton())
                }
            }
            Rule(inset: 49)
            Setting(title: "Install updates by itself", detail: model.updates.canInstall ? "When Eevee isn’t busy." : Updates.misplaced(Bundle.main.bundleURL) ? "Move Eevee to Applications first." : "This copy can only tell you about them.", icon: "arrow_clockwise") {
                Toggle("Install updates by itself", isOn: Binding(get: { model.updates.itself && model.updates.canInstall }, set: { model.updates.itself = $0 })).labelsHidden().toggleStyle(InkToggle()).disabled(!model.updates.canInstall)
            }
        }
        Group_ {
            link("Source code", "code", "https://github.com/Maestro2903/eevee")
            Rule(inset: 49)
            link("Report a problem", "chat", "https://github.com/Maestro2903/eevee/issues")
            Rule(inset: 49)
            row("Show the log", "document_text") { NSWorkspace.shared.activateFileViewerSelecting([Brain.logURL]) }
            if let crash {
                Rule(inset: 49)
                row("Show the last crash report", "error_circle") { NSWorkspace.shared.activateFileViewerSelecting([crash]) }
            }
        }
        Group_ {
            link("What’s new", "star", "https://github.com/Maestro2903/eevee/blob/main/CHANGELOG.md")
            Rule(inset: 49)
            row("Licences", "document") { if let file = Bundle.main.url(forResource: "Licences", withExtension: "txt") { NSWorkspace.shared.open(file) } }
        }
    }

    private let crash = Crashes.newest()

    private var updates: (String, String) {
        switch model.updates.state {
        case .resting: ("Updates", "Eevee looks on GitHub twice a day.")
        case .checking: ("Updates", "Looking on GitHub")
        case .newest: ("Up to date", "\(Self.version) is the newest version.")
        case .found(let r): ("Version \(r.version) is out", model.updates.canInstall ? model.idle ? "It takes about a minute." : "Finish what Eevee is doing first." : "Download it from GitHub.")
        case .getting(let v): ("Getting \(v)", "Eevee closes and opens again when it’s ready.")
        case .failed(let why): ("Updates", why)
        }
    }

    private func link(_ name: String, _ icon: String, _ address: String) -> some View {
        row(name, icon) { NSWorkspace.shared.open(URL(string: address)!) }
    }

    private func row(_ name: String, _ icon: String, _ open: @escaping () -> Void) -> some View {
        RowButton(radius: 0, action: open) { Setting(title: name, icon: icon) { Icon("arrow_up_right", size: 16).foregroundStyle(.secondary) } }
    }
}

struct MemoryView: View {
    @Bindable var model: EeveeModel
    @State private var confirming = false
    @State private var choosing = false

    var body: some View {
        Group_ {
            Setting(title: "Learn from chats", detail: "Kept on this Mac, and sent to \(model.ring.mind.name) when you talk.") {
                Toggle("Learn from chats", isOn: $model.learns).labelsHidden().toggleStyle(InkToggle())
            }
        }
        Group_(title: "Saved memories") {
            if model.memories.isEmpty {
                Text("Nothing yet. Try “Remember that I prefer short emails”.").foregroundStyle(.secondary).padding(.horizontal, 15).frame(minHeight: 52)
            }
            ForEach(model.memories.reversed()) { memory in
                HStack {
                    Text(memory.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 12)
                    if let talk = memory.talk { IconButton("chat", "Open the chat this came from", size: 16) { model.openWindow(.past(talk)) } }
                    IconButton("delete", "Forget: \(memory.text)", size: 16) { model.forget(memory) }
                }
                .padding(.leading, 15).padding(.trailing, 9).padding(.vertical, 6).frame(minHeight: 46)
                .transition(.fluid)
                Rule()
            }
            if !model.memories.isEmpty {
                HStack {
                    Text(model.memories.count == 1 ? "1 thing" : "\(model.memories.count) things").font(.ui(13)).foregroundStyle(.secondary).contentTransition(.numericText())
                    Spacer()
                    Button("Forget everything") { confirming = true }.buttonStyle(QuietButton())
                }
                .padding(.leading, 15).padding(.trailing, 10).frame(height: 54)
            }
        }
        .animation(.fluid, value: model.memories)
        .confirmationDialog("Forget everything about you?", isPresented: $confirming) {
            Button("Forget everything", role: .destructive) { model.forgetEverything() }
        } message: { Text("You can’t undo this. Your files and chats stay.") }
        Group_(title: "Files", note: "Resumes, notes or emails you’ve written.") {
            ForEach(model.files) { file in
                let url = EeveeModel.folder.appending(path: file.name)
                FileRow(url: url, title: file.name, detail: file.problem ?? "") { model.show(url) }.padding(.horizontal, 5).padding(.vertical, 1)
                Rule(inset: 65)
            }
            HStack {
                Text(model.files.isEmpty ? "Drop files onto the window, or choose them." : "Drop more onto the window, or choose them.").font(.ui(13)).foregroundStyle(.secondary)
                Spacer()
                Button("Add files") { choosing = true }.buttonStyle(QuietButton())
            }
            .padding(.leading, 15).padding(.trailing, 10).frame(height: 54)
        }
        .animation(.fluid, value: model.files)
        .fileImporter(isPresented: $choosing, allowedContentTypes: EeveeModel.readable.sorted().compactMap { UTType(filenameExtension: $0) },
                      allowsMultipleSelection: true) { if case .success(let urls) = $0 { model.add(urls) } }
        Group_(title: "Backup", note: "Memories, chats, skills and routines. Keys and sign-ins aren’t in it.") { BackupForm(it: model.backup).padding(15) }
    }
}


struct LidGroup<Group: View>: View {
    @Bindable var model: EeveeModel
    let group: (_ title: String, _ note: String, _ content: AnyView) -> Group

    static func detail(_ on: Bool, _ pause: LidPause?) -> String {
        guard on else { return "" }
        return switch pause {
        case .battery: "Paused, because the battery is low. Plug it in to go on"
        case .heat: "Paused, because the Mac is hot. It goes on once it cools"
        case nil: ""
        }
    }

    var body: some View {
        group("", "Stops at \(LidPause.low)% battery or when the Mac gets hot. Don’t put it in a bag like this.", AnyView(
            Setting(title: "Stay awake with the lid closed", detail: Self.detail(model.lidAwake, model.awake.pause), icon: "desktop", lit: model.lidAwake && model.awake.pause == nil) {
                Toggle("Stay awake with the lid closed", isOn: $model.lidAwake).labelsHidden().toggleStyle(InkToggle())
            }
            .animation(.fluid, value: model.lidAwake).animation(.fluid, value: model.awake.pause)))
    }
}
