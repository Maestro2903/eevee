import SwiftUI

struct KeyPanel<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }.frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.panel.opacity(0.8), in: .rect(cornerRadius: 16, style: .continuous)).clipShape(.rect(cornerRadius: 16, style: .continuous))
    }
}

private struct Line: View { var body: some View { Color.hairline.frame(height: 1).padding(.leading, 49).padding(.trailing, 15) } }

struct KeyTile: View {
    let logo: String
    var body: some View { Logo(name: logo, size: 20).foregroundStyle(Color.ink).frame(width: 20)
    }
}

private struct Works: View {
    var text = "Connected"
    var body: some View {
        Text(text).foregroundStyle(.secondary)
        .transition(.fluid(from: 0.7, anchor: .trailing))
    }
}

struct KeyField: View {
    let service: Service
    var get = "Get a key", action = "Check"
    let use: (String) -> Void
    @State private var key = ""

    private var clean: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            InputBox(label: "Your \(service.name) \(service == .cloudflare ? "token" : "key")", prompt: "Paste it here", text: $key, secret: true, showsLabel: false, onSubmit: send)
            HStack(spacing: 8) {
                Button(action, action: send).buttonStyle(InkButton()).disabled(clean.isEmpty)
                Button { NSWorkspace.shared.open(service.page) } label: { HStack(spacing: 5) { Text(get); Icon("arrow_up_right", size: 14) } }.buttonStyle(QuietButton())
            }
            if service == .cloudflare { Text("You’re only asked once. It stays in this Mac’s keychain, and can change what runs on your Cloudflare.").font(.ui(13)).foregroundStyle(.secondary).lineSpacing(2).fixedSize(horizontal: false, vertical: true) }
        }
        .animation(.fluid, value: clean.isEmpty)
    }

    private func send() {
        guard !clean.isEmpty else { return }
        use(clean)
        key = ""
    }
}

struct Minds: View {
    let ring: KeyRing

    var body: some View {
        VStack(spacing: 12) { KeyPanel { thinking }; KeyPanel { speaking } }
    }

    static func models(_ ring: KeyRing) -> some View {
        VStack(spacing: 0) {
            ModelRow(ring: ring, title: "Default model", now: Chosen(ring.mind, ring.model(ring.mind))) { ring.choose($0, $1) }
            Rectangle().fill(Color.hairline).frame(height: 1).padding(.horizontal, 15)
            ModelRow(ring: ring, title: "Background tasks", now: ring.work.map { Chosen($0.service, $0.model) }, none: "Same provider as the default") { ring.setWork($0, $1) }
        }
    }

    static func companies(_ ring: KeyRing) -> some View {
        VStack(spacing: 0) { ForEach(Service.minds) { service in if service != Service.minds.first { Line() }; KeyRow(ring: ring, service: service, folds: true) } }
    }

    static func voices(_ ring: KeyRing) -> some View { Minds(ring: ring).speaking }

    private var thinking: some View {
        VStack(spacing: 0) {
            Choose(title: "AI provider", all: Service.minds, chosen: ring.mind) { ring.mind = $0 }
            Line()
            KeyRow(ring: ring, service: ring.mind).id(ring.mind)
        }
        .animation(.fluid, value: ring.mind)
    }

    private var speaking: some View {
        VStack(spacing: 0) {
            Choose(title: "Voice provider", all: Service.speakers, chosen: ring.speech) { ring.speech = $0 }
            Line()
            if ring.speech == .mac { NearRow() } else { KeyRow(ring: ring, service: ring.speech).id(ring.speech) }
        }
        .animation(.fluid, value: ring.speech)
    }
}

struct NearRow: View {
    var body: some View {
        HStack(alignment: .center, spacing: 13) {
            Icon("desktop", size: 20).foregroundStyle(.secondary).frame(width: 20)
            VStack(alignment: .leading, spacing: 3) {
                Text(Service.mac.name).fontWeight(.medium)
                Text(Service.mac.about).font(.ui(13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
        }
        .padding(15)
    }
}

struct KeyRow: View {
    let ring: KeyRing
    let service: Service
    var folds = false
    @State private var changing = false
    @State private var pasting = false
    @State private var adding = false

    private func told(_ hint: String) -> String {
        switch service {
        case .own: hint
        case .chatgpt: hint
        default: hint.isEmpty ? "" : "Your key ends in \(hint)"
        }
    }

    private var state: KeyRing.State { ring.state[service] ?? .none }
    private var works: Bool { if case .works = state { !changing } else { false } }
    private var folded: Bool { folds && !adding && state == .none }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: works || folded && service.about.count < 60 ? .center : .top, spacing: 13) {
                KeyTile(logo: service.logo)
                VStack(alignment: .leading, spacing: 3) {
                    Text(service.name).fontWeight(.medium)
                    if works, case .works(let hint) = state { if !told(hint).isEmpty { Text(told(hint)).lineLimit(2).font(.ui(13)).foregroundStyle(.secondary) } } else { Text(service.about).font(.ui(13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                }
                Spacer(minLength: 8)
                if works { Works().frame(height: 34); Button("Change") { changing = true }.buttonStyle(QuietButton()) }
                else if folded { Button("Add") { adding = true }.buttonStyle(QuietButton()).accessibilityLabel("Add \(service.name)") }
                else if state == .checking {
                    HStack(spacing: 9) {
                        ProgressView().controlSize(.small); Text(service.signsIn ? "Waiting for your browser" : "Checking").foregroundStyle(.secondary)
                        if service.signsIn { Button("Cancel") { ring.stopSigningIn(service) }.buttonStyle(QuietButton()) }
                    }.frame(height: 34).transition(.opacity)
                }
            }
            if works, service == .own, let size = ring.tooSmall {
                Text("Ollama gives this model room for \(size.formatted()) tokens. Eevee needs \(OwnAI.needs.formatted()), or it forgets what it can do. Raise **Context length** in Ollama’s settings.")
                    .foregroundStyle(.red).fixedSize(horizontal: false, vertical: true).padding(.leading, 33).transition(.opacity)
            }
            if !works, state != .checking, !folded {
                VStack(alignment: .leading, spacing: 12) {
                    if case .problem(let why, let billing) = state {
                        Text(why).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                        if billing, let page = service.billing {
                            HStack(spacing: 8) { Button("Add credit") { NSWorkspace.shared.open(page) }.buttonStyle(QuietButton()); Button("Check again") { ring.again(service) }.buttonStyle(InkButton()) }
                        }
                    } else { Text(service.steps).font(.ui(13)).foregroundStyle(.secondary).lineSpacing(2).fixedSize(horizontal: false, vertical: true) }
                    if case .problem(_, billing: true) = state { if service.takesKey { KeyField(service: service, get: "Get another key") { ring.take($0, for: service) } } } else {
                        if service.signsIn { Button(service == .chatgpt ? "Continue with ChatGPT" : "Sign in with OpenRouter") { ring.signIn(service) }.buttonStyle(InkButton()) }
                        if service == .own { OwnFields(ring: ring) }
                        if service == .openrouter {
                            if pasting { KeyField(service: service) { ring.take($0, for: service) } } else { Button("Paste a key instead") { pasting = true }.buttonStyle(.plain).foregroundStyle(.secondary).underline() }
                        } else if service.takesKey { KeyField(service: service) { ring.take($0, for: service) } }
                        if changing { HStack(spacing: 16) {
                            Button(service.takesKey ? "Keep the one I have" : "Keep it as it is") { ring.keep(service); changing = false }
                            Button(service.signsIn && !service.takesKey ? "Sign out" : "Remove it from this Mac") { ring.forget(service); changing = false }
                        }.buttonStyle(.plain).foregroundStyle(.secondary).underline() }
                    }
                }
                .padding(.leading, 33).transition(.opacity)
            }
        }
        .padding(15).onAppear { if service == .own { ring.measure(loading: false) } }.onDisappear { ring.keep(service) }.onChange(of: state) { if case .works = state { (changing, adding) = (false, false) } }
        .animation(.fluid, value: changing).animation(.fluid, value: adding).animation(.fluid, value: ring.tooSmall).accessibilityElement(children: .contain)
    }
}

private struct OwnFields: View {
    let ring: KeyRing
    @State private var address = ""
    @State private var key = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            InputBox(label: "Address", prompt: "http://localhost:11434/v1", text: $address, code: true, onSubmit: go)
            InputBox(label: "Its key, if it has one", text: $key, secret: true, onSubmit: go)
            HStack(spacing: 8) {
                Button("Connect", action: go).buttonStyle(InkButton()).disabled(address.isEmpty)
                Button { NSWorkspace.shared.open(Service.own.page) } label: { HStack(spacing: 5) { Text("How with Ollama"); Icon("arrow_up_right", size: 14) } }.buttonStyle(QuietButton())
            }
        }
        .onAppear { address = ring.own.address }
    }

    private func go() { ring.setOwn(address, key: key.trimmingCharacters(in: .whitespacesAndNewlines)) }
}

struct PhoneSetup: View {
    let model: EeveeModel
    private var ring: KeyRing { model.ring }
    private var connected: Phones.One? { model.phones.items.last }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 13) {
                Icon("phone", size: 20).foregroundStyle(.secondary).frame(width: 20)
                VStack(alignment: .leading, spacing: 3) {
                    Text(connected?.name ?? "Your phone").fontWeight(.medium)
                    Text(detail).font(.ui(13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if connected != nil { Works(text: "Added").frame(height: 34) }
            }
            Group {
                if !model.phones.ready {
                    if ring.relay == .ready || ring.relay == .idle && model.vault.hasRelay { HStack(spacing: 9) { ProgressView().controlSize(.small); Text("Getting ready").foregroundStyle(.secondary) } } else { CloudForm(ring: ring) }
                } else if !model.phoneCode.isEmpty { PairCode(code: model.phoneCode) { model.dropCode() } } else if connected == nil {
                    Button("Show the code") { model.addPhone() }.buttonStyle(InkButton())
                }
            }
            .padding(.leading, model.phoneCode.isEmpty ? 33 : 0).transition(.opacity)
        }
        .padding(15).onDisappear { model.dropCode() }
    }

    private var detail: String {
        if connected != nil { return "Connected" }
        if model.phones.ready { return model.phoneCode.isEmpty ? "Open Eevee on your phone and scan the code." : "Scan this with Eevee on your phone." }
        return "Your phone and this Mac meet on your Cloudflare, which can’t read what you say."
    }
}

struct PairCode: View {
    let code: String
    let cancel: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            if let picture = PhonePage<EmptyView, EmptyView>.picture(of: code) {
                Image(nsImage: picture).interpolation(.none).resizable().frame(width: 208, height: 208).padding(14)
                    .background(.white, in: .rect(cornerRadius: 24, style: .continuous)).accessibilityLabel("The code to scan with your phone")
            }
            Text("Works once, for five minutes. Don’t share a picture of it.")
                .font(.ui(13)).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 330).fixedSize(horizontal: false, vertical: true)
            Button("Cancel", action: cancel).buttonStyle(QuietButton())
        }
        .frame(maxWidth: .infinity).padding(.vertical, 8)
    }
}

struct KeysPart<Group: View>: View {
    let model: EeveeModel
    let group: (_ title: String, _ note: String, _ content: AnyView) -> Group

    var body: some View {
        group("Key storage", "", AnyView(VaultRow(model: model)))
        if model.ring.works(model.ring.mind) { group("Models", "", AnyView(Minds.models(model.ring))) }
        group("AI providers", "", AnyView(Minds.companies(model.ring)))
        group("Voice provider", "", AnyView(Minds.voices(model.ring)))
        group("For your phone", "", AnyView(PhoneSetup(model: model)))
        group("Optional", "", AnyView(VStack(spacing: 0) {
            row("gmail", "Gmail", model.mailAddress.isEmpty ? "An app password from your Google account." : model.mailAddress, lit: !model.mailAddress.isEmpty) {
                if model.mailAddress.isEmpty { Button("Add") { model.place = .mail }.buttonStyle(QuietButton()) } else { Works() }
            }
            Line()
            SpotifyRow(model: model)
        }))
    }

    private func row(_ icon: String, _ title: String, _ detail: String, lit: Bool, wrong: Bool = false, @ViewBuilder control: () -> some View) -> some View {
        HStack(spacing: 13) {
            KeyTile(logo: icon)
            VStack(alignment: .leading, spacing: 2) { Text(title); Text(detail).font(.ui(13)).foregroundStyle(wrong ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
            Spacer(minLength: 10)
            control().fixedSize()
        }
        .padding(.horizontal, 15).padding(.vertical, 11)
    }
}

struct SpotifyRow: View {
    let model: EeveeModel
    @State private var id = SpotifyID.read()
    @State private var wrong = false

    var body: some View {
        Setting(title: "Spotify", detail: model.spotifyConnected ? "" : wrong ? "That isn’t a Client ID. It’s 32 letters and numbers, on your app’s page." : id.isEmpty ? "Needs a Client ID. Give the app you make there this Redirect URI: http://127.0.0.1:8765/callback" : "Your Client ID ends in \(Service.hint(id))", logo: "spotify") {
            if model.spotifyConnected { Works() } else {
                HStack(spacing: 8) {
                    if id.isEmpty { Button { NSWorkspace.shared.open(URL(string: "https://developer.spotify.com/dashboard")!) } label: { HStack(spacing: 5) { Text("Get one"); Icon("arrow_up_right", size: 14) } }.buttonStyle(QuietButton()) }
                    Button(id.isEmpty ? "Paste" : "Paste another", action: paste).buttonStyle(QuietButton())
                    if !id.isEmpty { Button("Connect") { model.connectSpotify() }.buttonStyle(InkButton()) }
                }
            }
        }
    }

    private func paste() {
        let new = (NSPasteboard.general.string(forType: .string) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        wrong = !SpotifyID.write(new)
        if !wrong { id = new; Task { await model.launch(again: true) } }
    }
}

enum SpotifyID {
    private static let file = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support/Eevee/spotify_client_id")
    static func read() -> String { UserDefaults.demo ? "" : ((try? String(contentsOf: file, encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
    static func write(_ id: String) -> Bool {
        guard id.wholeMatch(of: #/[0-9a-f]{32}/#) != nil else { return false }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        return (try? id.write(to: file, atomically: true, encoding: .utf8)) != nil
    }
}

private struct VaultRow: View {
    let model: EeveeModel
    @State private var forgetting = false
    private var vault: KeyVault { model.vault }

    private var detail: String {
        vault.on ? "Locked on your Cloudflare. Only this Mac and the phones you add can open them." : vault.hasRelay ? "" : "Still on this Mac. Connect your Cloudflare, so your phone works without it."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Setting(title: "All keys and sign-ins", detail: detail, icon: "lock_closed", lit: vault.on) {
                if vault.state == .busy { ProgressView().controlSize(.small) } else if !vault.on, vault.hasRelay, vault.state != .old, vault.state != .others { Button("Move them") { Task { await vault.turnOn() } }.buttonStyle(InkButton()) }
            }
            if !vault.on, !vault.hasRelay { CloudForm(ring: model.ring, action: "Connect").padding(.leading, 49).padding(.trailing, 15).padding(.bottom, 15) }
            switch vault.state {
            case .old:
                VStack(alignment: .leading, spacing: 10) {
                    Text("Your Cloudflare needs an update first.").foregroundStyle(.secondary)
                    RelayRenewal(model: model)
                }
                .padding(.leading, 49).padding(.trailing, 15).padding(.bottom, 15)
            case .failed(let why):
                VStack(alignment: .leading, spacing: 10) {
                    Text(why).font(.ui(13)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                    if vault.on { Button("Paste them again on this Mac") { forgetting = true }.buttonStyle(QuietButton()) }
                }
                .padding(.leading, 49).padding(.trailing, 15).padding(.bottom, 15)
            case .others:
                VStack(alignment: .leading, spacing: 10) {
                    Text("There are keys on your Cloudflare that this Mac can’t open, perhaps from another Mac. Replacing them deletes them.").font(.ui(13)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                    Button("Replace them") { Task { await vault.turnOn(replacing: true) } }.buttonStyle(QuietButton())
                }
                .padding(.leading, 49).padding(.trailing, 15).padding(.bottom, 15)
            default: EmptyView()
            }
        }
        .modifier(PasteAgain(vault: vault, asks: $forgetting))
        .animation(.fluid, value: vault.state).animation(.fluid, value: vault.on)
    }
}

struct PasteAgain: ViewModifier {
    let vault: KeyVault
    @Binding var asks: Bool

    func body(content: Content) -> some View {
        content.confirmationDialog("Paste every key again?", isPresented: $asks) { Button("Stop using Cloudflare", role: .destructive) { vault.startAgain() } } message: {
            Text("Eevee stops using the keys on your Cloudflare, and asks for each one on this Mac.")
        }
    }
}
