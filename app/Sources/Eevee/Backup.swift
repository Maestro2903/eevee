import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor @Observable
final class Backup {
    enum State: Equatable { case still, saving, opening, saved(String), back(String, reopen: Bool), failed(String) }

    nonisolated static let settings = ["answersAloud", "callsYou", "captions", "dictationTidies", "eeveeColor", "eeveeShape", "english", "expectsNames", "inDock", "inMenuBar", "name", "notch", "notchHover", "notchMusic", "textSize", "theme", "voice"]
    nonisolated static let shortest = 8

    private(set) var state = State.still
    @ObservationIgnored private var id = ""
    @ObservationIgnored private let store: UserDefaults
    @ObservationIgnored var send: (String, [String: Any]) -> Void = { _, _ in }

    init(store: UserDefaults = .own) { self.store = store }

    var busy: Bool { state == .saving || state == .opening }

    func save(to url: URL, words: String) {
        (id, state) = (UUID().uuidString, .saving)
        send("back_up", ["id": id, "path": url.path(percentEncoded: false), "words": words, "settings": Self.kept(in: store)])
    }

    func open(_ url: URL, words: String) {
        (id, state) = (UUID().uuidString, .opening)
        send("restore_backup", ["id": id, "path": url.path(percentEncoded: false), "words": words])
    }

    func came(_ e: [String: Any]) {
        guard busy, e["id"] as? String == id else { return }
        if let why = e["problem"] as? String { state = .failed(why); return }
        if let added = e["added"] as? [String: Any] {
            state = .back(Self.says(added), reopen: put(added["settings"] as? [String: Any] ?? [:]))
        } else { state = .saved(((e["size"] as? Int) ?? 0).formatted(.byteCount(style: .file))) }
    }

    func stopped() { if busy { state = .failed("Eevee restarted before it was done. Try again.") } }
    func clear() { if !busy { state = .still } }

    static func kept(in store: UserDefaults) -> [String: Any] {
        settings.reduce(into: [:]) { if let value = store.object(forKey: $1), value is String || value is NSNumber { $0[$1] = value } }
    }

    private func put(_ given: [String: Any]) -> Bool {
        var changed = false
        for name in Self.settings {
            guard let new = given[name], new is String || new is NSNumber, store.object(forKey: name) == nil else { continue }
            store.set(new, forKey: name)
            changed = true
        }
        return changed
    }

    static func says(_ added: [String: Any]) -> String {
        let parts = [("chats", "chat", "chats"), ("facts", "fact", "facts"), ("routines", "routine, turned off", "routines, turned off"), ("skills", "skill", "skills"), ("words", "word", "words")].compactMap { key, one, many -> String? in
            guard let n = added[key] as? Int, n > 0 else { return nil }
            return "\(n) \(n == 1 ? one : many)"
        }
        return parts.isEmpty ? "Everything in it was here already." : "Added \(parts.formatted(.list(type: .and)))."
    }
}

struct BackupForm: View {
    let it: Backup
    var bringsOnly = false
    @State private var file: URL?
    @State private var saving = false
    @State private var words = ""
    @State private var again = ""

    private var ready: Bool { words.count >= Backup.shortest && (!saving || words == again) && !it.busy }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let file {
                HStack(spacing: 10) {
                    Icon(saving ? "arrow_download" : "document_text", size: 20).foregroundStyle(.secondary)
                    Text(file.lastPathComponent).lineLimit(1).truncationMode(.middle)
                }
                InputBox(label: "Password", prompt: "At least \(Backup.shortest) characters", text: $words, secret: true, onSubmit: go)
                if saving {
                    InputBox(label: "Password again", text: $again, secret: true, problem: !again.isEmpty && !words.hasPrefix(again) ? "The two aren’t the same." : nil, good: !again.isEmpty && again == words, onSubmit: go)
                    Text("Nobody can open the backup without it, and it can’t be reset.").font(.ui(13)).foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    Button(saving ? "Save" : "Bring it back", action: go).buttonStyle(InkButton()).disabled(!ready)
                    Button("Cancel") { leave() }.buttonStyle(QuietButton()).disabled(it.busy)
                    if it.busy { ProgressView().controlSize(.small) }
                }
            } else {
                HStack(spacing: 8) {
                    if !bringsOnly { Button("Save a backup") { choose(toSave: true) }.buttonStyle(QuietButton()) }
                    Button("Bring one back") { choose(toSave: false) }.buttonStyle(QuietButton())
                }
            }
            switch it.state {
            case .saved(let size): Text("Saved, \(size).").foregroundStyle(.secondary)
            case .back(let what, let reopen):
                Text(what).foregroundStyle(.secondary)
                if reopen { Button("Reopen Eevee for its settings") { Allowed.reopen() }.buttonStyle(QuietButton()) }
            case .failed(let why): Text(why).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            default: EmptyView()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: it.state) { if case .saved = it.state { leave() } else if case .back = it.state { leave() } }
        .animation(.fluid, value: file).animation(.fluid, value: it.state)
        .onDisappear { it.clear() }
    }

    private func go() {
        guard ready, let file else { return }
        if saving { it.save(to: file, words: words) } else { it.open(file, words: words) }
    }

    private func leave() { (file, words, again) = (nil, "", "") }

    private func choose(toSave: Bool) {
        it.clear()
        let done: (URL?) -> Void = { if let url = $0 { (file, saving, words, again) = (url, toSave, "", "") } }
        NSApp.activate()
        if toSave {
            let panel = NSSavePanel()
            (panel.nameFieldStringValue, panel.prompt, panel.level) = ("Eevee \(Date.now.formatted(.iso8601.year().month().day())).eeveebackup", "Choose", .modalPanel)
            panel.begin { done($0 == .OK ? panel.url : nil) }
        } else {
            let panel = NSOpenPanel()
            (panel.allowsMultipleSelection, panel.canChooseDirectories, panel.prompt, panel.level) = (false, false, "Choose", .modalPanel)
            if let kind = UTType(filenameExtension: "eeveebackup") { panel.allowedContentTypes = [kind] }
            panel.begin { done($0 == .OK ? panel.url : nil) }
        }
    }
}
