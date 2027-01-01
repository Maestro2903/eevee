import AVFoundation
import ImageIO
import QuickLookThumbnailing
import UniformTypeIdentifiers
import VideoToolbox

struct Tier: Sendable {
    let id: String, side: Int, rate: Int, fps: Double

    static let films = [
        Tier(id: "v0", side: 240, rate: 130_000, fps: 30), Tier(id: "v1", side: 360, rate: 350_000, fps: 30), Tier(id: "v2", side: 480, rate: 800_000, fps: 30),
        Tier(id: "v3", side: 720, rate: 1_800_000, fps: 30), Tier(id: "v4", side: 1080, rate: 4_000_000, fps: 30), Tier(id: "v5", side: 1080, rate: 8_000_000, fps: 60),
    ]
    static let sounds = [Tier(id: "a0", side: 2, rate: 40_000, fps: 24_000), Tier(id: "a1", side: 2, rate: 128_000, fps: 48_000), Tier(id: "a2", side: 2, rate: 256_000, fps: 48_000)]
    static func named(_ id: String) -> Tier? { (films + sounds).first { $0.id == id } }

    var isSound: Bool { id.hasPrefix("a") }

    func fits(_ size: CGSize) -> CGSize {
        let short = min(size.width, size.height), scale = min(1, Double(side) / max(1, short))
        func even(_ x: Double) -> Double { max(2, (x * scale / 2 + 0.01).rounded(.down) * 2) }
        return CGSize(width: even(size.width), height: even(size.height))
    }

    static func offered(size: CGSize, rate: Double, fps: Double) -> [Tier] {
        let short = Int(min(size.width, size.height))
        var out: [Tier] = []
        for t in films {
            if let last = out.last, last.side >= short && t.side > last.side || Double(last.rate) > max(rate, 1) * 1.2 { break }
            if t.id == "v5", fps < 50, rate < 12_000_000 { continue }
            out.append(t)
        }
        return out
    }
}

struct Trouble: Error { let text: String }

enum Chip {
    static let hevc: Bool = {
        var session: VTCompressionSession?
        let needs = [kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: true] as CFDictionary
        let made = VTCompressionSessionCreate(allocator: nil, width: 1280, height: 720, codecType: kCMVideoCodecType_HEVC, encoderSpecification: needs, imageBufferAttributes: nil, compressedDataAllocator: nil, outputCallback: nil, refcon: nil, compressionSessionOut: &session)
        if let session { VTCompressionSessionInvalidate(session) }
        return made == noErr && session != nil
    }()
}

final class Cutter: NSObject, AVAssetWriterDelegate, @unchecked Sendable {
    static let length = CMTime(value: 153_600, timescale: 48_000)
    static let ahead = 3, patience = 8.0

    let path: String, changed: Double, tier: Tier, first: Int, hevc: Bool
    private let begins: Int
    private let lock = NSLock()
    private var pieces: [Int: Data] = [:]
    private var start: Data?
    private var made: Int
    private var wanted: Int
    private var over = false, stopped = false
    private var trouble: String?
    private var waiting: [(n: Int, tell: (Result<Data, Trouble>) -> Void)] = []
    private var used = Date.now, moved = Date.now
    private let keep: @Sendable (Int, Data) -> Void

    init(path: String, changed: Double, tier: Tier, from first: Int, hevc: Bool, keep: @escaping @Sendable (Int, Data) -> Void) {
        (self.path, self.changed, self.tier, self.first, self.hevc, self.keep) = (path, changed, tier, first, hevc, keep)
        begins = tier.isSound ? max(0, first - 1) : first
        (made, wanted) = (first - 1, first)
        super.init()
        Task.detached(priority: .userInitiated) { [self] in
            do { try await cut() } catch let e as Trouble { end(e.text) } catch { end("That film couldn’t be read.") }
        }
    }

    var lastUsed: Date { lock.withLock { used } }
    func covers(_ n: Int) -> Bool { lock.withLock { !stopped && !(stuck && !over) && trouble == nil && (n < 0 ? start != nil || !over : n >= first && n <= made + Self.ahead + 2 && (n > made || pieces[n] != nil) && !(over && n > made)) } }

    func ask(_ n: Int, _ tell: @escaping (Result<Data, Trouble>) -> Void) -> Bool {
        lock.lock()
        used = .now
        if n >= 0 { wanted = max(wanted, n) }
        if let known = n < 0 ? start : pieces[n] { lock.unlock(); tell(.success(known)); return true }
        if stopped { lock.unlock(); return false }
        if over { let text = trouble ?? "That part isn’t there."; lock.unlock(); tell(.failure(Trouble(text: text))); return true }
        if waiting.isEmpty { moved = .now }
        waiting.append((n, tell))
        lock.unlock()
        return true
    }

    private var stuck: Bool { !waiting.isEmpty && Date.now.timeIntervalSince(moved) > Self.patience }

    func stop() { end("Stopped.", stopped: true) }

    func stop(for next: Cutter) -> [(n: Int, tell: (Result<Data, Trouble>) -> Void)] {
        let going = lock.withLock {
            let going = waiting.filter { next.covers($0.n) }
            waiting.removeAll { next.covers($0.n) }
            return going
        }
        stop()
        return going
    }

    private func end(_ text: String?, stopped: Bool = false) {
        lock.lock()
        if over { lock.unlock(); return }
        (over, self.stopped, trouble) = (true, stopped, text)
        let left = waiting
        waiting = []
        lock.unlock()
        for w in left { w.tell(.failure(Trouble(text: text ?? "That part isn’t there."))) }
    }

    func assetWriter(_ writer: AVAssetWriter, didOutputSegmentData data: Data, segmentType: AVAssetSegmentType, segmentReport: AVAssetSegmentReport?) {
        var told: [(Result<Data, Trouble>) -> Void] = [], fresh: Int?
        lock.lock()
        moved = .now
        if segmentType == .initialization {
            start = data
            told = waiting.filter { $0.n < 0 }.map(\.tell)
            waiting.removeAll { $0.n < 0 }
        } else {
            let at = segmentReport?.trackReports.first?.earliestPresentationTimeStamp.seconds ?? Double(made + 2) * Self.length.seconds
            let n = Int((at / Self.length.seconds).rounded()) - 1
            if n >= first {
                pieces[n] = data
                pieces = pieces.filter { $0.key > n - 12 }
                made = max(made, n)
                told = waiting.filter { $0.n == n }.map(\.tell)
                waiting.removeAll { $0.n == n }
                fresh = n
            }
        }
        lock.unlock()
        if let fresh { keep(fresh, data) }
        for t in told { t(.success(data)) }
    }

    private func mayGoOn(at time: CMTime) -> Bool {
        while true {
            let (gone, far) = lock.withLock { (stopped, Int(time.seconds / Self.length.seconds) > wanted + Self.ahead) }
            if gone { return false }
            if !far { return true }
            usleep(10_000)
        }
    }

    private func cut() async throws {
        let asset = AVURLAsset(url: URL(filePath: path)), from = CMTimeMultiply(Self.length, multiplier: Int32(begins))
        let reader = try AVAssetReader(asset: asset)
        let output: AVAssetReaderOutput, input: AVAssetWriterInput, till: CMTime
        var step = CMTime.invalid
        if tier.isSound {
            guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw Trouble(text: "There’s no sound.") }
            let mix = AVAssetReaderAudioMixOutput(audioTracks: [track], audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: tier.fps, AVNumberOfChannelsKey: tier.side, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
            output = mix
            till = try await track.load(.timeRange).end
            input = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: tier.fps, AVNumberOfChannelsKey: tier.side, AVEncoderBitRateKey: tier.rate])
        } else {
            guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw Trouble(text: "There’s no picture.") }
            let (natural, turned, nominal, quickest, range) = try await track.load(.naturalSize, .preferredTransform, .nominalFrameRate, .minFrameDuration, .timeRange)
            let longest = max(range.end, try await asset.load(.duration))
            till = range.end
            let box = CGRect(origin: .zero, size: natural).applying(turned), size = tier.fits(box.size)
            let fps = Self.fps(Double(nominal), quickest: quickest.seconds, most: tier.fps)
            step = CMTime(value: 1000, timescale: CMTimeScale((fps * 1000).rounded()))
            var layer = AVVideoCompositionLayerInstruction.Configuration(assetTrack: track)
            layer.setTransform(turned.concatenating(.init(translationX: -box.minX, y: -box.minY)).concatenating(.init(scaleX: size.width / box.width, y: size.height / box.height)), at: .zero)
            let all = AVVideoCompositionInstruction(configuration: .init(layerInstructions: [AVVideoCompositionLayerInstruction(configuration: layer)], timeRange: CMTimeRange(start: .zero, end: longest)))
            let whole = AVVideoComposition(configuration: .init(
                colorPrimaries: AVVideoColorPrimaries_ITU_R_709_2, colorTransferFunction: AVVideoTransferFunction_ITU_R_709_2, colorYCbCrMatrix: AVVideoYCbCrMatrix_ITU_R_709_2,
                frameDuration: step, instructions: [all], renderSize: size))
            let frames = AVAssetReaderVideoCompositionOutput(videoTracks: [track], videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
            frames.videoComposition = whole
            output = frames
            input = AVAssetWriterInput(mediaType: .video, outputSettings: [
                AVVideoCodecKey: hevc ? AVVideoCodecType.hevc : .h264, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height,
                AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: tier.rate, AVVideoMaxKeyFrameIntervalDurationKey: Self.length.seconds, AVVideoAllowFrameReorderingKey: false, AVVideoExpectedSourceFrameRateKey: fps,
                    AVVideoProfileLevelKey: hevc ? kVTProfileLevel_HEVC_Main_AutoLevel as String : AVVideoProfileLevelH264HighAutoLevel, kVTCompressionPropertyKey_DataRateLimits as String: [Double(tier.rate) / 8 * 1.5 * 2, 2] as [Double]]])
        }
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw Trouble(text: "That film couldn’t be read.") }
        reader.add(output)
        guard till > from else { end(nil); return }
        reader.timeRange = CMTimeRange(start: from, end: till)
        guard reader.startReading() else { throw Trouble(text: "That film couldn’t be read.") }
        defer { reader.cancelReading() }

        let writer = AVAssetWriter(contentType: UTType(AVFileType.mp4.rawValue)!)
        (writer.outputFileTypeProfile, writer.preferredOutputSegmentInterval, writer.initialSegmentStartTime, writer.delegate) = (.mpeg4AppleHLS, Self.length, from + Self.length, self)
        input.expectsMediaDataInRealTime = false
        writer.add(input)
        guard writer.startWriting() else { throw Trouble(text: "That film couldn’t be made ready.") }
        writer.startSession(atSourceTime: from + Self.length)
        let work = Work(reader: reader, output: output, writer: writer, input: input, step: step, from: from, till: till)
        let whole = try await withCheckedThrowingContinuation { done in
            Thread.detachNewThread { [self] in done.resume(with: Result { try pump(work) }) }
        }
        guard whole else { return }
        input.markAsFinished()
        await writer.finishWriting()
        end(nil)
    }

    private struct Work: @unchecked Sendable { let reader: AVAssetReader, output: AVAssetReaderOutput, writer: AVAssetWriter, input: AVAssetWriterInput, step: CMTime, from: CMTime, till: CMTime }

    private func pump(_ work: Work) throws -> Bool {
        let (reader, output, writer, input) = (work.reader, work.output, work.writer, work.input), (step, from, till) = (work.step, work.from, work.till)
        func put(_ sample: CMSampleBuffer, at time: CMTime) throws -> Bool {
            guard mayGoOn(at: time) else { return false }
            while !input.isReadyForMoreMediaData, writer.status == .writing { usleep(1000) }
            guard writer.status == .writing, input.append(try sample.later(by: time - sample.presentationTimeStamp + Self.length)) else { throw Trouble(text: "That film couldn’t be made ready.") }
            return true
        }
        var last: CMSampleBuffer?, next = from
        func still(until time: CMTime) throws -> Bool {
            guard let last, step.isValid else { return true }
            while next + CMTimeMultiplyByRatio(step, multiplier: 1, divisor: 2) < time {
                guard try put(last, at: next) else { return false }
                next = next + step
            }
            return true
        }
        while let sample = output.copyNextSampleBuffer() {
            let at = sample.presentationTimeStamp
            if !tier.isSound {
                if at + step <= from { last = sample; continue }
                if last == nil { last = sample }
                guard try still(until: at) else { writer.cancelWriting(); return false }
                (last, next) = (sample, max(at, from) + step)
            }
            guard try put(sample, at: tier.isSound ? at : max(at, from)) else { writer.cancelWriting(); return false }
        }
        guard reader.status == .completed, try still(until: till) else { writer.cancelWriting(); throw Trouble(text: "That film couldn’t be read.") }
        return true
    }

    static func fps(_ nominal: Double, quickest: Double = 0, most: Double) -> Double {
        let peak = quickest > 0.001 ? 1 / quickest : 0, real = peak > nominal * 1.8 ? min(peak, 60) : nominal > 1 ? nominal : 30
        var fps = abs(real - real.rounded()) < 0.1 ? real.rounded() : real
        while fps > most + 1 { fps /= 2 }
        return max(1, fps)
    }
}

private extension CMSampleBuffer {
    func later(by time: CMTime) throws -> CMSampleBuffer {
        try CMSampleBuffer(copying: self, withNewTiming: sampleTimingInfos().map { CMSampleTimingInfo(duration: $0.duration, presentationTimeStamp: $0.presentationTimeStamp + time, decodeTimeStamp: $0.decodeTimeStamp) })
    }
}

final class Films: @unchecked Sendable {
    static let argument = "--films"
    static let most = 6, room = min(160_000_000, Int(ProcessInfo.processInfo.physicalMemory / 64))

    private let hevc: Bool
    private let lock = NSLock()
    private var cutters: [Cutter] = []
    private var kept: [String: (data: Data, used: Date)] = [:]
    private var size = 0

    init(hevc: Bool = Chip.hevc) { self.hevc = hevc }

    private static func changed(_ path: String) -> Double { (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0 }

    private static func key(_ path: String, _ changed: Double, _ tier: Tier, _ n: Int) -> String {
        "\(path)|\(changed)|\(tier.id)|\(n)"
    }

    private func keep(_ key: String, _ data: Data) {
        lock.withLock {
            if let old = kept[key] { size -= old.data.count }
            kept[key] = (data, .now)
            size += data.count
            while size > Self.room, let old = kept.min(by: { $0.value.used < $1.value.used }) { size -= old.value.data.count; kept[old.key] = nil }
        }
    }

    func piece(_ path: String, _ tier: Tier, _ n: Int, near: Int = 0, _ tell: @escaping (Result<Data, Trouble>) -> Void) {
        let changed = Self.changed(path), key = Self.key(path, changed, tier, n)
        lock.lock()
        if let known = kept[key] { kept[key]?.used = .now; lock.unlock(); tell(.success(known.data)); return }
        let cutter: Cutter
        var moved: [(n: Int, tell: (Result<Data, Trouble>) -> Void)] = []
        if let going = cutters.first(where: { $0.path == path && $0.changed == changed && $0.tier.id == tier.id && $0.covers(n) }) { cutter = going } else {
            let before = cutters.filter { $0.path == path && $0.tier.id == tier.id }
            cutters.removeAll { $0.path == path && $0.tier.id == tier.id }
            while cutters.count >= Self.most, let old = cutters.min(by: { $0.lastUsed < $1.lastUsed }) { old.stop(); cutters.removeAll { $0 === old } }
            cutter = Cutter(path: path, changed: changed, tier: tier, from: n < 0 ? near : n, hevc: hevc) { [weak self] in self?.keep(Self.key(path, changed, tier, $0), $1) }
            cutters.append(cutter)
            moved = before.flatMap { $0.stop(for: cutter) }
        }
        lock.unlock()
        for one in moved where !cutter.ask(one.n, one.tell) { piece(path, tier, one.n, near: near, one.tell) }
        let asked = cutter.ask(n) { [weak self] in
            if n < 0, case .success(let data) = $0 { self?.keep(key, data) }
            tell($0)
        }
        if !asked { piece(path, tier, n, near: near, tell) }
    }

    func leave(_ path: String) {
        lock.withLock { for old in cutters where old.path == path { old.stop() }; cutters.removeAll { $0.path == path } }
    }

    static func about(_ path: String) async throws -> [String: Any] {
        let asset = AVURLAsset(url: URL(filePath: path))
        let film = try await asset.loadTracks(withMediaType: .video).first, sound = try await asset.loadTracks(withMediaType: .audio).first
        guard film != nil || sound != nil, try await asset.load(.isReadable), !(try await asset.load(.hasProtectedContent)) else { throw Trouble(text: "That film couldn’t be read.") }
        var out: [String: Any] = ["piece": Cutter.length.seconds]
        if let sound {
            out["sound"] = try await sound.load(.timeRange).end.seconds
            out["sounds"] = (film == nil ? Tier.sounds : Array(Tier.sounds.prefix(2))).map { ["id": $0.id, "rate": $0.rate, "channels": $0.side] }
        }
        if let film {
            let (natural, turned, rate, nominal, quickest, range) = try await film.load(.naturalSize, .preferredTransform, .estimatedDataRate, .nominalFrameRate, .minFrameDuration, .timeRange)
            let fps = Cutter.fps(Double(nominal), quickest: quickest.seconds, most: 240)
            let size = CGRect(origin: .zero, size: natural).applying(turned).size
            out["film"] = range.end.seconds
            out["hevc"] = Chip.hevc
            out["films"] = Tier.offered(size: size, rate: Double(rate), fps: fps).map { t -> [String: Any] in
                let fit = t.fits(size)
                return ["id": t.id, "rate": t.rate, "width": Int(fit.width), "height": Int(fit.height), "fps": Cutter.fps(fps, most: t.fps)]
            }
        }
        return out
    }

    static func picture(_ path: String, size: Int, heic: Bool) async throws -> Data {
        let url = URL(filePath: path), image: CGImage, type = UTType(filenameExtension: url.pathExtension)
        let source = CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceGetCount($0) > 0 ? $0 : nil }, moves = type?.conforms(to: .audiovisualContent) == true
        if !moves, source == nil || type?.conforms(to: .image) != true {
            let ask = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: size, height: size), scale: 1, representationTypes: .thumbnail)
            image = try await QLThumbnailGenerator.shared.generateBestRepresentation(for: ask).cgImage
        } else if let source {
            let how: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: size > 400, kCGImageSourceCreateThumbnailFromImageIfAbsent: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: size]
            guard var made = CGImageSourceCreateThumbnailAtIndex(source, 0, how as CFDictionary) else { throw Trouble(text: "That picture couldn’t be opened.") }
            if size <= 400, max(made.width, made.height) < size * 3 / 4, let better = CGImageSourceCreateThumbnailAtIndex(source, 0, how.merging([kCGImageSourceCreateThumbnailFromImageAlways: true]) { $1 } as CFDictionary) { made = better }
            image = made
        } else {
            let maker = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            (maker.appliesPreferredTrackTransform, maker.maximumSize) = (true, CGSize(width: size, height: size))
            let long = try await maker.asset.load(.duration).seconds
            image = try await maker.image(at: CMTime(seconds: min(1, max(0, long / 10)), preferredTimescale: 600)).image
        }
        let out = NSMutableData()
        guard let to = CGImageDestinationCreateWithData(out, (heic ? UTType.heic : .jpeg).identifier as CFString, 1, nil) else { throw Trouble(text: "That picture couldn’t be opened.") }
        CGImageDestinationAddImage(to, image, [kCGImageDestinationLossyCompressionQuality: heic ? 0.6 : 0.78] as CFDictionary)
        guard CGImageDestinationFinalize(to) else { throw Trouble(text: "That picture couldn’t be opened.") }
        return out as Data
    }

    static func run() -> Never {
        signal(SIGPIPE, SIG_DFL)
        setpriority(PRIO_PROCESS, 0, 0)
        let films = Films(), out = NSLock()
        @Sendable func answer(_ id: UInt32, _ kind: UInt8, _ data: Data) {
            var head = Data()
            withUnsafeBytes(of: UInt32(data.count + 5).bigEndian) { head.append(contentsOf: $0) }
            withUnsafeBytes(of: id.bigEndian) { head.append(contentsOf: $0) }
            head.append(kind)
            out.withLock { do { try FileHandle.standardOutput.write(contentsOf: head + data) } catch { exit(0) } }
        }
        Thread.detachNewThread {
            while let line = readLine() {
                guard let words = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any], let id = (words["id"] as? NSNumber)?.uint32Value, let path = words["path"] as? String else { continue }
                let n = words["n"] as? Int ?? 0, near = words["near"] as? Int ?? 0, size = words["size"] as? Int ?? 320, heic = words["heic"] as? Bool ?? false
                @Sendable func fail(_ e: Error) { answer(id, 3, Data(((e as? Trouble)?.text ?? "That couldn’t be opened.").utf8)) }
                switch words["do"] as? String {
                case "piece":
                    guard let tier = Tier.named(words["tier"] as? String ?? ""), n >= -1, n < 1_000_000, (0..<1_000_000).contains(near) else { fail(Trouble(text: "That part isn’t there.")); continue }
                    films.piece(path, tier, n, near: near) { switch $0 { case .success(let data): answer(id, 1, data); case .failure(let e): fail(e) } }
                case "leave": films.leave(path)
                case "about": Task.detached { do { answer(id, 2, try JSONSerialization.data(withJSONObject: try await about(path))) } catch { fail(error) } }
                case "picture": Task.detached { do { answer(id, 1, try await picture(path, size: size, heic: heic)) } catch { fail(error) } }
                default: fail(Trouble(text: "That can’t be done."))
                }
            }
            exit(0)
        }
        RunLoop.main.run()
        exit(0)
    }
}
