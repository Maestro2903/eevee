import QuickLookThumbnailing
import QuickLookUI
import SwiftUI

struct FilesPage: View {
    @Bindable var model: EeveeModel
    @State private var items: [FileItem] = []
    @State private var blocked = false
    @State private var query = ""
    @State private var back: [URL] = []
    @State private var watcher = FolderWatcher()
    @State private var columns = 1
    @State private var keys = KeyListener()
    @FocusState private var focused: Bool

    private let home = FileManager.default.homeDirectoryForCurrentUser

    var body: some View {
        VStack(spacing: 0) {
            Header(title: "Files") {
                SearchBox(prompt: "Search files", text: $query) { model.find(query) }.frame(maxWidth: 260)
            }
            bar
            ZStack { grid.id(model.folder).transition(.fluid) }
        }
        .animation(.fluid, value: model.folder).animation(.fluid, value: model.found).animation(.fluid, value: items)
        .focusable().focusEffectDisabled().focused($focused)
        .onAppear {
            focused = true
            keys.listen { press($0) }
        }
        .onDisappear { keys.stop() }
        .task(id: model.folder) {
            load()
            watcher.watch(model.folder) { load() }
        }
        .task(id: query) {
            guard !query.isEmpty else { model.find(""); return }
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled { model.find(query) }
        }
        .onChange(of: model.folder) { old, new in if back.last == new { back.removeLast() } else { back.append(old) } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in load() }
    }

    private var bar: some View {
        HStack(spacing: 4) {
            IconButton("chevron_left", "Back", size: 18) { if let last = back.last { go(last) } }.disabled(back.isEmpty)
            ScrollView(.horizontal) {
                HStack(spacing: 2) {
                    ForEach(places, id: \.0) { name, icon, url in
                        RowButton(selected: model.folder == url && model.found == nil, radius: 10) { go(url) } content: {
                            HStack(spacing: 7) { Icon(icon, size: 16); Text(name) }.padding(.horizontal, 10).frame(height: 32)
                        }
                    }
                    if model.found == nil && !places.contains(where: { $0.2 == model.folder }) {
                        ForEach(trail, id: \.self) { url in
                            Icon("chevron_right", size: 14).foregroundStyle(.secondary)
                            Button(url.lastPathComponent) { go(url) }.buttonStyle(.plain)
                                .foregroundStyle(url == model.folder ? .primary : .secondary).padding(.horizontal, 4)
                        }
                    }
                }
            }
            .scrollIndicators(.never)
        }
        .padding(.horizontal, 16).padding(.bottom, 8)
    }

    private var places: [(String, String, URL)] {
        [("Home", "home", home), ("Desktop", "desktop", home.appending(path: "Desktop")),
         ("Documents", "document_text", home.appending(path: "Documents")), ("Downloads", "arrow_download", home.appending(path: "Downloads"))]
    }

    private var trail: [URL] {
        var url = model.folder.standardizedFileURL, out: [URL] = []
        while url.path != "/" && url.path != home.path && out.count < 8 {
            out.insert(url, at: 0)
            url = url.deletingLastPathComponent()
        }
        return out
    }

    private func go(_ url: URL) {
        query = ""
        focused = true
        model.show(url)
    }

    private var shown: [FileItem] { model.found.map { $0.compactMap(FileItem.init) } ?? items }

    private func look(_ url: URL) {
        model.chosen = url
        focused = true
        QuickLookPanel.shared.toggle(url, among: shown.map(\.url)) { model.chosen = $0 }
    }

    private func press(_ e: NSEvent) -> Bool {
        guard !model.searching, e.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]) else { return false }
        if let key = Steps.Key(rawValue: e.keyCode) {
            guard !QuickLookPanel.shared.isOpen else { return false }
            move(key)
            return true
        }
        guard [36, 49].contains(e.keyCode), let item = shown.first(where: { same($0.url, model.chosen) }) else { return false }
        if e.keyCode == 36 && item.isFolder { go(item.url) } else { look(item.url) }
        return true
    }

    private func move(_ key: Steps.Key) {
        let shown = shown
        if let next = Steps.from(shown.firstIndex { same($0.url, model.chosen) }, key, count: shown.count, columns: columns) { model.chosen = shown[next].url }
    }

    private func same(_ a: URL, _ b: URL?) -> Bool { a.path == b?.path }

    @ViewBuilder private var grid: some View {
        let shown = shown
        if shown.isEmpty {
            if model.finding {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if blocked && model.found == nil {
                Blank(text: "macOS is keeping Eevee out of this folder.") {
                    Button("Open System Settings") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
                    }
                    .buttonStyle(InkButton())
                }
            } else { Blank(text: model.found == nil ? "This folder is empty." : "Nothing on this Mac matches “\(query)”.") }
        } else {
            ScrollViewReader { reader in
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: Self.tile, maximum: 150), spacing: 8)], alignment: .leading, spacing: 8) {
                    ForEach(shown) { item in
                        RowButton(selected: same(item.url, model.chosen), radius: 12) {
                            if item.isFolder { go(item.url) } else { look(item.url) }
                        } content: { Tile(item: item) }
                        .onDrag { NSItemProvider(contentsOf: item.url) ?? NSItemProvider() }
                        .contextMenu { FileActions(model: model, url: item.url) { look(item.url) } }
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: Int.self) { max(1, Int(($0.size.width - 32 + 8) / (Self.tile + 8))) } action: {
                columns = $0
                QuickLookPanel.shared.columns = $0
            }
            .onChange(of: model.chosen) {
                if let item = shown.first(where: { same($0.url, model.chosen) }) { withAnimation(.fluid) { reader.scrollTo(item.id) } }
            }
            }
        }
    }

    private static let tile: CGFloat = 116

    private func load() {
        do {
            items = try FileItem.contents(of: model.folder)
            blocked = false
        } catch {
            items = []
            blocked = (error as NSError).code == NSFileReadNoPermissionError
        }
    }
}

struct FileItem: Identifiable, Equatable {
    let url: URL
    let isFolder: Bool
    var id: URL { url }
    var name: String { url.lastPathComponent }

    init?(_ url: URL) {
        guard let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]) else { return nil }
        self.url = url
        isFolder = v.isDirectory == true && v.isPackage != true
    }

    static func contents(of folder: URL) throws -> [FileItem] {
        try FileManager.default
            .contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey], options: .skipsHiddenFiles)
            .compactMap(FileItem.init)
            .sorted { ($0.isFolder ? 0 : 1, $0.name.lowercased()) < ($1.isFolder ? 0 : 1, $1.name.lowercased()) }
    }
}

struct PhotoGrid: View {
    let photos: [URL]
    let columns: Int
    let open: (URL) -> Void

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: columns), spacing: 3) {
            ForEach(photos, id: \.self) { url in
                Button { open(url) } label: {
                    Color.clear.aspectRatio(1, contentMode: .fit).overlay { Thumb(url: url, points: 140) }.clipShape(.rect(cornerRadius: 6)).contentShape(.rect)
                }
                .buttonStyle(Press())
                .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
                .help(url.lastPathComponent).accessibilityLabel(url.lastPathComponent)
            }
        }
    }
}

@MainActor final class KeyListener {
    private var monitor: Any?

    func listen(_ heard: @escaping (NSEvent) -> Bool) {
        stop()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            guard let window = e.window, !(window is NSPanel) else { return e }
            if let text = window.firstResponder as? NSText, !(text.isFieldEditor && [125, 126].contains(e.keyCode)) { return e }
            return heard(e) ? nil : e
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

@MainActor final class FolderWatcher {
    private var source: DispatchSourceFileSystemObject?

    func watch(_ url: URL, _ changed: @escaping @MainActor () -> Void) {
        source?.cancel()
        let handle = Darwin.open(url.path, O_EVTONLY)
        guard handle >= 0 else { source = nil; return }
        let s = DispatchSource.makeFileSystemObjectSource(fileDescriptor: handle, eventMask: .write, queue: .main)
        s.setEventHandler { MainActor.assumeIsolated { changed() } }
        s.setCancelHandler { Darwin.close(handle) }
        s.resume()
        source = s
    }
}

struct Tile: View {
    let item: FileItem
    @MainActor private static let icons: NSCache<NSURL, NSImage> = { let c = NSCache<NSURL, NSImage>(); c.countLimit = 600; return c }()

    @MainActor private static func icon(_ url: URL) -> NSImage {
        if let had = icons.object(forKey: url as NSURL) { return had }
        let made = NSWorkspace.shared.icon(forFile: url.path)
        icons.setObject(made, forKey: url as NSURL)
        return made
    }

    @State private var picture: NSImage?

    var body: some View {
        VStack(spacing: 8) {
            Image(nsImage: picture ?? Self.icon(item.url))
                .resizable().aspectRatio(contentMode: .fit)
                .overlay { if picture != nil { Rectangle().strokeBorder(Color.hairline) } }
                .frame(width: 76, height: 64)
            Text(item.name).font(.ui(13)).lineLimit(2).truncationMode(.middle).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .top)
        }
        .padding(10)
        .task(id: item.url) {
            guard !item.isFolder else { return }
            let request = QLThumbnailGenerator.Request(fileAt: item.url, size: .init(width: 76, height: 64), scale: 2, representationTypes: .thumbnail)
            picture = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
        }
        .accessibilityLabel(item.isFolder ? "Folder, \(item.name)" : item.name)
    }
}

private struct FileActions: View {
    let model: EeveeModel
    let url: URL
    let look: () -> Void

    var body: some View {
        Button("Quick Look", action: look)
        if Photos.opensInPreview(url) { Button("Open in Preview") { OpenBar.preview(url) } }
        Button("Open in default app") { NSWorkspace.shared.open(url) }
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        Button("Copy") { OpenBar.copy(url) }
        Button("Ask Eevee about it") { model.type("Read the file at \(url.path) and tell me what it says.") }
        if EeveeModel.readable.contains(url.pathExtension.lowercased()) {
            Button("Add to Eevee’s memory") { model.add([url]) }
        }
        Divider()
        Button("Move to Trash") {
            do { try FileManager.default.trashItem(at: url, resultingItemURL: nil) } catch { model.report(error.localizedDescription) }
            if model.chosen == url { model.chosen = nil }
        }
    }
}

struct QuickLook: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .normal)!
        view.autostarts = false
        view.shouldCloseWithWindow = false
        return view
    }

    func updateNSView(_ view: QLPreviewView, context: Context) {
        if view.previewItem?.previewItemURL != url { view.previewItem = url as NSURL }
    }

    static func dismantleNSView(_ view: QLPreviewView, coordinator: ()) { view.close() }
}
