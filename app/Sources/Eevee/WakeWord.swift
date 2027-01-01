import AVFoundation
import Speech

@available(iOS 26, *)
final class WakeWord: @unchecked Sendable {
    enum Call: Int, Comparable {
        case no, maybe, yes
        static func < (a: Call, b: Call) -> Bool { a.rawValue < b.rawValue }
    }

    static let names: Set<String> = ["eevee", "evie", "evee", "evy", "evvie", "yvie"]
    private static let near: Set<String> = ["ivy", "evi", "eve", "ev", "eva", "evey", "eevi", "tv", "ee", "heavy", "evil", "v"]
    private static let openers: Set<String> = ["hey", "hi", "ok", "okay", "hello", "and", "so", "yeah", "no", "yes", "um", "uh", "oh"]
    private static let orders: Set<String> = ["play", "pause", "close", "open", "quit", "show", "send", "call", "search", "find", "turn", "switch", "remind", "remember", "write", "message", "reply", "unlock", "lock", "set", "add", "start", "resume", "skip"]
    private static let fused: Set<String> = ["heavy", "haley", "hailey", "hayley", "amy", "av", "ev", "iv", "ivy", "eve", "ive", "highway"]
    private static let clipped: Set<String> = ["ev", "av", "iv", "pv", "ive"]
    private static let commands = Set("""
        play pause stop close open quit check show tell send call search find what whats who when where
        how why can could would will please do did does is are turn set switch switched change read
        write message reply unsend remind remember start resume next skip circle point draw look take give get put
        add make unlock lock let
        """.split { $0.isWhitespace }.map(String.init))
    private static let greetings: Set<String> = ["hey", "hi", "ok", "okay", "hello"]

    static let expected = ["Evie", "Hey Evie", "Evie, play some music", "Evie, open", "Evie, close the tab", "Evie, what's", "Evie, can you", "Evie, check my", "Evie, show me", "Hey Evie, play"]

    static func hears(_ text: String) -> Call {
        let words = text.lowercased().split { !$0.isLetter }.map(String.init)
        var doubtful = false
        for i in words.indices {
            let two = i + 1 < words.count ? words[i] + words[i + 1] : "", long = names.contains(words[i]) ? 1 : ["eevee", "evee", "ev"].contains(two) && ["ee", "e"].contains(words[i]) ? 2 : 0
            guard long > 0 else { continue }
            let before = words[..<i], after = words[(i + long)...]
            if before.count <= 2 && (after.isEmpty || before.allSatisfy(openers.contains)) || after.first.map(commands.contains) ?? before.first.map(commands.contains) ?? true { return .yes }
            doubtful = true
        }
        if doubtful || words.count > 1 && words[0] == "hey" && orders.contains(words[1]) { return .maybe }
        for (first, second) in zip(words, words.dropFirst()) {
            if greetings.contains(first) && near.contains(second) { return .maybe }
        }
        var rest = words[...]
        while let first = rest.first, greetings.contains(first) { rest = rest.dropFirst() }
        for taken in 1...2 where rest.count > taken && clipped.contains(rest.prefix(taken).joined()) && commands.contains(rest[rest.startIndex + taken]) { return .maybe }
        return .no
    }

    static func fused(_ text: String) -> Bool {
        let words = text.lowercased().split { !$0.isLetter }.map(String.init)
        return words.count == 1 && fused.contains(words[0]) || words.count == 2 && ["av", "ev", "iv", "ive"].contains(words.joined())
    }

    static func hints(_ text: String) -> Bool {
        let words = text.lowercased().split { !$0.isLetter }.map(String.init)
        guard (1...2).contains(words.count) else { return false }
        if fused(text) { return true }
        if words.count == 1 { return words[0] == "hey" || names.contains(words[0]) || near.contains(words[0]) }
        return hears(text) != .no || greetings.contains(words[0]) && (words[1].hasPrefix("e") || words[1].hasPrefix("iv"))
    }

    static func judge(_ guesses: [String]) -> Call {
        let first = guesses.first.map(hears) ?? .no
        return first == .yes ? .yes : guesses.contains { hears($0) != .no } ? .maybe : .no
    }

    private let onWake: @Sendable (Call) -> Void
    private let onFail: @Sendable () -> Void
    private let onHint: @Sendable (Bool) -> Void
    private var analyzer: SpeechAnalyzer?
    private var feed: AsyncStream<AnalyzerInput>.Continuation?
    private var converter: AVAudioConverter?
    private var format: AVAudioFormat?
    private var results: Task<Void, Never>?
    private let lock = NSLock()
    private var quiet = 0.0
    private var hush = Hush()
    private var held: [AVAudioPCMBuffer] = []
    private var batch = Batch()

    init(onWake: @escaping @Sendable (Call) -> Void, onHint: @escaping @Sendable (Bool) -> Void = { _ in }, onFail: @escaping @Sendable () -> Void) {
        (self.onWake, self.onHint, self.onFail) = (onWake, onHint, onFail)
    }

    func start() async throws {
        await stop()
        onHint(false)
        let locale = await DictationTranscriber.supportedLocale(equivalentTo: .current) ?? Locale(identifier: "en-US")
        let transcriber = DictationTranscriber(
            locale: locale.language.languageCode == .english ? locale : Locale(identifier: "en-US"),
            contentHints: [.shortForm], transcriptionOptions: [],
            reportingOptions: [.volatileResults, .alternativeTranscriptions], attributeOptions: [])
        if let install = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await install.downloadAndInstall()
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let context = AnalysisContext()
        context.contextualStrings[.general] = Self.expected
        try await analyzer.setContext(context)
        let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber])
        let (stream, feed) = AsyncStream.makeStream(of: AnalyzerInput.self, bufferingPolicy: .bufferingNewest(200))
        let onWake = onWake, onHint = onHint, onFail = onFail
        results = Task {
            var hinted = false, settled = ""
            var doubt: Task<Void, Never>?
            defer { doubt?.cancel() }
            do {
                for try await result in transcriber.results {
                    if Task.isCancelled { return }
                    let said = result.alternatives.map { String($0.characters) }
                    doubt?.cancel()
                    let alone = said.first.map(Self.fused) ?? false
                    let whole = settled.isEmpty ? .no : said.first.map { Self.hears(settled + " " + $0) } ?? .no
                    let call = max(Self.judge(said), whole == .no ? .no : .maybe, alone ? .maybe : .no)
                    if result.isFinal { settled = said.first ?? "" }
                    if call == .yes || call == .maybe && result.isFinal {
                        onWake(call)
                        return
                    }
                    let hint = !result.isFinal && (call == .maybe || Self.hints(said.first ?? ""))
                    if hint != hinted { hinted = hint; onHint(hint) }
                    if alone || call == .maybe {
                        doubt = Task {
                            try? await Task.sleep(for: .seconds(alone ? 0.4 : 0.7))
                            if !Task.isCancelled { onWake(.maybe) }
                        }
                    }
                }
            } catch {}
            if !Task.isCancelled { onFail() }
        }
        try await analyzer.start(inputSequence: stream)
        lock.withLock {
            self.analyzer = analyzer
            self.format = format
            self.feed = feed
        }
    }

    func stop() async {
        let old = lock.withLock { () -> SpeechAnalyzer? in
            feed?.finish()
            feed = nil
            converter = nil
            held = []
            batch = Batch()
            quiet = 0
            defer { analyzer = nil }
            return analyzer
        }
        results?.cancel()
        results = nil
        await old?.cancelAndFinishNow()
    }

    func hear(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        defer { lock.unlock() }
        guard let feed else { return }
        let lasts = Double(buffer.frameLength) / buffer.format.sampleRate
        if hush.heard(Self.peak(buffer), for: lasts) { quiet = 0 } else { quiet += lasts }
        guard quiet < 1.5 else {
            if let rest = batch.rest() { feed.yield(AnalyzerInput(buffer: rest)) }
            held.append(buffer)
            if Double(held.count) * lasts > 0.45 { held.removeFirst() }
            return
        }
        for old in held { pass(old, to: feed) }
        held.removeAll(keepingCapacity: true)
        pass(buffer, to: feed)
    }

    struct Hush {
        private(set) var level = 200.0
        private var lasted = 0.0
        mutating func heard(_ peak: Int, for secs: Double) -> Bool {
            let p = Double(peak)
            level += (p - level) * min(1, secs * (p < level ? 6 : 0.12))
            lasted = p > min(1400, max(260, level * 2)) ? lasted + secs : 0
            return lasted >= 0.03
        }
    }

    static func peak(_ buffer: AVAudioPCMBuffer) -> Int {
        guard let s = buffer.int16ChannelData?[0] else { return .max }
        var top = 0
        for i in 0..<Int(buffer.frameLength) { top = max(top, abs(Int(s[i]))) }
        return top
    }

    private func pass(_ buffer: AVAudioPCMBuffer, to feed: AsyncStream<AnalyzerInput>.Continuation) {
        guard let format else { return }
        if buffer.format != format, converter?.inputFormat != buffer.format { converter = AVAudioConverter(from: buffer.format, to: format) }
        guard let one = buffer.format == format ? buffer : converter?.convertAll(buffer) else { return }
        for full in batch.add(one) { feed.yield(AnalyzerInput(buffer: full)) }
    }

    struct Batch {
        static let secs = 0.08
        private var waits: [AVAudioPCMBuffer] = []

        mutating func add(_ one: AVAudioPCMBuffer) -> [AVAudioPCMBuffer] {
            var out: [AVAudioPCMBuffer] = []
            if let first = waits.first, first.format != one.format, let old = rest() { out.append(old) }
            waits.append(one)
            if Double(waits.reduce(0) { $0 + Int($1.frameLength) }) / one.format.sampleRate >= Self.secs, let full = rest() { out.append(full) }
            return out
        }

        mutating func rest() -> AVAudioPCMBuffer? {
            defer { waits.removeAll(keepingCapacity: true) }
            guard waits.count > 1, let format = waits.first?.format else { return waits.first }
            let size = Int(format.streamDescription.pointee.mBytesPerFrame), total = waits.reduce(0) { $0 + Int($1.frameLength) }
            guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(total)) else { return nil }
            out.frameLength = AVAudioFrameCount(total)
            let to = UnsafeMutableAudioBufferListPointer(out.mutableAudioBufferList)
            var at = 0
            for one in waits {
                let from = UnsafeMutableAudioBufferListPointer(one.mutableAudioBufferList), bytes = Int(one.frameLength) * size
                for c in 0..<min(to.count, from.count) { if let a = to[c].mData, let b = from[c].mData { memcpy(a + at, b, bytes) } }
                at += bytes
            }
            return out
        }
    }
}

extension AVAudioConverter {
    func convertAll(_ input: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        let ratio = outputFormat.sampleRate / inputFormat.sampleRate
        let capacity = AVAudioFrameCount(Double(input.frameLength) * ratio) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else { return nil }
        var given = false
        var error: NSError?
        convert(to: out, error: &error) { _, status in
            if given { status.pointee = .noDataNow; return nil }
            given = true
            status.pointee = .haveData
            return input
        }
        return error == nil && out.frameLength > 0 ? out : nil
    }
}
