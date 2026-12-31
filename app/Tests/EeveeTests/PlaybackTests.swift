import AVFoundation
import Foundation
import Testing
@testable import Eevee

struct PlaybackTests {
    static let loud: Float = 0.8

    private func tone(_ from: Int, _ count: Int) -> Data {
        var d = Data()
        for i in from..<(from + count) { withUnsafeBytes(of: Int16(Self.loud * 32767 * Float(sin(Double(i) * 2 * .pi * 440 / 24_000))).littleEndian) { d.append(contentsOf: $0) } }
        return d
    }

    private func pull(_ p: Playback, _ count: Int) -> [Float] {
        var out = [Float](repeating: 9, count: count)
        out.withUnsafeMutableBufferPointer { p.render($0.baseAddress!, count) }
        return out
    }

    private func jump(_ heard: [Float]) -> Float { zip(heard, heard.dropFirst()).map { abs($1 - $0) }.max() ?? 0 }
    private let smooth: Float = loud * Float(2 * Double.pi * 440 / 24_000) + loud / Float(Playback.ease) + 0.001

    @Test func thePlainMicrophoneIsSilentWhileEeveeSpeaks() {
        let buffer = AVAudioPCMBuffer(pcmFormat: AudioIO.micFormat, frameCapacity: 320)!
        buffer.frameLength = 320
        for i in 0..<320 { buffer.int16ChannelData![0][i] = 900 }
        AudioIO.silence(buffer)
        #expect(buffer.frameLength == 320 && (0..<320).allSatisfy { buffer.int16ChannelData![0][$0] == 0 })
    }

    @Test func lateSoundNeverClicks() {
        var luck = SystemRandomNumberGenerator()
        for _ in 0..<40 {
            let p = Playback(cushion: 0.1)
            var heard: [Float] = [], made = 0, due = 0
            for block in 0..<400 {
                let now = block * 256
                while due <= now {
                    p.add(tone(made, 480))
                    made += 480
                    due += 480 + (Int.random(in: 0..<12, using: &luck) == 0 ? Int.random(in: 0...9000, using: &luck) : 0)
                }
                heard += pull(p, 256)
            }
            #expect(jump(heard) <= smooth, "a jump of \(jump(heard))")
            #expect(heard.contains { abs($0) > 0.75 })
            #expect(p.cushion <= 0.5)
        }
    }

    @Test func beingInterruptedFadesFast() {
        for cut in stride(from: 5000, to: 5060, by: 7) {
            let p = Playback(cushion: 0.05)
            p.add(tone(0, 24_000))
            var heard = pull(p, cut)
            p.hush()
            let after = pull(p, 2000)
            heard += after
            #expect(jump(heard) <= smooth && after[Playback.ease...].allSatisfy { $0 == 0 } && p.speaksFor == 0)
            p.add(tone(0, 4800))
            heard += pull(p, 6000)
            #expect(jump(heard) <= smooth && heard.suffix(6000).contains { abs($0) > 0.7 } && p.gaps == 0)
        }
    }

    @Test func anAnswerRightAfterAnInterruptionStartsClean() {
        for cut in stride(from: 5000, to: 5060, by: 7) {
            let p = Playback(cushion: 0.05)
            p.add(tone(0, 24_000))
            var heard = pull(p, cut)
            p.hush()
            p.add(tone(13, 12_000))
            for _ in 0..<20 { heard += pull(p, 400) }
            #expect(jump(heard) <= smooth && heard.suffix(4000).contains { abs($0) > 0.7 } && p.gaps == 0, "\(jump(heard))")
        }
    }

    @Test func changingTheMicrophoneLosesNoWords() {
        let p = Playback(cushion: 0.05)
        p.add(tone(0, 12_000))
        var heard = pull(p, 3000)
        p.hold(true)
        heard += pull(p, 512)
        #expect(p.still && heard.last == 0)
        let left = p.speaksFor
        #expect(pull(p, 4000).allSatisfy { $0 == 0 } && p.speaksFor == left && left > 0.35)
        p.hold(false)
        let more = pull(p, 10_000)
        #expect(jump(heard + more) <= smooth && more.contains { abs($0) > 0.75 } && p.speaksFor == 0)
    }

    @Test func halfASampleIsKeptForTheNext() {
        let whole = Playback(cushion: 0), parts = Playback(cushion: 0), sound = tone(0, 2400)
        whole.add(sound)
        parts.add(sound.prefix(1001))
        parts.add(sound.dropFirst(1001))
        #expect(pull(whole, 2400) == pull(parts, 2400))
    }

    @Test func aShortWordIsStillSaid() {
        let p = Playback(cushion: 0.2)
        p.add(tone(0, 1200))
        #expect((0..<30).flatMap { _ in pull(p, 480) }.contains { abs($0) > 0.7 } && p.speaksFor == 0)
    }

    @Test func itWaitsLongerAfterAGap() {
        let p = Playback(cushion: 0.1)
        p.add(tone(0, 2400))
        _ = pull(p, 4800)
        p.add(tone(2400, 2400))
        #expect(p.gaps == 1 && p.cushion > 0.15)
        _ = pull(p, 40_000)
        p.add(tone(0, 2400))
        #expect(p.gaps == 1)
    }
}
