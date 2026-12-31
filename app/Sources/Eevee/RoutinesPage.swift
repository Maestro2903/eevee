import SwiftUI

struct RoutinesPage: View {
    @Bindable var model: EeveeModel
    @State private var opened: String?
    @State private var removing: Routine?
    @State private var words = ""

    var body: some View {
        VStack(spacing: 0) {
            Header(title: "Routines") {
                Button { model.editingRoutine = Routine() } label: { HStack(spacing: 7) { Icon("add", size: 15); Text("New routine") } }
                    .buttonStyle(QuietButton()).disabled(model.editingRoutine != nil)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let new = model.editingRoutine, new.id.isEmpty { RoutineEditor(model: model, routine: new).id("new").transition(.fluid) }
                    if model.editingRoutine == nil { describe }
                    ForEach(Routine.grouped(model.routines), id: \.name) { group in
                        if !group.name.isEmpty { Text(group.name).font(.ui(14, .semibold)).foregroundStyle(.secondary).padding(.horizontal, 4).padding(.top, 8) }
                        ForEach(group.items) { one in
                            if model.editingRoutine?.id == one.id { RoutineEditor(model: model, routine: one).transition(.fluid) } else {
                                RoutineCard(model: model, routine: one, open: opened == one.id, toggle: { opened = opened == one.id ? nil : one.id; if one.unread { model.saw(routine: one) } }, edit: { model.editingRoutine = one }, remove: { removing = one })
                            }
                        }
                    }
                    if model.editingRoutine?.id != "" { examples }
                }
                .frame(maxWidth: 720).padding(.horizontal, 24).padding(.top, 8).padding(.bottom, 40).frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .animation(.fluid, value: model.routines).animation(.fluid, value: model.editingRoutine).animation(.fluid, value: opened)
        .confirmationDialog("Remove “\(removing?.name ?? "")”?", isPresented: .init(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { one in
            Button("Remove", role: .destructive) { model.remove(routine: one) }
        } message: { _ in Text("It stops running, and what it found before goes too.") }
        .onAppear { model.askRoutines(); DispatchQueue.main.async { NSApp.keyWindow?.makeFirstResponder(nil) } }
        .task { if UserDefaults.demo, ProcessInfo.processInfo.environment["EEVEE_DEMO_ROUTINES"] == "open" { try? await Task.sleep(for: .seconds(6)); opened = model.routines.first?.id } }
    }

    private var describe: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                InputBox(label: "Describe a routine", prompt: Routine.wish, text: $words, showsLabel: false) { send() }
                Button(action: send) { if model.draftingRoutine { ProgressView().controlSize(.small).frame(width: 34) } else { Text("Set up") } }.buttonStyle(InkButton()).disabled(words.trimmingCharacters(in: .whitespaces).isEmpty || model.draftingRoutine)
            }
            if let problem = model.routineProblem { Text(problem).font(.ui(13)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
        }
        .onChange(of: model.editingRoutine) { if model.editingRoutine != nil { words = "" } }
    }

    private func send() { if !words.trimmingCharacters(in: .whitespaces).isEmpty { model.draft(routine: words) } }

    private var examples: some View {
        let left = Routine.examples.filter { one in !model.routines.contains { $0.name == one.routine.name } }
        return VStack(alignment: .leading, spacing: 10) {
            if !left.isEmpty {
                Text("Ideas").font(.ui(14, .semibold)).padding(.top, 10)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: 12)], spacing: 12) {
                    ForEach(left) { one in
                        Button { model.editingRoutine = one.routine } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                Icon(one.icon, size: 18).foregroundStyle(Color.marker).frame(width: 34, height: 34).background(Color.soft, in: .rect(cornerRadius: 10, style: .continuous))
                                Text(one.routine.name).fontWeight(.medium)
                                Text(one.routine.what).font(.ui(12.5)).foregroundStyle(.secondary).lineSpacing(1.5).lineLimit(3).multilineTextAlignment(.leading)
                                Spacer(minLength: 0)
                            }
                            .padding(15).frame(maxWidth: .infinity, minHeight: 142, alignment: .topLeading).background(Color.panel.opacity(0.8), in: .rect(cornerRadius: 16, style: .continuous)).contentShape(.rect)
                        }
                        .buttonStyle(Press())
                    }
                }
            }
        }
    }
}

private struct RoutineCard: View {
    let model: EeveeModel
    let routine: Routine
    let open: Bool
    let toggle: () -> Void, edit: () -> Void, remove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 13) {
                Button(action: toggle) {
                    HStack(spacing: 13) {
                        ZStack {
                            if routine.running { ProgressView().controlSize(.small) } else { Icon("routine", size: 18).foregroundStyle(routine.on ? Color.marker : .secondary) }
                        }
                        .frame(width: 34, height: 34).background(routine.on ? Color.soft : .primary.opacity(0.07), in: .rect(cornerRadius: 10, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 7) {
                                Text(routine.name).fontWeight(.medium).lineLimit(1)
                                if routine.unread { Circle().fill(Color.marker).frame(width: 7, height: 7).accessibilityLabel("New result") }
                            }
                            Text(routine.running ? "Working on it" : !routine.why.isEmpty ? routine.why : "\(routine.said). \(routine.coming()).").font(.ui(12.5)).foregroundStyle(.secondary).lineLimit(2)
                        }
                        Spacer(minLength: 8)
                        Icon("chevron_down", size: 14).foregroundStyle(.secondary).rotationEffect(.degrees(open ? 180 : 0))
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityHint(open ? "Shows less" : "Shows what it found")
                Toggle(routine.name, isOn: .init(get: { routine.on }, set: { model.turn(routine: routine, $0) })).labelsHidden().toggleStyle(InkToggle())
            }
            .padding(.horizontal, 15).padding(.vertical, 13)
            if !open, let last = routine.runs.first { Text(last.line).font(.ui(13)).foregroundStyle(last.how == .failed ? AnyShapeStyle(.red) : last.seen ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary)).lineLimit(2).lineSpacing(2).padding(.leading, 62).padding(.trailing, 20).padding(.bottom, 14) }
            if open {
                Color.hairline.frame(height: 1).padding(.horizontal, 15)
                VStack(alignment: .leading, spacing: 16) {
                    Text(routine.what).lineSpacing(3).textSelection(.enabled)
                    HStack(spacing: 8) {
                        Button("Run now") { model.run(routine: routine) }.buttonStyle(QuietButton()).disabled(routine.running)
                        Button("Change", action: edit).buttonStyle(QuietButton())
                        Button("Remove", action: remove).buttonStyle(QuietButton())
                    }
                    if !routine.runs.isEmpty {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(routine.runs.prefix(8).enumerated()), id: \.element.id) { i, run in
                                if i > 0 { Color.hairline.frame(height: 1).padding(.vertical, 12) }
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack(spacing: 8) {
                                        Text(Routine.ago(run.at)).fontWeight(.medium)
                                        if run.cost > 0 { Text(Routine.spent(run.cost)) }
                                        Spacer(minLength: 0)
                                        if run.how == .done { Button("Ask about it") { model.talk(about: routine, run) }.buttonStyle(.plain).fontWeight(.medium).foregroundStyle(Color.marker).frame(height: 24).contentShape(.rect) }
                                    }
                                    .font(.ui(12.5)).foregroundStyle(.secondary)
                                    Text(run.line).foregroundStyle(run.how == .failed ? AnyShapeStyle(.red) : run.how == .done ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary)).lineSpacing(3).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                                    if i == 0, !run.body.isEmpty { Markdown(text: run.body).padding(.top, 5) }
                                }
                            }
                        }
                    }
                }
                .padding(15).padding(.leading, 47).transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).background(Color.panel.opacity(0.8), in: .rect(cornerRadius: 16, style: .continuous)).clipShape(.rect(cornerRadius: 16, style: .continuous))
    }
}

struct RoutineEditor: View {
    let model: EeveeModel
    @State var routine: Routine
    @FocusState private var writing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text("What should Eevee do?").font(.ui(13, .medium))
                TextField("What should Eevee do?", text: $routine.what, prompt: Text("Tell me what’s on my calendar and who emailed me"), axis: .vertical).textFieldStyle(.plain).labelsHidden().lineLimit(3...9).lineSpacing(3).focused($writing)
                    .padding(12).frame(maxWidth: .infinity, alignment: .topLeading).background(Color.page, in: .rect(cornerRadius: 10, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(writing ? Color.marker : .hairline, lineWidth: writing ? 1.5 : 1).allowsHitTesting(false) }
                    .contentShape(.rect).onTapGesture { writing = true }
            }
            InputBox(label: "Name", prompt: "Morning briefing", text: $routine.name)
            VStack(alignment: .leading, spacing: 10) {
                Text("When").font(.ui(13, .medium))
                HStack(spacing: 10) {
                    Choice("How often", $routine.kind, Routine.Kind.allCases.map { ($0, $0.name) })
                    if routine.kind == .hours { Choice("How far apart", $routine.every, [1, 2, 3, 4, 6, 8, 12].map { ($0, $0 == 1 ? "Every hour" : "Every \($0) hours") }) }
                    if routine.kind == .month { Choice("Day of the month", $routine.date, (1...31).map { ($0, $0 == 31 ? "On the last day" : "On day \($0)") }) }
                    if routine.kind == .once { DatePicker("Day", selection: $routine.day, in: Calendar.current.startOfDay(for: .now)..., displayedComponents: .date).labelsHidden() }
                    Text(routine.kind == .hours ? "from" : "at").foregroundStyle(.secondary)
                    DatePicker("Time", selection: $routine.time, displayedComponents: .hourAndMinute).labelsHidden()
                    Spacer(minLength: 0)
                }
                if routine.kind == .chosen {
                    HStack(spacing: 6) {
                        ForEach(0..<7, id: \.self) { d in
                            let on = routine.days.contains(d)
                            Button { if on { routine.days.remove(d) } else { routine.days.insert(d) } } label: {
                                Text(Routine.dayNames[d]).font(.ui(13, .medium)).foregroundStyle(on ? Color.onMarker : .ink).frame(width: 34, height: 34).background(on ? Color.marker : .primary.opacity(0.08), in: .circle).contentShape(.circle)
                            }
                            .buttonStyle(Press()).accessibilityLabel(Routine.dayWords[d]).accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                    .transition(.fluid)
                }
            }
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Say it out loud")
                    Text("When you’re at the Mac and not in a call.").font(.ui(12.5)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Toggle("Say it out loud", isOn: $routine.aloud).labelsHidden().toggleStyle(InkToggle())
            }
            if let problem = model.routineProblem { Text(problem).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            HStack(spacing: 8) {
                Button(routine.id.isEmpty ? "Add routine" : "Save") { model.save(routine: routine) }.buttonStyle(InkButton()).disabled(!routine.ready)
                Button("Cancel") { model.editingRoutine = nil }.buttonStyle(QuietButton())
            }
        }
        .padding(18).background(Color.panel.opacity(0.8), in: .rect(cornerRadius: 16, style: .continuous))
        .animation(.fluid, value: routine.kind).animation(.fluid, value: model.routineProblem)
        .onAppear { if routine.what.isEmpty { writing = true } }
    }
}
