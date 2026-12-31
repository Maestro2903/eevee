import AVFoundation
import CryptoKit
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
    struct Problem: LocalizedError { let errorDescription: String?; var lost = false }
    struct Wish { let key: String, what: String, more: [String: Any]; var again = false }
    private struct Asked { var data = Data(); let each: ((Data) -> Void)?; let done: CheckedContinuation<(Data, [String: Any]), Error> }

    private final class Fetch {
        var rank: Int, n: UInt32?, data = Data(), hearing: [UUID: AsyncThrowingStream<Data, Error>.Continuation] = [:], work: Task<Void, Never>?
        init(rank: Int) { self.rank = rank }
    }

    private let isOn: () -> Bool
    private let say: ([String: Any]) -> Void
    private var asked: [UInt32: Asked] = [:]
    private var last: UInt32 = 0
    private let pictures = NSCache<NSString, UIImage>(), kept = NSCache<NSString, NSData>()
    private var coming: [String: Fetch] = [:]
    private var got = 0, receipt = 0
    private var short: NSObjectProtocol?
    private var receipting: Task<Void, Never>?
    private(set) var rate = 0.0
    private(set) lazy var server = FilmServer(files: self)
    static let piece: Int64 = 512 * 1024

    init(on: @escaping () -> Bool, say: @escaping ([String: Any]) -> Void) {
        (isOn, self.say) = (on, say)
        let memory = Int(ProcessInfo.processInfo.physicalMemory)
        (pictures.totalCostLimit, kept.totalCostLimit) = (min(240_000_000, memory / 25), min(160_000_000, memory / 35))
        short = NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [pictures, kept] _ in
            pictures.removeAllObjects()
            kept.removeAllObjects()
        }
    }

    convenience init(line: Link) { self.init(on: { line.status == .on }) { line.say($0) } }

    var on: Bool { isOn() }
    var isSlow: Bool { rate > 0 && rate < 60_000 }
    var sharp: Int { let s = UIScreen.main.nativeBounds.size; return min(2000, Int(min(s.width, s.height) * 4 / 3)) }

    static func key(_ file: MacFile, _ part: String) -> String { "\(file.path)|\(file.changed.timeIntervalSince1970)|\(part)" }
    static func hash(_ text: String) -> String { SHA256.hash(data: Data(text.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined() }

    func ask(_ what: String, _ more: [String: Any] = [:], rank: Int = 1, began: ((UInt32) -> Void)? = nil, each: ((Data) -> Void)? = nil) async throws -> (Data, [String: Any]) {
        #if DEBUG
        if Demo.on { return (Data(), Demo.files(what)) }
        #endif
        guard on else { throw Problem(errorDescription: "Your Mac is away.", lost: true) }
        last &+= 1
        let n = last
        if n == 1 || got == 0 { say(["got": got]) }
        began?(n)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { done in
                if Task.isCancelled { done.resume(throwing: CancellationError()); return }
                asked[n] = Asked(each: each, done: done)
                say(more.merging(["file": what, "n": Int(n), "rank": rank]) { $1 })
            }
        } onCancel: {
            Task { @MainActor in
                guard let gone = self.asked.removeValue(forKey: n) else { return }
                self.say(["file": "stop", "n": Int(n)])
                gone.done.resume(throwing: CancellationError())
            }
        }
    }

    func came(_ data: Data) {
        guard data.count > 4 else { return }
        let n = data.prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }, part = data.dropFirst(4)
        got += part.count
        if got - receipt >= 32_768 { giveReceipt() } else if receipting == nil {
            receipting = Task { [weak self] in try? await Task.sleep(for: .milliseconds(60)); if !Task.isCancelled { self?.giveReceipt() } }
        }
        asked[n]?.data.append(part)
        asked[n]?.each?(Data(part))
    }

    private func giveReceipt() {
        receipting?.cancel()
        receipting = nil
        guard got > receipt else { return }
        receipt = got
        say(["got": got])
    }

    func ended(_ words: [String: Any]) {
        if let new = words["rate"] as? Double, new > 0 { rate = new; server.learn(new) }
        guard let n = (words["file"] as? NSNumber)?.uint32Value, let one = asked.removeValue(forKey: n) else { return }
        if let problem = words["problem"] as? String { one.done.resume(throwing: Problem(errorDescription: problem)) } else { one.done.resume(returning: (one.data, words)) }
    }

    func lost() {
        receipting?.cancel()
        (receipting, got, receipt) = (nil, 0, 0)
        let all = asked.values
        asked = [:]
        for one in all { one.done.resume(throwing: Problem(errorDescription: "The connection to your Mac was lost.", lost: true)) }
    }

    func stream(_ wish: Wish, rank: Int) -> AsyncThrowingStream<Data, Error> {
        let (stream, out) = AsyncThrowingStream<Data, Error>.makeStream()
        if let known = kept.object(forKey: wish.key as NSString) { out.yield(known as Data); out.finish(); return stream }
        let id = UUID(), fetch: Fetch
        if let going = coming[wish.key] {
            fetch = going
            if rank < fetch.rank { fetch.rank = rank; if let n = fetch.n { say(["file": "rank", "n": Int(n), "rank": rank]) } }
            if !fetch.data.isEmpty { out.yield(fetch.data) }
        } else {
            fetch = Fetch(rank: rank)
            coming[wish.key] = fetch
            fetch.work = Task { [weak self, weak fetch] in if let fetch { await self?.bring(wish, fetch) } }
        }
        fetch.hearing[id] = out
        out.onTermination = { [weak self, weak fetch] _ in
            Task { @MainActor in
                guard let fetch, fetch.hearing.removeValue(forKey: id) != nil, fetch.hearing.isEmpty else { return }
                fetch.work?.cancel()
                if let self, self.coming[wish.key] === fetch { self.coming[wish.key] = nil }
            }
        }
        return stream
    }

    private func bring(_ wish: Wish, _ fetch: Fetch) async {
        func close(_ error: Error?) {
            if coming[wish.key] === fetch { coming[wish.key] = nil }
            let all = fetch.hearing.values
            fetch.hearing = [:]
            for one in all { one.finish(throwing: error) }
        }
        let until = Date.now + 90
        while !Task.isCancelled {
            do {
                _ = try await ask(wish.what, wish.more.merging(wish.again ? ["skip": fetch.data.count] : [:]) { $1 }, rank: fetch.rank, began: { fetch.n = $0 }) { part in
                    fetch.data.append(part)
                    for one in fetch.hearing.values { one.yield(part) }
                }
                kept.setObject(fetch.data as NSData, forKey: wish.key as NSString, cost: fetch.data.count)
                close(nil)
                return
            } catch let e as Problem where e.lost && wish.again && Date.now < until {
                fetch.n = nil
                while !on, !Task.isCancelled, Date.now < until { try? await Task.sleep(for: .milliseconds(150)) }
            } catch { close(error); return }
        }
        close(CancellationError())
    }

    func has(_ wish: Wish) -> Bool { kept.object(forKey: wish.key as NSString) != nil || coming[wish.key] != nil }

    func data(_ wish: Wish, rank: Int) async throws -> Data {
        var all = Data()
        for try await part in stream(wish, rank: rank) { all.append(part) }
        try Task.checkCancellation()
        return all
    }

    func items(_ what: String, _ more: [String: Any] = [:]) async throws -> [[String: Any]] { try await ask(what, more).1["items"] as? [[String: Any]] ?? [] }

    func known(_ file: MacFile, size: Int) -> UIImage? { pictures.object(forKey: Self.key(file, "\(size)") as NSString) }

    func picture(_ file: MacFile, size: Int, rank: Int = 1) async throws -> UIImage {
        if let known = known(file, size: size) { return known }
        let key = Self.key(file, "\(size)")
        let data = try await data(Wish(key: key, what: "picture", more: ["path": file.path, "size": size, "heic": true], again: true), rank: rank)
        guard let image = await UIImage(data: data)?.byPreparingForDisplay() else { kept.removeObject(forKey: key as NSString); throw Problem(errorDescription: "That picture couldn’t be opened.") }
        pictures.setObject(image, forKey: key as NSString, cost: Int(image.size.width * image.scale * image.size.height * image.scale) * 4)
        return image
    }

    func part(_ path: String, from: Int64, count: Int64, rank: Int = 1) async throws -> (Data, Int64) {
        let (data, words) = try await ask("part", ["path": path, "start": from, "count": count], rank: rank)
        return (data, (words["size"] as? NSNumber)?.int64Value ?? 0)
    }

    static let most: Int64 = 500_000_000
    private static let brought = FileManager.default.temporaryDirectory.appending(path: "From your Mac")

    func fetch(_ file: MacFile, progress: @escaping (Double) -> Void) async throws -> URL {
        guard file.size <= Self.most else { throw Problem(errorDescription: "That file is too big to bring here. The most is 500 MB.") }
        let folder = Self.brought.appending(path: UUID().uuidString)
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

    static func tidy() { try? FileManager.default.removeItem(at: brought) }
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
                    let (data, _) = try await files.part(file.path, from: wanted.currentOffset, count: min(MacFiles.piece, end - wanted.currentOffset), rank: 0)
                    if Task.isCancelled || request.isCancelled || data.isEmpty { break }
                    wanted.respond(with: data)
                }
            }
            if !Task.isCancelled, !request.isCancelled { request.finishLoading() }
        } catch { if !request.isCancelled { request.finishLoading(with: error) } }
    }
}
