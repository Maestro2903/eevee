import Photos
import SwiftUI
import UniformTypeIdentifiers

@MainActor @Observable
final class Handover {
    struct One: Identifiable, Equatable {
        enum State: Equatable { case going(Double), done, failed(String) }
        let id: UUID
        let name: String
        let kind: MacFile.Kind
        let here: Bool
        var state = State.going(0)
        var url: URL?
    }

    private(set) var all: [UUID: [One]] = [:]
    @ObservationIgnored private let files: MacFiles
    @ObservationIgnored private let line: Link
    @ObservationIgnored private var background = UIBackgroundTaskIdentifier.invalid
    @ObservationIgnored private var running = 0

    init(files: MacFiles, line: Link) { (self.files, self.line) = (files, line) }

    nonisolated static var folder: URL { URL.documentsDirectory }

    func take(_ wanted: [MacFile], as group: UUID) async -> String? {
        all[group] = wanted.map { One(id: UUID(), name: $0.name, kind: $0.kind, here: true) }
        begin(); defer { end() }
        var problem: String?
        for (i, file) in wanted.enumerated() {
            do {
                let url = Self.free(file.name)
                try await bring(file, to: url) { self.all[group]?[i].state = .going($0) }
                all[group]?[i].url = url
                all[group]?[i].state = .done
            } catch {
                problem = error.localizedDescription
                all[group]?[i].state = .failed(error.localizedDescription)
            }
        }
        return problem
    }

    private func bring(_ file: MacFile, to url: URL, progress: (Double) -> Void) async throws {
        let part = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        FileManager.default.createFile(atPath: part.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: part) }
        let out = try FileHandle(forWritingTo: part)
        var at: Int64 = 0
        while true {
            let (data, size) = try await again { try await self.files.part(file.path, from: at, count: 2 * MacFiles.piece, rank: 3) }
            try out.write(contentsOf: data)
            at += Int64(data.count)
            progress(size > 0 ? Double(at) / Double(size) : 1)
            if data.isEmpty || at >= size { break }
        }
        try out.close()
        try FileManager.default.moveItem(at: part, to: url)
    }

    func give(_ urls: [URL], as group: UUID) async -> [String] {
        all[group] = urls.map { One(id: UUID(), name: $0.lastPathComponent, kind: Self.kind($0), here: false) }
        begin(); defer { end() }
        var there: [String] = []
        for (i, url) in urls.enumerated() {
            let open = url.startAccessingSecurityScopedResource()
            defer { if open { url.stopAccessingSecurityScopedResource() } }
            do {
                let from = try FileHandle(forReadingFrom: url)
                defer { try? from.close() }
                let total = try from.seekToEnd(), token = Data((0..<16).map { _ in UInt8.random(in: 0...255) }).map { String(format: "%02x", $0) }.joined()
                guard total > 0 else { throw MacFiles.Problem(errorDescription: "That file is empty.") }
                var at: UInt64 = 0
                while at < total {
                    try from.seek(toOffset: at)
                    let piece = try from.read(upToCount: 360 * 1024) ?? Data()
                    let sent = at
                    let reply = try await again { try await self.files.ask("put", ["to": token, "name": url.lastPathComponent, "at": Int(sent), "total": Int(total), "data": piece.base64EncodedString()]).1 }
                    at = (reply["at"] as? NSNumber)?.uint64Value ?? total
                    all[group]?[i].state = .going(Double(at) / Double(total))
                    if let path = reply["path"] as? String { there.append(path) }
                }
                all[group]?[i].state = .done
            } catch { all[group]?[i].state = .failed(error.localizedDescription) }
        }
        return there
    }

    private func again<T>(_ work: () async throws -> T) async throws -> T {
        for _ in 0..<40 {
            do { return try await work() } catch {
                if error is CancellationError { throw error }
                guard line.status != .on else { throw error }
                for _ in 0..<30 where line.status != .on { try await Task.sleep(for: .milliseconds(500)) }
            }
        }
        throw MacFiles.Problem(errorDescription: "Your Mac is away.")
    }

    var busy: Bool { running > 0 }
    func goes(_ group: UUID) -> Bool { all[group]?.contains { if case .going = $0.state { true } else { false } } ?? false }

    private func begin() {
        running += 1
        if background == .invalid { background = UIApplication.shared.beginBackgroundTask { [weak self] in MainActor.assumeIsolated { self?.rest() } } }
    }
    private func end() { running -= 1; if running == 0 { rest() } }
    private func rest() { if background != .invalid { UIApplication.shared.endBackgroundTask(background); background = .invalid } }

    static func kind(_ url: URL) -> MacFile.Kind {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return .file }
        return type.conforms(to: .image) ? .picture : type.conforms(to: .movie) ? .film : type.conforms(to: .audio) ? .sound : .file
    }

    nonisolated static func free(_ name: String, in folder: URL = folder) -> URL {
        let safe = name.replacingOccurrences(of: "/", with: "-"), stem = (safe as NSString).deletingPathExtension, end = (safe as NSString).pathExtension
        for n in 1..<1000 {
            let url = folder.appending(path: n == 1 ? safe : "\(stem) \(n)" + (end.isEmpty ? "" : ".\(end)"))
            if !FileManager.default.fileExists(atPath: url.path) { return url }
        }
        return folder.appending(path: UUID().uuidString + "-" + safe)
    }

    static func toPhotos(_ one: One) async -> Bool {
        guard let url = one.url, await PHPhotoLibrary.requestAuthorization(for: .addOnly) == .authorized else { return false }
        return (try? await PHPhotoLibrary.shared().performChanges {
            PHAssetCreationRequest.forAsset().addResource(with: one.kind == .film ? .video : .photo, fileURL: url, options: nil)
        }) != nil
    }
}

struct HandoverCard: View {
    let items: [Handover.One]
    let ready: Bool
    @State private var preview: URL?
    @State private var kept: Set<UUID> = []
    @State private var refused = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(items) { one in
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 13) {
                        picture(one)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(one.name).font(.ui(16, .medium)).lineLimit(2).truncationMode(.middle)
                            Text(detail(one)).font(.ui(14)).foregroundStyle(.secondary).contentTransition(.numericText())
                        }
                        Spacer(minLength: 0)
                        if one.state == .done { Icon("checkmark", size: 20).transition(.scale(scale: 0.4).combined(with: .opacity)) }
                    }
                    if case .going(let part) = one.state { Bar(part: part).transition(.opacity) }
                    if one.state == .done, let url = one.url {
                        HStack(spacing: 10) {
                            Button("Open") { preview = url }.buttonStyle(Small())
                            ShareLink(item: url) { Text("Share") }.buttonStyle(Small())
                            if one.kind == .picture || one.kind == .film {
                                Button(kept.contains(one.id) ? "In Photos" : "Save to Photos") { Task { if await Handover.toPhotos(one) { kept.insert(one.id); Haptic.done.play() } else { refused = true } } }
                                    .buttonStyle(Small()).disabled(kept.contains(one.id))
                            }
                        }
                        .transition(.offset(y: 8).combined(with: .opacity))
                    }
                }
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).animation(.fluid, value: items).quickLookPreview($preview)
        .alert("Eevee can’t add to Photos", isPresented: $refused) { Button("Open Settings") { UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) }; Button("Not now", role: .cancel) {} } message: { Text("The file is in the Files app, under On My iPhone, Eevee.") }
    }

    @ViewBuilder private func picture(_ one: Handover.One) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        if one.kind == .picture, let url = one.url, let image = UIImage(contentsOfFile: url.path)?.preparingThumbnail(of: CGSize(width: 144, height: 144)) {
            Image(uiImage: image).resizable().scaledToFill().frame(width: 48, height: 48).clipShape(shape)
        } else {
            Icon(one.kind == .picture ? "image" : one.kind == .film ? "play" : one.kind == .sound ? "music_note_2" : "document", size: 24).frame(width: 48, height: 48).background(Color.primary.opacity(0.08), in: shape)
        }
    }

    private func detail(_ one: Handover.One) -> String {
        switch one.state {
        case .going(let part): !ready ? "Waiting for your Mac" : (one.here ? "Copying to this iPhone" : "Sending to your Mac") + (part > 0 ? ", \(Int(part * 100))%" : "")
        case .done: one.here ? "On this iPhone" : "On your Mac, in From iPhone"
        case .failed(let why): why
        }
    }

    private struct Small: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label.font(.ui(15, .medium)).lineLimit(1).fixedSize().foregroundStyle(Color.ink).padding(.horizontal, 15).frame(minHeight: 40)
                .background(Color.primary.opacity(0.08), in: .capsule).contentShape(.capsule).scaleEffect(configuration.isPressed ? 0.95 : 1).animation(.quick, value: configuration.isPressed)
        }
    }

    private struct Bar: View {
        let part: Double
        var body: some View {
            GeometryReader { room in
                Capsule().fill(Color.primary.opacity(0.12)).overlay(alignment: .leading) { Capsule().fill(Color.marker).frame(width: max(6, room.size.width * part)) }
            }
            .frame(height: 6).animation(.linear(duration: 0.25), value: part).accessibilityValue(Text(part, format: .percent.precision(.fractionLength(0))))
        }
    }
}
