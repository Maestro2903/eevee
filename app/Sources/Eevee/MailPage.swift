import SwiftUI

struct MailPage: View {
    @Bindable var model: EeveeModel
    @State private var query = ""
    @State private var narrow = false
    @State private var keys = KeyListener()
    @State private var opening: Task<Void, Never>?
    @FocusState private var focused: Bool

    private var reading: Bool { model.letter != nil || model.draft != nil }

    var body: some View {
        VStack(spacing: 0) {
            Header(title: "Mail") {
                if !model.mailAddress.isEmpty {
                    IconButton("arrow_clockwise", "Check for new email") { model.loadMail(query) }
                    IconButton("compose", "Write an email") { model.closeLetter(); model.draft = Draft() }
                }
            }
            if model.mailAddress.isEmpty {
                ScrollView { GmailForm(model: model).frame(maxWidth: 380).padding(24).frame(maxWidth: .infinity) }
            } else if narrow {
                if reading { reader } else { list }
            } else {
                Beside {
                    list
                    Rectangle().fill(Color.hairline).frame(width: 1)
                    if reading { reader } else { Blank(text: "Choose an email to read it here.") }
                }
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width < 640 } action: { narrow = $0 }
        .animation(.fluid, value: model.letters.map(\.id)).animation(.fluid, value: narrow).animation(.fluid, value: narrow && reading).steadyWhileDragging()
        .focusable().focusEffectDisabled().focused($focused)
        .onAppear {
            focused = true
            keys.listen { press($0) }
        }
        .onDisappear { keys.stop() }
        .task(id: model.mailAddress) { if model.letters.isEmpty { model.loadMail() } }
    }

    private func press(_ e: NSEvent) -> Bool {
        guard !model.searching, model.draft == nil, !model.letters.isEmpty, let key = Steps.Key(rawValue: e.keyCode), key == .up || key == .down,
              e.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]), !(narrow && reading) else { return false }
        let now = model.letters.firstIndex { $0.id == model.letter?.id }
        if let next = Steps.from(now, key == .up ? .left : .right, count: model.letters.count, columns: 1) {
            let letter = model.letters[next]
            model.pointAt(letter)
            opening?.cancel()
            opening = Task {
                try? await Task.sleep(for: .milliseconds(180))
                if !Task.isCancelled && model.letter?.id == letter.id { model.read(letter) }
            }
        }
        return true
    }

    private var list: some View {
        VStack(spacing: 0) {
            SearchBox(prompt: "Search all mail", text: $query) { model.loadMail(query) }.padding(.horizontal, 14).padding(.bottom, 10)
            if let problem = model.listProblem {
                Blank(text: problem) { Button("Try again") { model.loadMail(query) }.buttonStyle(QuietButton()) }
            } else if model.letters.isEmpty {
                if model.mailLoading { ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity) }
                else { Blank(text: query.isEmpty ? "Your inbox is empty." : "No email matches “\(query)”.") }
            } else {
                ScrollViewReader { reader in
                    ScrollView {
                        LazyVStack(spacing: 1) {
                            ForEach(model.letters) { l in
                                LetterRow(letter: l, selected: model.letter?.id == l.id) { focused = true; opening?.cancel(); model.read(l) }
                            }
                        }
                        .padding(.horizontal, 8).padding(.bottom, 20)
                    }
                    .onChange(of: model.letter?.id) { if let id = model.letter?.id { reader.scrollTo(id) } }
                }
                .opacity(model.mailLoading ? 0.5 : 1)
            }
        }
    }

    @ViewBuilder private var reader: some View {
        VStack(alignment: .leading, spacing: 0) {
            if narrow {
                IconButton("chevron_left", "Back to the list") { model.closeLetter(); model.draft = nil }.padding(.horizontal, 14)
            }
            if let draft = model.draft {
                Compose(model: model, draft: draft).transition(.fluid)
            } else if let letter = model.letter {
                LetterBody(letter: letter, loading: model.letterLoading, problem: model.letterProblem).id(letter.id).transition(.fluid)
                HStack(spacing: 8) {
                    Button { model.draft = Draft(answering: letter) } label: { HStack(spacing: 8) { Icon("arrow_reply", size: 16); Text("Reply") } }
                        .buttonStyle(InkButton())
                    Button("Ask Eevee to reply") { model.type("Draft a reply to the email from \(letter.from) about “\(letter.subject)”.") }
                        .buttonStyle(QuietButton())
                }
                .frame(maxWidth: LetterBody.column, alignment: .leading).padding(.horizontal, 28).padding(.top, 10).padding(.bottom, 18)
                .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(.fluid, value: model.letter?.id).animation(.fluid, value: model.draft == nil)
    }
}

struct LetterRow: View {
    let letter: Letter
    let selected: Bool
    var pictured = false
    let open: () -> Void

    var body: some View {
        RowButton(selected: selected, action: open) {
            HStack(spacing: 12) {
            if pictured { Initials(name: letter.from, size: 38) }
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(letter.from).fontWeight(letter.unread ? .semibold : .regular).lineLimit(1)
                    Spacer(minLength: 8)
                    if let date = letter.date {
                        Text(date, format: Calendar.current.isDateInToday(date) ? .dateTime.hour().minute() : .dateTime.day().month())
                            .font(.ui(13)).foregroundStyle(.secondary)
                    }
                }
                Text(letter.subject).foregroundStyle(letter.unread ? .primary : .secondary).lineLimit(1)
            }
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
        }
        .accessibilityLabel("\(letter.unread ? "Unread, " : "")from \(letter.from), \(letter.subject)")
    }
}

struct LetterBody: View {
    let letter: Letter
    var loading = false
    var problem: String?
    var margin: CGFloat = 28

    static let column: CGFloat = 700

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(letter.subject).font(.ui(23, .semibold)).tracking(-0.3).textSelection(.enabled)
                HStack(spacing: 12) {
                    Initials(name: letter.from, size: 38)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(letter.from).fontWeight(.medium).lineLimit(1)
                        if letter.address != letter.from { Text(letter.address).font(.ui(13)).foregroundStyle(.secondary).lineLimit(1).textSelection(.enabled) }
                    }
                    Spacer(minLength: 8)
                    if let date = letter.date {
                        Text(date, format: .dateTime.day().month().hour().minute()).font(.ui(13)).foregroundStyle(.secondary)
                    }
                }
                Color.hairline.frame(height: 1)
                if let problem { Text(problem).foregroundStyle(.secondary) } else if loading { ProgressView().controlSize(.small) }
                Text(LetterText.tidy(letter.text)).font(.ui(15)).lineSpacing(6).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                ForEach(letter.attachments, id: \.self) { name in
                    HStack(spacing: 8) { Icon("attach", size: 15); Text(name) }.foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: Self.column, alignment: .leading).padding(.horizontal, margin).padding(.vertical, 18)
            .frame(maxWidth: .infinity)
        }
    }
}

struct LetterFields: View {
    @Binding var to: String
    @Binding var cc: String
    @Binding var bcc: String
    @Binding var subject: String
    @Binding var message: String
    @Binding var files: [URL]
    var lines = 4...18
    @State private var copying = false
    @State private var over = false
    @FocusState private var writing: Bool
    @Environment(\.isEnabled) private var enabled

    private static let most = 18_000_000
    private var more: Bool { copying || !cc.isEmpty || !bcc.isEmpty }
    private var size: Int { files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                line("To", $to)
                if !more, enabled { Button("Cc Bcc") { copying = true }.buttonStyle(.plain).font(.ui(13)).foregroundStyle(.secondary).accessibilityLabel("Copy people in") }
            }
            rule
            if more { line("Cc", $cc); rule; line("Bcc", $bcc); rule }
            line("Subject", $subject)
            rule
            TextField("Message", text: $message, prompt: Text(""), axis: .vertical).focused($writing)
                .textFieldStyle(.plain).lineSpacing(4).lineLimit(lines).padding(.vertical, 12).contentShape(.rect).simultaneousGesture(TapGesture().onEnded { writing = true })
            if !files.isEmpty {
                VStack(spacing: 6) { ForEach(files, id: \.self) { file in FileLine(file: file, remove: enabled ? { files.removeAll { $0 == file } } : nil).transition(.fluid(from: 0.9)) } }.padding(.bottom, 10)
            }
            if size > Self.most { Text("Those files are too large to email. Gmail takes about 18 MB in all.").font(.ui(13)).foregroundStyle(.red).padding(.bottom, 8) }
            if enabled { Button(action: choose) { HStack(spacing: 6) { Icon("attach", size: 15); Text("Attach a file") } }.buttonStyle(QuietButton()) }
        }
        .padding(over ? 8 : 0).background(Color.marker.opacity(over ? 0.12 : 0), in: .rect(cornerRadius: 12, style: .continuous))
        .dropDestination(for: URL.self) { urls, _ in add(urls) } isTargeted: { over = enabled && $0 }
        .animation(.fluid, value: files).animation(.fluid, value: more).animation(.quick, value: over)
    }

    private var rule: some View { Rectangle().fill(Color.hairline).frame(height: 1) }

    private func line(_ label: String, _ text: Binding<String>) -> some View {
        HStack(spacing: 0) {
            Text(label).foregroundStyle(.secondary).frame(width: 60, alignment: .leading)
            BareField(label: label, text: text)
        }
        .frame(height: 38)
    }

    @discardableResult private func add(_ urls: [URL]) -> Bool {
        let new = urls.filter { $0.isFileURL && !files.contains($0) && (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
        guard enabled, !new.isEmpty else { return false }
        files += new
        return true
    }

    private func choose() {
        let panel = NSOpenPanel()
        (panel.allowsMultipleSelection, panel.canChooseDirectories, panel.prompt, panel.message) = (true, false, "Attach", "Choose files to send with this email.")
        panel.level = .modalPanel
        NSApp.activate()
        panel.begin { if $0 == .OK { add(panel.urls) } }
    }
}

private struct FileLine: View {
    let file: URL
    let remove: (() -> Void)?

    private var size: String { (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { $0.formatted(.byteCount(style: .file)) } ?? "Missing" }

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: file.path)).resizable().frame(width: 24, height: 24)
            Text(file.lastPathComponent).lineLimit(1).truncationMode(.middle)
            Text(size).font(.ui(13)).foregroundStyle(.secondary).fixedSize()
            Spacer(minLength: 0)
            if let remove { IconButton("dismiss", "Take off \(file.lastPathComponent)", size: 13, action: remove) }
        }
        .padding(.leading, 10).padding(.trailing, 4).frame(height: 38).background(.primary.opacity(0.06), in: .rect(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .contain).onTapGesture(count: 2) { NSWorkspace.shared.open(file) }
    }
}

private struct Compose: View {
    let model: EeveeModel
    let draft: Draft

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                LetterFields(to: field(\.to), cc: field(\.cc), bcc: field(\.bcc), subject: field(\.subject), message: field(\.body), files: field(\.files), lines: 12...40).disabled(draft.sending)
                if let problem = draft.problem { Text(problem).foregroundStyle(.red) }
                HStack(spacing: 8) {
                    Button(draft.sending ? "Sending" : "Send") { model.send(draft) }.buttonStyle(InkButton())
                        .disabled(draft.sending || draft.to.isEmpty || draft.body.isEmpty)
                        .keyboardShortcut(.return, modifiers: .command)
                    Button("Discard") { model.draft = nil }.buttonStyle(QuietButton()).disabled(draft.sending)
                }
            }
            .frame(maxWidth: LetterBody.column).padding(.horizontal, 28).padding(.vertical, 18).frame(maxWidth: .infinity)
        }
    }

    private func field<T>(_ key: WritableKeyPath<Draft, T>) -> Binding<T> {
        Binding { model.draft?[keyPath: key] ?? draft[keyPath: key] } set: { model.draft?[keyPath: key] = $0 }
    }
}

struct GmailForm: View {
    let model: EeveeModel
    @State private var address = ""
    @State private var password = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Connect Gmail").font(.ui(22, .medium))
            Text("Google gives you a 16-letter app password for this. Your normal password won’t work here.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            InputBox(label: "Gmail address", prompt: "name@gmail.com", text: $address)
            InputBox(label: "App password", prompt: "16 letters", text: $password, secret: true) { if address.contains("@"), !password.isEmpty { go() } }
            if let problem = model.mailProblem { Text(problem).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            HStack(spacing: 8) {
                Button(model.mailConnecting ? "Connecting" : "Connect Gmail", action: go)
                .buttonStyle(InkButton())
                .disabled(model.mailConnecting || !address.contains("@") || password.isEmpty)
                Link("Create an app password", destination: URL(string: "https://myaccount.google.com/apppasswords")!).padding(.leading, 8)
            }
        }
    }

    private func go() {
        model.connectMail(address: address, password: password)
        password = ""
    }
}

struct LabeledField<Field: View>: View {
    let label: String
    @ViewBuilder let field: Field

    init(_ label: String, @ViewBuilder field: () -> Field) {
        self.label = label
        self.field = field()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).fontWeight(.medium)
            field.textFieldStyle(.plain).padding(.horizontal, 12).frame(height: 38)
                .background(Color.panel, in: .rect(cornerRadius: 10))
                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.hairline) }
        }
    }
}

private struct Beside: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { proposal.replacingUnspecifiedDimensions(by: CGSize(width: 900, height: 600)) }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let list = min(360, (bounds.width * 0.42).rounded())
        var x = bounds.minX
        for (view, width) in zip(subviews, [list, 1, max(0, bounds.width - list - 1)]) {
            view.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: width, height: bounds.height))
            x += width
        }
    }
}
