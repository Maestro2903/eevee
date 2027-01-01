import AVFoundation
import Foundation
import Testing
@testable import Eevee

@Suite(.serialized) struct FilmsTests {
    static func film(_ size: CGSize, seconds: Double, turned: Bool = false, sound: Bool = true) async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "eevee-film-\(UUID().uuidString).mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height, AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 6_000_000]])
        let into = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: size.width, kCVPixelBufferHeightKey as String: size.height])
        if turned { video.transform = CGAffineTransform(rotationAngle: .pi / 2) }
        writer.add(video)
        let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 44_100, channels: 1, interleaved: true)!
        let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 96_000])
        if sound { writer.add(audio) }
        try #require(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        if sound {
            let frames = AVAudioFrameCount(seconds * 44_100), pcm = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
            pcm.frameLength = frames
            for i in 0..<Int(frames) { pcm.int16ChannelData![0][i] = Int16(8000 * sin(Double(i) * 2 * .pi * 330 / 44_100)) }
            var sample: CMSampleBuffer?
            var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 44_100), presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
            CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil, formatDescription: format.formatDescription, sampleCount: CMItemCount(frames), sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sample)
            CMSampleBufferSetDataBufferFromAudioBufferList(try #require(sample), blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, bufferList: pcm.audioBufferList)
            #expect(audio.append(try #require(sample)))
            audio.markAsFinished()
        }
        for i in 0..<Int(seconds * 30) {
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, try #require(into.pixelBufferPool), &buffer)
            let b = try #require(buffer)
            CVPixelBufferLockBaseAddress(b, [])
            arc4random_buf(CVPixelBufferGetBaseAddress(b)!, CVPixelBufferGetDataSize(b))
            CVPixelBufferUnlockBaseAddress(b, [])
            while !video.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(1)) }
            #expect(into.append(b, withPresentationTime: CMTime(value: Int64(i), timescale: 30)))
        }
        video.markAsFinished()
        await writer.finishWriting()
        return url
    }

    func piece(_ films: Films, _ url: URL, _ tier: String, _ n: Int, near: Int = 0) async throws -> Data {
        try await withCheckedThrowingContinuation { done in films.piece(url.path, Tier.named(tier)!, n, near: near) { done.resume(with: $0) } }
    }

    func at(_ piece: Data, _ start: Data) throws -> Double {
        func number(_ d: Data, _ from: Data.Index, _ count: Int) -> UInt64 { d[from..<from + count].reduce(0) { $0 << 8 | UInt64($1) } }
        let box = try #require(piece.range(of: Data("tfdt".utf8))).upperBound, clock = try #require(start.range(of: Data("mdhd".utf8))).upperBound
        return Double(number(piece, box + 4, piece[box] == 1 ? 8 : 4)) / Double(number(start, clock + (start[clock] == 1 ? 20 : 12), 4))
    }

    func count(_ piece: Data) -> Int {
        var total = 0, from = piece.startIndex
        while let box = piece.range(of: Data("trun".utf8), in: from..<piece.endIndex) {
            total += piece[box.upperBound + 4..<box.upperBound + 8].reduce(0) { $0 << 8 | Int($1) }
            from = box.upperBound
        }
        return total
    }

    @Test func offersWhatTheFilmIsWorth() {
        func ids(_ w: Int, _ h: Int, _ rate: Double, _ fps: Double = 30) -> [String] { Tier.offered(size: CGSize(width: w, height: h), rate: rate, fps: fps).map(\.id) }
        #expect(ids(3840, 2160, 45_000_000) == ["v0", "v1", "v2", "v3", "v4", "v5"] && ids(1080, 1920, 9_000_000) == ["v0", "v1", "v2", "v3", "v4"] && ids(1920, 1080, 9_000_000, 60).last == "v5")
        #expect(ids(320, 240, 900_000) == ["v0"] && ids(640, 360, 5_000_000) == ["v0", "v1"] && ids(1920, 1080, 600_000) == ["v0", "v1", "v2"])
        #expect(Tier.films[3].fits(CGSize(width: 2160, height: 3840)) == CGSize(width: 720, height: 1280) && Tier.films[5].fits(CGSize(width: 641, height: 361)) == CGSize(width: 640, height: 360))
        #expect(Cutter.fps(59.94, most: 30) == 30 && Cutter.fps(29.97, most: 30) == 30 && Cutter.fps(24, most: 30) == 24 && Cutter.fps(0, most: 30) == 30 && Cutter.fps(240, most: 60) == 60)
    }

    @Test(.timeLimit(.minutes(1))) func piecesFitTogetherWhereverTheyBegin() async throws {
        let url = try await Self.film(CGSize(width: 1280, height: 720), seconds: 12)
        defer { try? FileManager.default.removeItem(at: url) }
        let about = try await Films.about(url.path)
        #expect(abs((about["film"] as? Double ?? 0) - 12) < 0.1 && abs((about["sound"] as? Double ?? 0) - 12) < 0.1)
        for (tier, hevc) in [("v1", Chip.hevc), ("v1", false), ("a0", true), ("a1", true)] {
            let whole = Films(hevc: hevc), later = Films(hevc: hevc), length = Cutter.length.seconds
            let start = try await piece(whole, url, tier, -1), other = try await piece(later, url, tier, -1, near: 2)
            var parts: [Data] = []
            for n in 0..<4 {
                parts.append(try await piece(whole, url, tier, n))
                #expect(abs(try at(parts[n], start) - Double(n + 1) * length) < 0.1, "\(tier) \(n)")
            }
            #expect(zip(start, other).filter { $0 != $1 }.count <= 12 && start.count == other.count, "\(tier)")
            for n in 2..<4 {
                let again = try await piece(later, url, tier, n)
                #expect(try at(again, other) == at(parts[n], start), "\(tier) \(n)")
                #expect(count(again) == count(parts[n]), "\(tier) \(n)")
            }
            let step = tier == "v1" ? 1.0 / 30 : tier == "a0" ? 1024.0 / 24_000 : 1024.0 / 48_000
            for n in 0..<3 { #expect(abs(try at(parts[n + 1], start) - at(parts[n], start) - Double(count(parts[n])) * step) < 0.0005, "\(tier) \(n)") }
            await #expect(throws: Trouble.self) { try await piece(whole, url, tier, 9) }
        }
    }

    @Test(.timeLimit(.minutes(1))) func turnedFilmsStandUprightAndPicturesAreMade() async throws {
        let url = try await Self.film(CGSize(width: 1280, height: 720), seconds: 4, turned: true, sound: false)
        defer { try? FileManager.default.removeItem(at: url) }
        let about = try await Films.about(url.path), first = (about["films"] as? [[String: Any]])?.last
        #expect(first?["width"] as? Int == 720 && first?["height"] as? Int == 1280 && about["sound"] == nil)
        let films = Films()
        async let one = piece(films, url, "v1", 0), two = piece(films, url, "v1", 1), three = piece(films, url, "v2", 1), start = piece(films, url, "v1", -1)
        #expect(try await [one, two, three, start].allSatisfy { !$0.isEmpty })
        films.leave(url.path)
        let again = Films()
        try await withThrowingTaskGroup(of: Bool.self) { all in
            for n in [1, 0] {
                let tell = AsyncThrowingStream<Data, any Error> { out in again.piece(url.path, Tier.named("v1")!, n) { out.yield(with: $0.mapError { $0 as any Error }); out.finish() } }
                all.addTask { for try await data in tell { return !data.isEmpty }; return false }
            }
            for try await came in all { #expect(came, "a piece asked for just before an earlier one still comes") }
        }
        again.leave(url.path)
        for heic in [true, false] {
            let data = try await Films.picture(url.path, size: 200, heic: heic), source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
            let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
            #expect(image.height == 200 && image.width < 120 && (CGImageSourceGetType(source) as String?) == (heic ? "public.heic" : "public.jpeg"))
        }
        let bad = FileManager.default.temporaryDirectory.appending(path: "eevee-bad-\(UUID().uuidString).mov")
        try Data("not a film".utf8).write(to: bad)
        defer { try? FileManager.default.removeItem(at: bad) }
        await #expect(throws: (any Error).self) { try await Films.about(bad.path) }
        await #expect(throws: Trouble.self) { try await piece(films, bad, "v1", 0) }
    }

    @Test func aDocumentIsDrawnOnWhitePaperInDarkModeToo() async throws {
        let plan = FileManager.default.temporaryDirectory.appending(path: "eevee-plan-\(UUID().uuidString).txt")
        try Data("Plan for the trip: pack light.".utf8).write(to: plan)
        defer { try? FileManager.default.removeItem(at: plan) }
        let data = try await Films.picture(plan.path, size: 300, heic: false), source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        var grey: [UInt8] = [0]
        let one = try #require(CGContext(data: &grey, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 1, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        one.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        #expect(one.makeImage()?.dataProvider?.data.map { ($0 as Data)[0] } ?? 0 > 200)
    }

    @Test func aDrawingThatOnlyQuickLookKnowsIsDrawnToo() async throws {
        let mark = FileManager.default.temporaryDirectory.appending(path: "eevee-mark-\(UUID().uuidString).svg")
        try Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="200" height="200"><circle cx="100" cy="100" r="90" fill="purple"/></svg>"#.utf8).write(to: mark)
        defer { try? FileManager.default.removeItem(at: mark) }
        #expect(try await Films.picture(mark.path, size: 200, heic: false).count > 500)
    }
}
