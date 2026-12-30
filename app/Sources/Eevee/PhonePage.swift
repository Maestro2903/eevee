import CoreImage.CIFilterBuiltins
import SwiftUI

struct Phones: Equatable {
    struct One: Equatable, Identifiable {
        let id, name: String
        let on: Bool
        var shell = false, files = false, keys = false, google = false, open = false
    }
    var ready = false, connected = false, agents = false, problem = "", items: [One] = []

    init(_ e: [String: Any]) {
        (ready, connected, problem) = (e["ready"] as? Bool ?? false, e["connected"] as? Bool ?? false, e["problem"] as? String ?? "")
        agents = e["agents"] as? Bool ?? false
        items = (e["items"] as? [[String: Any]] ?? []).compactMap {
            guard let id = $0["id"] as? String, let name = $0["name"] as? String else { return nil }
            return One(id: id, name: name, on: $0["on"] as? Bool ?? false, shell: $0["shell"] as? Bool ?? false, files: $0["files"] as? Bool ?? false, keys: $0["keys"] as? Bool ?? false, google: $0["google"] as? Bool ?? false, open: $0["open"] as? Bool ?? false)
        }
    }
}

struct PhonePage<Group: View, Line: View>: View {
    let model: EeveeModel
    let group: (_ title: String, _ note: String, _ content: AnyView) -> Group
    let line: (_ icon: String, _ title: String, _ detail: String, _ lit: Bool, _ control: AnyView) -> Line
    @State private var removing: Phones.One?
    @State private var asking = false

    var body: some View {
        let phones = model.phones
        VStack(alignment: .leading, spacing: 26) {
            if !phones.items.isEmpty {
                ForEach(phones.items) { phone in
                    group("", note(phone), AnyView(VStack(spacing: 0) {
                        line("phone", phone.name, phone.on ? "Connected now" : "Not connected", phone.on, AnyView(Button("Remove") { removing = phone }.buttonStyle(QuietButton())))
                        Color.hairline.frame(height: 1).padding(.leading, 62).padding(.trailing, 15)
                        line("power", "Works without this Mac", phone.keys ? "On. It has a copy of your \(model.ring.mind.name) and \(model.ring.speech.name) keys" : "Talk to Eevee on it while this Mac sleeps", phone.keys, given(phone, "keys", phone.keys))
                        Color.hairline.frame(height: 1).padding(.leading, 62).padding(.trailing, 15)
                        if model.google.access != nil {
                            line("mail", "Google", phone.google ? "It can use your Gmail and calendar without this Mac" : "Gmail and calendar on it while this Mac sleeps", phone.google, given(phone, "google", phone.google))
                            Color.hairline.frame(height: 1).padding(.leading, 62).padding(.trailing, 15)
                        }
                        line("folder", "Files", "Look at and play what’s on this Mac. It can’t change anything", phone.files, given(phone, "files", phone.files))
                        Color.hairline.frame(height: 1).padding(.leading, 62).padding(.trailing, 15)
                        line("window_console", "Terminal", phone.open ? "Open now" : "Run commands on this Mac", phone.shell, given(phone, "shell", phone.shell))
                    }))
                }
            }
            if !phones.items.isEmpty {
                group("Staying in reach", "A sleeping Mac can’t be reached from your iPhone. The screen still turns off.", AnyView(
                    line("power", "Keep this Mac awake", model.stayAwake == .always ? "On battery too, which empties it sooner" : model.stayAwake == .plugged ? "And on battery while your iPhone is using Eevee" : "Your iPhone loses it when this Mac sleeps", false, AnyView(
                        Choice("Keep this Mac awake", .init(get: { model.stayAwake }, set: { model.stayAwake = $0 }), StayAwake.allCases.map { ($0, $0.rawValue) })))))
                LidGroup(model: model) { title, note, content in group(title, note, content) }
            }
            if !phones.ready { setUp } else if model.phoneCode.isEmpty { add(phones); cloud(phones) } else { scan }
        }
        .animation(.fluid, value: phones).animation(.fluid, value: model.phoneCode)
        .task {
            model.askPhones()
            if UserDefaults.demo, ProcessInfo.processInfo.environment["EEVEE_DEMO_PAIR"] != nil { model.addPhone() }
            if UserDefaults.demo, ProcessInfo.processInfo.environment["EEVEE_DEMO_PHONE"] != nil {
                try? await Task.sleep(for: .seconds(0.5))
                model.phones = Phones(["ready": true, "connected": true, "items": [["id": "a", "name": "iPhone", "on": true, "files": true, "shell": true, "keys": true]]])
            }
        }
        .onDisappear { model.dropCode() }
        .confirmationDialog("Remove \(removing?.name ?? "this iPhone")?", isPresented: .init(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { phone in
            Button("Remove", role: .destructive) { model.removePhone(phone.id) }
        } message: { _ in Text("It can’t reach Eevee any more until you add it again.") }
    }

    private func note(_ phone: Phones.One) -> String {
        [phone.keys ? "The keys went there encrypted, and stay in its keychain. Turning this off deletes them the next time it connects. If you lose the iPhone, make new keys." : "",
         phone.shell ? "What’s typed in the terminal runs at once, as you, without asking here." : ""].filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func given(_ phone: Phones.One, _ what: String, _ on: Bool) -> AnyView {
        AnyView(Toggle(what == "shell" ? "Terminal" : what == "keys" ? "Works without this Mac" : what == "google" ? "Google" : "Files", isOn: .init(get: { on }, set: { model.give(phone, what, $0) })).labelsHidden().toggleStyle(InkToggle()))
    }

    private var setUp: some View { group("", "", AnyView(PhoneSetup(model: model))) }

    private func add(_ phones: Phones) -> some View {
        group("", phones.problem.isEmpty ? phones.agents ? "Your Mac has to be on and awake. Your accounts stay on it, and so do your keys, except the Claude key for cloud agents." : "Your Mac has to be on and awake. Your keys and accounts stay on it." : phones.problem, AnyView(
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(phones.items.isEmpty ? "Talk to Eevee from anywhere" : "Add another iPhone").font(.ui(phones.items.isEmpty ? 17 : 14, phones.items.isEmpty ? .semibold : .medium))
                    Text("Open Eevee on your iPhone and scan the code shown here.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Button("Add iPhone") { model.addPhone() }.buttonStyle(InkButton()).fixedSize()
            }
            .padding(18)))
    }

    private func cloud(_ phones: Phones) -> some View {
        let ring = model.ring
        return group("Cloud agents", phones.agents
              ? "Turning it off takes the key away again. Say “in the cloud” when you ask for something, or type it on your iPhone while this Mac sleeps. They search the web, and never see this Mac’s files."
              : "They go on working while this Mac sleeps. For that, your Claude key is put on your Cloudflare account as a secret. What you give them can be read there, until this Mac collects it.", AnyView(
            VStack(alignment: .leading, spacing: 0) {
                line("globe", "Research in the cloud", phones.agents ? "On. Your Claude key is saved on your Cloudflare account" : "An agent looks things up. To talk to Eevee, use Works without this Mac", phones.agents, AnyView(SwiftUI.Group {
                    if ring.agentsBusy { ProgressView().controlSize(.small) }
                    else if ring.hasToken { Button(phones.agents ? "Turn off" : "Turn on") { ring.agents(!phones.agents) }.buttonStyle(QuietButton()) }
                    else { Button(asking ? "Cancel" : phones.agents ? "Turn off" : "Turn on") { asking.toggle() }.buttonStyle(QuietButton()) }
                }))
                if asking, !ring.hasToken, !ring.agentsBusy {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Eevee doesn’t keep your Cloudflare token, so it needs one for this. \(Service.cloudflare.steps)").font(.ui(13)).foregroundStyle(.secondary).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                        KeyField(service: .cloudflare, get: "Get a token", action: phones.agents ? "Turn off" : "Put my Claude key there and turn on") { ring.agents(!phones.agents, with: $0) }
                    }
                    .padding(.leading, 62).padding(.trailing, 15).padding(.bottom, 15).transition(.opacity)
                }
                if let why = ring.agentsProblem { Text(why).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true).padding(.leading, 62).padding(.trailing, 15).padding(.bottom, 15) }
            }
            .animation(.fluid, value: asking).animation(.fluid, value: ring.agentsBusy)))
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
