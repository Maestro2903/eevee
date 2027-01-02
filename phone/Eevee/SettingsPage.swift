import AppIntents
import AVFoundation
import Charts
import SwiftUI

struct SettingsPage: View {
    let model: PhoneModel
    @Bindable private var prefs = Prefs.shared
    @State private var microphone = AVAudioApplication.shared.recordPermission
    @Environment(\.scenePhase) private var scene
    #if DEBUG
    @State private var shown: String?
    #endif

    var body: some View {
        Page(title: "Settings") {
            CardPage {
                RowCard {
                    NavigationLink { MacPage(model: model) } label: {
                        HStack(spacing: 14) {
                            Orb(phase: .listening, audio: model.audio, shape: prefs.shape, tint: prefs.tint, resting: true).frame(width: 54, height: 54)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(model.pairing?.mac ?? "Your Mac").font(.ui(17, .semibold)).lineLimit(2).minimumScaleFactor(0.8)
                                HStack(spacing: 6) { Circle().fill(model.ready ? Color.allowed : .secondary.opacity(0.5)).frame(width: 8, height: 8); Text(model.status.title).font(.ui(14)).foregroundStyle(.secondary) }
                            }
                            Spacer(minLength: 8)
                            Icon("chevron_right", size: 16).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4).rowSpace()
                    }
                    .buttonStyle(RowPress(radius: 0))
                }
                RowCard(note: model.ownKeys == nil ? "First turn on “Works without this Mac” on your Mac, in Settings under Phone." : prefs.standalone ? "It can’t use your Mac’s files, apps or messages." : "") {
                    SwitchRow("phone", "Only use this iPhone", $prefs.standalone).disabled(model.ownKeys == nil && !prefs.standalone)
                }
                RowCard(title: "Eevee") {
                    link("paint_brush", "Character", "\(prefs.tint.name) \(prefs.shape.name.lowercased())") { CharacterPage(model: model) }
                    PickRow("theme", "Theme", $prefs.look, Prefs.Look.allCases.map { ($0, $0.name) })
                    link("usage", "Usage") { SpendingPage(model: model) }
                }
                RowCard(title: "Talking", note: !hearsName ? "Answering to its name needs iOS 26." : prefs.wake == .always ? "Always keeps the microphone on, which uses more battery." : "") {
                    if #available(iOS 26, *) { PickRow("mic", "Answer to “Eevee”", $prefs.wake, Prefs.Wake.allCases.map { ($0, $0.name) }) }
                    PickRow("island", "Dynamic Island", $prefs.island, Prefs.Shows.allCases.map { ($0, $0.name) })
                    SwitchRow("headphones", "Talk in the background", $prefs.staysTalking)
                    SwitchRow("mic", "Listen when it opens", $prefs.startsListening)
                    SwitchRow("speaker_2", "Read replies aloud", $prefs.readsAloud)
                    SwitchRow("eye", "Keep the screen on", $prefs.staysOn)
                    SwitchRow("vibrate", "Haptics", $prefs.haptics)
                    if prefs.haptics { SwitchRow("keyboard", "Tap on every key", $prefs.typing) }
                    if microphone != .granted { Button { ask() } label: { CardRow("mic_off", "Microphone", "Allow") }.buttonStyle(RowPress(radius: 0)) }
                }
                RowCard(title: "Face ID", note: "“For commands” leaves out emails and messages.") {
                    SwitchRow("folder", "Your Mac’s files", $prefs.locksFiles)
                    PickRow("shield_check", "Approvals", $prefs.check, Prefs.Check.allCases.map { ($0, $0.name) })
                }
                VStack(alignment: .leading, spacing: 12) {
                    Text("Siri and the Action button").font(.ui(15, .medium)).foregroundStyle(.secondary)
                    ShortcutsLink().shortcutsLinkStyle(.automaticOutline).frame(maxWidth: .infinity)
                    Text("Say “Hey Siri, talk to Eevee”.").font(.ui(14)).foregroundStyle(.secondary).lineSpacing(2)
                }
                .padding(.horizontal, 16)
                RowCard(title: "About") {
                    link("shield", "Privacy") { PrivacyPage() }
                    SwiftUI.Link(destination: URL(string: "https://github.com/Maestro2903/eevee/blob/main/docs/iphone.md")!) { CardRow("help", "Help", end: .opens) }.buttonStyle(RowPress(radius: 0))
                    link("document", "Licences") { LicencesPage() }
                    CardRow("info", "Version", Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")
                }
            }
            #if DEBUG
            .navigationDestination(item: $shown) { which in if which == "spending" { SpendingPage(model: model) } else if which == "mac" { MacPage(model: model) } else if which == "privacy" { PrivacyPage() } else { CharacterPage(model: model) } }
            .task { if let env = ProcessInfo.processInfo.environment["EEVEE_SHOW"], env != "settings" { try? await Task.sleep(for: .seconds(0.4)); shown = env } }
            #endif
        }
        .preferredColorScheme(prefs.look.scheme)
        .onChange(of: prefs.wake) { model.rest(); model.listenForName(); model.island.show(model) }
        .onChange(of: prefs.island) { model.island.show(model) }
        .onChange(of: prefs.locksFiles) { if !prefs.locksFiles { Task { if await Owner.prove("Turn off Face ID for your Mac’s files") == false { prefs.locksFiles = true } } } }
        .onChange(of: prefs.standalone) { model.stop(); model.newTalk() }
        .onChange(of: scene) { microphone = AVAudioApplication.shared.recordPermission }
        .sensoryFeedback(.selection, trigger: prefs.look) { _, _ in prefs.haptics }
    }

    private var hearsName: Bool { if #available(iOS 26, *) { true } else { false } }

    private func ask() {
        if microphone == .undetermined { AVAudioApplication.requestRecordPermission { _ in Task { @MainActor in microphone = AVAudioApplication.shared.recordPermission } } }
        else if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }

    private func link(_ icon: String, _ name: String, _ value: String = "", @ViewBuilder to page: @escaping () -> some View) -> some View {
        NavigationLink(destination: page) { CardRow(icon, name, value, end: .goes) }.buttonStyle(RowPress(radius: 0)).containerValue(\.ruleInset, 54)
    }
}

private struct MacPage: View {
    let model: PhoneModel
    @State private var removing = false

    var body: some View {
        CardPage {
            RowCard(note: "Encrypted, so the relay can’t read it.") {
                CardRow("desktop", "Mac", model.pairing?.mac ?? "")
                CardRow("plug_connected", "Connection", model.status.title, on: model.ready)
                CardRow("cloudflare", "Relay", model.pairing.flatMap { URL(string: $0.url)?.host() } ?? "")
            }
            RowCard(note: model.cloudOn == true ? "" : "Turn them on at your Mac, in Settings under Phone.") {
                CardRow("cloud", "Cloud agents", model.cloudOn.map { $0 ? "On" : "Off" } ?? "", on: model.cloudOn == true)
            }
            RowCard(note: model.whyNoKeys ?? (model.ownKeys?.vault != nil ? "The keys are locked on your Cloudflare. This iPhone can open them." : model.ownKeys != nil ? "The keys are in this iPhone’s keychain." : "Turn it on at your Mac, in Settings under Phone.")) {
                CardRow("phone", "Works without the Mac", model.ownKeys != nil ? "On" : "Off", on: model.ownKeys != nil)
                if let keys = model.ownKeys { CardRow(Logo.of(keys.thinks) ?? "lock_closed", "AI provider", keys.thinks); CardRow(Logo.of(keys.speaks) ?? "lock_closed", "Voice provider", keys.speaks) }
            }
            RowCard(note: "Turn these on at your Mac, in Settings under Phone.") {
                allowed("google", "Google", "google")
                allowed("folder", "Files", "files")
                allowed("chat", "Chats without the Mac", "chats")
                allowed("account", "Accounts without the Mac", "logins")
                allowed("window_console", "Terminal", "shell")
            }
            RowCard(note: "Remove this iPhone in Eevee’s Settings on your Mac too.") {
                Button(role: .destructive) { removing = true } label: { Text("Remove this Mac").foregroundStyle(.red).rowSpace() }.buttonStyle(RowPress(radius: 0))
            }
        }
        .navigationTitle("Your Mac").navigationBarTitleDisplayMode(.inline)
        .task { await model.checkCloud() }
        .confirmationDialog("Remove \(model.pairing?.mac ?? "this Mac")?", isPresented: $removing, titleVisibility: .visible) { Button("Remove", role: .destructive) { model.unpair() } } message: { Text("You’ll have to scan a new code to use Eevee here again.") }
    }

    private func allowed(_ icon: String, _ name: String, _ what: String) -> some View {
        let on = model.given.contains(what)
        return CardRow(icon, name, on ? "On" : "Off", on: on)
    }
}

private struct CharacterPage: View {
    let model: PhoneModel
    @Bindable private var prefs = Prefs.shared
    @State private var acting = Phase.listening

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                Orb(phase: acting, audio: model.audio, shape: prefs.shape, tint: prefs.tint, sample: true).frame(width: 190, height: 190).padding(.top, 20)
                    .onTapGesture { acting = acting == .listening ? .speaking : acting == .speaking ? .thinking : .listening; Haptic.picked.play() }
                group("Shape") {
                    HStack(spacing: 10) {
                        ForEach(BodyShape.allCases, id: \.self) { s in
                            choice(s.name, prefs.shape == s) { prefs.shape = s } content: { Orb(phase: .listening, audio: model.audio, shape: s, tint: prefs.tint, resting: true).frame(width: 52, height: 52) }
                        }
                    }
                }
                group("Colour") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                        ForEach(BodyColor.allCases, id: \.self) { c in
                            choice(c.name, prefs.tint == c) { prefs.tint = c } content: { Circle().fill(c.color).overlay { Circle().stroke(Color.hairline) }.frame(width: 38, height: 38) }
                        }
                    }
                }
            }
            .padding(Space.page)
        }
        .background(Color.page).navigationTitle("Character").navigationBarTitleDisplayMode(.inline)
    }

    private func group(_ name: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) { Text(name).font(.ui(17, .semibold)); content() }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func choice(_ name: String, _ on: Bool, pick: @escaping () -> Void, @ViewBuilder content: () -> some View) -> some View {
        Button { pick(); Haptic.picked.play() } label: {
            VStack(spacing: 8) { content(); Text(name).font(.ui(13, on ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.7).dynamicTypeSize(...DynamicTypeSize.xxLarge) }.frame(maxWidth: .infinity).padding(.vertical, 14)
                .background(Color.panel, in: .rect(cornerRadius: 18, style: .continuous)).overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.marker, lineWidth: on ? 2 : 0) }.contentShape(.rect)
        }
        .buttonStyle(Press()).accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct SpendingPage: View {
    let model: PhoneModel
    @State private var range = Spending.Range.week

    var body: some View {
        CardPage {
            if let s = model.spending {
                let days = Spending.days(range.rawValue), chosen = Set(days)
                RowCard {
                    VStack(alignment: .leading, spacing: 16) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(range.caption).font(.ui(14)).foregroundStyle(.secondary)
                            Text(Spending.dollars(s.cost(on: chosen))).font(.ui(38, .semibold)).contentTransition(.numericText())
                        }
                        if range != .today {
                            Chart(days, id: \.self) { day in
                                BarMark(x: .value("Day", Spending.date(day) ?? .now, unit: .day), y: .value("Cost", s.cost(on: [day])), width: .ratio(0.62)).foregroundStyle(Color.marker).cornerRadius(4)
                                    .accessibilityLabel((Spending.date(day) ?? .now).formatted(.dateTime.weekday(.wide).day().month())).accessibilityValue(Spending.dollars(s.cost(on: [day])))
                            }
                            .chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) { v in AxisGridLine().foregroundStyle(Color.hairline); AxisValueLabel { if let d = v.as(Double.self) { Text(d, format: .currency(code: "USD").precision(.fractionLength(d < 1 ? 2 : 0))) } } } }
                            .chartXAxis { AxisMarks(values: .automatic(desiredCount: range == .week ? 7 : 5)) { _ in AxisValueLabel(format: range == .week ? .dateTime.weekday(.narrow) : .dateTime.day().month(.abbreviated), centered: true) } }
                            .frame(height: 170)
                        }
                        Segments("Days", range, Spending.Range.allCases.map { ($0, $0.name) }, fills: true) { range = $0 }
                    }
                    .padding(.vertical, 7).rowSpace()
                }
                totals("By activity", s.byWork(chosen))
                totals("By model", s.byModel(chosen).sorted { $0.cost > $1.cost }, detail: true)
                Text("An estimate, at public prices.").font(.ui(14)).foregroundStyle(.secondary).lineSpacing(2).padding(.horizontal, 16)
            }
        }
        .navigationTitle("Usage").navigationBarTitleDisplayMode(.inline).animation(.fluid, value: range)
        .overlay {
            if model.spending == nil {
                if model.ready { ProgressView() } else { Blank(icon: "usage", title: "Your Mac is away", text: "Usage is counted on your Mac, so it has to be awake.") }
            }
        }
        .task(id: model.ready) { model.askSpending() }.sensoryFeedback(.selection, trigger: range) { _, _ in Prefs.shared.haptics }
    }

    @ViewBuilder private func totals(_ name: String, _ all: [Spending.Total], detail: Bool = false) -> some View {
        if !all.isEmpty {
            RowCard(title: name) {
                ForEach(all) { t in CardRow(Logo.of(t.name) ?? "", t.name, t.cost > 0 ? Spending.dollars(t.cost) : "–", detail: detail ? t.cost > 0 ? Spending.used(t) : t.detail : "") }
            }
        }
    }
}

private struct LicencesPage: View {
    private let text = Bundle.main.url(forResource: "Licences", withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""

    var body: some View {
        ScrollView { Text(text).font(.system(size: 13, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(Space.page) }
            .background(Color.page).navigationTitle("Licences").navigationBarTitleDisplayMode(.inline)
    }
}

private struct PrivacyPage: View {
    private let lines: [(icon: String, title: String, text: String)] = [
        ("desktop", "The work is done on your Mac", "This iPhone shows what your Mac sends it. While your Mac is off, this iPhone does the work itself."),
        ("lock_closed", "Encrypted on the way", "What you say and see is sealed here and opened on your Mac. The relay on your Cloudflare account can’t read it."),
        ("mic", "The microphone", "It’s on while you talk, and while Eevee listens for its name. The orange dot at the top says so. What it hears stays on this iPhone until it hears “Eevee”. Choose when it listens in Settings, under Answer to “Eevee”."),
        ("image", "Pictures and files", "Only the ones you choose go to your Mac, which keeps them in Eevee’s folder, under From iPhone. What you have copied here is in the Files app until you delete it."),
        ("phone", "Contacts and other apps", "Contacts are looked at when you ask to call or write to someone. The number stays here, and the name goes to your Mac and Claude. Eevee can open other apps, but never see or press anything in them."),
        ("cloud", "Cloud agents", "If you turned them on, what you type while your Mac sleeps goes to Cloudflare and your AI, and can be read on your account until your Mac collects it."),
        ("lock_closed", "On this iPhone", "The pairing and any keys are in the keychain. Chats you have while your Mac sleeps are kept here until your Mac has them, or you clear them."),
    ]

    var body: some View {
        CardPage {
            RowCard {
                ForEach(lines, id: \.title) { l in
                    HStack(alignment: .top, spacing: 14) {
                        Badge(l.icon)
                        VStack(alignment: .leading, spacing: 4) { Text(l.title).font(.ui(16, .medium)); Text(l.text).font(.ui(14)).foregroundStyle(.secondary).lineSpacing(2).fixedSize(horizontal: false, vertical: true) }
                    }
                    .padding(.vertical, 5).rowSpace(icon: true)
                }
            }
        }
        .navigationTitle("Privacy").navigationBarTitleDisplayMode(.inline)
    }
}
