import SwiftUI

struct CardView: View {
    let model: PhoneModel
    let card: Card

    var body: some View {
        Group {
            switch card.content {
            case .approval(let a): ApprovalCard(approval: a, ready: model.ready, approve: { model.approve(card, $0) }, cancel: { model.reject(card) })
            case .job(let job): jobCard(job)
            case .music(let t): music(model.track?.title == t.title ? model.track! : t)
            case .letters(let letters): list("mail", "Email") { ForEach(letters) { letter in Button { model.read(letter) } label: { row(letter.from, letter.subject, bold: letter.unread) }.buttonStyle(Press()) } }
            case .letter(let letter): Button { model.letter = letter } label: { HStack(spacing: 13) { badge("mail"); row(letter.from, letter.subject) }.padding(16) }.buttonStyle(Press())
            case .list(let icon, let title, let text, let busy, let rows): results(icon, title, text, busy, rows)
            case .place(let file):
                Button { model.showing = file } label: {
                    HStack(spacing: 13) { badge(file.icon); row(file.name, file.kind == .folder ? "On your Mac" : file.detail); Text("Open").font(.ui(15, .semibold)).padding(.horizontal, 16).frame(height: 38).background(Color.primary.opacity(0.08), in: .capsule) }.padding(16)
                }
                .buttonStyle(Press())
            case .handover(let group): HandoverCard(items: model.handover.all[group] ?? [], ready: model.ready)
            case .note(let icon, let text): HStack(spacing: 13) { badge(icon); Text(text).lineSpacing(2).frame(maxWidth: .infinity, alignment: .leading) }.padding(16)
            }
        }
        .background(Color.panel, in: .rect(cornerRadius: 24, style: .continuous)).animation(.fluid, value: card)
    }

    private static func styled(_ text: String) -> AttributedString {
        let plain = text.replacingOccurrences(of: "(?m)^#{1,6} +(.+)$", with: "**$1**", options: .regularExpression)
        return (try? AttributedString(markdown: plain, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }

    private func badge(_ icon: String) -> some View { Icon(icon, size: 20).frame(width: 40, height: 40).background(Color.primary.opacity(0.08), in: .rect(cornerRadius: 12, style: .continuous)) }

    private func row(_ title: String, _ detail: String, bold: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.ui(16, bold ? .semibold : .medium)).lineLimit(1)
            if !detail.isEmpty { Text(detail).font(.ui(14)).foregroundStyle(.secondary).lineLimit(2) }
        }
        .frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading).contentShape(.rect)
    }

    private func list(_ icon: String, _ title: String, @ViewBuilder rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 13) { badge(icon); Text(title).font(.ui(17, .semibold)).lineLimit(2) }
            rows()
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(16)
    }

    private func results(_ icon: String, _ title: String, _ text: String, _ busy: Bool, _ rows: [Row]) -> some View {
        list(icon, title) {
            if busy { HStack(spacing: 10) { ProgressView(); Text("Searching").foregroundStyle(.secondary) } }
            if !text.isEmpty { Text(text).lineSpacing(4).textSelection(.enabled) }
            ForEach(rows) { r in
                if let link = r.link { SwiftUI.Link(destination: link) { row(r.title, r.detail) } }
                else if let uri = r.play {
                    Button { model.play(uri) } label: { HStack(spacing: 12) { Art(url: r.picture, radius: 9).frame(width: 44, height: 44); row(r.title, r.detail); Icon("play_filled", size: 18) } }.buttonStyle(Press()).accessibilityHint("Plays it on your Mac")
                } else if let path = r.file { Button { model.look(at: path) } label: { HStack(spacing: 10) { row(r.title, r.detail); Icon("chevron_right", size: 16).foregroundStyle(.secondary) } }.buttonStyle(Press()) }
                else { row(r.title, r.detail) }
            }
        }
    }

    private func music(_ t: Track) -> some View {
        HStack(spacing: 14) {
            Art(url: t.artwork, radius: 12).frame(width: 58, height: 58)
            row(t.title, t.artist)
            Button { model.music("previous") } label: { Icon("previous_filled").frame(width: 38, height: 44).contentShape(.rect) }.accessibilityLabel("Previous")
            Button { model.music("toggle") } label: { Icon(t.playing ? "pause_filled" : "play_filled", size: 26).frame(width: 38, height: 44).contentShape(.rect) }.accessibilityLabel(t.playing ? "Pause" : "Play")
            Button { model.music("next") } label: { Icon("next_filled").frame(width: 38, height: 44).contentShape(.rect) }.accessibilityLabel("Next")
        }
        .buttonStyle(Press()).padding(14)
    }

    private func jobCard(_ job: Card.Job) -> some View {
        let working = job.status == "working"
        return list(job.status == "failed" ? "error_circle" : working ? "timer" : "document_text", job.title) {
            if working {
                HStack(spacing: 10) { ProgressView(); Text(job.step.isEmpty ? "Working on it" : job.step).foregroundStyle(.secondary).lineLimit(2) }
                ForEach(Array(job.helpers.enumerated()), id: \.offset) { Text($1).font(.ui(14)).foregroundStyle(.secondary).lineLimit(1) }
                Button("Stop") { model.cancelJob(card) }.buttonStyle(QuietButton())
            } else {
                if !job.summary.isEmpty { Text(job.summary).lineSpacing(4).textSelection(.enabled) }
                if !job.body.isEmpty { DisclosureGroup("Read it all") { Text(Self.styled(job.body)).lineSpacing(4).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 10) } }
                if job.cost >= 0.005 { Text("Cost \(job.cost, format: .currency(code: "USD"))").font(.ui(14)).foregroundStyle(.secondary) }
            }
        }
    }
}

struct ApprovalCard: View {
    let approval: Card.Approval, ready: Bool
    let approve: ([String: String]) -> Void
    let cancel: () -> Void
    @State private var fields: [String: String] = [:]

    private var verb: String { approval.verb }
    private var open: Bool { approval.status == "waiting" }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 13) {
                Group { if approval.status == "acting" { ProgressView() } else { Icon(icon, size: 20) } }
                    .frame(width: 40, height: 40).background(Color.primary.opacity(0.08), in: .rect(cornerRadius: 12, style: .continuous))
                Text(title).font(.ui(17, .semibold)).fixedSize(horizontal: false, vertical: true)
            }
            switch verb {
            case "send":
                field("To", "to")
                field("Subject", "subject")
                field("Message", "body", lines: 1...14)
                if let attached = approval.fields["attached"], !attached.isEmpty { Text("With \(attached.replacingOccurrences(of: "\n", with: ", "))").font(.ui(14)).foregroundStyle(.secondary) }
            case "message":
                Text("To \(approval.fields["to"] ?? "")").foregroundStyle(.secondary)
                field("Message", "text", lines: 1...14)
            case "unsend":
                Text("To \(approval.fields["to"] ?? ""), \(approval.fields["at"] ?? "")").foregroundStyle(.secondary)
                shown(approval.fields["text"] ?? "")
            case "control":
                Text(approval.fields["what"] ?? "").lineSpacing(3)
                Text("Eevee sees and clicks only in this app. It asks again before anything is sent, bought or deleted.").font(.ui(14)).foregroundStyle(.secondary).lineSpacing(2)
            case "press": if let typed = approval.fields["text"], !typed.isEmpty { shown(typed) }
            default:
                Text(approval.fields["what"] ?? "").lineSpacing(3)
                field("Command", "command", lines: 1...10, code: true)
            }
            if !approval.note.isEmpty { Text(approval.note).font(["run"].contains(verb) && !open ? .system(size: 14, design: .monospaced) : .ui(15)).foregroundStyle(open ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary)).textSelection(.enabled).lineLimit(14) }
            if open {
                HStack(spacing: 10) {
                    Button("Cancel", action: cancel).buttonStyle(QuietButton())
                    Spacer()
                    Button(yes) { approve(fields) }.buttonStyle(InkButton())
                }
                .disabled(!ready).padding(.top, 2)
            }
        }
        .padding(16)
        .onAppear { fields = approval.fields }.onChange(of: approval.fields) { fields = approval.fields }
    }

    private func shown(_ text: String) -> some View {
        Text(text).lineSpacing(3).textSelection(.enabled).lineLimit(14).frame(maxWidth: .infinity, alignment: .leading).padding(14).background(Color.page, in: .rect(cornerRadius: 14, style: .continuous))
    }

    private func field(_ name: String, _ key: String, lines: ClosedRange<Int> = 1...2, code: Bool = false) -> some View {
        TextField(name, text: .init { fields[key] ?? approval.fields[key] ?? "" } set: { fields[key] = $0 }, axis: .vertical).taps(fields[key] ?? approval.fields[key] ?? "")
            .font(code ? .system(size: 15, design: .monospaced) : .ui(16)).lineSpacing(3).lineLimit(lines).autocorrectionDisabled(code || key == "to").textInputAutocapitalization(code || key == "to" ? .never : .sentences)
            .padding(14).background(Color.page, in: .rect(cornerRadius: 14, style: .continuous)).disabled(!open).accessibilityLabel(name)
    }

    private var icon: String {
        switch approval.status { case "done": "checkmark"; case "failed": "error_circle"; default: ["send": "send", "message": "chat", "unsend": "chat", "control": "cursor", "press": "cursor"][verb] ?? "window_console" }
    }
    private var yes: String { ["send": "Send", "message": "Send", "unsend": "Unsend", "control": "Allow", "press": "Press it"][verb] ?? "Run" }
    private var title: String {
        let on = approval.fields["on"], app = approval.fields["app"]
        return switch (approval.status, verb) {
        case ("waiting", "send"): "Send this email?"
        case ("waiting", "message"): "Send this on \(on ?? "WhatsApp")?"
        case ("waiting", "unsend"): "Unsend this on \(on ?? "WhatsApp")?"
        case ("waiting", "control"): "Let Eevee use \(app ?? "this app") on your Mac?"
        case ("waiting", "press"): "Press \(approval.fields["label"] ?? "this") in \(app ?? "the app")?"
        case ("waiting", _): "Run this on \(on ?? "your Mac")?"
        case ("acting", "send"), ("acting", "message"): "Sending"
        case ("acting", _): "Working"
        case ("done", "send"): "Email sent"
        case ("done", "message"): "Message sent"
        case ("done", "unsend"): "Message unsent"
        case ("done", _): "Done"
        default: "It didn’t work"
        }
    }
}
