import SwiftUI

struct CardView: View {
    let model: PhoneModel
    let card: Card

    var body: some View {
        Group {
            switch card.content {
            case .approval(let a): ApprovalCard(approval: a, ready: model.ready || card.id.hasPrefix("own-"), approve: { model.approve(card, $0) }, cancel: { model.reject(card) }, attach: card.id.hasPrefix("own-") ? { model.attach(card, $0, $1) } : nil)
            case .job(let job): jobCard(job)
            case .web(let web): WebCard(model: model, web: web, id: card.id)
            case .music(let t): music(model.track?.title == t.title ? model.track! : t)
            case .letters(let letters): list("gmail", "Email") { ForEach(letters) { letter in Button { model.read(letter) } label: { row(letter.from, letter.subject, bold: letter.unread) }.buttonStyle(Press()) } }
            case .letter(let letter): Button { model.letter = letter } label: { HStack(spacing: 13) { badge("gmail"); row(letter.from, letter.subject) }.padding(16) }.buttonStyle(Press())
            case .list(let icon, let title, let text, let busy, let rows): results(icon, title, text, busy, rows)
            case .place(let file):
                Button { model.showing = file } label: {
                    HStack(spacing: 13) { badge(file.icon); row(file.name, file.kind == .folder ? "On your Mac" : file.detail); Text("Open").font(.ui(15, .semibold)).padding(.horizontal, 16).frame(height: 38).background(Color.primary.opacity(0.08), in: .capsule) }.padding(16)
                }
                .buttonStyle(Press())
            case .handover(let group): HandoverCard(items: model.handover.all[group] ?? [], ready: model.ready)
            case .shown(let shown): titled(shown.title, copy: shown.plain) { ShownView(shown: shown) }
            case .widget(let card): titled(card.title) { InteractiveView(id: self.card.id, widget: card) }
            case .note(let icon, let text): HStack(spacing: 13) { badge(icon); Text(text).lineSpacing(2).frame(maxWidth: .infinity, alignment: .leading) }.padding(16)
            }
        }
        .background(Color.panel).clipShape(.rect(cornerRadius: 24, style: .continuous)).animation(.fluid, value: card)
        .environment(\.showing, Showing(say: { model.tap($0) }, compose: { model.suggested = $0 }, openFile: { model.look(at: $0) }, thumb: { AnyView(MacPicture(model: model, path: $0)) }, broke: { model.broke($0, $1) }))
    }

    private func titled(_ title: String, copy: String? = nil, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(title).font(.ui(17, .semibold)).lineLimit(2)
                Spacer(minLength: 0)
                if let copy { CopyMark(text: copy) }
            }
            .padding(.leading, 16).padding(.trailing, 8).padding(.top, 12)
            content()
        }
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
        VStack(spacing: 12) {
            Button { opensMusic() } label: {
                HStack(spacing: 14) {
                    Art(url: t.artwork, radius: 13).frame(width: 64, height: 64)
                        .shadow(color: .black.opacity(t.playing ? 0.2 : 0.06), radius: t.playing ? 10 : 4, y: t.playing ? 5 : 2)
                        .scaleEffect(t.playing ? 1 : 0.92).animation(.spring(duration: 0.5, bounce: 0.22), value: t.playing)
                    SongTitle(title: t.title, artist: t.artist, size: 17, spacing: 3)
                    SoundBars(playing: t.playing, width: 24, height: 20)
                }
                .contentShape(.rect)
            }
            .accessibilityHint("Opens Music")
            SongProgress(model: model, track: t)
            HStack(spacing: 30) {
                Button { model.music("previous") } label: { Icon("previous_filled", size: 24).frame(width: 52, height: 52).contentShape(.rect) }.accessibilityLabel("Previous")
                Button { model.music("toggle") } label: { PlayDot(playing: t.playing) }.accessibilityLabel(t.playing ? "Pause" : "Play")
                Button { model.music("next") } label: { Icon("next_filled", size: 24).frame(width: 52, height: 52).contentShape(.rect) }.accessibilityLabel("Next")
            }
        }
        .buttonStyle(Press()).padding(16).background { CoverGlow(url: t.artwork) }.tuned(t.artwork)
    }

    private func opensMusic() { model.wantsMusic = true }

    private func jobCard(_ job: Card.Job) -> some View {
        let working = job.status == "working"
        return list(job.status == "failed" ? "error_circle" : working ? "clock" : "document_text", job.title) {
            if working {
                HStack(spacing: 10) { ProgressView(); Text(job.step.isEmpty ? "Working on it" : job.step).foregroundStyle(.secondary).lineLimit(2) }
                ForEach(Array(job.helpers.enumerated()), id: \.offset) { Text($1).font(.ui(14)).foregroundStyle(.secondary).lineLimit(1) }
                Button("Stop") { model.cancelJob(card) }.buttonStyle(QuietButton()).accessibilityLabel("Stop \(job.title)")
            } else {
                if !job.summary.isEmpty { Text(job.summary).lineSpacing(4).textSelection(.enabled) }
                if !job.body.isEmpty { DisclosureGroup("Read it all") { Words(text: job.body).padding(.top, 10) } }
                if job.cost >= 0.005 { Text("Cost \(job.cost, format: .currency(code: "USD"))").font(.ui(14)).foregroundStyle(.secondary) }
            }
        }
    }
}

struct ApprovalCard: View {
    let approval: Card.Approval, ready: Bool
    let approve: ([String: String]) -> Void
    let cancel: () -> Void
    var attach: (([String: String], [URL]) -> Void)?
    @State private var fields: [String: String] = [:]
    @State private var choosing = false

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
                if !(fields["cc"] ?? approval.fields["cc"] ?? "").isEmpty { field("Cc", "cc") }
                if !(fields["bcc"] ?? approval.fields["bcc"] ?? "").isEmpty { field("Bcc", "bcc") }
                field("Subject", "subject")
                field("Message", "body", lines: 1...14)
                ForEach(attached, id: \.self) { file in
                    HStack(spacing: 11) {
                        Icon("document", size: 18).foregroundStyle(.secondary)
                        Text((file as NSString).lastPathComponent).font(.ui(15)).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 0)
                        if open, attach != nil { Button { fields["attached"] = attached.filter { $0 != file }.joined(separator: "\n") } label: { Icon("dismiss", size: 16).frame(width: 40, height: 40).contentShape(.rect) }.buttonStyle(Press()).accessibilityLabel("Take off \(file)") }
                    }
                    .padding(.leading, 14).frame(minHeight: 44).background(Color.primary.opacity(0.06), in: .rect(cornerRadius: 12, style: .continuous))
                }
                if open, let attach {
                    Button { choosing = true } label: { HStack(spacing: 8) { Icon("attach", size: 18); Text("Attach a file") } }.buttonStyle(QuietButton())
                        .fileImporter(isPresented: $choosing, allowedContentTypes: [.item], allowsMultipleSelection: true) { if case .success(let urls) = $0 { attach(fields, urls) } }
                }
            case "event", "change_event":
                field("Name", "title")
                time("Starts", "start")
                if approval.fields["end"] != nil { time("Ends", "end") } else if !(approval.fields["minutes"] ?? "").isEmpty {
                    HStack { Text("Lasts"); Spacer(); Stepper("\(Int(fields["minutes"] ?? "") ?? 60) minutes", value: .init { Int(fields["minutes"] ?? "") ?? 60 } set: { fields["minutes"] = String($0) }, in: 5...1440, step: 15).fixedSize() }.disabled(!open)
                }
                if !(approval.fields["where"] ?? "").isEmpty { field("Where", "where") }
                if !(approval.fields["guests"] ?? "").isEmpty { field("Guests", "guests"); Text("Each guest gets an email from Google.").font(.ui(14)).foregroundStyle(.secondary) }
                if let gone = approval.fields["removes"], !gone.isEmpty { Text("Takes off: \(gone)").font(.ui(14)).foregroundStyle(.secondary) }
            case "delete_event":
                shown(approval.fields["what"] ?? "")
                if !(approval.fields["guests"] ?? "").isEmpty { Text("Google tells the guests it’s cancelled.").font(.ui(14)).foregroundStyle(.secondary) }
            case "message":
                Text("To \(approval.fields["to"] ?? "")").foregroundStyle(.secondary)
                field("Message", "text", lines: 1...14)
            case "unsend":
                Text("To \(approval.fields["to"] ?? ""), \(approval.fields["at"] ?? "")").foregroundStyle(.secondary)
                shown(approval.fields["text"] ?? "")
            case "control":
                Text(approval.fields["what"] ?? "").lineSpacing(3)
                Text("It asks again before anything is sent, bought or deleted.").font(.ui(14)).foregroundStyle(.secondary).lineSpacing(2)
            case "tool":
                Text(approval.fields["action"] ?? "").font(.ui(16, .medium))
                if let details = approval.fields["details"], !details.isEmpty { shown(details, lines: nil) }
            case "press": if let typed = approval.fields["text"], !typed.isEmpty { shown(typed, lines: nil) }
            default:
                Text(approval.fields["what"] ?? "").lineSpacing(3)
                field("Command", "command", lines: 1...14, code: true)
                if open, let long = CommandLength.says(fields["command"] ?? approval.fields["command"] ?? "", most: 14, wide: 38) { Text(long).font(.ui(15, .medium)) }
            }
            if !approval.note.isEmpty { Text(approval.note).font(["run"].contains(verb) && !open ? .system(size: 14, design: .monospaced) : .ui(15)).foregroundStyle(open ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary)).textSelection(.enabled).lineLimit(14) }
            if open {
                if !ready { Text("Your Mac has to be awake to do this.").font(.ui(14)).foregroundStyle(.secondary) }
                HStack(spacing: 10) {
                    Button("Cancel", action: cancel).buttonStyle(QuietButton())
                    Spacer()
                    Button(yes) { approve(fields) }.buttonStyle(InkButton()).disabled(!ready)
                }
                .padding(.top, 2)
            }
        }
        .padding(16)
        .onAppear { fields = approval.fields }.onChange(of: approval.fields) { fields = approval.fields }
    }

    private var attached: [String] { (fields["attached"] ?? approval.fields["attached"] ?? "").split(separator: "\n").map(String.init) }

    private func time(_ name: String, _ key: String) -> some View {
        let text = fields[key] ?? approval.fields[key] ?? "", whole = text.count <= 10, gap = text.contains(" ") ? " " : "T"
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.dateFormat = whole ? "yyyy-MM-dd" : "yyyy-MM-dd'\(gap)'HH:mm"
        return DatePicker(name, selection: .init { clock.date(from: String(text.prefix(16))) ?? .now } set: { fields[key] = clock.string(from: $0) }, displayedComponents: whole ? [.date] : [.date, .hourAndMinute]).disabled(!open)
    }

    private func shown(_ text: String, lines: Int? = 14) -> some View {
        Text(text).lineSpacing(3).textSelection(.enabled).lineLimit(lines).frame(maxWidth: .infinity, alignment: .leading).padding(14).background(Color.page, in: .rect(cornerRadius: 14, style: .continuous))
    }

    private func field(_ name: String, _ key: String, lines: ClosedRange<Int> = 1...2, code: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
        if !code { Text(name).font(.ui(14)).foregroundStyle(.secondary).accessibilityHidden(true) }
        TextField("", text: .init { fields[key] ?? approval.fields[key] ?? "" } set: { fields[key] = $0 }, axis: .vertical).taps(fields[key] ?? approval.fields[key] ?? "")
            .font(code ? .system(size: 15, design: .monospaced) : .ui(16)).lineSpacing(3).lineLimit(lines).autocorrectionDisabled(code || key == "to").textInputAutocapitalization(code || key == "to" ? .never : .sentences).disabled(!open).accessibilityLabel(name)
        }
            .padding(14).background(Color.page, in: .rect(cornerRadius: 14, style: .continuous))
    }

    private var icon: String {
        switch approval.status { case "done": "checkmark"; case "failed": "error_circle"; default: ["send": "gmail", "event": "calendar_ltr", "change_event": "calendar_ltr", "delete_event": "calendar_ltr", "message": Logo.of(approval.fields["on"] ?? "WhatsApp") ?? "chat", "unsend": Logo.of(approval.fields["on"] ?? "WhatsApp") ?? "chat", "control": "cursor", "press": "cursor"][verb] ?? "window_console" }
    }
    private var yes: String { ["send": "Send", "event": "Add", "change_event": "Change", "delete_event": "Delete", "message": "Send", "unsend": "Unsend", "control": "Allow", "tool": "Allow", "press": "Press it"][verb] ?? "Run" }
    private var title: String {
        let on = approval.fields["on"], app = approval.fields["app"]
        return switch (approval.status, verb) {
        case ("waiting", "send"): "Send this email?"
        case ("waiting", "event"): "Add this to your calendar?"
        case ("waiting", "change_event"): "Change this event?"
        case ("waiting", "delete_event"): (approval.fields["what"] ?? "").contains("\n") ? "Delete these events?" : "Delete this event?"
        case ("done", "change_event"): "Event changed"
        case ("done", "delete_event"): "Deleted from your calendar"
        case ("waiting", "message"): "Send this on \(on ?? "WhatsApp")?"
        case ("waiting", "unsend"): "Unsend this on \(on ?? "WhatsApp")?"
        case ("waiting", "control"): "Let Eevee use \(app ?? "this app") on your Mac?"
        case ("waiting", "press"): "Press \(approval.fields["label"] ?? "this") in \(app ?? "the app")?"
        case ("waiting", "tool"): app == "Eevee" ? "Do this?" : "Let Eevee do this in \(app ?? "this service")?"
        case ("waiting", _): "Run this on \(on ?? "your Mac")?"
        case ("acting", "send"), ("acting", "message"): "Sending"
        case ("acting", _): "Working"
        case ("done", "send"): "Email sent"
        case ("done", "event"): "Added to your calendar"
        case ("done", "message"): "Message sent"
        case ("done", "unsend"): "Message unsent"
        case ("done", _): "Done"
        default: "It didn’t work"
        }
    }
}

private struct MacPicture: View {
    let model: PhoneModel
    let path: String
    @State private var image: UIImage?

    var body: some View {
        Color.primary.opacity(0.06).overlay { if let image { Image(uiImage: image).resizable().scaledToFill().transition(.opacity) } else { Icon("image", size: 24).foregroundStyle(.tertiary) } }.clipped()
            .task(id: "\(path) \(model.ready)") {
                guard image == nil, model.ready, model.given.contains("files") else { return }
                guard let file = try? await model.files.items("about", ["path": path]).compactMap(MacFile.init).first, let found = try? await model.files.picture(file, size: 900) else { return }
                withAnimation(.easeOut(duration: 0.25)) { image = found }
            }
    }
}

private struct WebCard: View {
    let model: PhoneModel
    let web: WebRun
    let id: String
    @State private var watching = false

    var body: some View {
        let picture = model.frames[id]
        VStack(alignment: .leading, spacing: 14) {
            if web.working && model.watchesWeb || picture != nil {
                Button { watching = true } label: { BrowserWindow(web: web, picture: picture.map(Image.init(uiImage:))) }
                    .buttonStyle(Press()).disabled(picture == nil).accessibilityLabel("The page Eevee is on. Watch it large")
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(web.turn.isEmpty ? web.goal : web.turn).font(.ui(17, .semibold)).lineLimit(2)
                BrowserSteps(web: web)
            }
            if web.working, model.ready, !model.watchesWeb, !id.hasPrefix("own-") { Text("To watch it here, turn on Terminal for this iPhone on your Mac.").font(.ui(14)).foregroundStyle(.secondary) }
            if web.working { BrowserButtons(model: model, web: web) }
        }
        .padding(16).animation(.fluid, value: web).animation(.fluid, value: picture == nil)
        .task(id: "\(web.working) \(model.ready)") {
            while web.working, !Task.isCancelled {
                await model.lookAtBrowser()
                if let picture = model.glimpse { model.keep(picture, for: id) }
                try? await Task.sleep(for: .milliseconds(350))
            }
        }
        .fullScreenCover(isPresented: $watching) { WatchPage(model: model, web: web, id: id) }
        .onChange(of: web.turn) { if !web.turn.isEmpty { watching = false } }
    }
}

private struct BrowserButtons: View {
    let model: PhoneModel
    let web: WebRun
    var body: some View {
        HStack(spacing: 10) {
            if !web.turn.isEmpty, !web.place.isEmpty { Button { model.takeOver() } label: { Text("Do it here").frame(maxWidth: .infinity) }.buttonStyle(InkButton()) }
            Button { model.stopBrowsing() } label: { Text("Stop").frame(maxWidth: .infinity) }.buttonStyle(QuietButton()).accessibilityLabel("Stop browsing")
        }
        .disabled(!model.ready && !model.ownBrowsing)
    }
}

private struct WatchPage: View {
    let model: PhoneModel
    let web: WebRun
    let id: String
    @Environment(\.dismiss) private var dismiss
    @State private var zoom: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Icon("globe", size: 18).foregroundStyle(.secondary)
                Text(web.site.isEmpty ? "New page" : web.site).font(.ui(16, .medium)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                RoundButton("dismiss", "Close") { dismiss() }
            }
            .padding(.leading, 20).padding(.trailing, 16).padding(.vertical, 8)
            GeometryReader { room in
                ScrollView([.horizontal, .vertical]) {
                    if let picture = model.frames[id] {
                        let wide = room.size.width * min(4, max(1, zoom * pinch))
                        Image(uiImage: picture).resizable().scaledToFit().frame(width: wide).frame(minWidth: room.size.width, minHeight: room.size.height)
                            .accessibilityLabel("The page Eevee is on")
                    }
                }
                .scrollIndicators(.hidden)
                .gesture(MagnifyGesture().updating($pinch) { now, was, _ in was = now.magnification }.onEnded { zoom = min(4, max(1, zoom * $0.magnification)) })
                .onTapGesture(count: 2) { withAnimation(.fluid) { zoom = zoom > 1 ? 1 : 2.4 } }
            }
            .background(Color.panel)
            VStack(alignment: .leading, spacing: 10) { BrowserSteps(web: web); if web.working { BrowserButtons(model: model, web: web) } }.padding(16)
        }
        .background(Color.page)
    }
}

struct TurnPage: View {
    let model: PhoneModel
    let turn: PhoneModel.LiveTurn

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("Stop") { model.finishTurn(turn, done: false); model.stopBrowsing() }.buttonStyle(QuietButton())
                Spacer()
                Button("Done") { model.finishTurn(turn, done: true) }.buttonStyle(InkButton())
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            LivePage(url: turn.url).ignoresSafeArea(edges: .bottom)
        }
        .background(Color.page).interactiveDismissDisabled()
    }
}
