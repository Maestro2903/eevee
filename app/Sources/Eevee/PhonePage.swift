import CoreImage.CIFilterBuiltins
import SwiftUI

struct Phones: Equatable {
    struct One: Equatable, Identifiable {
        let id, name: String
        let on: Bool
        var android = false
        var shell = false, files = false, keys = false, google = false, chats = false, logins = false, open = false
    }
    var ready = false, connected = false, agents = false, mind = Service.claude, problem = "", items: [One] = [], leaving: [String] = []

    init(_ e: [String: Any]) {
        (ready, connected, problem) = (e["ready"] as? Bool ?? false, e["connected"] as? Bool ?? false, e["problem"] as? String ?? "")
        agents = e["agents"] as? Bool ?? false
        leaving = (e["leaving"] as? [[String: Any]] ?? []).map {
            let what = ($0["what"] as? [String] ?? []).compactMap { ["jobs": "cloud agents", "google": "Google", "keys": "your keys"][$0] }
            return "\($0["name"] as? String ?? "A phone") can still use \(what.formatted(.list(type: .and))) until your Cloudflare answers. Eevee keeps trying."
        }
        mind = Service(rawValue: e["mind"] as? String ?? "") ?? .claude
        items = (e["items"] as? [[String: Any]] ?? []).compactMap {
            guard let id = $0["id"] as? String, let name = $0["name"] as? String else { return nil }
            return One(id: id, name: name, on: $0["on"] as? Bool ?? false, android: $0["kind"] as? String == "android", shell: $0["shell"] as? Bool ?? false, files: $0["files"] as? Bool ?? false, keys: $0["keys"] as? Bool ?? false, google: $0["google"] as? Bool ?? false, chats: $0["chats"] as? Bool ?? false, logins: $0["logins"] as? Bool ?? false, open: $0["open"] as? Bool ?? false)
        }
    }
}

struct PhonePage<Group: View, Line: View>: View {
    let model: EeveeModel
    let group: (_ title: String, _ note: String, _ content: AnyView) -> Group
    let line: (_ icon: String, _ title: String, _ detail: String, _ lit: Bool, _ control: AnyView) -> Line
    @State private var removing: Phones.One?
    @State private var asking = false
    @State private var picked: Service?
    @State private var adding = false
    @State private var relayIsOld: Bool?
    @State private var wants = ""

    var body: some View {
        let phones = model.phones
        VStack(alignment: .leading, spacing: 26) {
            if !phones.items.isEmpty {
                ForEach(phones.items) { phone in
                    group("", note(phone), AnyView(VStack(spacing: 0) {
                        line("phone", phone.name, phone.on ? "Connected now" : "Not connected", phone.on, AnyView(Button("Remove") { removing = phone }.buttonStyle(QuietButton())))
                        Color.hairline.frame(height: 1).padding(.leading, 49).padding(.trailing, 15)
                        if !phone.android {
                            line("power", "Works without this Mac", phone.keys ? "Has a copy of your AI and voice keys" : "", phone.keys, given(phone, "keys", phone.keys))
                            Color.hairline.frame(height: 1).padding(.leading, 49).padding(.trailing, 15)
                            if model.google.access != nil {
                                line("mail", "Google", "Gmail and calendar", phone.google, given(phone, "google", phone.google))
                                Color.hairline.frame(height: 1).padding(.leading, 49).padding(.trailing, 15)
                            }
                            line("chat", "Chats", "Also while this Mac is off, locked on your Cloudflare", phone.chats, needsNewest(phone, "chats", "Chats", phone.chats))
                            if wants == "chats", relayIsOld == true { RelayRenewal(model: model, why: "Chats need the newest one. It takes a Cloudflare token, once for all of them. Your phone stays connected.").padding(.leading, 49).padding(.trailing, 16).padding(.bottom, 18) }
                            Color.hairline.frame(height: 1).padding(.leading, 49).padding(.trailing, 15)
                            if !model.lentAccounts.isEmpty || phone.logins {
                                line("account", "Accounts", (model.lentAccounts == ["routines"] ? "Routines" : model.lentAccounts.formatted(.list(type: .and))) + ", also while this Mac is off", phone.logins, needsNewest(phone, "logins", "Accounts", phone.logins))
                                if wants == "logins", relayIsOld == true { RelayRenewal(model: model, why: "Accounts need the newest one. It takes a Cloudflare token, once for all of them. Your phone stays connected.").padding(.leading, 49).padding(.trailing, 16).padding(.bottom, 18) }
                                Color.hairline.frame(height: 1).padding(.leading, 49).padding(.trailing, 15)
                            }
                        }
                        line("folder", "Files", "To look at, not to change", phone.files, given(phone, "files", phone.files))
                        Color.hairline.frame(height: 1).padding(.leading, 49).padding(.trailing, 15)
                        line("window_console", "Terminal", phone.open ? "Open now" : "", phone.shell, given(phone, "shell", phone.shell))
                    }))
                }
            }
            ForEach(phones.leaving, id: \.self) { Text($0).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 15) }
            if !phones.items.isEmpty {
                group("Staying in reach", "", AnyView(
                    line("power", "Keep this Mac awake", model.stayAwake == .always ? "On battery too" : model.stayAwake == .plugged ? "And on battery while your phone is using Eevee" : "Your phone can’t reach a sleeping Mac", false, AnyView(
                        Choice("Keep this Mac awake", .init(get: { model.stayAwake }, set: { model.stayAwake = $0 }), StayAwake.allCases.map { ($0, $0.rawValue) })))))
                LidGroup(model: model) { title, note, content in group(title, note, content) }
            }
            if !phones.ready { setUp } else if model.phoneCode.isEmpty { add(phones); cloud(phones) } else { scan }
            if phones.ready || model.ring.keepsToken { token }
        }
        .animation(.fluid, value: phones).animation(.fluid, value: model.phoneCode)
        .task {
            model.askPhones()
            if UserDefaults.demo, ProcessInfo.processInfo.environment["EEVEE_DEMO_PAIR"] != nil { model.addPhone() }
            if UserDefaults.demo, ProcessInfo.processInfo.environment["EEVEE_DEMO_PHONE"] != nil {
                try? await Task.sleep(for: .seconds(0.5))
                model.phones = Phones(["ready": true, "connected": true, "items": [["id": "a", "name": "iPhone", "on": true, "files": true, "shell": true, "keys": true, "logins": true]]])
            }
        }
        .onDisappear { model.dropCode() }
        .onChange(of: model.ring.relay) { if model.ring.relay == .ready, relayIsOld == true { Task { for _ in 0..<20 { relayIsOld = await model.relayIsOld(for: wants) ?? true; if relayIsOld == false { return }; try? await Task.sleep(for: .seconds(2)) } } } }
        .confirmationDialog("Remove \(removing?.name ?? "this phone")?", isPresented: .init(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { phone in
            Button("Remove", role: .destructive) { model.removePhone(phone.id) }
        } message: { _ in Text("It can’t reach Eevee any more until you add it again.") }
    }

    private func note(_ phone: Phones.One) -> String {
        [phone.keys || phone.logins ? "If you lose the phone, make new keys\(phone.logins ? " and sign in to your accounts again" : "")." : "",
         phone.shell ? "Terminal commands run without asking here." : ""].filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func needsNewest(_ phone: Phones.One, _ what: String, _ name: String, _ on: Bool) -> AnyView {
        AnyView(Toggle(name, isOn: .init(get: { on }, set: { new in
            guard new else { model.give(phone, what, false); return }
            wants = what
            Task { relayIsOld = await model.relayIsOld(for: what); if relayIsOld == false { model.give(phone, what, true) } }
        })).labelsHidden().toggleStyle(InkToggle()))
    }

    private func given(_ phone: Phones.One, _ what: String, _ on: Bool) -> AnyView {
        AnyView(Toggle(what == "shell" ? "Terminal" : what == "keys" ? "Works without this Mac" : what == "google" ? "Google" : what == "chats" ? "Chats" : "Files", isOn: .init(get: { on }, set: { model.give(phone, what, $0) })).labelsHidden().toggleStyle(InkToggle()))
    }

    private var setUp: some View { group("", "", AnyView(PhoneSetup(model: model))) }

    private func add(_ phones: Phones) -> some View {
        group("", phones.problem, AnyView(
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(phones.items.isEmpty ? "Talk to Eevee from anywhere" : "Add another phone").font(.ui(phones.items.isEmpty ? 17 : 14, phones.items.isEmpty ? .semibold : .medium))
                    if phones.items.isEmpty { Text("Open Eevee on your phone, then scan the code.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                }
                Spacer(minLength: 8)
                Button("Add phone") { model.addPhone() }.buttonStyle(InkButton()).fixedSize()
            }
            .padding(18)))
    }

    private var token: some View {
        let ring = model.ring
        return group("Cloudflare token", "", AnyView(
            VStack(alignment: .leading, spacing: 0) {
                line("lock_closed", ring.keepsToken && !adding ? "Saved" : "Not saved", ring.keepsToken && !adding ? "In this Mac’s keychain. Eevee won’t ask again" : "Add it once, and Eevee won’t ask again", ring.keepsToken && !adding, AnyView(SwiftUI.Group {
                    if ring.relay.busy || ring.agentsBusy { EmptyView() }
                    else if ring.keepsToken, !adding { Button("Forget") { ring.forgetToken() }.buttonStyle(QuietButton()) }
                    else { Button(adding ? "Cancel" : "Add") { adding.toggle() }.buttonStyle(QuietButton()) }
                }))
                if adding {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(Service.cloudflare.steps).font(.ui(13)).foregroundStyle(.secondary).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                        RelayRenewal(model: model, action: "Save")
                    }
                    .padding(.leading, 49).padding(.trailing, 16).padding(.bottom, 18).transition(.opacity)
                }
            }
            .animation(.fluid, value: adding).animation(.fluid, value: ring.relay)
            .onChange(of: ring.relay) { if ring.relay == .ready { adding = false } }))
    }

    private func cloud(_ phones: Phones) -> some View {
        let ring = model.ring, who = picked ?? (phones.agents ? phones.mind : ring.agentMind), its = who?.name ?? "AI"
        let all = Service.agents.filter { ring.works($0) || phones.agents && $0 == phones.mind }
        let moving = phones.agents && picked != nil && picked != phones.mind
        return group("Cloud agents", phones.agents
              ? "To use one, say “in the cloud”."
              : "This puts your \(its) key on your Cloudflare account. What you give them can be read there until this Mac collects it.", AnyView(
            VStack(alignment: .leading, spacing: 0) {
                line("cloud", "Research in the cloud", phones.agents ? "Your \(phones.mind.name) key is on your Cloudflare account" : "Works while this Mac sleeps", phones.agents, AnyView(SwiftUI.Group {
                    if ring.agentsBusy { ProgressView().controlSize(.small) }
                    else if ring.hasToken { Button(phones.agents ? "Turn off" : "Turn on") { ring.agents(!phones.agents, as: picked) }.buttonStyle(QuietButton()) }
                    else { Button(asking ? "Cancel" : phones.agents ? "Turn off" : "Turn on") { if asking || phones.agents { picked = nil }; asking.toggle() }.buttonStyle(QuietButton()) }
                }))
                if all.count > 1, let who {
                    HStack {
                        Text("AI provider")
                        Spacer()
                        Choice("AI provider", .init(get: { who }, set: { new in
                            picked = new
                            guard phones.agents else { return }
                            guard new != phones.mind else { (picked, asking, ring.agentsProblem) = (nil, false, nil); return }
                            if ring.hasToken { ring.agents(true, as: new) } else { asking = true }
                        }), all.map { ($0, $0.name) }).disabled(ring.agentsBusy)
                    }
                    .padding(.leading, 49).padding(.trailing, 15).padding(.bottom, 14)
                }
                if asking, !ring.hasToken, !ring.agentsBusy {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("\(Service.cloudflare.steps)").font(.ui(13)).foregroundStyle(.secondary).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                        KeyField(service: .cloudflare, get: "Get a token", action: moving ? "Put my \(its) key there" : phones.agents ? "Turn off" : "Put my \(its) key there and turn on") { ring.agents(moving || !phones.agents, as: picked, with: $0) }
                    }
                    .padding(.leading, 49).padding(.trailing, 15).padding(.bottom, 15).transition(.opacity)
                }
                if let why = ring.agentsProblem { Text(why).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true).padding(.leading, 49).padding(.trailing, 15).padding(.bottom, 15) }
            }
            .animation(.fluid, value: asking).animation(.fluid, value: ring.agentsBusy)
            .onChange(of: ring.agentsBusy) { if !ring.agentsBusy, ring.agentsProblem == nil { (picked, asking) = (nil, false) } }))
    }

    private var scan: some View { group("", "", AnyView(PairCode(code: model.phoneCode) { model.dropCode() }.padding(.vertical, 14))) }

    static func picture(of text: String) -> NSImage? {
        let maker = CIFilter.qrCodeGenerator()
        maker.message = Data(text.utf8)
        maker.correctionLevel = "M"
        guard let made = maker.outputImage, let image = CIContext().createCGImage(made, from: made.extent) else { return nil }
        return NSImage(cgImage: image, size: made.extent.size)
    }
}

struct RelayRenewal: View {
    let model: EeveeModel
    var why = "", action = "Update it"

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !why.isEmpty, !model.ring.hasToken { Text(why).font(.ui(13)).foregroundStyle(.secondary).lineSpacing(2).fixedSize(horizontal: false, vertical: true) }
            switch model.ring.relay {
            case .setting(let now): HStack(spacing: 8) { ProgressView().controlSize(.small); Text(now.name).foregroundStyle(.secondary) }
            case .choosing(let all):
                Text("Which account is it on?").foregroundStyle(.secondary)
                ForEach(all) { one in Button(one.name) { model.ring.choose(one) }.buttonStyle(QuietButton()) }
            default:
                if case .failed(let why) = model.ring.relay { Text(why).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
                if model.ring.hasToken { Button("Try again") { Task { await model.ring.renew(evenIfAnothers: true) } }.buttonStyle(QuietButton()) }
                if !model.ring.hasToken || model.ring.relay.failed { KeyField(service: .cloudflare, get: "Get a token", action: action) { model.ring.take($0, for: .cloudflare) } }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task { if model.ring.hasToken { switch model.ring.relay { case .idle, .ready: await model.ring.renew(); default: break } } }
    }
}
