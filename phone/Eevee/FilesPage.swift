import AVKit
import QuickLook
import SwiftUI

struct FilesPage: View {
    let model: PhoneModel
    var start: Folder?
    @State private var places: [(name: String, path: String)] = []
    @State private var found: [MacFile]?
    @State private var query = ""
    @State private var problem = ""
    @State private var shown: Folder?
    @State private var begun = false
    @State private var open = false
    @State private var away = false

    var body: some View {
        if open { listing } else {
            Page(title: "Files") {
                Blank(icon: "lock_closed", title: "Your Mac’s files are locked", text: "Unlock them with Face ID.") { Button("Unlock") { Task { open = await model.unlockFiles() } }.buttonStyle(InkButton()) }
            }
            .task { open = await model.unlockFiles() }
        }
    }

    private var listing: some View {
        Page(title: "Files") {
            SwiftUI.Group {
                if away || !problem.isEmpty { Color.page }
                else if let found, !query.isEmpty { Listing(model: model, items: found, tiles: false) }
                else {
                    List(places, id: \.path) { place in
                        NavigationLink(value: Folder(name: place.name, path: place.path)) {
                            HStack(spacing: 14) { Badge(Self.icon(place.name)); Text(place.name).font(.ui(17, .medium)) }.frame(minHeight: 40)
                        }
                        .listRowBackground(Color.clear).listRowSeparatorTint(Color.hairline)
                    }
                    .listStyle(.plain).plainPage()
                }
            }
            .overlay {
                if away { Blank(icon: "folder", title: "Your Mac is away", text: "Files stay on your Mac, so it has to be awake.") }
                else if !problem.isEmpty { Blank(icon: "alert", title: "That didn’t work", text: problem) }
                else if places.isEmpty || !query.isEmpty && found == nil { ProgressView() }
                else if !query.isEmpty, found?.isEmpty == true { Blank(icon: "search", title: "Nothing found", text: "Try other words.") }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search your Mac")
            .navigationDestination(for: Folder.self) { FolderPage(model: model, folder: $0) }
            .awayOrNot(model.ready, $away)
            .task(id: model.ready) { await load() }
            .navigationDestination(item: $shown) { FolderPage(model: model, folder: $0) }
            .onAppear { if let start, !begun { begun = true; shown = start } }
            #if DEBUG
            .task { if let path = ProcessInfo.processInfo.environment["EEVEE_FOLDER"] { try? await Task.sleep(for: .seconds(0.8)); shown = Folder(name: (path as NSString).lastPathComponent, path: path) } }
            #endif
            .task(id: query) {
                (found, problem) = (nil, "")
                let asked = query.trimmingCharacters(in: .whitespaces)
                guard !asked.isEmpty else { return }
                try? await Task.sleep(for: .milliseconds(400))
                if Task.isCancelled { return }
                do { let got = try await model.files.items("find", ["query": asked]).compactMap(MacFile.init); if !Task.isCancelled { found = got } }
                catch { if !(error is CancellationError) { found = []; problem = error.localizedDescription } }
            }
        }
        .onDisappear { MacFiles.tidy() }
    }

    private func load() async {
        guard model.ready else { return }
        problem = ""
        do { places = try await model.files.items("places").compactMap { d in (d["name"] as? String).flatMap { n in (d["path"] as? String).map { (n, $0) } } } }
        catch { if !(error is CancellationError) { problem = error.localizedDescription } }
    }

    static func icon(_ name: String) -> String {
        ["Desktop": "desktop", "Documents": "document_text", "Downloads": "arrow_download", "Pictures": "image", "Movies": "play", "Music": "music_note_2", "Home": "home", "iCloud Drive": "globe"][name] ?? "folder"
    }
}

private extension View {
    func awayOrNot(_ ready: Bool, _ away: Binding<Bool>) -> some View {
        task(id: ready) {
            if ready { away.wrappedValue = false; return }
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { away.wrappedValue = true }
        }
    }
}

struct Folder: Hashable { let name, path: String }

private struct FolderPage: View {
    let model: PhoneModel
    let folder: Folder
    @State private var items: [MacFile]?
    @State private var problem = ""
    @State private var away = false
    @State private var tiles: Bool?
    @AppStorage("newest") private var newest = false

    var body: some View {
        let sorted = newest ? (items ?? []).sorted { $0.changed > $1.changed } : items ?? []
        let asTiles = tiles ?? (sorted.count { $0.shows } * 2 > sorted.count)
        Listing(model: model, items: sorted, tiles: asTiles)
            .overlay {
                if items == nil, away { Blank(icon: "folder", title: "Your Mac is away", text: "Files stay on your Mac, so it has to be awake.") }
                else if items == nil, !problem.isEmpty { Blank(icon: "lock_closed", title: "Not from here", text: problem) }
                else if items == nil { ProgressView() }
                else if items?.isEmpty == true { Blank(icon: "folder", title: "Empty", text: "There’s nothing in this folder.") }
            }
            .navigationTitle(folder.name).navigationBarTitleDisplayMode(.inline).background(Color.page)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker("Show as", selection: .init(get: { asTiles }, set: { tiles = $0 })) { Text("Pictures").tag(true); Text("List").tag(false) }
                        Picker("Order", selection: $newest) { Text("By name").tag(false); Text("Newest first").tag(true) }
                    } label: { Icon("more_horizontal").frame(width: 36, height: 36) }.accessibilityLabel("How it’s shown")
                }
            }
            .awayOrNot(model.ready, $away)
            .task(id: model.ready) { if items == nil, model.ready { await load() } }.refreshable { await load() }
    }

    private func load() async {
        do { items = try await model.files.items("folder", ["path": folder.path]).compactMap(MacFile.init); problem = "" }
        catch { if !(error is CancellationError) { if items == nil { problem = error.localizedDescription } else { model.notice = error.localizedDescription } } }
    }
}

private struct Listing: View {
    let model: PhoneModel
    let items: [MacFile]
    let tiles: Bool
    @State private var showing: MacFile?
    @State private var coming: (file: MacFile, part: Double)?
    @State private var work: Task<Void, Never>?
    @State private var preview: URL?
    @State private var given: URL?
    @State private var loud = false
    @State private var problem = ""

    var body: some View {
        SwiftUI.Group {
            if tiles {
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 3), spacing: 3) { ForEach(items) { f in opening(f) { Tile(model: model, file: f) } } }
                }
            } else {
                List(items) { f in
                    opening(f) { row(f) }.listRowBackground(Color.clear).listRowInsets(.init(top: 7, leading: 20, bottom: 7, trailing: 16)).listRowSeparatorTint(Color.hairline)
                }
                .listStyle(.plain)
            }
        }
        .plainPage()
        .fullScreenCover(item: $showing) { Gallery(model: model, items: items.filter(\.shows), at: $0.id) }
        .quickLookPreview($preview)
        .sheet(isPresented: .init(get: { given != nil }, set: { if !$0 { given = nil } })) { if let given { Sharing(url: given).presentationDetents([.medium, .large]) } }
        .onChange(of: preview) { if preview == nil, loud { loud = false; model.quiet(false) } }
        .overlay(alignment: .bottom) {
            if let coming {
                HStack(spacing: 14) {
                    ProgressView(value: coming.part).tint(Color.marker).frame(width: 90)
                    Text(coming.file.name).font(.ui(15)).lineLimit(1).truncationMode(.middle)
                    Button { work?.cancel(); self.coming = nil } label: { Icon("dismiss", size: 16).frame(width: 40, height: 40).contentShape(.rect) }.accessibilityLabel("Stop")
                }
                .padding(.leading, 18).padding(.trailing, 6).frame(height: 54).floating(.capsule).padding(.horizontal, 20).padding(.bottom, 10).transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.fluid, value: coming?.file)
        .onChange(of: problem) { if !problem.isEmpty { model.notice = problem; problem = ""; Haptic.failed.play() } }
        #if DEBUG
        .onChange(of: items, initial: true) { if let name = ProcessInfo.processInfo.environment["EEVEE_FILE"], let f = items.first(where: { $0.name == name }) { Task { try? await Task.sleep(for: .seconds(1)); open(f) } } }
        #endif
        .onDisappear { if showing == nil, preview == nil, given == nil { work?.cancel() } }
    }

    @ViewBuilder private func opening(_ f: MacFile, @ViewBuilder label: () -> some View) -> some View {
        if f.kind == .folder { NavigationLink(value: Folder(name: f.name, path: f.path), label: label).buttonStyle(.plain) }
        else { Button { open(f) } label: { label().contentShape(.rect) }.buttonStyle(.plain).accessibilityLabel(f.name) }
    }

    private func row(_ f: MacFile) -> some View {
        HStack(spacing: 14) {
            Thumb(model: model, file: f, size: 160).frame(width: 46, height: 46).clipShape(.rect(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) { Text(f.name).font(.ui(16, .medium)).lineLimit(1).truncationMode(.middle); if !f.detail.isEmpty { Text(f.detail).font(.ui(13)).foregroundStyle(.secondary) } }
            Spacer(minLength: 0)
        }
    }

    private func open(_ f: MacFile) {
        if f.shows { showing = f; return }
        work?.cancel()
        coming = (f, 0)
        work = Task {
            do {
                let url = try await model.files.fetch(f) { part in if coming?.file == f { coming?.part = part } }
                if Task.isCancelled { return }
                coming = nil
                guard QLPreviewController.canPreview(url as NSURL) else { given = url; return }
                if f.kind == .sound { loud = true; model.quiet(true) }
                preview = url
            } catch { if !(error is CancellationError) { coming = nil; problem = error.localizedDescription } }
        }
    }
}

private struct Tile: View {
    let model: PhoneModel
    let file: MacFile
    var body: some View {
        Color.panel.aspectRatio(1, contentMode: .fit).overlay { Thumb(model: model, file: file, size: 360) }.clipped()
            .overlay(alignment: .bottomLeading) {
                if !file.shows { Text(file.name).font(.ui(12)).lineLimit(1).truncationMode(.middle).padding(6) }
                else if file.kind == .film { Icon("play_filled", size: 16).foregroundStyle(.white).shadow(radius: 3).padding(7) }
            }
    }
}

struct Thumb: View {
    let model: PhoneModel
    let file: MacFile
    let size: Int
    var drawn: (() -> Void)?
    @State private var image: UIImage?
    var body: some View {
        let shown = image ?? model.files.known(file, size: size)
        Color.panel.overlay {
            if let shown { Image(uiImage: shown).resizable().scaledToFill().transition(.opacity) } else { Icon(file.icon, size: 20).foregroundStyle(.secondary) }
        }
        .clipped().animation(.easeOut(duration: 0.18), value: image)
        .task(id: file) {
            guard image == nil, file.kind != .folder, file.kind != .sound else { return }
            image = try? await model.files.picture(file, size: size)
            if image != nil { drawn?() }
        }
    }
}

struct Gallery: View {
    let model: PhoneModel
    let items: [MacFile]
    @State private var at: String
    @State private var scroll: ScrollPosition
    @State private var along = Along()
    @State private var bare = false
    @State private var shared: Shared?
    @State private var fetching = false
    @State private var problem = ""
    @State private var ahead: Ahead?
    @State private var silent = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var height

    private struct Shared: Identifiable { let id = UUID(); let url: URL }

    init(model: PhoneModel, items: [MacFile], at: String) {
        var seen: Set<String> = []
        (self.model, self.items) = (model, items.filter { seen.insert($0.id).inserted })
        _at = State(initialValue: at)
        _scroll = State(initialValue: ScrollPosition(id: at))
    }

    private var here: MacFile? { items.first { $0.id == at } }
    private var room: Room { bare ? Room() : Room.now(strip: hasStrip) }
    private var hasStrip: Bool { items.count > 1 && (height != .compact || here?.kind == .picture) }

    var body: some View {
        GeometryReader { g in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(items) { f in page(f).frame(width: g.size.width, height: g.size.height).clipped() }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden).scrollTargetBehavior(.paging).scrollPosition($scroll)
            .onScrollGeometryChange(for: CGFloat.self) { $0.containerSize.width > 0 ? $0.contentOffset.x / $0.containerSize.width : 0 } action: { _, now in
                if !along.held { along.at = now }
            }
            .onChange(of: scroll.viewID(type: String.self)) { _, now in if let now, !along.held, now != at { at = now } }
        }
        .ignoresSafeArea().background(.black)
        .overlay(alignment: .top) {
            if !bare {
                HStack(spacing: 12) {
                    button("dismiss", "Close") { dismiss() }
                    Text(here?.name ?? "").font(.ui(15, .medium)).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity)
                    if fetching { ProgressView().tint(.white).frame(width: 44, height: 44) } else { button("open", "Share") { share(here) } }
                }
                .foregroundStyle(.white).padding(.horizontal, 14).padding(.top, 4).transition(.opacity)
            }
        }
        .overlay(alignment: .bottom) {
            if !bare, hasStrip { Strip(model: model, items: items, along: along, lead: lead).padding(.bottom, 8).transition(.opacity.combined(with: .offset(y: 12))) }
        }
        .statusBarHidden(bare).preferredColorScheme(.dark)
        .onAppear { along.at = CGFloat(items.firstIndex { $0.id == at } ?? 0) }
        .onChange(of: at, initial: true) { settle() }
        .onChange(of: along.held) { if !along.held { settle() } }
        .onDisappear { ahead?.stop(); if silent { silent = false; model.quiet(false) } }
        .sheet(item: $shared) { Sharing(url: $0.url).presentationDetents([.medium, .large]) }
        .onChange(of: problem) { if !problem.isEmpty { model.notice = problem; problem = ""; Haptic.failed.play() } }
        .overlay(alignment: .top) { NoticeView(model: model) }
    }

    @ViewBuilder private func page(_ f: MacFile) -> some View {
        let here = at == f.id && !along.held
        if f.kind == .film { Playing(model: model, file: f, here: here, room: room) } else { Photo(model: model, file: f, here: here, room: room) { all in if !along.held, all == nil || all != bare { withAnimation(.easeOut(duration: 0.2)) { bare = all ?? !bare } } } }
    }

    private func lead(_ i: Int, gliding: Bool) {
        guard items.indices.contains(i) else { return }
        at = items[i].id
        if gliding { withAnimation(.fluid) { scroll.scrollTo(id: at) } } else { scroll.scrollTo(id: at) }
    }

    private func settle() {
        guard !along.held, let here else { return }
        if !silent, here.kind == .film { silent = true; model.quiet(true) }
        let ahead = ahead ?? Ahead(files: model.files)
        self.ahead = ahead
        ahead.look(at: at, in: items)
    }

    private func button(_ icon: String, _ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Icon(icon, size: 20).frame(width: 44, height: 44).background(.black.opacity(0.45), in: .circle).contentShape(.circle) }.buttonStyle(Press()).accessibilityLabel(name)
    }

    private func share(_ f: MacFile?) {
        guard let f else { return }
        fetching = true
        Task {
            do { shared = Shared(url: try await model.files.fetch(f) { _ in }) } catch { problem = error.localizedDescription }
            fetching = false
        }
    }
}

private struct Sharing: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: [url], applicationActivities: nil) }
    func updateUIViewController(_ c: UIActivityViewController, context: Context) {}
}

private struct Photo: View {
    let model: PhoneModel
    let file: MacFile
    let here: Bool
    let room: Room
    let fill: (Bool?) -> Void
    @State private var close = false
    @State private var image: UIImage?
    @State private var problem = ""
    var body: some View {
        ZStack {
            if let image { Zoom(image: image, room: room, fill: fill) { if !close { close = true } } } else if problem.isEmpty { ProgressView().tint(.white) } else { Text(problem).font(.ui(15)).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center).padding(40) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            let files = model.files
            if let known = files.known(file, size: files.sharp) ?? files.known(file, size: 360) ?? files.known(file, size: 160) { show(known) }
            if image == nil, let small = try? await files.picture(file, size: 360, rank: 0) { show(small) }
            if files.isSlow, files.known(file, size: files.sharp) == nil, let some = try? await files.picture(file, size: 1000, rank: here ? 0 : 2) { show(some) }
        }
        .task(id: here) {
            do { show(try await model.files.picture(file, size: model.files.sharp, rank: here ? 0 : 2)) } catch { if image == nil, !(error is CancellationError) { problem = error.localizedDescription } }
        }
        .onDisappear { (image, close) = (nil, false) }
        .task(id: close) { if close, let finer = try? await model.files.picture(file, size: 3000, rank: 0) { show(finer) } }
    }

    private func show(_ new: UIImage) { if new.size.width * new.scale >= (image.map { $0.size.width * $0.scale } ?? 0) { image = new } }
}

private struct Zoom: UIViewRepresentable {
    let image: UIImage
    let room: Room
    let fill: (Bool?) -> Void
    let closer: () -> Void

    func makeUIView(context: Context) -> Board {
        let board = Board()
        board.delegate = context.coordinator
        let twice = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.twice))
        twice.numberOfTapsRequired = 2
        board.addGestureRecognizer(twice)
        let once = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.once))
        once.require(toFail: twice)
        board.addGestureRecognizer(once)
        return board
    }

    func updateUIView(_ board: Board, context: Context) {
        (context.coordinator.fill, context.coordinator.closer) = (fill, closer)
        board.show(image, room)
    }

    func makeCoordinator() -> Coordinator { Coordinator(fill, closer) }

    final class Board: UIScrollView {
        let sheet = UIView()
        private let picture = UIImageView()
        private var room = Room(), placed = CGSize.zero

        init() {
            super.init(frame: .zero)
            (maximumZoomScale, showsVerticalScrollIndicator, showsHorizontalScrollIndicator, contentInsetAdjustmentBehavior) = (6, false, false, .never)
            sheet.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            picture.accessibilityIgnoresInvertColors = true
            sheet.addSubview(picture)
            addSubview(sheet)
        }

        required init?(coder: NSCoder) { nil }

        func show(_ image: UIImage, _ new: Room) {
            let first = picture.image == nil, moves = new != room
            if picture.image !== image { picture.image = image }
            room = new
            guard !first, moves, window != nil else { place(); return }
            UIView.animate(springDuration: 0.38, bounce: 0) { place() }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            if sheet.bounds.size != placed { place() }
        }

        private func place() {
            placed = sheet.bounds.size
            picture.frame = room.place(picture.image?.size ?? .zero, in: placed)
        }
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        var fill: (Bool?) -> Void, closer: () -> Void
        init(_ fill: @escaping (Bool?) -> Void, _ closer: @escaping () -> Void) { (self.fill, self.closer) = (fill, closer) }
        func scrollViewWillBeginZooming(_ scroll: UIScrollView, with view: UIView?) { if scroll.pinchGestureRecognizer?.state == .began || scroll.pinchGestureRecognizer?.state == .changed { fill(true) } }
        @objc func once() { fill(nil) }
        func scrollViewDidEndZooming(_ scroll: UIScrollView, with view: UIView?, atScale scale: CGFloat) { if scale > 1.2 { closer() } }
        func viewForZooming(in scroll: UIScrollView) -> UIView? { (scroll as? Board)?.sheet }
        @objc func twice(_ tap: UITapGestureRecognizer) {
            guard let board = tap.view as? Board else { return }
            if board.zoomScale > 1 { board.setZoomScale(1, animated: true); return }
            fill(true)
            let at = tap.location(in: board.sheet), size = CGSize(width: board.bounds.width / 2.6, height: board.bounds.height / 2.6)
            board.zoom(to: CGRect(x: at.x - size.width / 2, y: at.y - size.height / 2, width: size.width, height: size.height), animated: true)
        }
    }
}

private struct Playing: View {
    let model: PhoneModel
    let file: MacFile
    let here: Bool
    let room: Room
    @State private var film: Film?
    @State private var poster: UIImage?
    var body: some View {
        GeometryReader { g in
            let size = poster?.size ?? .zero, isTall = poster != nil && room.place(size, in: g.size) != Room().place(size, in: g.size)
            FilmScreen(player: film?.player, poster: poster, below: isTall ? 0 : room.bottom).padding(.top, isTall ? room.top : 0).padding(.bottom, isTall ? room.bottom : 0)
        }
            .overlay { if let film, !film.problem.isEmpty { Text(film.problem).font(.ui(15)).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center).padding(40) } }
            .onChange(of: here, initial: true) {
                if here, film == nil { film = Film(file, from: model.files) } else if !here { end() }
            }
            .task { if file.kind == .film { poster = model.files.known(file, size: 360) ?? model.files.known(file, size: 160); if let clear = try? await model.files.picture(file, size: 360) { poster = clear } } }
            .onDisappear { end() }
    }

    private func end() { film?.stop(); film = nil }
}

struct Shown: View {
    let model: PhoneModel
    let file: MacFile

    var body: some View {
        switch file.kind {
        case .folder: FilesPage(model: model, start: Folder(name: file.name, path: file.path))
        case .picture, .film: Gallery(model: model, items: [file], at: file.id)
        case .file, .sound: Opening(model: model, file: file)
        }
    }
}

private struct Opening: View {
    let model: PhoneModel
    let file: MacFile
    @State private var part = 0.0
    @State private var url: URL?
    @State private var problem = ""

    var body: some View {
        Page(title: file.name) {
            ZStack {
                if let url, !QLPreviewController.canPreview(url as NSURL) { Blank(icon: "document", title: "Another app has to open this", text: "") { ShareLink("Open in…", item: url).buttonStyle(InkButton()) } }
                else if let url { Look(url: url).ignoresSafeArea(edges: .bottom).transition(.opacity) }
                else if !problem.isEmpty { Blank(icon: "alert", title: "That didn’t open", text: problem) }
                else {
                    VStack(spacing: 18) {
                        Icon("document", size: 34).foregroundStyle(.secondary)
                        ProgressView(value: part).tint(Color.marker).frame(width: 180)
                        Text("Coming from your Mac").foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity).animation(.fluid, value: url)
            .toolbar { if let url { ToolbarItem(placement: .topBarLeading) { ShareLink(item: url) { Image("open") } } } }
        }
        .task { if url == nil { do { url = try await model.files.fetch(file) { part = $0 } } catch { if !(error is CancellationError) { problem = error.localizedDescription } } } }
        .onAppear { if file.kind == .sound { model.quiet(true) } }
        .onDisappear { MacFiles.tidy(); if file.kind == .sound { model.quiet(false) } }
    }

    private struct Look: UIViewControllerRepresentable {
        let url: URL
        func makeCoordinator() -> Source { Source(url) }
        func makeUIViewController(context: Context) -> QLPreviewController { let c = QLPreviewController(); c.dataSource = context.coordinator; return c }
        func updateUIViewController(_ c: QLPreviewController, context: Context) {}
        final class Source: NSObject, QLPreviewControllerDataSource {
            let url: URL
            init(_ url: URL) { self.url = url }
            func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
            func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { url as NSURL }
        }
    }
}
