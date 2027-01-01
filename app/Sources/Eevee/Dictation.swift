import AVFoundation
import Speech

struct Written: Equatable {
    private(set) var settled = ""
    private(set) var loose = ""

    mutating func hear(_ words: String, final: Bool) {
        let words = words.trimmingCharacters(in: .whitespacesAndNewlines)
        if final { (settled, loose) = (Self.join(settled, words.isEmpty ? loose : words), "") } else if !words.isEmpty { loose = words }
    }

    var text: String { Self.join(settled, loose) }

    static func join(_ a: String, _ b: String) -> String {
        guard !a.isEmpty, !b.isEmpty else { return a + b }
        return a.last!.isWhitespace || ",.!?;:".contains(b.first!) ? a + b : a + " " + b
    }
}

@available(iOS 26, *)
final class Dictation: @unchecked Sendable {
    static let fetching = "Getting your Mac ready to hear you. This happens once."
    private let onWords: @Sendable (String) -> Void
    private let onFail: @Sendable () -> Void
    private let lock = NSLock()
    private var analyzer: SpeechAnalyzer?
    private var feed: AsyncStream<AnalyzerInput>.Continuation?
    private var format: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var results: Task<Void, Never>?
    private var early: [AVAudioPCMBuffer] = []
    private var written = Written()
    private var over = false

    init(onWords: @escaping @Sendable (String) -> Void = { _ in }, onFail: @escaping @Sendable () -> Void) { (self.onWords, self.onFail) = (onWords, onFail) }

    static func prepare(_ language: String) async {
        let one = Dictation(onFail: {})
        try? await one.start(in: language)
        await one.cancel()
    }

    func start(in language: String, expecting: [String] = []) async throws {
        let wanted = Locale(identifier: language)
        if SpeechTranscriber.isAvailable, let locale = await SpeechTranscriber.supportedLocale(equivalentTo: wanted) {
            let ear = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [])
            try await begin(ear, expecting) { [weak self] in for try await r in ear.results { if self?.came(r.text, r.isFinal) != true { return } } }
        } else {
            let locale = await DictationTranscriber.supportedLocale(equivalentTo: wanted) ?? Locale(identifier: "en-US")
            let ear = DictationTranscriber(locale: locale, contentHints: [], transcriptionOptions: [.punctuation], reportingOptions: [.volatileResults], attributeOptions: [])
            try await begin(ear, expecting) { [weak self] in for try await r in ear.results { if self?.came(r.text, r.isFinal) != true { return } } }
        }
    }

    private func came(_ words: AttributedString, _ final: Bool) -> Bool {
        guard !Task.isCancelled else { return false }
        let said = String(words.characters), text = said.contains(where: { $0.isLetter || $0.isNumber }) ? said : ""
        onWords(lock.withLock { written.hear(text, final: final); return written.text })
        return true
    }

    private func begin(_ ear: any SpeechModule, _ expecting: [String], _ listen: @escaping @Sendable () async throws -> Void) async throws {
        if let install = try await AssetInventory.assetInstallationRequest(supporting: [ear]) { try await install.downloadAndInstall() }
        let analyzer = SpeechAnalyzer(modules: [ear])
        if !expecting.isEmpty {
            let context = AnalysisContext()
            context.contextualStrings[.general] = Array(expecting.prefix(100))
            try await analyzer.setContext(context)
        }
        let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [ear])
        let (stream, feed) = AsyncStream.makeStream(of: AnalyzerInput.self)
        let listening = Task { [weak self] in
            do { try await listen() } catch { if let self, !Task.isCancelled, !self.lock.withLock({ self.over }) { self.onFail() } }
        }
        try await analyzer.start(inputSequence: stream)
        let late = lock.withLock { () -> Bool in
            (self.analyzer, self.format, self.feed, results) = (analyzer, format, feed, listening)
            for old in early { pass(old) }
            early = []
            if over { feed.finish(); self.feed = nil }
            return over
        }
        if late, cancelled { listening.cancel(); await analyzer.cancelAndFinishNow() }
    }

    private var cancelled: Bool { lock.withLock { dropped } }
    private var dropped = false

    func hear(_ buffer: AVAudioPCMBuffer) {
        lock.withLock {
            guard !over else { return }
            if feed == nil { early.append(buffer); if early.count > 6000 { early.removeFirst() } } else { pass(buffer) }
        }
    }

    func finish(within patience: Double = 4) async -> String {
        let (analyzer, results) = close(dropping: false)
        if let analyzer {
            let limit = Task { try? await Task.sleep(for: .seconds(patience)); if !Task.isCancelled { results?.cancel(); await analyzer.cancelAndFinishNow() } }
            try? await analyzer.finalizeAndFinishThroughEndOfInput()
            await results?.value
            limit.cancel()
        }
        return lock.withLock { written.text }
    }

    func cancel() async {
        let (analyzer, results) = close(dropping: true)
        results?.cancel()
        await analyzer?.cancelAndFinishNow()
    }

    private func close(dropping: Bool) -> (SpeechAnalyzer?, Task<Void, Never>?) {
        lock.withLock {
            (over, dropped) = (true, dropped || dropping)
            feed?.finish()
            feed = nil
            if dropping { early = [] }
            defer { analyzer = nil }
            return (analyzer, results)
        }
    }

    private func pass(_ buffer: AVAudioPCMBuffer) {
        guard let format, let feed else { return }
        if buffer.format == format { feed.yield(AnalyzerInput(buffer: buffer)); return }
        if converter?.inputFormat != buffer.format { converter = AVAudioConverter(from: buffer.format, to: format) }
        if let out = converter?.convertAll(buffer) { feed.yield(AnalyzerInput(buffer: out)) }
    }
}

extension AVAudioPCMBuffer {
    static func speech(_ sound: Data) -> AVAudioPCMBuffer? {
        let count = sound.count / 2
        guard count > 0, let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)), let to = buffer.int16ChannelData?[0] else { return nil }
        buffer.frameLength = AVAudioFrameCount(count)
        sound.withUnsafeBytes { from in UnsafeMutableRawPointer(to).copyMemory(from: from.baseAddress!, byteCount: count * 2) }
        return buffer
    }
}

enum Tidy {
    static func light(_ said: String, words: [(heard: String, meant: String)] = [], isWord: (String) -> Bool = { _ in true }) -> String {
        var text = said
        text = text.replacingOccurrences(of: #"(?i)(?<![\w'’-])(?:um+|uh+|uhm+|erm+|hmm+|mm+|ah)(?![\w'’-])[,.…]*[ \t]*"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?i)(?<![\w'’-])([\w'’]{1,3})(?:[ ,]+\1){2,}(?![\w'’-])"#, with: "$1", options: .regularExpression)
        for word in words where !word.heard.isEmpty && !word.meant.isEmpty {
            let whole = #"(?i)(?<![\w'’-])"# + NSRegularExpression.escapedPattern(for: word.heard) + #"(?![\w'’-])"#
            text = text.replacingOccurrences(of: whole, with: NSRegularExpression.escapedTemplate(for: word.meant), options: .regularExpression)
        }
        text = named(text, words.map(\.meant), isWord)
        text.replace(#/[ \t]{2,}/#, with: " ")
        text.replace(#/[ \t]+([,.!?;:])/#) { String($0.output.1) }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while let first = text.first, ",;:".contains(first) { text = String(text.dropFirst()).trimmingCharacters(in: .whitespaces) }
        guard let first = text.first, first.isLowercase, said.trimmingCharacters(in: .whitespaces).first?.isUppercase == true else { return text }
        return first.uppercased() + text.dropFirst()
    }

    private static func named(_ text: String, _ names: [String], _ isWord: (String) -> Bool) -> String {
        let names = names.filter { $0.count >= 5 && !$0.contains(" ") }
        guard !names.isEmpty else { return text }
        return text.replacing(#/[\p{L}'’]{5,}/#) { found in
            let heard = String(found.output)
            if names.contains(where: { $0.compare(heard, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }) || isWord(heard) { return heard }
            let close = names.map { ($0, apart(heard.lowercased(), $0.lowercased())) }.min { $0.1 < $1.1 }
            guard let close, close.1 * 4 <= close.0.count, close.0.first?.lowercased() == heard.first?.lowercased() else { return heard }
            return close.0
        }
    }

    static func apart(_ a: String, _ b: String) -> Int {
        let b = Array(b)
        var row = Array(0...b.count)
        for (i, x) in a.enumerated() {
            var before = row[0]
            row[0] = i + 1
            for (j, y) in b.enumerated() { (before, row[j + 1]) = (row[j + 1], min(row[j + 1] + 1, row[j] + 1, before + (x == y ? 0 : 1))) }
        }
        return row[b.count]
    }

    static func fitted(_ text: String, after before: Character?, oneLine: Bool) -> String {
        let text = oneLine ? text.split(whereSeparator: \.isNewline).joined(separator: " ") : text
        guard let before, !before.isWhitespace, !"([{“‘\"'/@#-—".contains(before), let first = text.first, !",.!?;:)".contains(first) else { return text }
        return " " + text
    }
}
