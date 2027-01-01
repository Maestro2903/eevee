import SwiftUI

struct RoutinesPage: View {
    let model: PhoneModel
    @State private var editing: Routine?
    @State private var removing: Routine?
    @State private var words = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Page(title: "Routines") {
            Group {
                if !model.canRoutines { Blank(icon: "routine", title: "Your Mac is away", text: "To use routines without it, turn on Works without this Mac and Accounts for this iPhone, in Eevee’s Settings on your Mac.") } else {
                    CardPage {
                        describe
                        let groups = Routine.grouped(model.routines)
                        ForEach(groups, id: \.name) { group in
                            RowCard(title: group.name, note: group.name == groups.last?.name && !model.ownRoutinesReady ? "They run while your Mac is awake." : "") {
                                ForEach(group.items) { one in
                                    NavigationLink(value: one.id) { row(one) }.buttonStyle(RowPress(radius: 0)).containerValue(\.ruleInset, 64)
                                }
                            }
                        }
                        if !groups.isEmpty, model.ownRoutinesReady {
                            RowCard(note: "With your Mac off, a routine runs here once you open Eevee.") {
                                SwitchRow("bell", "Remind me here", .init(get: { Prefs.shared.reminds && model.remindersAllowed }, set: { on in Task { await model.setReminds(on) } }))
                            }
                        }
                        let left = Routine.examples.filter { one in !model.routines.contains { $0.name == one.routine.name } }
                        if !left.isEmpty {
                            RowCard(title: "Ideas") {
                                ForEach(left) { one in Button { editing = one.routine } label: { CardRow(one.icon, one.routine.name, detail: one.routine.what, end: .goes) }.buttonStyle(RowPress(radius: 0)).containerValue(\.ruleInset, 64) }
                            }
                        }
                    }
                }
            }
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button { editing = Routine() } label: { Icon("add", size: 21).frame(width: Space.touch, height: Space.touch).contentShape(.rect) }.disabled(!model.canRoutines).accessibilityLabel("New routine") } }
            .navigationDestination(for: String.self) { id in RoutineDetail(model: model, id: id, edit: { editing = $0 }, remove: { removing = $0 }) }
        }
        .task(id: model.ready) { model.askRoutines() }
        .task(id: model.routines.isEmpty) { await model.checkReminders() }
        .sheet(item: $editing) { RoutineEditor(model: model, routine: $0) }
        .confirmationDialog("Remove “\(removing?.name ?? "")”?", isPresented: .init(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible, presenting: removing) { one in
            Button("Remove", role: .destructive) { model.remove(routine: one) }
        } message: { _ in Text("It stops running, and what it found before goes too.") }
    }

    private var describe: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .bottom, spacing: 6) {
                TextField(Routine.wish, text: $words, axis: .vertical).lineLimit(1...4).taps(words).submitLabel(.done).padding(.leading, 18).padding(.vertical, 15)
                Button { model.draft(routine: words) } label: {
                    ZStack { if model.draftingRoutine { ProgressView().tint(Color.onMarker) } else { Icon("arrow_up", size: 20) } }.foregroundStyle(Color.onMarker).frame(width: 40, height: 40).background(Color.marker, in: .circle).padding(6).contentShape(.circle)
                }
                .buttonStyle(Press()).disabled(words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.draftingRoutine || !model.canRoutines).opacity(words.isEmpty ? 0.35 : 1).accessibilityLabel("Set up")
            }
            .background(Color.panel, in: .rect(cornerRadius: Space.field, style: .continuous))
            if let problem = model.routineProblem, editing == nil { Text(problem).font(.ui(14)).foregroundStyle(.red).padding(.horizontal, 16) }
        }
        .onChange(of: model.drafted) { if let one = model.drafted { (editing, words) = (one, ""); model.drafted = nil } }
    }

    private func row(_ one: Routine) -> some View {
        HStack(spacing: 14) {
            Badge("routine").opacity(one.on ? 1 : 0.5)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 7) { Text(one.name).lineLimit(1); if one.unread { Circle().fill(Color.marker).frame(width: 8, height: 8).accessibilityLabel("New result") } }
                Text(one.running ? "Working on it" : one.on ? one.said : "Paused").font(.ui(13)).foregroundStyle(.secondary).lineLimit(1)
                if let last = one.runs.first { Text(last.line).font(.ui(14)).foregroundStyle(last.how == .failed ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary)).lineLimit(2).padding(.top, 3) }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 4)
            if one.running { ProgressView() } else { Icon("chevron_right", size: 15).foregroundStyle(.secondary) }
        }
        .rowSpace(icon: true)
    }
}

private struct RoutineDetail: View {
    let model: PhoneModel
    let id: String
    let edit: (Routine) -> Void, remove: (Routine) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack { if let routine = model.routines.first(where: { $0.id == id }) { page(routine) } else { Color.page.ignoresSafeArea() } }
            .task(id: model.routines.first { $0.id == id }?.unread) { if let one = model.routines.first(where: { $0.id == id }), one.unread { model.saw(routine: one) } }
            .onChange(of: model.routines.contains { $0.id == id }) { _, here in if !here { dismiss() } }
    }

    private func page(_ routine: Routine) -> some View {
        CardPage {
            RowCard(note: routine.why.isEmpty ? routine.coming() + "." : routine.why) {
                Text(routine.what).lineSpacing(3).textSelection(.enabled).rowSpace()
                CardRow("timer", routine.said)
                SwitchRow("routine", "On", .init(get: { routine.on }, set: { model.turn(routine: routine, $0) }))
            }
            HStack(spacing: 10) {
                Button { model.run(routine: routine) } label: { Text(routine.running ? "Working" : "Run now").frame(maxWidth: .infinity) }.buttonStyle(QuietButton()).disabled(routine.running)
                Button { edit(routine) } label: { Text("Change").frame(maxWidth: .infinity) }.buttonStyle(QuietButton())
                Button { remove(routine) } label: { Text("Remove").frame(maxWidth: .infinity) }.buttonStyle(QuietButton())
            }
            .lineLimit(1).minimumScaleFactor(0.8).disabled(!model.canRoutines)
            if !routine.runs.isEmpty {
                RowCard(title: "What it found") {
                    ForEach(routine.runs.prefix(10)) { run in
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 8) {
                                Text(Routine.ago(run.at)).fontWeight(.medium)
                                if run.cost > 0 { Text(Routine.spent(run.cost)) }
                                Spacer(minLength: 0)
                                if run.how == .done { Button("Ask about it") { model.talk(about: routine, run) }.fontWeight(.medium).foregroundStyle(Color.marker).frame(minHeight: 32).contentShape(.rect) }
                            }
                            .font(.ui(13)).foregroundStyle(.secondary)
                            Text(run.line).foregroundStyle(run.how == .failed ? AnyShapeStyle(.red) : run.how == .done ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary)).lineSpacing(3)
                            if run == routine.runs.first, !run.body.isEmpty { Words(text: run.body).font(.ui(15)).tint(Color.marker).padding(.top, 6) }
                        }
                        .textSelection(.enabled).padding(.vertical, 4).rowSpace()
                    }
                }
            }
        }
        .navigationTitle(routine.name).navigationBarTitleDisplayMode(.inline)
    }
}

struct RoutineEditor: View {
    let model: PhoneModel
    @State var routine: Routine
    @State private var sent = false
    @FocusState private var writing: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            CardPage {
                RowCard(title: "What should Eevee do?") {
                    TextField("Tell me what’s on my calendar and who emailed me", text: $routine.what, axis: .vertical).lineLimit(3...10).lineSpacing(3).focused($writing).taps(routine.what).padding(.vertical, 5).rowSpace().onTapGesture { writing = true }
                }
                RowCard(title: "Name") { TextField("Morning briefing", text: $routine.name).submitLabel(.done).taps(routine.name).rowSpace() }
                RowCard(title: "When") {
                    PickRow("calendar_ltr", "How often", $routine.kind, Routine.Kind.allCases.map { ($0, $0.name) })
                    if routine.kind == .chosen {
                        HStack(spacing: 0) {
                            ForEach(0..<7, id: \.self) { d in
                                let on = routine.days.contains(d)
                                Button { if on { routine.days.remove(d) } else { routine.days.insert(d) }; Haptic.picked.play() } label: {
                                    Text(Routine.dayNames[d]).font(.ui(15, .medium)).foregroundStyle(on ? Color.onMarker : .ink).frame(width: 38, height: 38).background(on ? Color.marker : .primary.opacity(0.08), in: .circle).frame(maxWidth: .infinity, minHeight: Space.touch).contentShape(.rect)
                                }
                                .buttonStyle(Press()).accessibilityLabel(Routine.dayWords[d]).accessibilityAddTraits(on ? .isSelected : [])
                            }
                        }
                        .padding(.horizontal, 8).frame(minHeight: 60)
                    }
                    if routine.kind == .month { PickRow("calendar_ltr", "Day", $routine.date, (1...31).map { ($0, $0 == 31 ? "The last day" : "\($0)") }) }
                    if routine.kind == .hours { PickRow("arrow_repeat_all", "How far apart", $routine.every, [1, 2, 3, 4, 6, 8, 12].map { ($0, $0 == 1 ? "1 hour" : "\($0) hours") }) }
                    if routine.kind == .once { DatePicker(selection: $routine.day, in: Calendar.current.startOfDay(for: .now)..., displayedComponents: .date) { RowName(icon: "calendar_ltr", name: "Day") }.rowSpace(icon: true) }
                    DatePicker(selection: $routine.time, displayedComponents: .hourAndMinute) { RowName(icon: "timer", name: routine.kind == .hours ? "From" : "Time") }.rowSpace(icon: true)
                }
                .tint(Color.marker)
                RowCard(note: "When you’re at the Mac and not in a call.") { SwitchRow("speaker_2", "Say it on the Mac", $routine.aloud) }
                if let problem = model.routineProblem { Text(problem).foregroundStyle(.red).padding(.horizontal, 16) }
            }
            .scrollDismissesKeyboard(.interactively).animation(.fluid, value: routine.kind)
            .navigationTitle(routine.id.isEmpty ? "New routine" : "Change routine").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) { Button("Save") { sent = true; model.save(routine: routine) }.fontWeight(.semibold).disabled(!routine.ready || !model.canRoutines || model.savingRoutine) }
            }
        }
        .font(.ui(16)).foregroundStyle(Color.ink, Color.quiet).tint(Color.ink).presentationBackground(Color.page).presentationCornerRadius(34)
        .onChange(of: model.savedRoutines) { if sent { dismiss() } }
        .onAppear { model.routineProblem = nil }
    }
}
