import AVFoundation
import Speech
import Testing
@testable import Eevee

@MainActor
struct NearVoiceTests {
    static func said(_ text: String) async throws -> AVAudioPCMBuffer? {
        let place = FileManager.default.temporaryDirectory.appending(path: "near-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: place) }
        let say = Process()
        say.executableURL = URL(filePath: "/usr/bin/say")
        say.arguments = ["-o", place.path, "--data-format=LEI16@16000", text]
        try say.run()
        while say.isRunning { try await Task.sleep(for: .milliseconds(20)) }
        guard let file = try? AVAudioFile(forReading: place, commonFormat: .pcmFormatInt16, interleaved: true), file.length > 0, let all = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)) else { return nil }
        try file.read(into: all)
        return all
    }

    @Test func twoThingsSaidInARowAreHeardWhole() async throws {
        guard SpeechTranscriber.isAvailable, await SpeechTranscriber.installedLocales.contains(where: { $0.identifier(.bcp47) == "en-US" }) else { return }
        guard let first = try await Self.said("What is on my calendar tomorrow"), let second = try await Self.said("Please play some quiet music") else { return }
        let near = NearVoice()
        var finals: [String] = [], outs: [Int] = []
        near.send = { type, e in
            guard type == "heard" else { return }
            if e["out"] as? Bool == true { outs.append(finals.count) } else if e["final"] as? Bool == true { finals.append(e["text"] as? String ?? "") }
        }
        for (i, sound) in [first, second, first, second].enumerated() {
            let data = Data(bytes: sound.int16ChannelData![0], count: Int(sound.frameLength) * 2)
            for at in stride(from: 0, to: data.count, by: 3200) { near.handle("hear", ["of": "a", "language": "en-US", "names": ["Priya"], "audio": data[at..<min(at + 3200, data.count)].base64EncodedString()]) }
            near.handle("hear_out", ["of": "a"])
            let began = Date.now
            defer { print("heard in", Date.now.timeIntervalSince(began)) }
            for _ in 0..<500 where outs.count <= i { try await Task.sleep(for: .milliseconds(20)) }
            try #require(outs.count == i + 1)
            let all = (finals.last ?? "").lowercased()
            #expect(all.contains(i % 2 == 0 ? "tomorrow" : "music"), "\(finals)")
        }
        near.handle("hear_end", ["of": "a"])
    }

    @Test func itSpeaksWithoutPlayingAnything() async throws {
        guard ProcessInfo.processInfo.environment["CI"] == nil else { return }
        let near = NearVoice()
        var sound: Data?
        near.send = { type, e in if type == "answer", e["id"] as? String == "x" { sound = Data(base64Encoded: e["audio"] as? String ?? "") } }
        near.handle("speak_out", ["id": "x", "text": "Yeah, boss?", "voice": "com.apple.nothing.there", "language": "en-US"])
        for _ in 0..<400 where sound == nil { try await Task.sleep(for: .milliseconds(20)) }
        #expect((sound?.count ?? 0) > 10_000 && (sound?.count ?? 1) % 2 == 0)
    }

    @Test func theVoicesAreUsableOnes() {
        let all = NearVoice.voices(for: "en-IN")
        #expect(!all.isEmpty && Set(all.map(\.id)).count == all.count)
        #expect(all.allSatisfy { $0.id.hasPrefix("com.apple.") && !$0.name.contains("(") })
        #expect(AVAudioPCMBuffer.speech(Data()) == nil && AVAudioPCMBuffer.speech(Data([1, 2, 3]))?.frameLength == 1)
        #expect(Service.speakers.contains(.mac) && !Service.mac.takesKey)
    }
}
