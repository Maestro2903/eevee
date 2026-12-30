import ImageIO
import QuickLookThumbnailing
import QuickLookUI
import SwiftUI

enum Photos {
    private static let kinds: Set<String> = ["png", "jpg", "jpeg", "heic", "heif", "gif", "webp", "avif", "tiff", "tif", "bmp", "psd", "psb",
                                             "dng", "cr2", "cr3", "nef", "arw", "raf", "orf"]

    static func isPhoto(_ url: URL) -> Bool { kinds.contains(url.pathExtension.lowercased()) }

    static func opensInPreview(_ url: URL) -> Bool { isPhoto(url) || url.pathExtension.lowercased() == "pdf" }

    static func beside(_ url: URL) -> [URL] {
        let all = ((try? FileItem.contents(of: url.deletingLastPathComponent())) ?? []).map(\.url).filter(isPhoto)
        return all.contains { $0.path == url.path } ? all.map { $0.path == url.path ? url : $0 } : [url] + all
    }

    private static let cache = NSCache<NSString, NSImage>()

    static func image(_ url: URL, points: CGFloat) async -> NSImage? {
        let pixels = Int(points * 2), key = "\(url.path)-\(pixels)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let drawn = await Task.detached(priority: .userInitiated) { () -> CGImage? in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            return CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: pixels] as CFDictionary)
        }.value
        var image = drawn.map { NSImage(cgImage: $0, size: .zero) }
        if image == nil {
            let request = QLThumbnailGenerator.Request(fileAt: url, size: .init(width: points, height: points), scale: 2, representationTypes: .thumbnail)
            image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
        }
        if let image { cache.setObject(image, forKey: key) }
        return image
    }
}

struct PhotoViewer: View {
    let url: URL
    let choose: (URL) -> Void
    @State private var photos: [URL] = []
    @State private var current: URL?
    @State private var hovering = false
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var still

    private var index: Int { photos.firstIndex { $0 == current } ?? 0 }

    var body: some View {
        VStack(spacing: 0) {
            stage
            if photos.count > 1 { strip.frame(height: 60) }
            OpenBar(url: current ?? url, among: photos, count: photos.count > 1 ? "\(index + 1) of \(photos.count)" : nil) { current = $0 }
        }
        .focusable().focusEffectDisabled().focused($focused)
        .onKeyPress(.leftArrow) { step(-1); return .handled }
        .onKeyPress(.rightArrow) { step(1); return .handled }
        .onKeyPress(.space) { QuickLookPanel.shared.toggle(current ?? url, among: photos, overScreen: true) { current = $0 }; return .handled }
        .task(id: url.deletingLastPathComponent()) {
            photos = Photos.beside(url)
            current = url
            focused = true
        }
        .onChange(of: url) { if current != url { current = url } }
        .onChange(of: current) { if let current, current != url { choose(current) } }
    }

    private var stage: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(photos, id: \.self) { photo in
                        PhotoPage(url: photo, points: 600)
                            .containerRelativeFrame([.horizontal, .vertical])
                            .onDrag { NSItemProvider(contentsOf: photo) ?? NSItemProvider() }
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging).scrollPosition(id: $current).scrollIndicators(.never)
            .onChange(of: photos) { reader.scrollTo(url, anchor: .center) }
        }
        .frame(height: 320)
        .onTapGesture { focused = true }
        .overlay(alignment: .leading) { arrow("chevron_left", "Previous picture", -1) }
        .overlay(alignment: .trailing) { arrow("chevron_right", "Next picture", 1) }
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
    }

    @ViewBuilder private func arrow(_ icon: String, _ label: String, _ by: Int) -> some View {
        if photos.indices.contains(index + by) {
            Button { step(by) } label: {
                Icon(icon, size: 18).foregroundStyle(.white).frame(width: 34, height: 34).background(.black.opacity(0.55), in: .circle).contentShape(.circle)
            }
            .buttonStyle(Press()).padding(10).opacity(hovering ? 1 : 0).accessibilityLabel(label).help(label)
        }
    }

    private func step(_ by: Int) {
        guard photos.indices.contains(index + by) else { return }
        withAnimation(still ? nil : .smooth(duration: 0.28)) { current = photos[index + by] }
    }

    private var strip: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 3) {
                    ForEach(photos, id: \.self) { photo in
                        let here = photo == current
                        Button { withAnimation(still ? nil : .smooth(duration: 0.28)) { current = photo } } label: {
                            Thumb(url: photo, points: 60).frame(width: here ? 46 : 30, height: 44)
                                .clipShape(.rect(cornerRadius: here ? 7 : 4, style: .continuous)).padding(.horizontal, here ? 7 : 0)
                                .opacity(here ? 1 : 0.7).contentShape(.rect)
                        }
                        .buttonStyle(.plain).id(photo)
                        .onDrag { NSItemProvider(contentsOf: photo) ?? NSItemProvider() }
                        .accessibilityLabel(photo.lastPathComponent).accessibilityAddTraits(here ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.never).defaultScrollAnchor(.center, for: .alignment)
            .onChange(of: current) { withAnimation(still ? nil : .smooth(duration: 0.28)) { reader.scrollTo(current, anchor: .center) } }
            .onAppear { reader.scrollTo(current, anchor: .center) }
        }
        .animation(still ? nil : .smooth(duration: 0.22), value: current)
    }
}

private struct PhotoPage: View {
    let url: URL
    let points: CGFloat
    @State private var image: NSImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let image { Image(nsImage: image).resizable().interpolation(.high).scaledToFit() }
            else if failed { Text("This picture can’t be shown here. Try Quick Look.").foregroundStyle(.secondary) }
            else { ProgressView().controlSize(.small) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(.rect)
        .task(id: url) {
            image = await Photos.image(url, points: points)
            failed = image == nil
        }
        .accessibilityLabel(url.lastPathComponent)
    }
}

struct Thumb: View {
    let url: URL
    let points: CGFloat
    @State private var image: NSImage?

    var body: some View {
        Color.primary.opacity(0.08)
            .overlay { if let image { Image(nsImage: image).resizable().scaledToFill() } }
            .clipped()
            .task(id: url) { image = await Photos.image(url, points: points) }
    }
}

struct OpenBar: View {
    let url: URL
    var among: [URL] = []
    var count: String?
    var moved: ((URL) -> Void)?

    var body: some View {
        HStack(spacing: 8) {
            Button { QuickLookPanel.shared.toggle(url, among: among, overScreen: true, moved: moved) } label: { HStack(spacing: 7) { Icon("eye", size: 16); Text("Quick Look") } }
                .buttonStyle(QuietButton()).help("Quick Look  Space")
            if Photos.opensInPreview(url) {
                Button { Self.preview(url) } label: { HStack(spacing: 7) { Icon("image", size: 16); Text("Preview") } }
                    .buttonStyle(QuietButton()).help("Open in Preview")
            }
            Spacer(minLength: 0)
            if let count { Text(count).font(.ui(13).monospacedDigit()).foregroundStyle(.secondary).lineLimit(1).fixedSize() }
            IconButton("copy", "Copy the file", size: 16) { Self.copy(url) }
            IconButton("folder", "Show in Finder", size: 16) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
    }

    static func preview(_ url: URL) {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Preview") else { NSWorkspace.shared.open(url); return }
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }

    static func copy(_ url: URL) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([url as NSURL])
    }
}

enum Steps {
    enum Key: UInt16 { case left = 123, right = 124, down = 125, up = 126 }

    static func from(_ index: Int?, _ key: Key, count: Int, columns: Int) -> Int? {
        guard count > 0 else { return nil }
        guard let index else { return 0 }
        let next = switch key {
        case .left: index - 1
        case .right: index + 1
        case .up: columns > 1 ? index - columns : -1
        case .down: columns > 1 && index / columns < (count - 1) / columns ? min(index + columns, count - 1) : count
        }
        return (0..<count).contains(next) ? next : nil
    }
}

@MainActor
final class QuickLookPanel: NSObject, @preconcurrency QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    static let shared = QuickLookPanel()
    private var urls: [URL] = []
    private var keys: Any?
    private var watch: NSKeyValueObservation?
    private var moved: ((URL) -> Void)?
    var columns = 0

    var isOpen: Bool { current != nil }

    private var current: URL? {
        guard QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared(), panel.isVisible, urls.indices.contains(panel.currentPreviewItemIndex) else { return nil }
        return urls[panel.currentPreviewItemIndex]
    }

    func toggle(_ url: URL, among: [URL] = [], overScreen: Bool = false, moved: ((URL) -> Void)? = nil) {
        if current == url { close() } else { open(url, among: among, overScreen: overScreen, moved: moved) }
    }

    func close() { if QLPreviewPanel.sharedPreviewPanelExists() { QLPreviewPanel.shared()?.orderOut(nil) } }

    func open(_ url: URL, among: [URL] = [], overScreen: Bool = false, moved: ((URL) -> Void)? = nil) {
        guard let panel = QLPreviewPanel.shared() else { return }
        self.moved = nil
        urls = among.contains(url) ? among : [url]
        panel.dataSource = self
        panel.delegate = self
        panel.reloadData()
        panel.currentPreviewItemIndex = urls.firstIndex(of: url) ?? 0
        if UserDefaults.demo && ProcessInfo.processInfo.environment["EEVEE_DEMO_QUIET"] == "1" {
            panel.alphaValue = 0
            panel.orderBack(nil)
        } else {
            NSApp.activate()
            panel.makeKeyAndOrderFront(nil)
            panel.hidesOnDeactivate = !overScreen
            panel.level = overScreen ? .statusBar + 1 : .floating
        }
        self.moved = moved
        watch = panel.observe(\.currentPreviewItemIndex) { [weak self] _, _ in
            Task { @MainActor in self?.tell() }
        }
        if keys == nil {
            keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in self?.press(e) == true ? nil : e }
        }
    }

    private func tell() { if let current { moved?(current) } }

    private func press(_ e: NSEvent) -> Bool {
        guard let current, let panel = QLPreviewPanel.shared(), let key = Steps.Key(rawValue: e.keyCode),
              e.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
              !(NSApp.keyWindow?.firstResponder is NSText) else { return false }
        if let next = Steps.from(urls.firstIndex(of: current), key, count: urls.count, columns: moved == nil ? 0 : columns) {
            panel.currentPreviewItemIndex = next
            tell()
        }
        return true
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { urls.count }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! { urls.indices.contains(index) ? urls[index] as NSURL : nil }
}

private func + (level: NSWindow.Level, by: Int) -> NSWindow.Level { NSWindow.Level(rawValue: level.rawValue + by) }
