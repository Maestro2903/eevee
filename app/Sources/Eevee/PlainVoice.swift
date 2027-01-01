import AVFoundation

@MainActor
final class PlainVoice {
    private final class Turn: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
        private let lock = NSLock()
        private var last = ContinuousClock.now, done = false
        let line: AsyncStream<Data>.Continuation
        var converter: AVAudioConverter?

        init(_ line: AsyncStream<Data>.Continuation) { self.line = line }

        func came(_ piece: Data) { lock.withLock { last = .now }; line.yield(piece) }
        func end() { lock.withLock { done = true }; line.finish() }
        func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) { end() }
        func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) { end() }

        func watch() {
            Task.detached { [self] in
                while !lock.withLock({ done }) {
                    if lock.withLock({ .now - last > .seconds(PlainVoice.patience) }) { end(); return }
                    try? await Task.sleep(for: .milliseconds(200))
                }
            }
        }
    }

    nonisolated static let patience = 2.5

    private static let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 24_000, channels: 1, interleaved: true)!
    private var synth: AVSpeechSynthesizer?
    private var turn: Turn?

    func sound(_ text: String, language: String, voice: String = "") -> AsyncStream<Data> {
        stop()
        let (sound, line) = AsyncStream.makeStream(of: Data.self)
        let synth = AVSpeechSynthesizer(), turn = Turn(line), words = AVSpeechUtterance(string: text)
        words.voice = (voice.isEmpty ? nil : AVSpeechSynthesisVoice(identifier: voice)) ?? AVSpeechSynthesisVoice(language: language) ?? AVSpeechSynthesisVoice(language: "en-US")
        synth.delegate = turn
        (self.synth, self.turn) = (synth, turn)
        synth.write(words) { buffer in
            guard let buffer = buffer as? AVAudioPCMBuffer, buffer.frameLength > 0 else { turn.end(); return }
            if turn.converter?.inputFormat != buffer.format { turn.converter = AVAudioConverter(from: buffer.format, to: Self.format) }
            if let out = turn.converter?.convertAll(buffer), let samples = out.int16ChannelData?[0] { turn.came(Data(bytes: samples, count: Int(out.frameLength) * 2)) }
        }
        turn.watch()
        return sound
    }

    func stop() {
        turn?.end()
        synth?.stopSpeaking(at: .immediate)
        (synth, turn) = (nil, nil)
    }
}
