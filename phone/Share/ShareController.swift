import SwiftUI
import UIKit
import UniformTypeIdentifiers

@objc(ShareController)
final class ShareController: UIViewController {
    private let state = Sharing()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        let host = UIHostingController(rootView: ShareSheet(state: state, ask: { [weak self] in self?.ask() }, cancel: { [weak self] in self?.end() }))
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.view.backgroundColor = .clear
        view.addSubview(host.view)
        host.didMove(toParent: self)
        Task { await gather() }
    }

    private func gather() async {
        let box = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try? FileManager.default.createDirectory(at: box, withIntermediateDirectories: true)
        state.box = box
        let items = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
        for one in items.prefix(Handed.most) { await take(one, into: box) }
        if state.files.isEmpty, state.handed.links.isEmpty, state.quote.isEmpty, state.problem == nil { state.problem = "Eevee can’t open this kind of thing." }
        state.ready = true
    }

    private func take(_ one: NSItemProvider, into box: URL) async {
        if one.hasItemConformingToTypeIdentifier(UTType.url.identifier), !one.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier),
           let url = try? await one.loadItem(forTypeIdentifier: UTType.url.identifier) as? URL, ["http", "https"].contains(url.scheme?.lowercased()) {
            state.handed.links.append(url.absoluteString)
            return
        }
        let kind = [UTType.image, .pdf, .movie, .audio, .fileURL, .data].first { $0 != .fileURL && one.hasItemConformingToTypeIdentifier($0.identifier) }
        if one.hasItemConformingToTypeIdentifier(UTType.plainText.identifier), kind == nil || kind == .data, one.suggestedName == nil,
           let text = try? await one.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? String {
            state.quote = String(text.prefix(20_000))
            return
        }
        guard let kind else { return }
        let type = one.registeredTypeIdentifiers.first { UTType($0)?.conforms(to: kind) == true } ?? kind.identifier
        let taken = state.files.map(\.lastPathComponent)
        let name: String? = await withCheckedContinuation { done in
            one.loadFileRepresentation(forTypeIdentifier: type) { from, _ in
                guard let from, let size = try? from.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= Handed.largest else { done.resume(returning: nil); return }
                let ending = from.pathExtension, wanted = one.suggestedName.map { ending.isEmpty || $0.lowercased().hasSuffix("." + ending.lowercased()) ? $0 : $0 + "." + ending } ?? from.lastPathComponent
                let name = Handed.name(wanted, beside: taken)
                done.resume(returning: (try? FileManager.default.copyItem(at: from, to: box.appending(path: name))) == nil ? nil : name)
            }
        }
        if let name { state.files.append(box.appending(path: name)) } else { state.problem = "“\(one.suggestedName ?? "That file")” is too big or couldn’t be opened." }
    }

    private func ask() {
        var note = state.handed
        note.words = [state.words.trimmingCharacters(in: .whitespacesAndNewlines), state.quote.isEmpty ? "" : "“\(state.quote)”"].filter { !$0.isEmpty }.joined(separator: "\n\n")
        note.at = .now
        guard note.leave(state.files) else { state.problem = "This copy of Eevee can’t take it from here. Open Eevee and use + instead."; return }
        var next: UIResponder? = self
        while let here = next {
            if let app = here as? UIApplication { app.open(Handed.open) { [weak self] opened in if opened { self?.end() } else { self?.state.kept = true } }; return }
            next = here.next
        }
        state.kept = true
    }

    private func end() {
        if let box = state.box { try? FileManager.default.removeItem(at: box) }
        extensionContext?.completeRequest(returningItems: nil)
    }
}

@MainActor @Observable
final class Sharing {
    var handed = Handed()
    var files: [URL] = []
    var quote = ""
    var words = ""
    var ready = false
    var kept = false
    var problem: String?
    @ObservationIgnored var box: URL?

    var about: String {
        var parts: [String] = []
        if files.count == 1 { parts.append(files[0].lastPathComponent) } else if files.count > 1 { parts.append("\(files.count) files") }
        if let link = handed.links.first { parts.append(URL(string: link)?.host() ?? link) }
        if !quote.isEmpty { parts.append("“\(quote.prefix(160))”") }
        return parts.joined(separator: ", ")
    }
}

struct ShareSheet: View {
    @Bindable var state: Sharing
    let ask: () -> Void, cancel: () -> Void
    @FocusState private var writing: Bool

    private var empty: Bool { state.about.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Ask Eevee").font(.ui(20, .semibold))
                Spacer(minLength: 0)
                Button(state.kept ? "Done" : "Cancel", action: cancel).font(.ui(16, .medium)).frame(minHeight: 44)
            }
            if state.kept { Text("It’s waiting in Eevee. Open Eevee to go on.").foregroundStyle(.secondary) } else {
                if !state.ready { ProgressView().frame(maxWidth: .infinity, minHeight: 44) } else if !empty {
                    Text(state.about).font(.ui(15)).foregroundStyle(.secondary).lineLimit(3).padding(16).frame(maxWidth: .infinity, alignment: .leading).background(Color.panel, in: .rect(cornerRadius: 18, style: .continuous))
                }
                if let problem = state.problem { Text(problem).font(.ui(15)).fixedSize(horizontal: false, vertical: true) }
                if !empty {
                    TextField("What should Eevee do with it?", text: $state.words, axis: .vertical).lineLimit(1...4).focused($writing).font(.ui(17)).padding(16).background(Color.panel, in: .rect(cornerRadius: 18, style: .continuous))
                    Button(action: ask) { Text("Ask Eevee").frame(maxWidth: .infinity) }.buttonStyle(InkButton())
                }
            }
        }
        .font(.ui(16)).foregroundStyle(Color.ink).tint(Color.marker).padding(20).padding(.bottom, 8)
        .background(Color.page, in: .rect(cornerRadius: 30, style: .continuous)).padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom).padding(.bottom, 10)
        .onChange(of: state.ready) { writing = !empty }.animation(.fluid, value: state.ready)
    }
}
