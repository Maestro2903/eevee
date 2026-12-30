import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

struct MacFile: Identifiable, Hashable {
    enum Kind: String { case folder, picture, film, sound, file }
    let name, path: String
    let kind: Kind
    let size: Int64
    let changed: Date
    var id: String { path }

    init?(_ d: [String: Any]) {
        guard let name = d["name"] as? String, let path = d["path"] as? String else { return nil }
        (self.name, self.path, kind) = (name, path, Kind(rawValue: d["kind"] as? String ?? "") ?? .folder)
        size = (d["size"] as? NSNumber)?.int64Value ?? 0
        changed = Date(timeIntervalSince1970: d["changed"] as? Double ?? 0)
    }

    var shows: Bool { kind == .picture || kind == .film }
    var icon: String { switch kind { case .folder: "folder"; case .picture: "image"; case .film: "play"; case .sound: "music_note_2"; case .file: "document" } }
    var detail: String { kind == .folder ? "" : size.formatted(.byteCount(style: .file)) + " · " + changed.formatted(.dateTime.day().month(.abbreviated).year()) }
}

@MainActor
final class MacFiles {
    struct Problem: LocalizedError { let errorDescription: String? }
    private struct Asked { var data = Data(); let done: CheckedContinuation<(Data, [String: Any]), Error> }

    private let line: Link
    private var asked: [UInt32: Asked] = [:]
    private var last: UInt32 = 0
    private let small = NSCache<NSString, UIImage>()
    static let piece: Int64 = 512 * 1024

    init(line: Link) { self.line = line; small.countLimit = 500 }

    func ask(_ what: String, _ more: [String: Any] = [:]) async throws -> (Data, [String: Any]) {
        #if DEBUG
        if Demo.on { return (Data(), Demo.files(what)) }
        #endif
        guard line.status == .on else { throw Problem(errorDescription: "Your Mac is away.") }
        last &+= 1
        let n = last
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { done in
                if Task.isCancelled { done.resume(throwing: CancellationError()); return }
                asked[n] = Asked(done: done)
                line.say(more.merging(["file": what, "n": Int(n)]) { $1 })
            }
        } onCancel: {
            Task { @MainActor in
                guard let gone = self.asked.removeValue(forKey: n) else { return }
                self.line.say(["file": "stop", "n": Int(n)])
                gone.done.resume(throwing: CancellationError())
            }
        }
    }

    func came(_ data: Data) {
        guard data.count > 4 else { return }
        let n = data.prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        asked[n]?.data.append(data.dropFirst(4))
    }

    func ended(_ words: [String: Any]) {
        guard let n = (words["file"] as? NSNumber)?.uint32Value, let one = asked.removeValue(forKey: n) else { return }
        if let problem = words["problem"] as? String { one.done.resume(throwing: Problem(errorDescription: problem)) } else { one.done.resume(returning: (one.data, words)) }
    }

    func lost() {
        let all = asked.values
        asked = [:]
        for one in all { one.done.resume(throwing: Problem(errorDescription: "The connection to your Mac was lost.")) }
    }

    func items(_ what: String, _ more: [String: Any] = [:]) async throws -> [[String: Any]] { try await ask(what, more).1["items"] as? [[String: Any]] ?? [] }

    func picture(_ file: MacFile, size: Int) async throws -> UIImage {
        let key = "\(file.path)|\(file.changed.timeIntervalSince1970)|\(size)" as NSString
        if let known = small.object(forKey: key) { return known }
        let data = try await ask("picture", ["path": file.path, "size": size]).0
        guard let image = await UIImage(data: data)?.byPreparingForDisplay() else { throw Problem(errorDescription: "That picture couldn’t be opened.") }
        if size <= 600 { small.setObject(image, forKey: key) }
        return image
    }

    func part(_ path: String, from: Int64, count: Int64) async throws -> (Data, Int64) {
        let (data, words) = try await ask("part", ["path": path, "start": from, "count": count])
        return (data, (words["size"] as? NSNumber)?.int64Value ?? 0)
    }

    static let most: Int64 = 500_000_000
    private static let kept = FileManager.default.temporaryDirectory.appending(path: "From your Mac")

    func fetch(_ file: MacFile, progress: @escaping (Double) -> Void) async throws -> URL {
        guard file.size <= Self.most else { throw Problem(errorDescription: "That file is too big to bring here. The most is 500 MB.") }
        let folder = Self.kept.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
        let url = folder.appending(path: file.name.replacingOccurrences(of: "/", with: "-"))
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let out = try FileHandle(forWritingTo: url)
        defer { try? out.close() }
        var at: Int64 = 0
        while true {
            let (data, size) = try await part(file.path, from: at, count: 2 * Self.piece)
            try Task.checkCancellation()
            try out.write(contentsOf: data)
            at += Int64(data.count)
            progress(size > 0 ? Double(at) / Double(size) : 1)
            if data.isEmpty || at >= size { return url }
        }
    }

    static func tidy() { try? FileManager.default.removeItem(at: kept) }
}

@MainActor
final class Streamed: NSObject, @preconcurrency AVAssetResourceLoaderDelegate {
    private let files: MacFiles, file: MacFile
    private var going: [ObjectIdentifier: Task<Void, Never>] = [:]
    let player = AVPlayer()

    init(_ file: MacFile, from files: MacFiles) {
        (self.files, self.file) = (files, file)
        super.init()
        let asset = AVURLAsset(url: URL(string: "eevee-mac://file/" + UUID().uuidString + "." + ((file.path as NSString).pathExtension.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""))!)
        asset.resourceLoader.setDelegate(self, queue: .main)
        player.replaceCurrentItem(with: AVPlayerItem(asset: asset))
    }

    func stop() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        going.values.forEach { $0.cancel() }
        going = [:]
    }

    func resourceLoader(_ loader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest) -> Bool {
        let id = ObjectIdentifier(request)
        going[id] = Task { [weak self] in
            await self?.answer(request)
            self?.going[id] = nil
        }
        return true
    }

    func resourceLoader(_ loader: AVAssetResourceLoader, didCancel request: AVAssetResourceLoadingRequest) { going.removeValue(forKey: ObjectIdentifier(request))?.cancel() }

    private func answer(_ request: AVAssetResourceLoadingRequest) async {
        do {
            if let about = request.contentInformationRequest {
                about.contentType = UTType(filenameExtension: (file.path as NSString).pathExtension)?.identifier
                about.contentLength = file.size
                about.isByteRangeAccessSupported = true
            }
            if let wanted = request.dataRequest {
                let end = wanted.requestsAllDataToEndOfResource ? file.size : min(file.size, wanted.requestedOffset + Int64(wanted.requestedLength))
                while wanted.currentOffset < end {
                    let (data, _) = try await files.part(file.path, from: wanted.currentOffset, count: min(MacFiles.piece, end - wanted.currentOffset))
                    if Task.isCancelled || request.isCancelled || data.isEmpty { break }
                    wanted.respond(with: data)
                }
            }
            if !Task.isCancelled, !request.isCancelled { request.finishLoading() }
        } catch { if !request.isCancelled { request.finishLoading(with: error) } }
    }
}
