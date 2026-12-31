import AVFoundation
import Speech
import SwiftUI

struct Written: Equatable {
    private(set) var settled = ""
    private(set) var loose = ""

    mutating func hear(_ words: String, final: Bool) {
        let words = words.trimmingCharacters(in: .whitespacesAndNewlines)
        if final { (settled, loose) = (Self.join(settled, words), "") } else { loose = words }
    }

    var text: String { Self.join(settled, loose) }

    static func join(_ a: String, _ b: String) -> String {
        guard !a.isEmpty, !b.isEmpty else { return a + b }
        return a.last!.isWhitespace || ",.!?;:".contains(b.first!) ? a + b : a + " " + b
    }
}

@available(iOS 26, *)
final class Dictation: @unchecked Sendable {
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

    init(onWords: @escaping @Sendable (String) -> Void, onFail: @escaping @Sendable () -> Void) { (self.onWords, self.onFail) = (onWords, onFail) }

    func start() async throws {
        let locale = await DictationTranscriber.supportedLocale(equivalentTo: .current) ?? Locale(identifier: "en-US")
        let transcriber = DictationTranscriber(locale: locale, contentHints: [], transcriptionOptions: [.punctuation], reportingOptions: [.volatileResults], attributeOptions: [])
        if let install = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) { try await install.downloadAndInstall() }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber])
        let (stream, feed) = AsyncStream.makeStream(of: AnalyzerInput.self)
        let listening = Task { [weak self] in
            do {
                for try await result in transcriber.results {
                    guard let self, !Task.isCancelled else { return }
                    let text = self.lock.withLock { () -> String in self.written.hear(String(result.text.characters), final: result.isFinal); return self.written.text }
                    self.onWords(text)
                }
            } catch { if let self, !Task.isCancelled, !self.lock.withLock({ self.over }) { self.onFail() } }
        }
        try await analyzer.start(inputSequence: stream)
        let late = lock.withLock { () -> Bool in
            if over { return true }
            (self.analyzer, self.format, self.feed, results) = (analyzer, format, feed, listening)
            for old in early { pass(old) }
            early = []
            return false
        }
        if late { listening.cancel(); feed.finish(); await analyzer.cancelAndFinishNow() }
    }

    func hear(_ buffer: AVAudioPCMBuffer) {
        lock.withLock {
            guard !over else { return }
            if feed == nil { early.append(buffer); if early.count > 2000 { early.removeFirst() } } else { pass(buffer) }
        }
    }

    func finish() async -> String {
        let (analyzer, results) = close()
        if let analyzer {
            let patience = Task { try? await Task.sleep(for: .seconds(2.5)); if !Task.isCancelled { results?.cancel(); await analyzer.cancelAndFinishNow() } }
            try? await analyzer.finalizeAndFinishThroughEndOfInput()
            await results?.value
            patience.cancel()
        }
        return lock.withLock { written.text }
    }

    func cancel() async {
        let (analyzer, results) = close()
        results?.cancel()
        await analyzer?.cancelAndFinishNow()
    }

    private func close() -> (SpeechAnalyzer?, Task<Void, Never>?) {
        lock.withLock {
            over = true
            feed?.finish()
            (feed, early) = (nil, [])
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

struct Level: View {
    let level: () -> Float
    @State private var ease = Ease()

    @MainActor final class Ease {
        private var now: CGFloat = 0
        func to(_ next: Float) -> CGFloat {
            let next = CGFloat(min(1, max(0, next))).squareRoot()
            now += (next - now) * (next > now ? 0.45 : 0.16)
            return now
        }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { at in
            Canvas { context, size in
                let loud = ease.to(level()), t = at.date.timeIntervalSinceReferenceDate, wide: CGFloat = 6, gap: CGFloat = 6
                for (i, share) in [0.45, 0.8, 1, 0.8, 0.45].enumerated() {
                    let sway = 0.8 + 0.2 * sin(t * 9 + Double(i) * 1.7), tall = max(wide, size.height * loud * share * sway)
                    let x = size.width / 2 + (CGFloat(i) - 2) * (wide + gap) - wide / 2
                    context.fill(Capsule().path(in: CGRect(x: x, y: (size.height - tall) / 2, width: wide, height: tall)), with: .color(.marker.opacity(0.4 + 0.6 * min(1, loud * 2))))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

struct Halo: View {
    let level: () -> Float
    @State private var ease = Level.Ease()
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: still)) { _ in
            Circle().fill(Color.marker.opacity(0.28)).scaleEffect(still ? 1 : 1 + 0.22 * ease.to(level()))
        }
        .accessibilityHidden(true)
    }
}

struct Waves: View {
    let level: () -> Float
    @State private var trace = Trace()

    @MainActor final class Trace {
        private(set) var levels: [CGFloat] = []
        private var last = Date.distantPast
        func add(_ level: Float, at now: Date, most: Int) {
            guard now.timeIntervalSince(last) >= 0.055 else { return }
            last = now
            levels.append(CGFloat(min(1, max(0, level))))
            if levels.count > most { levels.removeFirst(levels.count - most) }
        }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { now in
            Canvas { context, size in
                let step: CGFloat = 5, most = Int(size.width / step)
                trace.add(level(), at: now.date, most: most)
                for i in 0..<most {
                    let from = i - (most - trace.levels.count), tall = from >= 0 ? max(3, trace.levels[from].squareRoot() * size.height) : 3
                    context.fill(Capsule().path(in: CGRect(x: CGFloat(i) * step + 1, y: (size.height - tall) / 2, width: 3, height: tall)), with: .color(from >= 0 && tall > 3 ? .marker : .marker.opacity(0.3)))
                }
            }
        }
        .accessibilityHidden(true)
    }
}
