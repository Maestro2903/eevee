import AVFoundation
import QuartzCore

final class AudioIO: @unchecked Sendable {
    private static let micFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)!

    var onMic: ((Data) -> Void)?
    var onFail: ((Error) -> Void)?
    private let work = DispatchQueue(label: "eevee.sound", qos: .userInteractive)
    private let voice = Playback(cushion: 0.18)
    private var converter: AVAudioConverter?
    private let lock = NSLock()
    private var _engine = AVAudioEngine()
    private var _mic: Float = 0, _out: Float = 0
    private var _onHeard: ((AVAudioPCMBuffer) -> Void)?
    private var held = Data()
    private var on = false, hears = false
    private var want = Want(), turn = 0, starting = 0

    private struct Want { var on = false, hears = false, beside = false, plain = false }

    private var engine: AVAudioEngine { get { lock.withLock { _engine } } set { lock.withLock { _engine = newValue } } }
    private var wanted: Want { lock.withLock { want } }
    var beside: Bool { wanted.beside }
    var plain: Bool { wanted.plain }
    var hearing: Bool { let w = wanted; return w.on && w.hears }
    var broken: Bool { lock.withLock { want.on && starting == 0 && !_engine.isRunning } }
    var micLevel: Float { lock.withLock { _mic } }
    var outLevel: Float { lock.withLock { _out } }
    var onHeard: ((AVAudioPCMBuffer) -> Void)? { get { lock.withLock { _onHeard } } set { lock.withLock { _onHeard = newValue } } }

    func start(listening: Bool = true, beside: Bool = false, plain: Bool = false) {
        let new = Want(on: true, hears: listening, beside: beside, plain: plain)
        let mine = lock.withLock { () -> Int in (want, turn, starting) = (new, turn + 1, starting + 1); return turn }
        work.async { [self] in
            defer { lock.withLock { starting -= 1 } }
            guard lock.withLock({ turn == mine }) else { return }
            do { try begin(new) } catch {
                halt()
                voice.hush()
                voice.hold(false)
                let last = lock.withLock { () -> Bool in if turn == mine { want = Want() }; return turn == mine }
                if last { onFail?(error) }
            }
        }
    }

    private func begin(_ new: Want) throws {
        let left = halt()
        let session = AVAudioSession.sharedInstance()
        if new.hears { try session.setCategory(.playAndRecord, mode: new.plain ? .default : .voiceChat, options: new.beside ? [.defaultToSpeaker, .mixWithOthers, .allowBluetoothA2DP] : [.defaultToSpeaker, .allowBluetoothHFP]) } else { try session.setCategory(.playback, mode: .spokenAudio, options: .duckOthers) }
        if new.hears { try? session.setAllowHapticsAndSystemSoundsDuringRecording(true) }
        try session.setActive(true)
        let engine = AVAudioEngine(), speaker = voice.node()
        self.engine = engine
        engine.attach(speaker)
        engine.connect(speaker, to: engine.mainMixerNode, format: Playback.format)
        (on, hears) = (true, new.hears)
        if new.hears { try hear(engine, plain: new.plain) }
        engine.mainMixerNode.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, _ in self?.measure(buffer, mic: false) }
        engine.prepare()
        try engine.start()
        if left { voice.hold(false) }
    }

    private func hear(_ engine: AVAudioEngine, plain: Bool) throws {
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

    func stopHearing() { start(listening: false) }

    enum Failure: Error { case noMicrophone }

    func stop() {
        lock.withLock { (want, turn) = (Want(), turn + 1) }
        voice.hush()
        work.async { [self] in
            halt()
            voice.hush()
            voice.hold(false)
        }
    }

    func film() {
        lock.withLock { (want, turn) = (Want(), turn + 1) }
        voice.hush()
        work.async { [self] in
            halt(forFilm: true)
            voice.hush()
            voice.hold(false)
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            try? AVAudioSession.sharedInstance().setActive(true)
        }
    }

    @discardableResult private func halt(forFilm: Bool = false) -> Bool {
        guard on else { return false }
        let engine = engine
        voice.hold(true)
        if engine.isRunning { voice.settle() }
        on = false
        if hears { engine.inputNode.removeTap(onBus: 0) }
        engine.mainMixerNode.removeTap(onBus: 0)
        engine.stop()
        lock.withLock { (_mic, _out, held) = (0, 0, Data()) }
        if !forFilm { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
        return true
    }

    func play(_ sound: Data) { if wanted.on { voice.add(sound) } }

    var speaksFor: TimeInterval { wanted.on ? voice.speaksFor : 0 }

    func hush() { voice.hush() }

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
