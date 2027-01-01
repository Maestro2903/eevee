import AVFoundation

struct Silence {
    private var floor = 100.0, top = 100.0, lasted = 0.0

    mutating func hears(_ sound: Data, for secs: Double) -> Bool {
        let loud = sound.withUnsafeBytes { raw -> Double in
            let all = raw.bindMemory(to: Int16.self)
            return (all.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(max(1, all.count))).squareRoot()
        }
        floor += (loud - floor) * min(1, secs * (loud < floor ? 8 : 0.15))
        top = loud > top ? loud : top + (floor - top) * min(1, secs * 0.12)
        lasted = loud > max(60, floor * 1.8, floor + 0.12 * (top - floor)) ? lasted + secs : 0
        return lasted >= 0.05
    }
}

@MainActor
final class OwnEars {
    var onPart: ((String) -> Void)?
    var onTurn: ((String) -> Void)?
    var onKept: (String) -> String = { $0 }
    var onLost: (() -> Void)?
    private let session: URLSession, request: URLRequest
    private var socket: URLSessionWebSocketTask?
    private let eleven: Bool, near: Bool, language: String
    private var ear: AnyObject?
    private var round = 0, words = "", still: Task<Void, Never>?, ending: Task<Void, Never>?
    private var silence = Silence(), talking = false, quiet = 0.0
    static var rest = 0.7, noisy = 6.0
    private var said = "", waiting: Task<Void, Never>?, reading: Task<Void, Never>?, alive: Task<Void, Never>?
    private var over = false, settling = false
    private var held = Data(), unsure = Data(), sent = 0, sentAt = ContinuousClock.now
    static var pause = 0.9
    static var tries = [0.1, 1, 2]
    private static let most = 320_000

    init(_ keys: OwnKeys, session: URLSession, at: String? = nil) {
        (eleven, near, language) = (keys.speech == "elevenlabs", keys.speech == "mac", keys.language)
        self.session = session
        var c = URLComponents(string: at ?? (eleven ? "wss://api.elevenlabs.io/v1/speech-to-text/realtime" : "wss://api.deepgram.com/v1/listen"))!
        c.queryItems = (eleven
            ? [("model_id", "scribe_v3_live"), ("audio_format", "pcm_16000"), ("language_code", String(keys.language.prefix(2))), ("commit_strategy", "vad"), ("vad_silence_threshold_secs", "0.5"), ("keyterms", "Eevee")]
            : [("model", "nova-3"), ("language", keys.language), ("encoding", "linear16"), ("sample_rate", "16000"), ("channels", "1"), ("interim_results", "true"), ("smart_format", "true"), ("endpointing", "300"), ("utterance_end_ms", "1000"), ("mip_opt_out", "true"), ("keyterm", "Eevee")]
        ).map { URLQueryItem(name: $0.0, value: $0.1) }
        var r = URLRequest(url: c.url!)
        if eleven { r.setValue(keys.speechKey, forHTTPHeaderField: "xi-api-key") } else { r.setValue("Token \(keys.speechKey)", forHTTPHeaderField: "Authorization") }
        request = r
    }

    @available(iOS 26, *) private func begin() {
        round += 1
        words = ""
        let mine = round
        let new = Dictation(onWords: { [weak self] said in Task { @MainActor in self?.came(said, in: mine) } }, onFail: { [weak self] in Task { @MainActor in self?.lose(mine) } })
        ear = new
        Task { [language] in do { try await new.start(in: language) } catch { lose(mine) } }
    }

    private func lose(_ mine: Int) {
        guard !over, mine == round else { return }
        over = true
        onLost?()
    }

    @available(iOS 26, *) private func came(_ said: String, in mine: Int) {
        guard !over, mine == round, !said.isEmpty, said != words else { return }
        words = said
        talking = true
        part(said)
        still?.cancel()
        still = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.noisy))
            if !Task.isCancelled { self?.finish() }
        }
    }

    @available(iOS 26, *) private func listen(_ sound: Data) {
        let lasts = Double(sound.count) / 32_000
        if silence.hears(sound, for: lasts) {
            (quiet, talking, settling) = (0, true, false)
            waiting?.cancel()
        } else { quiet += lasts }
        if let buffer = AVAudioPCMBuffer.speech(sound) { (ear as? Dictation)?.hear(buffer) }
        if talking, quiet >= Self.rest { finish() }
    }

    @available(iOS 26, *) private func finish() {
        guard !over, let old = ear as? Dictation else { return }
        still?.cancel()
        talking = false
        let before = ending
        begin()
        ending = Task { [weak self] in
            await before?.value
            let all = await old.finish(within: 2)
            guard let self, !self.over else { return }
            if !all.isEmpty { self.keep(all) }
            if !self.talking, !self.said.isEmpty { self.settle(self.said) }
        }
    }

    func open() {
        if near {
            if #available(iOS 26, *) { begin() } else { Task { lose(round) } }
            return
        }
        reading = Task { [weak self] in
            var left = Self.tries[...]
            while let self, !self.over {
                let socket = self.session.webSocketTask(with: self.request)
                socket.resume()
                (self.socket, self.sent) = (socket, 0)
                if !self.held.isEmpty { let sound = self.held; self.held = Data(); for at in stride(from: 0, to: sound.count, by: 6400) { self.send(sound.subdata(in: at..<min(at + 6400, sound.count))) } }
                do {
                    while true {
                        let message = try await socket.receive()
                        guard !self.over else { return }
                        left = Self.tries[...]
                        if case .string(let text) = message { self.came(text) }
                    }
                } catch {
                    guard !self.over else { return }
                    self.socket = nil
                    (self.held, self.unsure) = (self.unsure, Data())
                    let refused = (socket.response as? HTTPURLResponse).map { [400, 401, 402, 403].contains($0.statusCode) } ?? false
                    guard !refused, let wait = left.popFirst() else { self.over = true; self.onLost?(); return }
                    if !self.said.isEmpty, !self.settling { self.settle(self.said) }
                    try? await Task.sleep(for: .seconds(wait))
                }
            }
        }
        alive = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard let self, !Task.isCancelled else { return }
                if !self.eleven { self.socket?.send(.string(#"{"type":"KeepAlive"}"#)) { _ in } } else if .now - self.sentAt > .seconds(4) { self.send(Data(count: 3200)) }
            }
        }
    }

    private func send(_ sound: Data) {
        sentAt = .now
        unsure.append(sound)
        sent += sound.count
        if unsure.count > Self.most { unsure = Data(unsure.suffix(Self.most)) }
        if eleven { socket?.send(.string(#"{"message_type":"input_audio_chunk","audio_base_64":"\#(sound.base64EncodedString())","commit":false,"sample_rate":16000}"#)) { _ in } } else { socket?.send(.data(sound)) { _ in } }
    }

    func hear(_ sound: Data) {
        guard !over else { return }
        if near { if #available(iOS 26, *) { listen(sound) }; return }
        guard socket != nil else { held.append(sound); if held.count > Self.most { held = Data(held.suffix(Self.most)) }; return }
        send(sound)
    }

    func close() {
        over = true
        [waiting, reading, alive, still, ending].forEach { $0?.cancel() }
        if #available(iOS 26, *), let old = ear as? Dictation { Task { await old.cancel() } }
        ear = nil
        socket?.cancel(with: .normalClosure, reason: nil)
    }

    func came(_ text: String) {
        guard let e = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { return }
        if eleven {
            let words = (e["text"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            switch e["message_type"] as? String {
            case "partial_transcript": if !words.isEmpty { part(words) }
            case "committed_transcript":
                unsure = Data()
                if !words.isEmpty { keep(words); if !said.isEmpty { settle(words) } }
            default: break
            }
            return
        }
        if e["type"] as? String == "UtteranceEnd" { if !said.isEmpty, !settling { settle(said) }; return }
        guard e["type"] as? String == "Results", let words = (((e["channel"] as? [String: Any])?["alternatives"] as? [[String: Any]])?.first?["transcript"] as? String)?.trimmingCharacters(in: .whitespaces) else { return }
        let final = e["is_final"] as? Bool == true
        if final { understood(until: (e["start"] as? Double ?? 0) + (e["duration"] as? Double ?? 0)) }
        if !words.isEmpty { if final { keep(words) } else { part(words) } }
        if e["speech_final"] as? Bool == true, !said.isEmpty { settle(said) }
    }

    private func understood(until second: Double) { unsure = Data(unsure.dropFirst(min(unsure.count, max(0, Int(second * 16_000) * 2 - sent + unsure.count)))) }
    private func part(_ words: String) { waiting?.cancel(); settling = false; onPart?(said.isEmpty ? words : said + " " + words) }
    private func keep(_ heard: String) {
        waiting?.cancel()
        settling = false
        let words = onKept(heard)
        guard !words.isEmpty else { return }
        said += (said.isEmpty ? "" : " ") + words
        onPart?(said)
    }

    private func settle(_ words: String) {
        waiting?.cancel()
        settling = true
        let done = words.last.map { ".?!।".contains($0) } ?? false
        waiting = Task { [weak self] in
            try? await Task.sleep(for: .seconds(done ? Self.pause / 3 : Self.pause))
            guard !Task.isCancelled, let self, !self.over, !self.said.isEmpty else { return }
            let all = self.said
            (self.said, self.settling) = ("", false)
            self.onTurn?(all)
        }
    }
}

struct OwnMouth {
    let keys: OwnKeys
    let session: URLSession

    func sound(_ text: String) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { line in
            if keys.speech == "mac" { line.finish(); return }
            let fetching = Task {
                do {
                    try await fetch(text) { line.yield($0) }
                    line.finish()
                } catch { line.finish(throwing: error) }
            }
            line.onTermination = { _ in fetching.cancel() }
        }
    }

    private func fetch(_ text: String, _ came: (Data) -> Void) async throws {
        var r: URLRequest
        if keys.speech == "elevenlabs" {
            r = URLRequest(url: URL(string: "https://api.elevenlabs.io/v1/text-to-speech/\(keys.voice)/stream?output_format=pcm_24000")!)
            r.setValue(keys.speechKey, forHTTPHeaderField: "xi-api-key")
            r.httpBody = try JSONSerialization.data(withJSONObject: ["text": text, "model_id": "eleven_flash_v2_5"])
        } else {
            r = URLRequest(url: URL(string: "https://api.deepgram.com/v1/speak?model=\(keys.voice)&encoding=linear16&container=none&sample_rate=24000&mip_opt_out=true")!)
            r.setValue("Token \(keys.speechKey)", forHTTPHeaderField: "Authorization")
            r.httpBody = try JSONSerialization.data(withJSONObject: ["text": text])
        }
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let (bytes, reply) = try await session.bytes(for: r)
        let status = (reply as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw Thinker.Problem(status: status, who: keys.speaks) }
        var piece = Data(), any = false
        piece.reserveCapacity(4800)
        for try await byte in bytes {
            piece.append(byte)
            if piece.count == 4800 { came(piece); piece.removeAll(keepingCapacity: true); any = true }
        }
        if !piece.isEmpty { came(piece); any = true }
        if !any { throw Thinker.Problem(status: 502, who: keys.speaks) }
    }

    static func sentences(_ text: inout String, end: Bool = false) -> [String] {
        var out: [String] = []
        while let cut = text.firstRange(of: #/[.?!।\n]["”’)]?(\s+|\n)/#) ?? (text.count > 220 ? text.firstRange(of: #/[,;:]\s/#) : nil) {
            let one = text[..<cut.upperBound].trimmingCharacters(in: .whitespacesAndNewlines)
            text = String(text[cut.upperBound...])
            if !one.isEmpty { out.append(one) }
        }
        if end { let rest = text.trimmingCharacters(in: .whitespacesAndNewlines); text = ""; if !rest.isEmpty { out.append(rest) } }
        return out
    }
}
