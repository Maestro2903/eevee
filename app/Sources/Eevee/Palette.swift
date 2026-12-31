import SwiftUI

struct Palette: View {
    let model: EeveeModel
    let close: () -> Void
    @State private var query = ""
    @State private var picked = 0
    @FocusState private var focused: Bool

    private struct Entry: Identifiable {
        let id: String
        let title: String
        var detail = ""
        var icon = ""
        var file: URL?
        var keys = ""
        let run: () -> Void
    }

    private var actions: [Entry] {
        [
            Entry(id: "talk", title: "Talk to Eevee", icon: "mic", keys: "⌘T") { model.toggleTalk() },
            Entry(id: "new", title: "New chat", icon: "compose", keys: "⌘N") { model.newChat() },
            Entry(id: "mail", title: "Mail", icon: "mail", keys: "⌘2") { model.place = .mail },
            Entry(id: "write", title: "Write an email", icon: "send") { model.place = .mail; model.draft = Draft() },
            Entry(id: "music", title: "Music", icon: "music_note_2", keys: "⌘3") { model.place = .music },
            Entry(id: "pause", title: model.track?.playing == true ? "Pause music" : "Play music", icon: model.track?.playing == true ? "pause_filled" : "play_filled") { model.music("toggle") },
            Entry(id: "files", title: "Files", icon: "folder", keys: "⌘4") { model.place = .files },
            Entry(id: "browser", title: "Eevee’s browser", icon: "globe", keys: "") { model.browser.show() },
            Entry(id: "routines", title: "Routines", icon: "routine", keys: "⌘5") { model.place = .routines },
            Entry(id: "memory", title: "Memory", icon: "brain") { model.showSettings(.memory) },
            Entry(id: "settings", title: "Settings", icon: "settings", keys: "⌘,") { model.place = .settings },
        ]
    }

    private var results: [(String, [Entry])] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else {
            return [("Go to", actions), ("Recent chats", model.talks.prefix(3).map(chat))].filter { !$0.1.isEmpty }
        }
        let hits = actions.filter { $0.title.localizedCaseInsensitiveContains(q) }
        let named = model.talks.filter { $0.title.localizedCaseInsensitiveContains(q) }.prefix(4)
        let said = model.foundTalks.filter { f in !named.contains { $0.id == f.talk.id } }.prefix(4).map { f in
            Entry(id: "chat-\(f.talk.id)", title: f.talk.title, detail: f.text, icon: "chat") { model.open(f.talk) }
        }
        let chats = named.map(chat) + said
        let files = (model.found ?? []).prefix(6).map { url in
            Entry(id: url.path, title: url.lastPathComponent, detail: url.deletingLastPathComponent().path.replacing(NSHomeDirectory(), with: "~"), file: url) { model.show(url) }
        }
        let ask = Entry(id: "ask", title: "Ask Eevee “\(q)”", icon: "chat") { model.type(q) }
        return [("Go to", hits), ("Files and folders", Array(files)), ("Chats", chats), ("Ask", [ask])].filter { !$0.1.isEmpty }
    }

    private func chat(_ t: Talk) -> Entry { Entry(id: "chat-\(t.id)", title: t.title, icon: "chat") { model.open(t) } }

    var body: some View {
        let groups = results, flat = groups.flatMap(\.1)
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Icon("search", size: 19).foregroundStyle(.secondary)
                TextField("Search or ask anything", text: $query).textFieldStyle(.plain).font(.ui(18)).focused($focused)
                    .onSubmit { run(flat) }
                    .onKeyPress(.downArrow) { picked = min(picked + 1, flat.count - 1); return .handled }
                    .onKeyPress(.upArrow) { picked = max(picked - 1, 0); return .handled }
                    .onExitCommand(perform: close)
            }
            .padding(.horizontal, 20).frame(height: 58)
            Divider()
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(groups, id: \.0) { name, entries in
                            Text(name).font(.ui(12.5, .medium)).foregroundStyle(.secondary).padding(.leading, 12).padding(.top, 12).padding(.bottom, 4)
                            ForEach(entries) { e in
                                let here = picked < flat.count && flat[picked].id == e.id
                                Button { close(); e.run() } label: {
                                    HStack(spacing: 12) {
                                        if let file = e.file { Image(nsImage: NSWorkspace.shared.icon(forFile: file.path)).resizable().frame(width: 22, height: 22) }
                                        else { Icon(e.icon, size: 18).foregroundStyle(here ? Color.ink : .primary).frame(width: 22) }
                                        Text(e.title).lineLimit(1)
                                        if !e.detail.isEmpty { Text(e.detail).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
                                        Spacer(minLength: 8)
                                        if !e.keys.isEmpty { Text(e.keys).font(.ui(12.5)).foregroundStyle(.secondary) }
                                    }
                                    .padding(.horizontal, 12).frame(height: 38)
                                    .background(.primary.opacity(here ? 0.09 : 0), in: .rect(cornerRadius: 10, style: .continuous))
                                    .contentShape(.rect)
                                }
                                .buttonStyle(.plain).id(e.id)
                                .onContinuousHover { if case .active = $0, let i = flat.firstIndex(where: { $0.id == e.id }) { picked = i } }
                            }
                        }
                    }
                    .padding(.horizontal, 8).padding(.bottom, 10)
                }
                .frame(maxHeight: 400).fixedSize(horizontal: false, vertical: true)
                .onChange(of: picked) { if picked < flat.count { reader.scrollTo(flat[picked].id) } }
            }
        }
        .frame(maxWidth: 600)
        .background(Color.panel.opacity(0.55), in: .rect(cornerRadius: 22, style: .continuous))
        .glass(22)
        .shadow(color: .black.opacity(0.35), radius: 40, y: 18)
        .onAppear { focused = true; model.find(""); model.findTalks("") }
        .task(id: query) {
            picked = 0
            guard query.count > 1 else { model.find(""); model.findTalks(""); return }
            try? await Task.sleep(for: .milliseconds(220))
            if !Task.isCancelled { model.find(query); model.findTalks(query.trimmingCharacters(in: .whitespaces)) }
        }
    }

    private func run(_ flat: [Entry]) {
        guard picked < flat.count else { return }
        close()
        flat[picked].run()
    }
}
