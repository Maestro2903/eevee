import SwiftUI
import UniformTypeIdentifiers

struct ToolsPart: View {
    @Bindable var model: EeveeModel
    @State private var opened: String?
    @State private var pasted = ""
    @State private var name = ""
    @State private var problem: String?
    @State private var asking: Asked?
    @State private var removing: Plug?

    private struct Asked: Identifiable { let id = UUID(); let plugs: [Plug], note: String }
    private var plugs: Plugs { model.plugs }

    var body: some View {
        BrowsePart(place: model.browsePlace)
        if !plugs.all.isEmpty {
            Group_(title: "Connected") {
                ForEach(plugs.all) { one in
                    if one.id != plugs.all.first?.id { Rule(inset: 62) }
                    row(one)
                }
            }
            .animation(.fluid, value: plugs.all).animation(.fluid, value: opened).animation(.fluid, value: plugs.states)
        }
        let left = Plug.known.filter { k in !plugs.all.contains { $0.name == k.plug.name } }
        if !left.isEmpty {
            Group_(title: "Popular") {
                ForEach(left) { k in
                    if k.id != left.first?.id { Rule(inset: 62) }
                    Setting(title: k.plug.name, icon: "blocks", logo: k.plug.logo) { Button("Add") { add([k.plug], k.note) }.buttonStyle(QuietButton()).accessibilityLabel("Add \(k.plug.name)") }
                }
            }
        }
        Group_(title: "Any other", note: "Works with any MCP server.") {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Address, command or settings").font(.ui(13, .medium))
                    TextField("Address, command or settings", text: $pasted, prompt: Text("https://mcp.example.com/mcp"), axis: .vertical).textFieldStyle(.plain).labelsHidden().font(.system(size: 12.5, design: .monospaced)).lineLimit(1...8)
                        .padding(11).background(Color.page, in: .rect(cornerRadius: 10, style: .continuous)).overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(problem == nil ? Color.hairline : .red.opacity(0.75)).allowsHitTesting(false) }
                    if let problem { Text(problem).font(.ui(12.5)).foregroundStyle(.red) }
                }
                InputBox(label: "Name", prompt: "What you’ll call it", text: $name)
                Button("Connect") {
                    do throws(Plug.Unclear) { add(try Plug.read(pasted, name: name), "") } catch { problem = error.words }
                }
                .buttonStyle(InkButton()).disabled(pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(15)
        }
        .onChange(of: pasted) { problem = nil }
        .confirmationDialog(asking.map { "Run \($0.plugs.map(\.name).formatted(.list(type: .and))) on this Mac?" } ?? "", isPresented: .init(get: { asking != nil }, set: { if !$0 { asking = nil } }), presenting: asking) { a in
            Button("Run and connect") { finish(a.plugs) }
        } message: { a in Text(a.plugs.filter { $0.command != nil }.map { ([$0.runs ?? ""] + $0.sets).joined(separator: "\n") }.joined(separator: "\n\n") + "\n\nIt can do anything you can do on this Mac. Go on only if you trust it." + (a.note.isEmpty ? "" : "\n\n" + a.note)) }
        .confirmationDialog("Remove \(removing?.name ?? "")?", isPresented: .init(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { one in
            Button("Remove", role: .destructive) { plugs.remove(one) }
        } message: { _ in Text("Eevee forgets its sign-in too.") }
    }

    private func add(_ new: [Plug], _ note: String) { if new.contains(where: { $0.command != nil }) { asking = Asked(plugs: new, note: note) } else { finish(new) } }
    private func finish(_ new: [Plug]) { plugs.add(new); (pasted, name, asking) = ("", "", nil) }

    @ViewBuilder private func row(_ one: Plug) -> some View {
        let state = plugs.states[one.id], tools = plugs.tools[one.id] ?? []
        Setting(title: one.name, detail: plugs.says(one), icon: "blocks", logo: one.logo, lit: state == .on && one.on) {
            HStack(spacing: 10) {
                if one.on, state == .sign_in || state == .failed && one.url != nil { Button(state == .sign_in ? "Sign in" : "Try again") { plugs.signIn(one) }.buttonStyle(QuietButton()) }
                if one.on, state == .starting || state == .signing || state == nil { ProgressView().controlSize(.small) }
                IconButton("chevron_down", opened == one.id ? "Show less" : "Show its tools", size: 15) { opened = opened == one.id ? nil : one.id }.rotationEffect(.degrees(opened == one.id ? 180 : 0))
                Toggle(one.name, isOn: .init(get: { one.on }, set: { plugs.turn(one, $0) })).labelsHidden().toggleStyle(InkToggle())
            }
        }
        if opened == one.id {
            VStack(alignment: .leading, spacing: 12) {
                Text(([one.runs ?? one.url ?? ""] + one.sets).joined(separator: "\n")).font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(8)
                ForEach(tools) { t in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(t.title).font(.ui(13.5, .medium))
                            if !t.about.isEmpty { Text(t.about).font(.ui(12.5)).foregroundStyle(.secondary).lineLimit(2) }
                        }
                        Spacer(minLength: 8)
                        if t.reads { Text("Only reads").font(.ui(12.5)).foregroundStyle(.secondary).padding(.trailing, 4) } else {
                            Choice(t.title, .init(get: { one.allowed.contains(t.mark) }, set: { plugs.allow(one, t, $0) }), [(false, "Asks first"), (true, "Allowed")])
                        }
                    }
                }
                Button("Remove \(one.name)") { removing = one }.buttonStyle(QuietButton())
            }
            .padding(.leading, 62).padding(.trailing, 15).padding(.bottom, 16).transition(.opacity)
        }
    }
}

private struct BrowsePart: View {
    @Bindable var place: BrowsePlace
    @State private var key = ""

    var body: some View {
        Group_(title: "Browsing", note: place.cloud ? "Pages, and what’s typed into them, go through Browserbase." : "") {
            Setting(title: "Where Eevee browses", icon: "globe") { Choice("Where Eevee browses", $place.cloud, [(false, "This Mac"), (true, "Browserbase")]) }
            if place.cloud {
                Rule(inset: 62)
                switch place.state {
                case .on(let used):
                    Setting(title: "Browserbase", detail: used.map { $0 == 1 ? "1 minute used" : "\($0) minutes used" } ?? "", logo: "browserbase") { Button("Remove key") { Task { await place.remove() } }.buttonStyle(QuietButton()) }
                    Rule(inset: 62)
                    Setting(title: "Stay signed in", detail: "Browserbase keeps your sign-ins until you turn this off.", icon: "lock_closed") { Toggle("Stay signed in", isOn: $place.stays).labelsHidden().toggleStyle(InkToggle()) }
                    if let why = place.trouble { Text(why).font(.ui(13)).foregroundStyle(.red).padding(.horizontal, 15).padding(.bottom, 12) }
                case .checking: HStack(spacing: 10) { ProgressView().controlSize(.small); Text("Checking").foregroundStyle(.secondary) }.padding(15)
                default:
                    VStack(alignment: .leading, spacing: 10) {
                        InputBox(label: "Your Browserbase key", prompt: "Paste it here", text: $key, secret: true, problem: { if case .problem(let why) = place.state { why } else { nil } }(), onSubmit: use)
                        HStack(spacing: 8) {
                            Button("Check", action: use).buttonStyle(InkButton()).disabled(InputBox.tidy(key).isEmpty)
                            Button { NSWorkspace.shared.open(URL(string: "https://www.browserbase.com/settings")!) } label: { HStack(spacing: 5) { Text("Get a key"); Icon("arrow_up_right", size: 13) } }.buttonStyle(QuietButton())
                        }
                    }
                    .padding(15)
                }
            }
        }
        .animation(.fluid, value: place.cloud).animation(.fluid, value: place.state)
        .task(id: place.cloud) { if place.cloud { await place.look() } }
    }

    private func use() {
        let new = InputBox.tidy(key)
        guard !new.isEmpty else { return }
        Task { await place.take(new); if case .on = place.state { key = "" } }
    }
}

struct SkillsPart: View {
    @Bindable var model: EeveeModel
    @State private var link = ""
    @State private var choosing = false
    @State private var removing: Skill?

    var body: some View {
        if let one = model.editingSkill { SkillEditor(model: model, skill: one).id(one.id + one.name).transition(.fluid) } else {
            Group_(title: "Your skills", note: "You can also say “learn this as a skill”.") {
                ForEach(model.skills) { one in
                    if one.id != model.skills.first?.id { Rule(inset: 62) }
                    Setting(title: one.name, detail: one.about, icon: "skill") {
                        HStack(spacing: 6) {
                            IconButton("edit", "Change \(one.name)", size: 15) { model.editingSkill = one }
                            IconButton("delete", "Remove \(one.name)", size: 15) { removing = one }
                            Toggle(one.name, isOn: .init(get: { one.on }, set: { model.turn(skill: one, $0) })).labelsHidden().toggleStyle(InkToggle()).padding(.leading, 4)
                        }
                    }
                }
                if !model.skills.isEmpty { Rule() }
                HStack(spacing: 8) {
                    Button("Write one") { model.editingSkill = Skill() }.buttonStyle(InkButton())
                    Button("Add a folder or file") { choosing = true }.buttonStyle(QuietButton())
                }
                .padding(15)
            }
            .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder, .plainText, .init(filenameExtension: "md") ?? .text]) { if case .success(let url) = $0 { model.bring(skill: url) } }
            .confirmationDialog("Remove “\(removing?.name ?? "")”?", isPresented: .init(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { one in
                Button("Remove", role: .destructive) { model.remove(skill: one) }
            } message: { _ in Text("Its folder goes to the Trash.") }
            let ideas = Skill.ideas.filter { i in !model.skills.contains { $0.name == i.name } }
            if !ideas.isEmpty {
                Group_(title: "Ideas") {
                    ForEach(ideas, id: \.name) { one in
                        if one.name != ideas.first?.name { Rule(inset: 62) }
                        Setting(title: one.name, detail: one.about, icon: "skill") { Button("Look") { model.editingSkill = one }.buttonStyle(QuietButton()).accessibilityLabel("Look at \(one.name)") }
                    }
                }
            }
            Group_(title: "From GitHub", note: "A folder with a SKILL.md.") {
                HStack(spacing: 8) {
                    InputBox(label: "Link", prompt: "https://github.com/…", text: $link, showsLabel: false, code: true) { model.fetch(skill: link) }
                    Button("Look") { model.fetch(skill: link) }.buttonStyle(QuietButton()).disabled(link.isEmpty)
                }
                .padding(15)
            }
            if let problem = model.skillProblem { Text(problem).foregroundStyle(.red).padding(.horizontal, 4) }
        }
    }
}

private struct SkillEditor: View {
    let model: EeveeModel
    @State var skill: Skill

    var body: some View {
        Group_(title: skill.id.isEmpty ? "New skill" : "Change skill") {
            VStack(alignment: .leading, spacing: 16) {
                InputBox(label: "Name", prompt: "Weekly report", text: $skill.name)
                InputBox(label: "When to use it", prompt: "When I ask for my weekly report", text: $skill.about)
                VStack(alignment: .leading, spacing: 6) {
                    Text("How to do it").font(.ui(13, .medium))
                    TextEditor(text: $skill.how).font(.ui(14)).lineSpacing(3).scrollContentBackground(.hidden).padding(.horizontal, 7).padding(.vertical, 10).frame(minHeight: 200, maxHeight: 380)
                        .background(Color.page, in: .rect(cornerRadius: 10, style: .continuous)).overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.hairline).allowsHitTesting(false) }.accessibilityLabel("How to do it")
                }
                if let problem = model.skillProblem { Text(problem).foregroundStyle(.red) }
                HStack(spacing: 8) {
                    Button(skill.id.isEmpty ? "Add skill" : "Save") { model.save(skill: skill) }.buttonStyle(InkButton()).disabled(!skill.ready)
                    Button("Cancel") { model.editingSkill = nil }.buttonStyle(QuietButton())
                }
            }
            .padding(15)
        }
    }
}
