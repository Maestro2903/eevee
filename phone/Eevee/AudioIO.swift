import AVFoundation
import QuartzCore

final class AudioIO: @unchecked Sendable {
    private static let micFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)!
    private static let speakerFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 24_000, channels: 1, interleaved: false)!

    var onMic: ((Data) -> Void)?
    private var engine = AVAudioEngine()
    private var player = AVAudioPlayerNode()
    private var converter: AVAudioConverter?
    private let lock = NSLock()
    private var _mic: Float = 0, _out: Float = 0
    private var held = Data()
    private var on = false, hears = false
    private(set) var beside = false
    private var queuedUntil: CFTimeInterval = 0, cushion = 0.18
    private var queued = Data()
    var broken: Bool { on && !engine.isRunning }

    var micLevel: Float { lock.withLock { _mic } }
    var outLevel: Float { lock.withLock { _out } }

    var onHeard: ((AVAudioPCMBuffer) -> Void)?
    var hearing: Bool { on && hears && engine.isRunning }

    private(set) var plain = false

    func start(listening: Bool = true, beside: Bool = false, plain: Bool = false) throws {
        stop()
        (self.beside, self.plain) = (beside, plain)
        let session = AVAudioSession.sharedInstance()
        if listening { try session.setCategory(.playAndRecord, mode: plain ? .default : .voiceChat, options: beside ? [.defaultToSpeaker, .mixWithOthers, .allowBluetoothA2DP] : [.defaultToSpeaker, .allowBluetoothHFP]) } else { try session.setCategory(.playback, mode: .spokenAudio, options: .duckOthers) }
        if listening { try? session.setAllowHapticsAndSystemSoundsDuringRecording(true) }
        try session.setActive(true)
        (engine, player) = (AVAudioEngine(), AVAudioPlayerNode())
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: Self.speakerFormat)
        hears = listening
        if listening { try hear() }
        engine.mainMixerNode.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, _ in self?.measure(buffer, mic: false) }
        engine.prepare()
        on = true
        do { try engine.start() } catch { stop(); throw error }
        player.play()
    }

    private func hear() throws {
        let mic = engine.inputNode
        if !plain {
            try mic.setVoiceProcessingEnabled(true)
            mic.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
        }
        let format = mic.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw Failure.noMicrophone }
        converter = nil
        mic.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, _ in self?.heard(buffer) }
    }

    func stopHearing() throws {
        let left = rest
        try start(listening: false)
        play(left)
    }

    var rest: Data { Data(queued.suffix(Int(speaksFor * Self.speakerFormat.sampleRate) * 2)) }

    enum Failure: Error { case noMicrophone }

    func stop() {
        guard on else { return }
        on = false
        (queuedUntil, queued) = (0, Data())
        if hears { engine.inputNode.removeTap(onBus: 0) }
        engine.mainMixerNode.removeTap(onBus: 0)
        player.stop()
        engine.stop()
        lock.withLock { (_mic, _out, held) = (0, 0, Data()) }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func play(_ sound: Data) {
        let count = sound.count / 2
        guard engine.isRunning, count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: Self.speakerFormat, frameCapacity: AVAudioFrameCount(count)), let out = buffer.floatChannelData?[0] else { return }
        buffer.frameLength = AVAudioFrameCount(count)
        sound.withUnsafeBytes { raw in for i in 0..<count { out[i] = Float(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: i * 2, as: Int16.self))) / 32768 } }
        let now = CACurrentMediaTime()
        if queuedUntil < now {
            queued = Data()
            let quiet = AVAudioFrameCount(Self.speakerFormat.sampleRate * cushion)
            if let gap = AVAudioPCMBuffer(pcmFormat: Self.speakerFormat, frameCapacity: quiet) {
                gap.frameLength = quiet
                gap.floatChannelData![0].update(repeating: 0, count: Int(quiet))
                player.scheduleBuffer(gap)
            }
            cushion = now - queuedUntil < 1 && queuedUntil > 0 ? min(0.5, cushion + 0.08) : cushion
            queuedUntil = now + Double(quiet) / Self.speakerFormat.sampleRate
            for i in 0..<min(96, count) { out[i] *= Float(i) / 96 }
        }
        queued.append(sound)
        queuedUntil += Double(count) / Self.speakerFormat.sampleRate
        player.scheduleBuffer(buffer)
    }

    var speaksFor: TimeInterval { max(0, queuedUntil - CACurrentMediaTime()) }

    func hush() {
        (queuedUntil, queued) = (0, Data())
        guard engine.isRunning else { return }
        player.stop()
        player.play()
    }

    private func heard(_ buffer: AVAudioPCMBuffer) {
        measure(buffer, mic: true)
        guard let one = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: buffer.format.sampleRate, channels: 1, interleaved: false) else { return }
        if converter?.inputFormat.sampleRate != one.sampleRate { converter = AVAudioConverter(from: one, to: Self.micFormat) }
        guard let converter, let from = buffer.floatChannelData?[0], let single = AVAudioPCMBuffer(pcmFormat: one, frameCapacity: buffer.frameLength) else { return }
        single.frameLength = buffer.frameLength
        single.floatChannelData![0].update(from: from, count: Int(buffer.frameLength))
        guard let out = AVAudioPCMBuffer(pcmFormat: Self.micFormat, frameCapacity: AVAudioFrameCount(Double(buffer.frameLength) * 16_000 / one.sampleRate) + 64) else { return }
        var given = false
        converter.convert(to: out, error: nil) { _, status in
            if given { status.pointee = .noDataNow; return nil }
            given = true
            status.pointee = .haveData
            return single
        }
        guard out.frameLength > 0, let samples = out.int16ChannelData?[0] else { return }
        onHeard?(out)
        let ready: Data? = lock.withLock {
            held.append(Data(bytes: samples, count: Int(out.frameLength) * 2))
            guard held.count >= 1280 else { return nil }
            defer { held = Data() }
            return held
        }
        if let ready { onMic?(ready) }
    }

    private func measure(_ buffer: AVAudioPCMBuffer, mic: Bool) {
        guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
        var sum: Float = 0
        for i in 0..<Int(buffer.frameLength) { sum += samples[i] * samples[i] }
        let level = min(1, (sum / Float(buffer.frameLength)).squareRoot() * (mic ? 9 : 6))
        lock.withLock { if mic { _mic += (level - _mic) * 0.5 } else { _out += (level - _out) * 0.5 } }
    }
}
