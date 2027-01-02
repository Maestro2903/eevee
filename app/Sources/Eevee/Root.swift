import SwiftUI

struct ContentView: View {
    @Bindable var model: EeveeModel
    @State private var dropping = false
    @State private var forgetting = false

    var body: some View {
        Group {
            if model.introducing, !model.vault.on || model.vault.isOpen { SetupView(model: model).transition(.fluid) } else {
            switch model.setup {
            case .starting: ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            case .needsKeys: SetupView(model: model)
            case .failed(let why):
                Blank(text: why) {
                    HStack(spacing: 8) {
                        Button(model.retrying ? "Trying" : "Try again") { model.retry() }.buttonStyle(InkButton()).disabled(model.retrying)
                        if model.vault.on, !model.vault.isOpen { Button("Paste keys on this Mac") { forgetting = true }.buttonStyle(QuietButton()) }
                    }
                    .modifier(PasteAgain(vault: model.vault, asks: $forgetting))
                }
            case .ready: Shell(model: model).transition(.fluid)
            }
            }
        }
        .background { if model.setup != .ready || model.introducing { Color.page } }
        .font(.ui(14))
        .ignoresSafeArea()
        .foregroundStyle(Color.ink, Color.quiet).tint(.ink)
        .overlay {
            if dropping {
                Text("Drop to give Eevee these files").font(.ui(22, .medium))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.page.opacity(0.94))
                    .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Color.marker, lineWidth: 2).padding(10) }
                    .ignoresSafeArea()
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard model.setup == .ready else { return false }
            if model.place == .chat { model.give(urls) } else { model.add(urls) }
            return true
        } isTargeted: { dropping = $0 && model.setup == .ready }
        .frame(minWidth: 400, maxWidth: .infinity, minHeight: 540, maxHeight: .infinity)
    }
}

struct Shell: View {
    @Bindable var model: EeveeModel
    @AppStorage("sidebar") private var pinned = true
    @State private var peeking = false
    @State private var room = Room(width: 1000)
    @Environment(\.accessibilityReduceMotion) private var still

    private var narrow: Bool { room.narrow }
    private var showing: Bool { narrow ? peeking : pinned }

    private struct Room: Equatable {
        let narrow: Bool, column, beside: CGFloat
        init(width: CGFloat) { (narrow, column, beside) = (width < 760, Column.width(in: width), Column.width(in: width - Shell.sidebar)) }
    }

    static let sidebar: CGFloat = 244

    var body: some View {
        ZStack(alignment: .topLeading) {
            HStack(spacing: 0) {
                if showing && !narrow { ZStack { SidebarMaterial(); Color.marker.opacity(0.05) }.frame(width: Self.sidebar).transition(.move(edge: .leading)) }
                Color.page
            }
            HStack(spacing: 0) {
                if showing && !narrow {
                    sidebar.overlay(alignment: .trailing) { Color.hairline.frame(width: 1) }
                        .transition(.move(edge: .leading))
                }
                ZStack(alignment: .bottom) {
                    page.id(model.place).transition(.page)
                    if model.talking && model.place != .chat {
                        PresencePill(model: model).padding(.bottom, model.place == .music ? 100 : 20).transition(.fluid(from: 0.8, anchor: .bottom))
                    }
                }
                .animation(.fluid, value: model.talking)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .environment(\.column, showing && !narrow ? room.beside : room.column)
                .environment(\.controlsWidth, showing && !narrow ? 24 : model.fullScreen ? 60 : 126)
                .animation(.fluid, value: model.place)
            }
            if narrow && peeking {
                Color.black.opacity(0.4).onTapGesture { peeking = false }.transition(.opacity)
                sidebar.background { ZStack { SidebarMaterial(); Color.page.opacity(0.5) } }
                    .transition(.move(edge: .leading))
            }
            if !showing {
                IconButton("panel_left", "Show sidebar", size: 18, action: toggle)
                    .padding(.leading, model.fullScreen ? 14 : 80).padding(.top, 9).transition(.opacity)
            }
            if model.searching {
                Color.black.opacity(0.28).contentShape(.rect).onTapGesture { model.searching = false }.transition(.opacity)
                Palette(model: model) { model.searching = false }
                    .padding(.horizontal, 24).padding(.top, 96).frame(maxWidth: .infinity)
                    .transition(.fluid(from: 0.95, anchor: .top))
            }
        }
        .overlay(alignment: .bottom) { Toast(model: model) }
        .confirmationDialog("Delete “\(model.deleting?.title ?? "")”?", isPresented: .init(get: { model.deleting != nil }, set: { if !$0 { model.deleting = nil } }), presenting: model.deleting) { talk in
            Button("Delete chat", role: .destructive) { model.delete(talk) }
        } message: { _ in Text("It goes from this Mac and your phone. You can’t undo this.") }
        .onGeometryChange(for: Room.self) { Room(width: $0.size.width) } action: { room = $0 }
        .onChange(of: model.place) { peeking = false }
        .animation(still ? nil : .fluid, value: showing)
        .animation(.fluid, value: model.searching)
        .background { Button("") { model.searching.toggle() }.keyboardShortcut("k").opacity(0).accessibilityHidden(true) }
        .background { Button("", action: toggle).keyboardShortcut("s", modifiers: [.command, .control]).opacity(0).accessibilityHidden(true) }
    }

    private var sidebar: some View { Sidebar(model: model, hide: toggle).frame(width: Self.sidebar) }

    private func toggle() { if narrow { peeking.toggle() } else { pinned.toggle() } }

    @ViewBuilder private var page: some View {
        switch model.place {
        case .chat: ChatPage(model: model)
        case .mail: MailPage(model: model)
        case .music: MusicPage(model: model)
        case .files: FilesPage(model: model)
        case .routines: RoutinesPage(model: model)
        case .settings: SettingsView(model: model)
        case .past(let id):
            PastView(model: model, talk: model.talk(id)).id(id)
        }
    }
}

extension EnvironmentValues {
    @Entry var controlsWidth: CGFloat = 24
}

struct Header<Trailing: View>: View {
    let title: String
    @ViewBuilder let trailing: Trailing
    @Environment(\.controlsWidth) private var controlsWidth

    var body: some View {
        HStack(spacing: 10) {
            Text(title).font(.ui(17, .medium)).lineLimit(1)
            Spacer(minLength: 8)
            trailing
        }
        .padding(.leading, controlsWidth).padding(.trailing, 16)
        .frame(height: 52)
        .background(WindowDrag())
    }
}

extension Header where Trailing == EmptyView {
    init(title: String) { self.init(title: title) { EmptyView() } }
}

struct WindowDrag: NSViewRepresentable {
    final class Handle: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseUp(with event: NSEvent) { if event.clickCount == 2 { window?.performZoom(nil) } }
    }
    func makeNSView(context: Context) -> NSView { Handle() }
    func updateNSView(_ view: NSView, context: Context) {}
}

private struct Toast: View {
    let model: EeveeModel

    var body: some View {
        let text = model.problem ?? model.notice
        ZStack {
            if let text {
                HStack(spacing: 10) {
                    if model.problem != nil { Icon("error_circle", size: 18).foregroundStyle(.red) }
                    Text(text).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 16).padding(.vertical, 11)
                .glass(18)
                .frame(maxWidth: 460)
                .padding(.bottom, model.talking && model.place != .chat ? (model.place == .music ? 172 : 92) : model.talking ? 210 : 104)
                .transition(.fluid(from: 0.92, anchor: .bottom))
            }
        }
        .onChange(of: text) { if let text { AccessibilityNotification.Announcement(text).post() } }
        .animation(.fluid, value: text)
        .allowsHitTesting(false)
    }
}

struct Sidebar: View {
    @Bindable var model: EeveeModel
    let hide: () -> Void
    @AppStorage("pinnedOpen") private var pinnedOpen = true
    @AppStorage("chatsOpen") private var recentOpen = true
    @State private var renaming: Int?
    @State private var clearing = false
    @Namespace private var slide

    private var marked: Place? { openTalk == nil && Self.places.contains { $0.0 == model.place } ? model.place : nil }

    static let places: [(Place, String, String)] = [
        (.chat, "home", "Home"), (.mail, "mail", "Mail"), (.music, "music_note_2", "Music"),
        (.files, "folder", "Files"), (.routines, "routine", "Routines"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !model.fullScreen {
                HStack(spacing: 0) {
                    Spacer()
                    IconButton("panel_left", "Hide sidebar  ⌃⌘S", size: 18, action: hide)
                }
                .padding(.trailing, 10).frame(height: 52)
                .background(WindowDrag())
            }

            HStack(spacing: 6) {
                SearchField { model.searching = true }
                NewChat { model.newChat() }
                if model.fullScreen { IconButton("panel_left", "Hide sidebar  ⌃⌘S", size: 18, action: hide) }
            }
            .padding(.horizontal, 10).padding(.top, model.fullScreen ? 10 : 0).padding(.bottom, 12)

            VStack(spacing: 1) {
                ForEach(Array(Self.places.enumerated()), id: \.offset) { i, p in
                    item(p.0, p.1, p.2)
                        .matchedGeometryEffect(id: p.0, in: slide)
                }
            }
            .task(id: model.mailAddress) { if model.letters.isEmpty && !model.mailLoading { model.loadMail() } }
            .background { if let marked { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.soft).matchedGeometryEffect(id: marked, in: slide, isSource: false).transition(.opacity) } }
            .padding(.horizontal, 10)

            chats

            VStack(spacing: 8) {
                if let track = model.track, model.place != .music, model.place != .chat || !model.moments.isEmpty {
                    MiniPlayer(model: model, track: track) { model.place = .music }.transition(.fluid(from: 0.94, anchor: .bottom))
                }
                Account(model: model)
            }
            .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 10)
        }
        .font(.ui(14))
        .frame(maxHeight: .infinity)
        .animation(.fluid, value: pinnedOpen).animation(.fluid, value: recentOpen)
        .animation(.fluid, value: model.talks).animation(.fluid, value: model.place)
    }

    private var openTalk: Int? {
        if case .past(let id) = model.place { return id }
        return model.place == .chat && !model.moments.isEmpty ? model.currentTalk : nil
    }

    private var chats: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    let pinned = model.talks.filter(\.pinned), recent = model.talks.filter { !$0.pinned }
                    if !pinned.isEmpty { section("Pinned", pinned, $pinnedOpen) }
                    if !recent.isEmpty { section("Recents", recent, $recentOpen) }
                    if model.moreTalks, recentOpen { Color.clear.frame(height: 30).id("older-\(model.talks.count)").onAppear { model.olderTalks() } }
                }
                .padding(.horizontal, 10).padding(.top, 4).padding(.bottom, 44)
            }
            .scrollIndicators(.never)
            .onChange(of: openTalk, initial: true) { if let openTalk { withAnimation(.smooth(duration: 0.25)) { reader.scrollTo(openTalk, anchor: .center) } } }
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 8)
                    Color.black
                    LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black.opacity(0.55), location: 0.45), .init(color: .clear, location: 1)],
                                   startPoint: .top, endPoint: .bottom).frame(height: 56)
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    @ViewBuilder private func section(_ name: String, _ talks: [Talk], _ open: Binding<Bool>) -> some View {
        SectionTitle(name: name, open: open).padding(.top, 14)
            .overlay(alignment: .bottomTrailing) {
                if name == "Recents" { Button("Delete all") { clearing = true }.buttonStyle(.plain).font(.ui(13, .medium)).foregroundStyle(.secondary).padding(.horizontal, 9).frame(height: 26).contentShape(.rect).help("Delete every chat") }
            }
            .confirmationDialog("Delete every chat?", isPresented: name == "Recents" ? $clearing : .constant(false), titleVisibility: .visible) {
                Button("Delete all chats", role: .destructive) { model.deleteAllTalks() }
            } message: { Text("They go from this Mac and your phone. You can’t undo this. What Eevee remembers about you stays.") }
        if open.wrappedValue {
            ForEach(talks) { talk in
                if renaming == talk.id {
                    NameField(name: talk.title) { new in
                        if let new { model.rename(talk, new) }
                        renaming = nil
                    }
                } else {
                    TalkRow(model: model, talk: talk, open: openTalk == talk.id) { renaming = talk.id }.id(talk.id)
                }
            }
        }
    }

    private func item(_ place: Place, _ icon: String, _ name: String) -> some View {
        let here = marked == place
        return PillRow(selected: here, marked: false) {
            if place == .chat { model.newChat() } else { model.place = place }
        } content: {
            Icon(here ? icon + "_filled" : icon, size: 18).foregroundStyle(here ? Color.marker : .ink)
            Text(name).fontWeight(here ? .medium : .regular)
            Spacer(minLength: 0)
            let count = place == .mail ? model.unread : place == .routines ? model.routines.count(where: \.unread) : 0
            if count > 0 {
                Text(count, format: .number).font(.ui(13).monospacedDigit()).opacity(0.65).accessibilityLabel("\(count) unread")
            }
        }
        .accessibilityAddTraits(here ? .isSelected : [])
    }
}

private struct SearchField: View {
    let open: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: open) {
            HStack(spacing: 8) {
                Icon("search", size: 16)
                Text("Search")
                Spacer(minLength: 0)
                Text("⌘K").font(.ui(13)).opacity(0.7)
            }
            .foregroundStyle(.secondary).padding(.horizontal, 10).frame(height: 34)
            .background(.primary.opacity(hovering ? 0.12 : 0.07), in: .capsule).contentShape(.capsule)
        }
        .buttonStyle(.plain).onHover { hovering = $0 }.accessibilityLabel("Search everything")
    }
}

private struct NewChat: View {
    let start: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: start) {
            Icon("compose", size: 18).frame(width: 34, height: 34)
                .background(.primary.opacity(hovering ? 0.12 : 0.07), in: .circle).contentShape(.circle)
        }
        .buttonStyle(.plain).onHover { hovering = $0 }.accessibilityLabel("New chat").help("New chat  ⌘N")
    }
}

private struct SectionTitle: View {
    let name: String
    @Binding var open: Bool
    @State private var hovering = false

    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 4) {
                Text(name).font(.ui(13, .medium))
                Icon("chevron_right", size: 12).rotationEffect(.degrees(open ? 90 : 0)).opacity(hovering || !open ? 1 : 0)
                Spacer(minLength: 0)
            }
            .foregroundStyle(.secondary).padding(.horizontal, 9).frame(height: 26).contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
        .accessibilityValue(open ? "Expanded" : "Collapsed")
    }
}

private struct TalkRow: View {
    let model: EeveeModel
    let talk: Talk
    let open: Bool
    let rename: () -> Void
    @State private var hovering = false

    var body: some View {
        PillRow(selected: open, height: 32) { model.open(talk) } content: {
            Text(talk.title).lineLimit(1).opacity(open ? 1 : 0.86)
            Spacer(minLength: hovering ? 24 : 0)
        }
        .overlay(alignment: .trailing) {
            if hovering {
                Menu { actions } label: {
                    Icon("more_horizontal", size: 18).foregroundStyle(Color.ink).frame(width: 26, height: 26).contentShape(.rect)
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().padding(.trailing, 5)
                .accessibilityLabel("Options for \(talk.title)")
            }
        }
        .onHover { hovering = $0 }
        .contextMenu { actions }
        .help("\(talk.title)\n\(talk.started.formatted(date: .abbreviated, time: .shortened))")
    }

    @ViewBuilder private var actions: some View {
        Button(talk.pinned ? "Unpin" : "Pin") { model.pin(talk) }
        Button("Rename", action: rename)
        Divider()
        Button("Delete…", role: .destructive) { model.deleting = talk }
    }
}

private struct NameField: View {
    @State var name: String
    let done: (String?) -> Void
    @FocusState private var focused: Bool

    var body: some View {
        TextField("Name", text: $name).textFieldStyle(.plain).focused($focused)
            .padding(.horizontal, 9).frame(height: 32)
            .overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.marker) }
            .onSubmit { done(name) }
            .onExitCommand { done(nil) }
            .onChange(of: focused) { if !focused { done(nil) } }
            .onAppear { focused = true }
    }
}

private struct Account: View {
    let model: EeveeModel
    @State private var hovering = false

    private static let mark = Bundle.main.url(forResource: "orb", withExtension: "png").flatMap(NSImage.init(contentsOf:)) ?? NSApp.applicationIconImage!
    private var here: Bool { model.place == .settings }

    private var status: String {
        model.phase != .asleep ? model.phase.status : model.hearing.short
    }

    var body: some View {
        Button { model.place = .settings } label: {
            HStack(spacing: 10) {
                Image(nsImage: Self.mark).resizable().interpolation(.high).frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 0) {
                    Text(model.name.isEmpty ? "Eevee" : model.name).font(.ui(14, .medium)).lineLimit(1)
                    Text(status).font(.ui(12)).opacity(0.62).lineLimit(1)
                }
                Spacer(minLength: 0)
                Icon(here ? "settings_filled" : "settings", size: 18).foregroundStyle(here ? Color.marker : .ink).opacity(here || hovering ? 1 : 0.7)
            }
            .foregroundStyle(Color.ink)
            .padding(.leading, 7).padding(.trailing, 10).frame(height: 46)
            .background(.primary.opacity(hovering && !here ? 0.07 : 0), in: .rect(cornerRadius: 12, style: .continuous))
            .background { if here { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.soft) } }
            .contentShape(.rect)
        }
        .buttonStyle(Press()).onHover { hovering = $0 }
        .accessibilityLabel("Settings").accessibilityAddTraits(here ? .isSelected : []).help("Settings  ⌘,")
    }
}

struct PillRow<Content: View>: View {
    var selected = false
    var marked = true
    var height: CGFloat = 34
    var lead: CGFloat = 9
    let action: () -> Void
    @ViewBuilder let content: Content
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) { content }
                .padding(.leading, lead).padding(.trailing, 9).frame(height: height)
                .foregroundStyle(Color.ink)
                .background(.primary.opacity(hovering && !selected ? 0.07 : 0), in: .rect(cornerRadius: 10, style: .continuous))
                .background { if selected && marked { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.soft).transition(.opacity) } }
                .contentShape(.rect(cornerRadius: 10))
        }
        .buttonStyle(Press())
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.16), value: hovering)
        .animation(.fluid, value: selected)
    }
}

struct Press: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.97 : 1).animation(.quick, value: configuration.isPressed)
    }
}

struct MiniPlayer: View {
    let model: EeveeModel
    let track: Track
    let open: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            Button(action: open) {
                HStack(spacing: 11) {
                    Cover(url: track.artwork, size: 46, radius: 10)
                    SongTitle(title: track.title, artist: track.artist, size: 14)
                    SoundBars(playing: track.playing, count: 4, width: 16, height: 14)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityLabel("Open Music, \(track.title) by \(track.artist)")
            Scrubber(model: model, track: track, times: .none).padding(.top, 2)
            Controls(model: model, track: track, size: 34)
        }
        .padding(11)
        .background { CoverGlow(url: track.artwork, strength: 0.26).clipShape(.rect(cornerRadius: 16, style: .continuous)) }
        .tuned(track.artwork)
    }
}

private struct PastView: View {
    let model: EeveeModel
    let talk: Talk
    @Environment(\.column) private var column

    var body: some View {
        VStack(spacing: 0) {
            Header(title: talk.title) {
                IconButton(talk.pinned ? "pin_off" : "pin", talk.pinned ? "Unpin this chat" : "Pin this chat") { model.pin(talk) }
                IconButton("copy", "Copy the whole chat") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(model.pastMoments.compactMap { model.written($0) }.joined(separator: "\n\n"), forType: .string)
                    model.say("Copied.")
                }
                IconButton("delete", "Delete this chat") { model.deleting = talk }
            }
            if model.turnsOf != talk.id { ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity).transition(.opacity.animation(.easeIn(duration: 0.2).delay(0.25))) } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(talk.started, format: .dateTime.weekday(.wide).day().month(.wide).hour().minute())
                        .font(.ui(13)).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                    ForEach(model.pastMoments) { moment in
                        switch moment.kind {
                        case .user(let text): UserBubble(text: text)
                        case .eevee(let text): EeveeText(model: model, text: text, old: true)
                        case .card(let id): if let card = model.cards[id] { CardView(model: model, card: card) }
                        case .given(let urls): GivenRow(urls: urls)
                        case .failed: EmptyView()
                        }
                    }
                    if !model.pastMoments.isEmpty {
                        Button { model.talkOn(talk.id) } label: {
                            Orb(phase: .asleep, audio: model.audio, shape: model.bodyShape, tint: model.bodyColor, resting: true, saving: true)
                                .frame(width: 30, height: 30).contentShape(.circle)
                        }
                        .buttonStyle(Press()).accessibilityLabel("Go on talking").help("Go on talking")
                    }
                }
                .frame(maxWidth: column).padding(.horizontal, 24).padding(.vertical, 16).frame(maxWidth: .infinity)
            }
            .fadedEdges()
            .defaultScrollAnchor(.bottom, for: .initialOffset).id(talk.id)
            }
            Composer(model: model) { model.talkOn(talk.id) }.padding(.bottom, 10)
        }
    }
}
