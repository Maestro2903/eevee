import AVFoundation
import os

final class Playback: @unchecked Sendable {
    static let rate = 24_000.0
    static let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false)!
    static let ease = 240

    private struct State {
        var chunks: [[Float]] = []
        var chunk = 0, at = 0, left = 0, tail = 0
        var gain: Float = 0
        var playing = false, held = false
        var waited = 0, dry = 0
        var cushion: Int
        var odd: UInt8?
        var gaps = 0
    }

    private let state: OSAllocatedUnfairLock<State>
    private let most: Int

    init(cushion: Double, most: Double = 0.5) {
        state = .init(initialState: State(cushion: Int(cushion * Self.rate)))
        self.most = Int(most * Self.rate)
    }

    var speaksFor: TimeInterval { state.withLock { $0.left == 0 ? 0 : Double($0.left + ($0.playing ? 0 : max(0, $0.cushion - $0.waited))) / Self.rate } }
    var gaps: Int { state.withLock { $0.gaps } }
    var cushion: TimeInterval { state.withLock { Double($0.cushion) / Self.rate } }

    func add(_ pcm: Data) {
        guard !pcm.isEmpty else { return }
        state.withLock { s in
            var bytes = pcm
            if let odd = s.odd { bytes = Data([odd]) + pcm; s.odd = nil }
            if bytes.count % 2 == 1 { s.odd = bytes.last }
            let count = bytes.count / 2
            guard count > 0 else { return }
            let chunk = bytes.withUnsafeBytes { raw in (0..<count).map { Float(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self))) / 32768 } }
            if s.left == 0, !s.playing {
                if s.dry > 0, s.dry < Int(Self.rate) { s.gaps += 1; s.cushion = min(most, s.cushion + Int(0.06 * Self.rate)) }
                (s.waited, s.dry) = (0, 0)
            }
            if s.chunk > 64 { s.chunks.removeFirst(s.chunk); s.chunk = 0 }
            s.chunks.append(chunk)
            s.left += count
        }
    }

    func hush() {
        state.withLock { s in
            (s.odd, s.dry) = (nil, 0)
            var keep = s.playing && !s.held ? min(s.left, Self.ease) : 0
            var chunks: [[Float]] = [], from = s.at
            s.left = keep
            for i in s.chunk..<s.chunks.count where keep > 0 {
                let part = Array(s.chunks[i][from...].prefix(keep))
                (from, keep) = (0, keep - part.count)
                chunks.append(part)
            }
            (s.chunks, s.chunk, s.at, s.tail) = (chunks, 0, 0, s.left)
            if s.left == 0 { (s.playing, s.gain) = (false, 0) }
        }
    }

    func hold(_ on: Bool) { state.withLock { $0.held = on } }

    var still: Bool { state.withLock { $0.gain == 0 || !$0.playing } }

    func render(_ out: UnsafeMutablePointer<Float>, _ count: Int) {
        state.withLock { s in
            let step = 1 / Float(Self.ease)
            if !s.playing, s.left > 0, !s.held {
                if s.left >= s.cushion || s.waited >= s.cushion { s.playing = true } else { s.waited += count }
            }
            if !s.playing, s.left == 0, s.dry > 0 { s.dry += count }
            for i in 0..<count {
                guard s.playing, s.left > 0, !(s.held && s.gain == 0) else { out[i] = 0; continue }
                s.gain = s.held ? max(0, s.gain - step) : min(s.gain + step, 1, Float((s.tail > 0 ? s.tail : s.left) - 1) * step)
                out[i] = s.chunks[s.chunk][s.at] * s.gain
                (s.at, s.left) = (s.at + 1, s.left - 1)
                if s.at == s.chunks[s.chunk].count { (s.chunk, s.at) = (s.chunk + 1, 0) }
                if s.tail > 0 {
                    s.tail -= 1
                    if s.tail == 0 { (s.playing, s.gain, s.waited) = (false, 0, 0) }
                } else if s.left == 0 { (s.playing, s.gain, s.waited, s.dry) = (false, 0, 0, 1) }
            }
        }
    }

    func node() -> AVAudioSourceNode {
        AVAudioSourceNode(format: Self.format) { [weak self] _, _, frames, list in
            for buffer in UnsafeMutableAudioBufferListPointer(list) {
                guard let out = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                if let self { self.render(out, Int(frames)) } else { for i in 0..<Int(frames) { out[i] = 0 } }
            }
            return noErr
        }
    }

    func settle() {
        let until = Date.now.addingTimeInterval(0.05)
        while !still, Date.now < until { usleep(2000) }
    }
}
