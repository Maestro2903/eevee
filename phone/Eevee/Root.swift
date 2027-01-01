import SwiftUI

struct Root: View {
    let model: PhoneModel
    @State private var open = false
    @State private var pull: CGFloat = 0
    @State private var sliding = false
    @State private var ready = false
    @State private var sheet: Sheet?
    @State private var terminal = false
    @State private var shown: MacFile?
    @Environment(\.accessibilityReduceMotion) private var still

    enum Sheet: Int, Identifiable { case waiting, mail, music, files, routines, terminal, settings; var id: Int { rawValue } }

    var body: some View {
        GeometryReader { room in
            let width = min(336, room.size.width * 0.84), at = min(width, max(0, (open ? width : 0) + pull)), part = at / width
            ZStack(alignment: .leading) {
                Sidebar(model: model, drawn: open || pull != 0, show: { if $0 == .terminal { terminal = true } else { sheet = $0 } }, close: { settle(false) })
                    .allowsHitTesting(ready && !sliding)
                    .frame(width: width).offset(x: still ? 0 : (part - 1) * 40).opacity(0.4 + 0.6 * part).accessibilityHidden(!open)
                let sheetOfPaper = RoundedRectangle(cornerRadius: 46 * min(1, part * 4), style: .continuous)
                sheetOfPaper.fill(Color.page).shadow(color: .black.opacity(0.16 * part), radius: 26).ignoresSafeArea().offset(x: at)
                TalkView(model: model, covered: sheet != nil || terminal || shown != nil || model.liveTurn != nil, menu: { settle(!open) }, show: { sheet = $0 }).mask { sheetOfPaper.ignoresSafeArea() }.offset(x: at).allowsHitTesting(!open).accessibilityHidden(open)
                sheetOfPaper.fill(.black.opacity(0.14 * part)).ignoresSafeArea().offset(x: at).allowsHitTesting(open).onTapGesture { settle(false) }
                    .accessibilityLabel("Close the sidebar").accessibilityAddTraits(.isButton).accessibilityHidden(!open)
            }
            .gesture(SidebarPan(open: open) { sliding = true } moved: { pull = open ? min(0, $0) : max(0, $0) } ended: { settle((open ? width : 0) + $0 > width / 2) })
        }
        .background(Color.panel.ignoresSafeArea())
        .onChange(of: model.wantsMusic) { if model.wantsMusic { model.wantsMusic = false; sheet = .music } }
        .onChange(of: model.wantsRoutines, initial: true) { if model.wantsRoutines { model.wantsRoutines = false; sheet = .routines } }
        .onChange(of: model.wantsMail) { if model.wantsMail { model.wantsMail = false; sheet = .mail } }
        .onChange(of: model.sharedIn, initial: true) { if model.sharedIn != nil { sheet = nil; settle(false) } }
        .onChange(of: model.home) { sheet = nil; settle(false) }
        .onChange(of: model.closings) { (sheet, shown) = (nil, nil) }
        .onChange(of: shown) { tellWhatIsOpen() }
        .onChange(of: sheet) { tellWhatIsOpen() }
        #if DEBUG
        .task {
            guard let show = ProcessInfo.processInfo.environment["EEVEE_SHOW"], show != "widget" else { return }
            while !model.canType, ProcessInfo.processInfo.environment["EEVEE_GIVEN"] == nil { try? await Task.sleep(for: .milliseconds(100)) }
            try? await Task.sleep(for: .seconds(0.6))
            if show == "sidebar" { settle(true) } else { if show == "terminal" { terminal = true; return }; sheet = ["files": .files, "mail": .mail, "music": .music, "routines": .routines, "waiting": .waiting][show] ?? .settings }
        }
        #endif
        .sheet(item: $sheet) { which in
            switch which {
            case .waiting: WaitingPage(model: model)
            case .mail: MailPage(model: model)
            case .music: MusicPage(model: model)
            case .files: FilesPage(model: model)
            case .routines: RoutinesPage(model: model)
            case .settings: SettingsPage(model: model)
            case .terminal: EmptyView()
            }
        }
        .fullScreenCover(isPresented: $terminal) { TerminalPage(model: model) }
        .fullScreenCover(item: Bindable(model).liveTurn) { TurnPage(model: model, turn: $0) }
        .sheet(item: $shown) { Shown(model: model, file: $0).presentationBackground(Color.page) }
        .onChange(of: model.showing) {
            guard let file = model.showing else { return }
            model.showing = nil
            let busy = sheet != nil || terminal || shown != nil
            (sheet, terminal, shown) = (nil, false, nil)
            Task { if busy { try? await Task.sleep(for: .seconds(0.55)) }; shown = file }
        }
        .environment(model)
        #if DEBUG
        .overlay { if ProcessInfo.processInfo.environment["EEVEE_SHOW"] == "widget" { Demo.widgets } }
        #endif
    }

    private func tellWhatIsOpen() {
        let pages: [Sheet: (String, [String])] = [.mail: ("Mail", ["mail", "email"]), .music: ("Music", ["music"]), .files: ("Files", ["files", "folder"]), .routines: ("Routines", ["routines"]), .settings: ("Settings", ["settings"]), .waiting: ("What’s waiting", ["waiting"])]
        model.onScreen = (shown.map { [($0.name, ["folder", "file", "tab", "window", "document", "picture", "video"])] } ?? []) + (sheet.flatMap { pages[$0] }.map { [($0.0, $0.1 + ["page", "tab", "window"])] } ?? [])
    }

    private func settle(_ to: Bool) {
        if to != open { Haptic.picked.play() }
        if to { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
        ready = false
        withAnimation(still ? .easeOut(duration: 0.2) : .spring(duration: 0.38, bounce: 0.04)) { (open, pull) = (to, 0) } completion: { sliding = false; ready = open }
    }
}

struct Sidebar: View {
    let model: PhoneModel
    let drawn: Bool
    let show: (Root.Sheet) -> Void
    let close: () -> Void
    @State private var search = ""
    @State private var renaming: Talk?
    @State private var title = ""
    @State private var clearing = false
    @State private var removing: Talk?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
            HStack(spacing: 10) {
                Icon("search", size: 18).foregroundStyle(.secondary)
                TextField("Search chats", text: $search).submitLabel(.search).taps(search).autocorrectionDisabled()
                if !search.isEmpty { Button { search = "" } label: { Icon("dismiss", size: 16).frame(width: 30, height: 30).contentShape(.rect) }.foregroundStyle(.secondary).accessibilityLabel("Clear") }
            }
            .padding(.leading, 14).padding(.trailing, 6).frame(height: Space.touch).background(Color.primary.opacity(0.07), in: .capsule)
            Button { model.newTalk(); close() } label: { Icon("compose", size: 20).frame(width: Space.touch, height: Space.touch).background(Color.primary.opacity(0.07), in: .circle).contentShape(.circle) }.buttonStyle(Press()).accessibilityLabel("New chat")
            }
            .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 10)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if search.isEmpty {
                        if !model.waiting.isEmpty { line("alert", "Waiting for you", count: model.waiting.count) { show(.waiting) } }
                        line("mail", "Mail") { show(.mail) }
                        line("music_note_2", "Music") { show(.music) }
                        if model.given.contains("files") { line("folder", "Files") { show(.files) } }
                        line("routine", "Routines", count: model.routines.count(where: \.unread)) { show(.routines) }
                        if model.given.contains("shell") { line("window_console", "Terminal") { show(.terminal) } }
                    }
                    let near = model.chatsInReach.filter { search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) || $0.last.localizedCaseInsensitiveContains(search) }
                    let found = search.isEmpty ? near : near + model.foundTalks.filter { one in !near.contains { $0.id == one.id || $0.uid != nil && $0.uid == one.uid } }
                    let own = model.ownTalks.filter { search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) }
                    if search.isEmpty, !found.isEmpty || !own.isEmpty {
                        HStack {
                            Text("Chats").font(.ui(17, .semibold))
                            Spacer()
                            Button("Delete all") { clearing = true }.font(.ui(15, .medium)).foregroundStyle(.secondary).frame(minHeight: Space.touch).contentShape(.rect)
                        }
                        .padding(.horizontal, 14).padding(.top, 14)
                    }
                    if !own.isEmpty {
                        Text("On this iPhone").font(.ui(13, .medium)).foregroundStyle(.secondary).padding(.horizontal, 14).padding(.top, 6).padding(.bottom, 6)
                        ForEach(own, id: \.id) { one in
                            Button { model.open(own: one.id); close() } label: { name(one.title, here: model.hereOwn == one.id) }.buttonStyle(RowPress())
                        }
                    }
                    ForEach(Talk.grouped(found), id: \.name) { group in
                        Text(group.name).font(.ui(13, .medium)).foregroundStyle(.secondary).padding(.horizontal, 14).padding(.top, group.name == Talk.grouped(found).first?.name && own.isEmpty ? 4 : 20).padding(.bottom, 6)
                        ForEach(group.talks) { talk($0) }
                    }
                    if search.isEmpty, model.ready, model.moreTalks { Color.clear.frame(height: 30).id("older-\(model.talks.count)").onAppear { model.olderTalks() } }
                    if found.isEmpty, own.isEmpty { Text(search.isEmpty ? (model.ready ? "Your chats, from here and your Mac, are kept here." : "Your chats show here when your Mac is awake.") : "Nothing found").font(.ui(15)).foregroundStyle(.secondary).padding(14).padding(.top, 12) }
                }
                .padding(.horizontal, 10).padding(.bottom, 16)
            }
            .scrollDismissesKeyboard(.immediately).scrollIndicators(.hidden)
            .task(id: search) { if !search.isEmpty { try? await Task.sleep(for: .milliseconds(300)) }; if !Task.isCancelled { model.find(search) } }
            Button { show(.settings) } label: {
                HStack(spacing: 12) {
                    Orb(phase: .listening, audio: model.audio, shape: Prefs.shared.shape, tint: Prefs.shared.tint, resting: true, paused: !drawn).frame(width: 38, height: 38)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Settings").font(.ui(16, .medium))
                        HStack(spacing: 6) { Circle().fill(model.ready ? Color.allowed : .secondary.opacity(0.5)).frame(width: 7, height: 7); Text(model.status.line).font(.ui(13)).foregroundStyle(.secondary).lineLimit(1) }
                    }
                    Spacer(minLength: 0)
                    Icon("settings", size: 20).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12).frame(minHeight: 60).contentShape(.rect)
            }
            .buttonStyle(RowPress(radius: 18)).padding(.horizontal, 10).padding(.top, 4).padding(.bottom, 4)
            .overlay(alignment: .top) { Color.hairline.frame(height: 1).padding(.horizontal, 18) }
        }
        .confirmationDialog("Delete every chat?", isPresented: $clearing, titleVisibility: .visible) {
            Button("Delete all chats", role: .destructive) { model.clearTalks(); close() }
        } message: { Text(model.ready ? "They go from this iPhone and your Mac. You can’t undo this. What Eevee remembers about you stays." : "Only the chats kept on this iPhone go now. The ones on your Mac stay until it’s awake.") }
        .confirmationDialog("Delete “\(removing?.title ?? "")”?", isPresented: .init(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible, presenting: removing) { talk in
            Button("Delete chat", role: .destructive) { model.delete(talk) }
        } message: { _ in Text("It goes from this iPhone and your Mac. You can’t undo this.") }
        .alert("Rename chat", isPresented: .init(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $title)
            Button("Cancel", role: .cancel) {}
            Button("Rename") { if let renaming, !title.trimmingCharacters(in: .whitespaces).isEmpty { model.rename(renaming, title) } }
        }
    }

    private func line(_ icon: String, _ name: String, count: Int = 0, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Icon(icon, size: 20)
                Text(name).font(.ui(17, .medium))
                Spacer(minLength: 0)
                if count > 0 { Text("\(count)").font(.ui(13, .semibold)).foregroundStyle(Color.onMarker).frame(minWidth: 24, minHeight: 24).background(Color.marker, in: .capsule) }
            }
            .padding(.horizontal, 14).frame(minHeight: 48).contentShape(.rect)
        }
        .buttonStyle(RowPress())
    }

    private func name(_ title: String, here: Bool) -> some View {
        Text(title).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).frame(minHeight: Space.touch)
            .background(Color.primary.opacity(here ? 0.09 : 0), in: .rect(cornerRadius: 14, style: .continuous)).contentShape(.rect)
    }

    private func talk(_ talk: Talk) -> some View {
        Button { model.open(talk); close() } label: {
            name(talk.title, here: talk.isKept ? model.hereOwn.map(AloneTalk.key) == talk.uid : model.here == talk.id)
        }
        .buttonStyle(RowPress())
        .contextMenu {
            Button { model.pin(talk) } label: { Label { Text(talk.pinned ? "Unpin" : "Pin") } icon: { Image(talk.pinned ? "pin_off" : "pin") } }
            Button { title = talk.title; renaming = talk } label: { Label { Text("Rename") } icon: { Image("edit") } }
            Button(role: .destructive) { removing = talk } label: { Label { Text("Delete") } icon: { Image("delete") } }
        }
    }
}

extension PhoneModel {
    var status: (title: String, line: String) {
        let mac = pairing?.mac ?? "Your Mac"
        return switch link {
        case _ where Prefs.shared.standalone && alone && link != .offline: ("On its own", "Eevee is on this iPhone only")
        case .on: ("Connected", mac)
        case .offline: ("No internet", "No internet")
        case .refused where pairs, .waitingForMac where pairs: ("Not paired", "Not paired with \(mac)")
        case .off, .connecting: pairs ? ("Pairing", "Pairing with \(mac)") : ("Connecting", "Connecting to \(mac)")
        case .unreachable: alone ? ("On its own", "Your relay can’t be reached. Eevee is on this iPhone") : ("No relay", "Your relay can’t be reached")
        case .waitingForMac: alone ? ("On its own", "\(mac) is asleep. Eevee is on this iPhone") : ("Mac asleep", inCloud ? "\(mac) is asleep. Cloud agents are on" : "\(mac) is asleep or offline")
        case .refused: ("Removed", "This iPhone was removed")
        }
    }
}

struct WaitingPage: View {
    let model: PhoneModel
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        Page(title: "Waiting for you") {
            ScrollView { VStack(spacing: 16) { ForEach(model.waiting) { CardView(model: model, card: $0) } }.padding(Space.page).frame(maxWidth: .infinity) }
                .scrollDismissesKeyboard(.interactively)
                .overlay { if model.waiting.isEmpty { Blank(icon: "checkmark", title: "All done", text: "Emails, messages and commands wait here until you say yes.") } }
        }
    }
}
