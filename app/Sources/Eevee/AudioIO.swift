import AVFoundation
import CoreAudio
import IOKit
import QuartzCore

final class AudioIO: @unchecked Sendable {
    static let micFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)!

    var onMic: ((AVAudioPCMBuffer) -> Void)?
    var onDeviceChange: (() -> Void)?

    private let work = DispatchQueue(label: "eevee.sound", qos: .userInteractive)
    private let plain = PlainMic()
    private var engine: AVAudioEngine?
    private let voice = Playback(cushion: 0.12)
    private var observer: NSObjectProtocol?
    private var script: DispatchSourceTimer?

    private let lock = NSLock()
    private var _micLevel: Float = 0
    private var _outLevel: Float = 0
    private var clean = false
    private var calling = false
    private var turn = 0
    private var soundedAt = -1.0
    private var _mayHear = true
    private var heardAt = CACurrentMediaTime()
    private var _came = false
    private var failedAt = -10.0

    var deafFor: TimeInterval { lock.withLock { Self.recording != nil || !_mayHear ? 0 : CACurrentMediaTime() - heardAt } }

    var hasCome: Bool { lock.withLock { _came } }

    var mayHear: Bool { get { lock.withLock { _mayHear } } set { lock.withLock { _mayHear = newValue } } }
    var micLevel: Float { lock.withLock { _micLevel } }
    var outLevel: Float { lock.withLock { _outLevel } }

    private static let demo = ProcessInfo.processInfo.environment["EEVEE_DEMO"] == "1"
    private static let recording = demo ? ProcessInfo.processInfo.environment["EEVEE_MIC_FILE"] : nil

    init() {
        plain.onSound = { [weak self] in self?.came($0, clean: false) }
        plain.onChange = { [weak self] in self?.onDeviceChange?() }
    }

    func wait(afresh: Bool = false) async throws {
        try await done {
            if afresh { self.plain.stop() }
            self.lock.withLock { (self.heardAt, self._came) = (CACurrentMediaTime(), false) }
            if let recording = Self.recording { if self.script == nil { try self.play(recording: recording) } } else { try self.plain.start() }
            self.endCall()
        }
    }

    func converse(afresh: Bool = false) async throws {
        try await done {
            if afresh { self.endCall() }
            self.lock.withLock { (self.heardAt, self._came) = (CACurrentMediaTime(), false) }
            try self.call()
        }
    }

    var speaksFor: TimeInterval {
        get async { await withCheckedContinuation { c in work.async { c.resume(returning: self.engine?.isRunning == true ? self.voice.speaksFor : 0) } } }
    }

    func stop() {
        lock.withLock { turn += 1 }
        work.async {
            self.script?.cancel()
            self.script = nil
            self.plain.stop()
            self.endCall()
        }
    }

    private func done(_ what: @escaping @Sendable () throws -> Void) async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in work.async { c.resume(with: Result(catching: what)) } }
    }

    private func call() throws {
        if engine?.isRunning == true { return }
        endCall()
        let hears = mayHear && Self.recording == nil
        if hears {
            do { try begin(hears: true); return } catch {
                Brain.note("the clean microphone didn't start, so the plain one is used: \((error as NSError).domain) \((error as NSError).code)")
                try? plain.start()
            }
        }
        do { try begin(hears: false) } catch {
            failedAt = CACurrentMediaTime()
            voice.hush()
            throw error
        }
    }

    private func begin(hears: Bool) throws {
        let engine = AVAudioEngine(), speaker = voice.node()
        _ = engine.mainMixerNode
        lock.withLock { calling = hears }
        if hears {
            let mic = engine.inputNode
            do {
                try mic.setVoiceProcessingEnabled(true)
                mic.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
                try tap(mic)
            } catch {
                lock.withLock { (calling, clean) = (false, false) }
                throw error
            }
        }
        engine.attach(speaker)
        engine.connect(speaker, to: engine.mainMixerNode, format: Playback.format)
        if Self.demo { engine.mainMixerNode.outputVolume = 0 }
        engine.mainMixerNode.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, _ in self?.measure(buffer, mic: false) }
        engine.prepare()
        do { try engine.start() } catch {
            lock.withLock { (calling, clean) = (false, false) }
            throw error
        }
        self.engine = engine
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in self?.onDeviceChange?() }
    }

    private func endCall() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        lock.withLock { (calling, clean) = (false, false) }
        guard let engine else { return }
        voice.hush()
        if engine.isRunning { voice.settle() }
        engine.stop()
        voice.hush()
        engine.mainMixerNode.removeTap(onBus: 0)
        self.engine = nil
        lock.withLock { _outLevel = 0 }
    }

    private func tap(_ mic: AVAudioInputNode) throws {
        guard mic.outputFormat(forBus: 0).sampleRate > 0 else { throw PlainMic.Missing() }
        var converter: AVAudioConverter?
        mic.installTap(onBus: 0, bufferSize: 960, format: nil) { [weak self] buffer, _ in
            guard let self, buffer.frameLength > 0, let source = buffer.floatChannelData,
                  let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: buffer.format.sampleRate, channels: 1, interleaved: false),
                  let one = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: buffer.frameLength) else { return }
            one.frameLength = buffer.frameLength
            one.floatChannelData![0].update(from: source[0], count: Int(buffer.frameLength))
            if converter?.inputFormat != mono { converter = AVAudioConverter(from: mono, to: Self.micFormat) }
            if let out = converter?.convertAll(one) { self.came(out, clean: true) }
        }
    }

    private func came(_ buffer: AVAudioPCMBuffer, clean fresh: Bool) {
        if !fresh, sounding { Self.silence(buffer) }
        let (heard, first) = lock.withLock { () -> (Bool, Bool) in
            (heardAt, _came) = (CACurrentMediaTime(), true)
            guard fresh else { return (!clean, false) }
            guard calling else { return (false, false) }
            defer { clean = true }
            return (true, !clean)
        }
        if first { work.async { if self.engine != nil { self.plain.stop() } } }
        guard heard else { return }
        measure(buffer, mic: true)
        onMic?(buffer)
    }

    private var sounding: Bool {
        let now = CACurrentMediaTime(), sounds = voice.speaksFor > 0
        return lock.withLock {
            if sounds { soundedAt = now }
            return now - soundedAt < 0.35
        }
    }

    static func silence(_ buffer: AVAudioPCMBuffer) {
        for part in UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList) { if let data = part.mData { memset(data, 0, Int(part.mDataByteSize)) } }
    }

    private func play(recording path: String) throws {
        let file = try AVAudioFile(forReading: URL(filePath: path), commonFormat: .pcmFormatFloat32, interleaved: false)
        let converter = AVAudioConverter(from: file.processingFormat, to: Self.micFormat)!
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .userInteractive))
        let frames = AVAudioFrameCount(file.processingFormat.sampleRate / 50)
        timer.schedule(deadline: .now(), repeating: .milliseconds(20), leeway: .milliseconds(1))
        timer.setEventHandler { [weak self] in
            guard let self, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames) else { return }
            if file.framePosition < file.length { try? file.read(into: buffer, frameCount: frames) }
            if buffer.frameLength == 0 { buffer.frameLength = frames }
            self.measure(buffer, mic: true)
            if let out = converter.convertAll(buffer) { self.onMic?(out) }
        }
        timer.resume()
        script = timer
    }

    func speak(_ pcm: Data) {
        let turn = lock.withLock { self.turn }
        work.async {
            guard turn == self.lock.withLock({ self.turn }) else { return }
            if self.engine?.isRunning != true {
                guard CACurrentMediaTime() - self.failedAt > 1 else { return }
                try? self.call()
            }
            if self.engine?.isRunning == true { self.voice.add(pcm) }
        }
    }

    func hush() {
        lock.withLock { turn += 1 }
        voice.hush()
        work.async { self.voice.hush() }
    }

    private func measure(_ buffer: AVAudioPCMBuffer, mic: Bool) {
        guard buffer.frameLength > 0 else { return }
        var sum: Float = 0
        if let data = buffer.floatChannelData?[0] { for i in 0..<Int(buffer.frameLength) { sum += data[i] * data[i] } }
        else if let data = buffer.int16ChannelData?[0] { for i in 0..<Int(buffer.frameLength) { let v = Float(data[i]) / 32768; sum += v * v } }
        let level = Self.loudness(rms: (sum / Float(buffer.frameLength)).squareRoot())
        lock.withLock {
            let old = mic ? _micLevel : _outLevel
            let next = old + (level - old) * (level > old ? 0.75 : 0.42)
            if mic { _micLevel = next } else { _outLevel = next }
        }
    }

    static func loudness(rms: Float) -> Float {
        guard rms > 0 else { return 0 }
        return min(1, max(0, (20 * log10(rms) + 48) / 40))
    }
}

private final class PlainMic: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    struct Missing: LocalizedError { var errorDescription: String? { "No microphone was found." } }

    var onSound: ((AVAudioPCMBuffer) -> Void)?
    var onChange: (() -> Void)?
    private var session: AVCaptureSession?
    private let queue = DispatchQueue(label: "eevee.microphone", qos: .userInteractive)
    private var watching: [NSObjectProtocol] = []
    private var chosen: AudioObjectPropertyListenerBlock?

    func start() throws {
        let want = Self.device
        if let session, session.isRunning, (session.inputs.first as? AVCaptureDeviceInput)?.device == want { return }
        stop()
        guard let want else { throw Missing() }
        let session = AVCaptureSession(), input = try AVCaptureDeviceInput(device: want), out = AVCaptureAudioDataOutput()
        out.audioSettings = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
                             AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false]
        out.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddInput(input), session.canAddOutput(out) else { throw Missing() }
        session.addInput(input)
        session.addOutput(out)
        session.startRunning()
        guard session.isRunning else { throw Missing() }
        self.session = session
        let center = NotificationCenter.default
        watching = [center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: .main) { [weak self] _ in self?.onChange?() },
                    center.addObserver(forName: AVCaptureDevice.wasDisconnectedNotification, object: want, queue: .main) { [weak self] _ in self?.onChange?() }]
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.onChange?() }
        var at = Quiet.address(kAudioHardwarePropertyDefaultInputDevice)
        if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &at, .main, block) == noErr { chosen = block }
    }

    func stop() {
        watching.forEach(NotificationCenter.default.removeObserver)
        watching = []
        if let chosen {
            var at = Quiet.address(kAudioHardwarePropertyDefaultInputDevice)
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &at, .main, chosen)
        }
        chosen = nil
        session?.stopRunning()
        session = nil
    }

    private static var device: AVCaptureDevice? {
        let usual = AVCaptureDevice.default(for: .audio)
        guard let usual, [kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE].contains(UInt32(bitPattern: usual.transportType)), !lidClosed else { return usual }
        return AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone], mediaType: .audio, position: .unspecified).devices
            .first { UInt32(bitPattern: $0.transportType) == kAudioDeviceTransportTypeBuiltIn } ?? usual
    }

    private static var lidClosed: Bool {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return false }
        defer { IOObjectRelease(root) }
        return IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool == true
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let block = CMSampleBufferGetDataBuffer(sample) else { return }
        let size = CMBlockBufferGetDataLength(block)
        guard size > 1, let buffer = AVAudioPCMBuffer(pcmFormat: AudioIO.micFormat, frameCapacity: AVAudioFrameCount(size / 2)), let into = buffer.int16ChannelData?[0],
              CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: size / 2 * 2, destination: into) == kCMBlockBufferNoErr else { return }
        buffer.frameLength = AVAudioFrameCount(size / 2)
        onSound?(buffer)
    }
}

struct Ears {
    private var tries = 0, again = Date.distantPast

    mutating func restarts(deaf: TimeInterval, heard: Bool, at now: Date = .now) -> Bool {
        if heard { tries = 0 }
        guard deaf > 4, tries < 4, now > again else { return false }
        (tries, again) = (tries + 1, now.addingTimeInterval(8))
        return true
    }

    mutating func changed(at now: Date = .now) { if now > again { tries = 0 } }
}
