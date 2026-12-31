import SwiftUI

struct CardView: View {
    let model: EeveeModel
    let card: Card
    var floating = false
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !floating, titled { title }
            content.frame(maxWidth: .infinity, alignment: .leading)
        }
        .background { if !floating { Color.panel.opacity(0.75) } }
        .clipShape(.rect(cornerRadius: floating ? 0 : 20, style: .continuous))
        .onHover { hovering = $0 }
        .environment(\.showing, Showing(
            say: { model.tap($0) }, compose: { model.composing = $0; if floating { model.openWindow(.chat) } }, openFile: { model.reveal(URL(filePath: $0)) },
            thumb: { AnyView(Thumb(url: URL(filePath: $0), points: 420)) }, broke: { model.broke($0, $1) }))
    }

    private var titled: Bool {
        switch card.content {
        case .music, .app, .connectMail, .offerPhone, .connectSpotify, .added, .approval, .job: false
        default: true
        }
    }

    private var named: Bool { switch card.content { case .shown, .widget: false; default: true } }

    private var title: some View {
        HStack(spacing: 9) {
            if named { Icon(card.heading.icon, size: 16) }
            Text(card.heading.title).fontWeight(.medium)
            Text(detail).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 0)
            if case .shown(let s) = card.content, hovering { CopyMark(text: s.plain).padding(.vertical, -8) }
        }
        .font(.ui(13.5)).padding(.horizontal, 16).padding(.top, 13).padding(.bottom, 4)
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        switch card.content {
        case .search(let query, _), .songs(let query, _), .files(let query, _), .inbox(let query, _): query
        case .timer(let t): t.label
        default: ""
        }
    }

    @ViewBuilder private var content: some View {
        switch card.content {
        case .search(_, let result): SearchCard(result: result, across: floating ? 2 : 3)
        case .music(let track): PlayerCard(model: model, track: model.track ?? track)
        case .songs(_, let songs):
            VStack(spacing: 0) { ForEach(songs) { SongRow(model: model, song: $0) } }.padding(6)
        case .app(let name): AppCard(name: name)
        case .reply(let r): ReplyCard(reply: r, answer: { model.answer(card, in: $0) }) { model.dismiss(card) }
        case .files(_, let hits):
            let pictures = hits.map(\.url).filter(Photos.isPhoto)
            VStack(spacing: 0) {
                if pictures.count > 1 { PhotoGrid(photos: pictures, columns: 4) { model.reveal($0) }.padding(8) }
                ForEach(pictures.count > 1 ? hits.filter { !Photos.isPhoto($0.url) } : hits) { hit in
                    FileRow(url: hit.url, title: hit.name, detail: hit.text) { model.reveal(hit.url) }
                }
            }
            .padding(6)
        case .web(let web): WebCard(browser: model.browser, web: web)
        case .job(let job): JobCard(job: job, open: model.reveal) { model.dismiss(card) }
        case .approval(let a): ApprovalCard(approval: a, approve: { model.approve(card.id, $0) }, cancel: { model.dismiss(card) }, edited: { model.edited(card.id, $0) })
        case .inbox(_, let letters):
            VStack(spacing: 0) {
                ForEach(letters) { l in LetterRow(letter: l, selected: false, pictured: true) { model.open(l) } }
            }
            .padding(6)
        case .letter(let letter):
            VStack(alignment: .leading, spacing: 0) {
                LetterBody(letter: letter, margin: 18).frame(maxHeight: 380).fixedSize(horizontal: false, vertical: true)
                Button("Open in Mail") { model.openInMail(letter) }.buttonStyle(QuietButton()).padding([.horizontal, .bottom], 18)
            }
        case .browse(let url): BrowseCard(model: model, url: url)
        case .timer(let t): TimerCard(timer: t) { model.cancelTimer(t.id) }
        case .agenda(let plans):
            VStack(spacing: 0) { ForEach(plans, id: \.handle) { AgendaRow(plan: $0, change: model.change, delete: model.delete) } }.padding(.horizontal, 16).padding(.bottom, 8).padding(.top, 2)
        case .added(let plan):
            HStack(spacing: 12) {
                PlanRow(plan: plan)
                Button("Undo") { model.undo(card) }.buttonStyle(QuietButton())
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
        case .github(let title, let about, let repos): GitHubCard(title: title, about: about, repos: repos)
        case .connectMail: ConnectCard(title: "Connect Gmail to read and send email", action: "Connect Gmail") { model.openWindow(.mail) }
        case .offerPhone(let id, let name):
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Use Eevee on \(name) without this Mac?").font(.ui(16, .semibold))
                    Text("It gets a copy of your \(model.ring.mind.name) and \(model.ring.speech.name) keys, encrypted.").foregroundStyle(.secondary).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 8) {
                    Spacer()
                    Button("Not now") { model.dismiss(card) }.buttonStyle(QuietButton())
                    Button("Turn on") { if let phone = model.phones.items.first(where: { $0.id == id }) { model.give(phone, "keys", true) } }.buttonStyle(InkButton())
                }
            }
            .padding(16)
        case .shown(let shown): ShownView(shown: shown)
        case .widget(let widget): InteractiveView(id: card.id, widget: widget)
        case .connectSpotify: ConnectCard(title: "Connect Spotify to find music", action: "Connect Spotify") { model.connectSpotify() }
        }
    }
}

private struct TimerCard: View {
    let timer: Countdown
    let cancel: () -> Void

    private var over: Bool { timer.ringing || timer.end <= .now }

    var body: some View {
        HStack(spacing: 18) {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let left = max(0, timer.end.timeIntervalSince(context.date)), whole = timer.total ?? max(left, 1)
                Circle().stroke(.primary.opacity(0.12), lineWidth: 6)
                    .overlay { Circle().trim(from: 0, to: over ? 1 : min(1, left / whole)).stroke(Color.marker, style: .init(lineWidth: 6, lineCap: .round)).rotationEffect(.degrees(-90)) }
                    .overlay { if over { Icon("alert", size: 20) } }
                    .animation(.linear(duration: 1), value: left)
            }
            .frame(width: 58, height: 58)
            VStack(alignment: .leading, spacing: 1) {
                Group {
                    if over { Text("Time’s up") } else { Text(timerInterval: Date.now...timer.end, countsDown: true).monospacedDigit() }
                }
                .font(.ui(32, .semibold)).tracking(-0.6)
                Text(over ? timer.title : "Rings at \(timer.end.formatted(date: .omitted, time: .shortened))").font(.ui(13)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if timer.ringing { Button("Stop", action: cancel).buttonStyle(InkButton()) } else { Button("Cancel", action: cancel).buttonStyle(QuietButton()) }
        }
        .padding(16)
    }
}

struct EventFields: View {
    @Binding var title: String
    @Binding var start: String
    @Binding var minutes: String
    @Binding var place: String
    @Binding var guests: String
    var asksGuests = false

    private var whole: Bool { start.trimmingCharacters(in: .whitespaces).count <= 10 }
    private var length: Int { Int(minutes) ?? 60 }
    private var lengths: [Int] { Array(Set([15, 30, 45, 60, 90, 120, 180, 240, length])).sorted() }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            InputBox(label: "Name", text: $title)
            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Starts").font(.ui(13, .medium))
                    DatePicker("Starts", selection: when, displayedComponents: whole ? [.date] : [.date, .hourAndMinute]).labelsHidden().datePickerStyle(.field).textFieldStyle(.plain).padding(.horizontal, 10).frame(height: 38).background(Color.page, in: .rect(cornerRadius: 10, style: .continuous)).overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.hairline) }
                }
                if !whole {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Lasts").font(.ui(13, .medium))
                        Choice("Lasts", .init { length } set: { minutes = String($0) }, lengths.map { ($0, Self.said($0)) }).frame(height: 38)
                    }
                }
                Spacer(minLength: 0)
                HStack(spacing: 10) { Text("All day"); Toggle("All day", isOn: .init { whole } set: { all in let day = String(start.prefix(10)); start = all ? day : day + " 09:00"; if !all, minutes.isEmpty { minutes = "60" } }).labelsHidden().toggleStyle(InkToggle()) }.frame(height: 38)
            }
            InputBox(label: "Where", prompt: "Nowhere yet", text: $place)
            if asksGuests { InputBox(label: "Guests", prompt: "Email addresses, with commas between", text: $guests) }
        }
    }

    private var when: Binding<Date> {
        Binding { Planner.date(start.replacingOccurrences(of: " ", with: "T")) ?? .now } set: { new in
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = whole ? "yyyy-MM-dd" : "yyyy-MM-dd HH:mm"
            start = f.string(from: new)
        }
    }

    static func said(_ minutes: Int) -> String {
        minutes < 60 ? "\(minutes) minutes" : minutes % 60 == 0 ? (minutes == 60 ? "1 hour" : "\(minutes / 60) hours") : "\(minutes / 60) h \(minutes % 60) min"
    }
}

private struct AgendaRow: View {
    let plan: Plan
    let change: (Plan, PlanEdit) async throws -> Void
    let delete: (Plan) async throws -> Void
    private enum Mode { case still, editing, deleting, busy }
    @State private var mode = UserDefaults.demo ? ProcessInfo.processInfo.environment["EEVEE_DEMO_EDIT"].map { $0 == "delete" ? .deleting : .editing } ?? Mode.still : .still
    @State private var over = false
    @State private var fields: [String: String] = [:]
    @State private var problem: String?

    private var can: Bool { plan.kind == .event && plan.canChange }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 2) {
                PlanRow(plan: plan)
                if mode == .busy { ProgressView().controlSize(.small).padding(.trailing, 8) }
                else if can, mode == .still {
                    Group {
                        IconButton("edit", "Change \(plan.title)", size: 16) { (fields, problem, mode) = (plan.fields, nil, .editing) }
                        IconButton("delete", "Delete \(plan.title)", size: 16) { (problem, mode) = (nil, .deleting) }
                    }
                    .opacity(over ? 1 : 0.45)
                }
            }
            if mode == .editing {
                VStack(alignment: .leading, spacing: 14) {
                    EventFields(title: edit("title"), start: edit("start"), minutes: edit("minutes"), place: edit("where"), guests: edit("guests"), asksGuests: plan.google)
                    if plan.repeats { note("This changes only this one, not the others in the series.") }
                    if !(fields["guests"] ?? "").isEmpty { note("Google emails the guests about it.") }
                    buttons("Save", disabled: fields == plan.fields) { try await change(plan, PlanEdit(plan, fields: fields)) }
                }
                .padding(.bottom, 12).transition(.fluid(from: 0.97, anchor: .top))
            }
            if mode == .deleting {
                VStack(alignment: .leading, spacing: 10) {
                    Text(plan.repeats ? "Delete only this one?" : "Delete this event?").fontWeight(.medium)
                    if !plan.guests.isEmpty { note("Google tells the guests it’s cancelled.") }
                    buttons("Delete", disabled: false) { try await delete(plan) }
                }
                .padding(.bottom, 12).transition(.fluid(from: 0.97, anchor: .top))
            }
            if let problem { Text(problem).font(.ui(13)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true).padding(.bottom, 10) }
        }
        .onHover { over = $0 }.animation(.fluid, value: mode).animation(.quick, value: over).onAppear { if fields.isEmpty { fields = plan.fields }; if !can { mode = .still } }
    }

    private func note(_ text: String) -> some View { Text(text).font(.ui(13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }

    private func buttons(_ name: String, disabled: Bool, _ act: @escaping () async throws -> Void) -> some View {
        HStack(spacing: 8) {
            Button(name) {
                let before = mode
                (mode, problem) = (.busy, nil)
                Task { do { try await act(); mode = .still } catch { (problem, mode) = (error.localizedDescription, before) } }
            }
            .buttonStyle(InkButton()).disabled(disabled)
            Button("Keep it as it is") { (mode, problem) = (.still, nil) }.buttonStyle(QuietButton())
        }
    }

    private func edit(_ key: String) -> Binding<String> { Binding { fields[key] ?? "" } set: { fields[key] = $0 } }
}

private struct PlanRow: View {
    let plan: Plan

    private var when: String {
        guard let start = plan.start else { return "No date" }
        let day = Calendar.current.isDateInToday(start) ? "Today" : start.formatted(.dateTime.weekday().day().month())
        return plan.allDay ? day : "\(day), \(start.formatted(date: .omitted, time: .shortened))"
    }

    var body: some View {
        HStack(spacing: 14) {
            VStack(spacing: 0) {
                Text(plan.start.map { $0.formatted(.dateTime.day()) } ?? "–").font(.ui(17, .semibold))
                Text(plan.start.map { $0.formatted(.dateTime.month(.abbreviated)) } ?? "").font(.ui(11.5)).foregroundStyle(.secondary)
            }
            .frame(width: 42, height: 44).background(Color.soft, in: .rect(cornerRadius: 11, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(plan.title).fontWeight(.medium).lineLimit(2)
                Text(plan.place.isEmpty ? when : "\(when), \(plan.place)").font(.ui(13)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if plan.kind == .reminder { Icon("alert", size: 16).foregroundStyle(.secondary).help("Reminder") }
        }
        .padding(.vertical, 7).accessibilityElement(children: .combine)
    }
}

private struct GitHubCard: View {
    let title, about: String
    let repos: [Repo]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                if repos.first?.name != title { Text(title).fontWeight(.semibold) }
                Text(about).foregroundStyle(.secondary).textSelection(.enabled)
            }
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 10)
            ForEach(repos) { repo in
                Link(destination: repo.id) {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(repo.name).foregroundStyle(.primary).lineLimit(1).truncationMode(.middle)
                            if !repo.about.isEmpty { Text(repo.about).font(.ui(13)).foregroundStyle(.secondary).lineLimit(1) }
                        }
                        Spacer(minLength: 0)
                        if repo.isPrivate { Text("Private").font(.ui(13)).foregroundStyle(.secondary) }
                        if repo.stars > 0 {
                            HStack(spacing: 4) { Icon("star", size: 13); Text(repo.stars, format: .number.notation(.compactName)) }
                                .font(.ui(13)).foregroundStyle(.secondary)
                        }
                        Icon("arrow_up_right", size: 14).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 9)
                }
                .buttonStyle(HoverRow()).pointerStyle(.link).padding(.horizontal, 6)
            }
            Color.clear.frame(height: 6)
        }
    }
}

private struct ConnectCard: View {
    let title, action: String
    let act: () -> Void

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            Button(action, action: act).buttonStyle(InkButton())
        }
        .padding(16)
    }
}

private struct SearchCard: View {
    let result: Card.Search
    let across: Int
    @State private var width: CGFloat = 700

    var body: some View {
        switch result {
        case .loading:
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Searching the web").foregroundStyle(.secondary)
            }
            .padding(16)
        case .failed: Text("The search didn’t work. Ask again to retry.").padding(16)
        case .done(let answer, let sources):
            VStack(alignment: .leading, spacing: 14) {
                Text(answer).font(.ui(15.5)).lineSpacing(5).textSelection(.enabled).padding(.horizontal, 16)
                if !sources.isEmpty {
                    let shown = Array(sources.prefix(4)), count = shown.count == 4 || width < 480 ? 2 : across
                    VStack(spacing: 8) {
                        ForEach(Array(stride(from: 0, to: shown.count, by: count)), id: \.self) { start in
                            HStack(spacing: 8) { ForEach(shown[start..<min(start + count, shown.count)]) { SourceTile(source: $0) } }
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.horizontal, 10)
                }
            }
            .padding(.top, 8).padding(.bottom, 10)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        }
    }
}

private struct SourceTile: View {
    let source: SearchSource
    @State private var hovering = false

    var body: some View {
        Link(destination: source.url) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 7) {
                    Initials(name: String(source.site.first ?? "?"), size: 20)
                    Text(source.site).font(.ui(12.5)).foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: 0)
                    Icon("arrow_up_right", size: 13).foregroundStyle(.secondary).opacity(hovering ? 1 : 0)
                }
                Text(source.title).font(.ui(13.5, .medium)).foregroundStyle(.primary).lineLimit(2).multilineTextAlignment(.leading)
            }
            .padding(11).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(.primary.opacity(hovering ? 0.12 : 0.06), in: .rect(cornerRadius: 13, style: .continuous)).contentShape(.rect)
        }
        .buttonStyle(.plain).pointerStyle(.link).help(source.url.absoluteString)
        .onHover { hovering = $0 }.animation(.easeOut(duration: 0.14), value: hovering)
    }
}

private struct HoverRow: ButtonStyle {
    private struct Row<Label: View>: View {
        let label: Label
        @State private var hovering = false
        var body: some View {
            label.background(.primary.opacity(hovering ? 0.07 : 0), in: .rect(cornerRadius: 11, style: .continuous)).contentShape(.rect).onHover { hovering = $0 }
        }
    }
    func makeBody(configuration: Configuration) -> some View { Row(label: configuration.label) }
}

private struct AppCard: View {
    let name: String

    private static func icon(_ name: String) -> NSImage? {
        if let running = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName?.localizedCaseInsensitiveCompare(name) == .orderedSame }) { return running.icon }
        return ["/Applications", "/System/Applications", "/System/Applications/Utilities", NSHomeDirectory() + "/Applications"]
            .map { "\($0)/\(name).app" }.first(where: FileManager.default.fileExists).map(NSWorkspace.shared.icon(forFile:))
    }

    var body: some View {
        HStack(spacing: 12) {
            if let icon = Self.icon(name) {
                Image(nsImage: icon).resizable().frame(width: 40, height: 40)
            }
            Text("Opened \(name)").fontWeight(.medium)
        }
        .padding(14)
    }
}

struct FileRow: View {
    let url: URL
    let title: String
    var detail = ""
    let open: () -> Void

    var body: some View {
        RowButton(action: open) {
            HStack(alignment: .center, spacing: 12) {
                if Photos.isPhoto(url) { Thumb(url: url, points: 80).frame(width: 38, height: 38).clipShape(.rect(cornerRadius: 7, style: .continuous)) }
                else { Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 38, height: 38) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).lineLimit(1).truncationMode(.middle)
                    if !detail.isEmpty { Text(detail).font(.ui(13)).foregroundStyle(.secondary).lineLimit(2) }
                }
                Spacer(minLength: 0)
            }
            .padding(10)
        }
        .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
    }
}

private struct JobCard: View {
    let job: Job
    let open: (URL) -> Void
    let stop: () -> Void
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 13) {
                Group {
                    if job.status == .working { ProgressView().controlSize(.small) }
                    else { Icon(job.status == .done ? "checkmark" : "error_circle", size: 18).foregroundStyle(job.status == .done ? AnyShapeStyle(.primary) : AnyShapeStyle(.red)) }
                }
                .frame(width: 38, height: 38).background(Color.soft, in: .rect(cornerRadius: 11, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(job.title).font(.ui(15, .semibold)).lineLimit(1)
                    Text(job.status == .working ? job.step : job.status == .done ? job.finished : "Didn’t finish").font(.ui(13)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                if job.status == .working { Button("Stop", action: stop).buttonStyle(QuietButton()) }
            }
            if job.status == .working && !job.helpers.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(job.helpers.enumerated()), id: \.offset) { i, helper in
                        if i > 0 { Color.hairline.frame(height: 1).padding(.leading, 44) }
                        HelperRow(helper: helper)
                    }
                }
                .background(.primary.opacity(0.05), in: .rect(cornerRadius: 13, style: .continuous))
                .transition(.fluid)
            }
            if job.status != .working { Text(job.summary).lineSpacing(3).textSelection(.enabled) }
            if job.status == .done {
                ForEach(job.documents, id: \.self) { url in
                    FileRow(url: url, title: url.lastPathComponent) { open(url) }.padding(.horizontal, -10)
                }
                if !job.body.isEmpty {
                    if expanded { Words(text: job.body) }
                    Button(expanded ? "Hide details" : "Show details") { withAnimation(.snappy(duration: 0.2)) { expanded.toggle() } }
                        .buttonStyle(.plain).foregroundStyle(Color.ink)
                }
            }
        }
        .padding(16)
        .animation(.fluid, value: job)
    }
}

private struct HelperRow: View {
    let helper: Job.Helper
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        HStack(spacing: 11) {
            ZStack {
                switch helper.status {
                case .working:
                    Circle().trim(from: 0.12, to: 0.88).stroke(Color.primary.opacity(0.75), style: .init(lineWidth: 2, lineCap: .round))
                        .phaseAnimator([0.0, 360]) { $0.rotationEffect(.degrees(still ? 0 : $1)) } animation: { $0 == 0 ? nil : .linear(duration: 1.1) }
                        .frame(width: 14, height: 14)
                case .done: Icon("checkmark", size: 15).transition(.scale(scale: 0.5).combined(with: .opacity))
                case .failed: Icon("error_circle", size: 15).foregroundStyle(.red).transition(.opacity)
                }
            }
            .frame(width: 20, height: 20)
            Text(helper.name).font(.ui(13.5, .medium)).lineLimit(1).layoutPriority(1)
            Spacer(minLength: 6)
            Text(helper.status == .working ? helper.step : helper.status == .done ? "Done" : "Didn’t finish")
                .font(.ui(12.5)).foregroundStyle(.secondary).lineLimit(1).contentTransition(.opacity)
        }
        .padding(.horizontal, 12).frame(height: 38)
        .accessibilityElement(children: .combine)
    }
}

struct ReplyCard: View {
    let reply: Reply
    let answer: (String) -> Void
    let leave: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            VStack(alignment: .leading, spacing: 4) {
                Text(reply.name).font(.ui(16, .semibold)).lineLimit(1)
                if !reply.text.isEmpty { Text(reply.text).lineSpacing(3).lineLimit(8).textSelection(.enabled) }
            }
            if !reply.problem.isEmpty { Text(reply.problem).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            HStack(spacing: 7) {
                ForEach(reply.moods, id: \.self) { mood in
                    Button { answer(mood) } label: {
                        HStack(spacing: 6) {
                            if reply.writing == mood { ProgressView().controlSize(.mini) }
                            Text(Reply.label(mood))
                        }
                    }
                    .buttonStyle(QuietButton())
                }
                Spacer(minLength: 0)
                Button("Leave it", action: leave).buttonStyle(.plain).foregroundStyle(.secondary).padding(.trailing, 4)
            }
            .disabled(reply.writing != nil)
        }
        .padding(16).animation(.fluid, value: reply)
    }
}

struct ApprovalCard: View {
    let approval: Approval
    let approve: ([String: String]) -> Void
    let cancel: () -> Void
    let edited: ([String: String]) -> Void
    @State private var fields: [String: String] = [:]
    @State private var telling: Task<Void, Never>?

    private var sending: Bool { approval.verb == "send" }
    private var open: Bool { approval.status == .waiting }
    private var message: Bool { approval.verb == "message" }
    private var unsend: Bool { approval.verb == "unsend" }
    private var event: Bool { ["event", "change_event"].contains(approval.verb) }
    private var changes: Bool { approval.verb == "change_event" }
    private var deletes: Bool { approval.verb == "delete_event" }
    private var doomed: [String] { (approval.fields["what"] ?? "").split(separator: "\n").map(String.init) }
    private var files: Binding<[URL]> {
        Binding { (fields["attached"] ?? approval.fields["attached"] ?? "").split(separator: "\n").map { URL(filePath: String($0)) } } set: { fields["attached"] = $0.map { $0.path(percentEncoded: false) }.joined(separator: "\n") }
    }
    private var hands: Bool { ["control", "press"].contains(approval.verb) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 13) {
                Group {
                    if approval.status == .acting { ProgressView().controlSize(.small) }
                    else { Icon(approval.status == .done ? "checkmark" : approval.status == .failed ? "error_circle" : sending ? "send" : event || deletes ? "calendar_ltr" : message || unsend ? "chat" : hands ? "cursor" : "window_console", size: 18) }
                }
                .frame(width: 38, height: 38).background(Color.soft, in: .rect(cornerRadius: 11, style: .continuous))
                Text(title).font(.ui(16, .semibold))
            }
            if sending {
                LetterFields(to: edit("to"), cc: edit("cc"), bcc: edit("bcc"), subject: edit("subject"), message: edit("body"), files: files).disabled(!open)
            } else if event {
                EventFields(title: edit("title"), start: edit("start"), minutes: edit("minutes"), place: edit("where"), guests: edit("guests"), asksGuests: true).disabled(!open)
                if !(fields["guests"] ?? "").isEmpty { Text("Google emails each guest about this.").font(.ui(13)).foregroundStyle(.secondary) }
            } else if approval.verb == "delete_event" {
                VStack(alignment: .leading, spacing: 8) { ForEach(Array(doomed.enumerated()), id: \.offset) { Text($1).lineSpacing(3) } }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(13).background(Color.page, in: .rect(cornerRadius: 12, style: .continuous))
                if !(approval.fields["guests"] ?? "").isEmpty { Text("Google tells the guests it’s cancelled.").font(.ui(13)).foregroundStyle(.secondary) }
            } else if message {
                Text("To \(approval.fields["to"] ?? "")").foregroundStyle(.secondary)
                TextField("Message", text: edit("text"), axis: .vertical).textFieldStyle(.plain).lineSpacing(4).lineLimit(1...14)
                    .padding(13).background(Color.page, in: .rect(cornerRadius: 12, style: .continuous)).disabled(!open)
            } else if unsend {
                Text("To \(approval.fields["to"] ?? ""), \(approval.fields["at"] ?? "")").foregroundStyle(.secondary)
                Text(approval.fields["text"] ?? "").lineSpacing(4).lineLimit(8).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(13).background(Color.page, in: .rect(cornerRadius: 12, style: .continuous))
            } else if approval.verb == "control" {
                Text(approval.fields["what"] ?? "").lineSpacing(3).textSelection(.enabled)
                Text("It asks again before anything is sent, bought or deleted. Press Esc to stop it.")
                    .font(.ui(13)).foregroundStyle(.secondary).lineSpacing(2)
            } else if approval.verb == "tool" {
                Text(approval.fields["action"] ?? "").fontWeight(.medium)
                if let details = approval.fields["details"], !details.isEmpty {
                    ScrollView { Text(details).lineSpacing(3).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.frame(maxHeight: 220).fixedSize(horizontal: false, vertical: true)
                        .padding(13).background(Color.page, in: .rect(cornerRadius: 12, style: .continuous))
                }
            } else if approval.verb == "press" {
                if let typed = approval.fields["text"], !typed.isEmpty {
                    ScrollView { Text(typed).lineSpacing(3).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                        .frame(maxHeight: 180).fixedSize(horizontal: false, vertical: true)
                        .padding(13).background(Color.page, in: .rect(cornerRadius: 12, style: .continuous)).accessibilityLabel("What Eevee typed: \(typed)")
                }
            } else {
                Text(approval.fields["what"] ?? "").lineSpacing(3)
                TextField("Command", text: edit("command"), axis: .vertical)
                    .textFieldStyle(.plain).font(.callout.monospaced()).lineLimit(1...10)
                    .padding(13).frame(maxWidth: .infinity, alignment: .leading).background(Color.page, in: .rect(cornerRadius: 12, style: .continuous)).disabled(!open)
            }
            if !approval.note.isEmpty {
                if open {
                    Text(approval.note).foregroundStyle(.red)
                } else if sending || message || unsend || event || deletes {
                    Text(approval.note).foregroundStyle(.secondary)
                } else {
                    ScrollView {
                        Text(approval.note).font(.callout.monospaced()).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 200).fixedSize(horizontal: false, vertical: true)
                }
            }
            if open || approval.status == .acting {
                HStack(spacing: 8) {
                    Spacer()
                    Button("Cancel", action: cancel).buttonStyle(QuietButton())
                    Button(changes ? "Change" : deletes ? "Delete" : event ? "Invite" : sending || message ? "Send" : unsend ? "Unsend" : ["control", "tool"].contains(approval.verb) ? "Allow" : approval.verb == "press" ? "Press it" : "Run") { approve(fields) }.buttonStyle(InkButton())
                }
                .disabled(!open)
            }
        }
        .padding(16)
        .onAppear { fields = approval.fields }
        .onChange(of: approval.fields) { fields = approval.fields }
        .onChange(of: fields) {
            telling?.cancel()
            guard open, fields != approval.fields else { return }
            let now = fields
            telling = Task { try? await Task.sleep(for: .seconds(0.4)); if !Task.isCancelled { edited(now) } }
        }
    }

    private var title: String {
        switch (approval.status, sending) {
        case (.waiting, true): "Send this email?"
        case (.waiting, _) where changes: "Change this event?"
        case (.acting, _) where changes: "Changing"
        case (.done, _) where changes: "Event changed"
        case (.waiting, _) where deletes: doomed.count > 1 ? "Delete these \(doomed.count) events?" : "Delete this event?"
        case (.acting, _) where deletes: "Deleting"
        case (.done, _) where deletes: doomed.count > 1 ? "Events deleted" : "Event deleted"
        case (.waiting, _) where event: "Send this invitation?"
        case (.acting, _) where event: "Inviting"
        case (.done, _) where event: "Invitation sent"
        case (.waiting, _) where message: "Send this on \(approval.fields["on"] ?? "WhatsApp")?"
        case (.acting, _) where message: "Sending"
        case (.done, _) where message: "Message sent"
        case (.waiting, _) where unsend: "Unsend this on \(approval.fields["on"] ?? "WhatsApp")?"
        case (.acting, _) where unsend: "Unsending"
        case (.done, _) where unsend: "Message unsent"
        case (.waiting, false) where approval.verb == "control": "Let Eevee use \(approval.fields["app"] ?? "this app")?"
        case (.waiting, false) where approval.verb == "press": "Press \(approval.fields["label"] ?? "this") in \(approval.fields["app"] ?? "the app")?"
        case (.waiting, false) where approval.verb == "tool": approval.fields["app"] == "Eevee" ? "Do this?" : "Let Eevee do this in \(approval.fields["app"] ?? "this service")?"
        case (.waiting, false): "Run this on \(approval.fields["on"] ?? "your Mac")?"
        case (.acting, true): "Sending"
        case (.acting, false): "Running"
        case (.done, true): "Email sent"
        case (.done, false): "Done"
        case (.failed, _): "It didn’t work"
        }
    }

    private func edit(_ key: String) -> Binding<String> {
        Binding { fields[key] ?? approval.fields[key] ?? "" } set: { fields[key] = $0 }
    }
}

private struct WebCard: View {
    let browser: Browser
    let web: WebRun
    @State private var picture: NSImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 13) {
                Group { if web.working && web.turn.isEmpty { ProgressView().controlSize(.small) } else { Icon(web.turn.isEmpty ? web.status == "done" ? "checkmark" : "error_circle" : "cursor", size: 18).foregroundStyle(web.turn.isEmpty ? .primary : Color.marker) } }
                    .frame(width: 38, height: 38).background(Color.soft, in: .rect(cornerRadius: 11, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(web.turn.isEmpty ? web.goal : web.turn).font(.ui(15, .semibold)).lineLimit(2)
                    Text(web.says).font(.ui(13)).foregroundStyle(.secondary).lineLimit(1).contentTransition(.opacity)
                }
                Spacer(minLength: 0)
                if web.working {
                    if !web.turn.isEmpty { Button("Open") { browser.show() }.buttonStyle(InkButton()) }
                    Button("Stop") { browser.stop() }.buttonStyle(QuietButton())
                }
            }
            if web.working, let picture {
                Button { browser.show() } label: {
                    Image(nsImage: picture).resizable().scaledToFit().clipShape(.rect(cornerRadius: 12, style: .continuous))
                        .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.hairline, lineWidth: 1) }.contentShape(.rect)
                }
                .buttonStyle(Press()).frame(maxWidth: 560, alignment: .leading).accessibilityLabel("The page Eevee is on. Open it").help("Open").transition(.opacity)
            }
        }
        .padding(14).animation(.fluid, value: web).animation(.fluid, value: picture == nil)
        .task(id: web.working) {
            while web.working, !Task.isCancelled {
                if let data = await browser.glimpse(), let image = NSImage(data: data) { picture = image }
                try? await Task.sleep(for: .milliseconds(700))
            }
            picture = nil
        }
    }
}
