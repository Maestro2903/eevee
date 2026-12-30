import SwiftUI

struct SetupView: View {
    let model: EeveeModel
    private var ring: KeyRing { model.ring }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 10) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 72, height: 72).padding(.leading, -6).accessibilityHidden(true)
                    Text("Make Eevee yours").font(.ui(30, .semibold)).tracking(-0.4)
                    Text("Choose what it thinks with and what it speaks with. Your keys stay in this Mac’s keychain, and you pay those companies directly. There’s no account to make with Eevee.")
                        .foregroundStyle(.secondary).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                }
                Minds(ring: ring)
                VStack(alignment: .leading, spacing: 10) {
                    Text("On your iPhone too").font(.ui(17, .semibold))
                    Text(ring.enough ? "You can also do this later, in Settings." : "When the two above work. You can also do this later, in Settings.").foregroundStyle(.secondary)
                    KeyPanel { PhoneSetup(model: model) }.padding(.top, 4).opacity(ring.enough ? 1 : 0.45).disabled(!ring.enough)
                }
                HStack(spacing: 14) {
                    Button("Start using Eevee") { withAnimation(.fluid) { model.introducing = false } }.buttonStyle(InkButton()).disabled(!ring.enough || model.setup != .ready)
                    if ring.enough, model.setup == .starting { ProgressView().controlSize(.small) }
                    if case .failed(let why) = model.setup { Button("Try again") { model.retry() }.buttonStyle(QuietButton()); Text(why).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
                }
            }
            .frame(maxWidth: 560, alignment: .leading).padding(.horizontal, 28).padding(.vertical, 56).frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize).defaultScrollAnchor(.center, for: .alignment)
        .animation(.fluid, value: ring.state).animation(.fluid, value: ring.relay).animation(.fluid, value: model.phoneCode).animation(.fluid, value: ring.moved)
        .overlay(alignment: .bottom) {
            if let moved = ring.moved { Text(moved).padding(.horizontal, 18).frame(height: 42).glassEffect(.regular, in: .capsule).padding(.bottom, 20).transition(.fluid(from: 0.94, anchor: .bottom)) }
        }
    }
}

struct KeyPanel<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }.frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.panel.opacity(0.8), in: .rect(cornerRadius: 16, style: .continuous)).clipShape(.rect(cornerRadius: 16, style: .continuous))
    }
}

private struct Line: View { var body: some View { Color.hairline.frame(height: 1).padding(.leading, 62) } }

private struct KeyTile: View {
    let logo: String
    var body: some View { Logo(name: logo, size: 18).foregroundStyle(Color.ink).frame(width: 34, height: 34).background(.primary.opacity(0.09), in: .rect(cornerRadius: 10, style: .continuous))
    }
}

private struct Works: View {
    var text = "Works"
    var body: some View {
        HStack(spacing: 7) {
            Icon("checkmark", size: 12).foregroundStyle(Color.page).frame(width: 18, height: 18).background(Color.allowed, in: .circle)
            Text(text).fontWeight(.medium).foregroundStyle(Color.allowed)
        }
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
            HStack(spacing: 8) {
                SecureField("Your \(service.name) \(service == .cloudflare ? "token" : "key")", text: $key, prompt: Text("Paste it here"))
                    .labelsHidden().textFieldStyle(.plain).onSubmit(send)
                if clean.isEmpty {
                    Button("Paste") { key = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }.buttonStyle(.plain).fontWeight(.medium)
                } else {
                    Text(Service.hint(clean)).foregroundStyle(.secondary).monospaced().font(.ui(12.5))
                    IconButton("dismiss", "Clear", size: 13) { key = "" }
                }
            }
            .padding(.leading, 12).padding(.trailing, clean.isEmpty ? 12 : 4).frame(height: 38)
            .background(Color.page, in: .rect(cornerRadius: 10, style: .continuous)).overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.hairline) }
            HStack(spacing: 8) {
                Button(action, action: send).buttonStyle(InkButton()).disabled(clean.isEmpty)
                Button { NSWorkspace.shared.open(service.page) } label: { HStack(spacing: 5) { Text(get); Icon("arrow_up_right", size: 13) } }.buttonStyle(QuietButton())
            }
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
    var more = false

    var body: some View {
        if more { VStack(spacing: 0) { thinking; Line(); speaking } } else { VStack(spacing: 12) { KeyPanel { thinking }; KeyPanel { speaking } } }
    }

    private var thinking: some View {
        VStack(spacing: 0) {
            Choose(title: "Thinks with", about: "Understands you, writes and decides what to do", all: Service.minds, chosen: ring.mind) { ring.mind = $0 }
            Line()
            KeyRow(ring: ring, service: ring.mind).id(ring.mind)
            if more, ring.works(ring.mind) { Line(); ModelRow(ring: ring, service: ring.mind).id(ring.mind) }
        }
        .animation(.fluid, value: ring.mind)
    }

    private var speaking: some View {
        VStack(spacing: 0) {
            Choose(title: "Hears and speaks with", about: "Turns your voice into words, and answers aloud", all: Service.speakers, chosen: ring.speech) { ring.speech = $0 }
            Line()
            KeyRow(ring: ring, service: ring.speech).id(ring.speech)
        }
        .animation(.fluid, value: ring.speech)
    }
}

struct KeyRow: View {
    let ring: KeyRing
    let service: Service
    @State private var changing = false
    @State private var pasting = false

    private func told(_ hint: String) -> String {
        switch service {
        case .own: hint
        case .chatgpt: "\(hint.isEmpty ? "Signed in" : hint). Eevee uses your ChatGPT plan, and you manage that in ChatGPT’s settings."
        default: "Your key ends in \(hint)"
        }
    }

    private var state: KeyRing.State { ring.state[service] ?? .none }
    private var works: Bool { if case .works = state { !changing } else { false } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 13) {
                KeyTile(logo: service.logo)
                VStack(alignment: .leading, spacing: 3) {
                    Text(service.name).fontWeight(.medium)
                    if works, case .works(let hint) = state { Text(told(hint)).lineLimit(2).font(.ui(12.5)).foregroundStyle(.secondary) } else { Text(service.about).font(.ui(12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                }
                Spacer(minLength: 8)
                if works { Works().frame(height: 34); Button("Change") { changing = true }.buttonStyle(QuietButton()) }
                else if state == .checking {
                    HStack(spacing: 9) {
                        ProgressView().controlSize(.small); Text(service.signsIn ? "Waiting for your browser" : "Checking").foregroundStyle(.secondary)
                        if service.signsIn { Button("Cancel") { ring.stopSigningIn(service) }.buttonStyle(QuietButton()) }
                    }.frame(height: 34).transition(.opacity)
                }
            }
            if !works, state != .checking {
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
                .padding(.leading, 47).transition(.opacity)
            }
        }
        .padding(15).onDisappear { ring.keep(service) }.onChange(of: state) { if case .works = state { changing = false } }
        .animation(.fluid, value: changing).accessibilityElement(children: .contain)
    }
}

private struct OwnFields: View {
    let ring: KeyRing
    @State private var address = ""
    @State private var key = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            box { TextField("Address", text: $address, prompt: Text("http://localhost:11434/v1")).onSubmit(go) }
            box { SecureField("Key", text: $key, prompt: Text("Its key, if it has one")).onSubmit(go) }
            HStack(spacing: 8) {
                Button("Connect", action: go).buttonStyle(InkButton()).disabled(address.isEmpty)
                Button { NSWorkspace.shared.open(Service.own.page) } label: { HStack(spacing: 5) { Text("How with Ollama"); Icon("arrow_up_right", size: 13) } }.buttonStyle(QuietButton())
            }
        }
        .onAppear { address = ring.own.address }
    }

    private func go() { ring.setOwn(address, key: key.trimmingCharacters(in: .whitespacesAndNewlines)) }

    private func box(_ field: () -> some View) -> some View {
        field().labelsHidden().textFieldStyle(.plain).padding(.horizontal, 12).frame(height: 38)
            .background(Color.page, in: .rect(cornerRadius: 10, style: .continuous)).overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.hairline) }
    }
}

struct PhoneSetup: View {
    let model: EeveeModel
    private var ring: KeyRing { model.ring }
    private var connected: Phones.One? { model.phones.items.last }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 13) {
                KeyTile(logo: "cloudflare")
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.phones.ready ? connected?.name ?? "Your relay is ready" : "Cloudflare").fontWeight(.medium)
                    Text(detail).font(.ui(12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if connected != nil { Works(text: "Added").frame(height: 34) }
            }
            Group {
                switch ring.relay {
                case .setting(let now): steps(now)
                case .choosing(let all): choose(all)
                case .failed(let why):
                    Text(why).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                    if ring.hasToken { Button("Try again") { ring.again(.cloudflare) }.buttonStyle(QuietButton()) }
                    KeyField(service: .cloudflare, get: "Get a token", action: "Set it up") { ring.take($0, for: .cloudflare) }
                case .idle, .ready:
                    if !model.phones.ready {
                        if ring.relay == .ready { HStack(spacing: 9) { ProgressView().controlSize(.small); Text("Getting the code").foregroundStyle(.secondary) } } else {
                            Text(Service.cloudflare.steps).font(.ui(13)).foregroundStyle(.secondary).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                            KeyField(service: .cloudflare, get: "Get a token", action: "Set it up") { ring.take($0, for: .cloudflare) }
                        }
                    } else if !model.phoneCode.isEmpty { PairCode(code: model.phoneCode) { model.dropCode() } } else if connected == nil {
                        Button("Show the code") { model.addPhone() }.buttonStyle(InkButton())
                    }
                }
            }
            .padding(.leading, model.phoneCode.isEmpty ? 47 : 0).transition(.opacity)
        }
        .padding(15).onDisappear { model.dropCode() }
    }

    private var detail: String {
        if connected != nil { return "It uses the keys on this Mac, so there’s nothing to type on it." }
        if model.phones.ready { return model.phoneCode.isEmpty ? "Open Eevee on your iPhone and scan the code." : "Scan this with Eevee on your iPhone, or with its Camera." }
        return Service.cloudflare.about + " What you say is encrypted, so Cloudflare can’t read it. The token is forgotten when Eevee closes, and never saved."
    }

    private func steps(_ now: RelaySetup.Step) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(RelaySetup.Step.allCases, id: \.self) { step in
                HStack(spacing: 10) {
                    ZStack {
                        if step.rawValue < now.rawValue { Icon("checkmark", size: 14).foregroundStyle(Color.allowed).transition(.fluid(from: 0.5)) }
                        else if step == now { ProgressView().controlSize(.small) }
                        else { Circle().fill(.primary.opacity(0.18)).frame(width: 6, height: 6) }
                    }
                    .frame(width: 18, height: 18)
                    Text(step.name).foregroundStyle(step.rawValue <= now.rawValue ? .primary : .secondary)
                }
            }
        }
    }

    private func choose(_ all: [RelaySetup.Account]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("This token can see more than one account. Where should the relay go?")
            ForEach(all) { one in Button(one.name) { ring.choose(one) }.buttonStyle(QuietButton()) }
        }
    }
}

struct PairCode: View {
    let code: String
    let cancel: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            if let picture = PhonePage<EmptyView, EmptyView>.picture(of: code) {
                Image(nsImage: picture).interpolation(.none).resizable().frame(width: 208, height: 208).padding(14)
                    .background(.white, in: .rect(cornerRadius: 22, style: .continuous)).accessibilityLabel("The code to scan with your iPhone")
            }
            Text("It works once, for five minutes. Anyone who scans it can talk to Eevee as you, so don’t share a picture of it.")
                .font(.ui(12.5)).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 330).fixedSize(horizontal: false, vertical: true)
            Button("Cancel", action: cancel).buttonStyle(QuietButton())
        }
        .frame(maxWidth: .infinity).padding(.vertical, 8)
    }
}

struct KeysPart<Group: View>: View {
    let model: EeveeModel
    let group: (_ title: String, _ note: String, _ content: AnyView) -> Group
    @State private var spotify = SpotifyID.read()
    @State private var wrong = false

    var body: some View {
        group("Thinking and speaking", "Kept in this Mac’s keychain, and sent only to the company each belongs to. Checking a key uses it once, for a tiny fraction of a cent.", AnyView(Minds(ring: model.ring, more: true)))
        group("For your iPhone", "", AnyView(PhoneSetup(model: model)))
        group("If you want them", "", AnyView(VStack(spacing: 0) {
            row("gmail", "Gmail", model.mailAddress.isEmpty ? "An app password from your Google account." : model.mailAddress, lit: !model.mailAddress.isEmpty) {
                if model.mailAddress.isEmpty { Button("Add") { model.place = .mail }.buttonStyle(QuietButton()) } else { Works() }
            }
            Line()
            row("spotify", "Spotify", wrong ? "That isn’t a Client ID. It’s 32 letters and numbers, on your app’s page." : spotify.isEmpty ? "The Client ID of an app you make there. Its Redirect URI is http://127.0.0.1:8765/callback" : "Your Client ID ends in \(Service.hint(spotify))", lit: model.spotifyConnected, wrong: wrong) {
                if model.spotifyConnected { Works() } else {
                    HStack(spacing: 8) {
                        Button { NSWorkspace.shared.open(URL(string: "https://developer.spotify.com/dashboard")!) } label: { HStack(spacing: 5) { Text("Get one"); Icon("arrow_up_right", size: 13) } }.buttonStyle(QuietButton())
                        Button(spotify.isEmpty ? "Paste" : "Paste another") { pasteSpotify() }.buttonStyle(QuietButton())
                        if !spotify.isEmpty { Button("Connect") { model.connectSpotify() }.buttonStyle(InkButton()) }
                    }
                }
            }
        }))
    }

    private func row(_ icon: String, _ title: String, _ detail: String, lit: Bool, wrong: Bool = false, @ViewBuilder control: () -> some View) -> some View {
        HStack(spacing: 13) {
            KeyTile(logo: icon)
            VStack(alignment: .leading, spacing: 2) { Text(title); Text(detail).font(.ui(12.5)).foregroundStyle(wrong ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
            Spacer(minLength: 10)
            control().fixedSize()
        }
        .padding(.horizontal, 15).padding(.vertical, 11)
    }

    private func pasteSpotify() {
        let id = (NSPasteboard.general.string(forType: .string) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        wrong = !SpotifyID.write(id)
        if !wrong { spotify = id; Task { await model.launch(again: true) } }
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
