import Foundation

@MainActor
final class OwnEars {
    var onPart: ((String) -> Void)?
    var onTurn: ((String) -> Void)?
    var onKept: (String) -> String = { $0 }
    var onLost: (() -> Void)?
    private let socket: URLSessionWebSocketTask
    private let eleven: Bool
    private var said = "", waiting: Task<Void, Never>?, reading: Task<Void, Never>?, alive: Task<Void, Never>?
    private var over = false
    static var pause = 0.9

    init(_ keys: OwnKeys, session: URLSession, at: String? = nil) {
        eleven = keys.speech == "elevenlabs"
        var c = URLComponents(string: at ?? (eleven ? "wss://api.elevenlabs.io/v1/speech-to-text/realtime" : "wss://api.deepgram.com/v1/listen"))!
        c.queryItems = (eleven
            ? [("model_id", "scribe_v3_live"), ("audio_format", "pcm_16000"), ("language_code", String(keys.language.prefix(2))), ("commit_strategy", "vad"), ("vad_silence_threshold_secs", "0.5"), ("keyterms", "Eevee")]
            : [("model", "nova-3"), ("language", keys.language), ("encoding", "linear16"), ("sample_rate", "16000"), ("channels", "1"), ("interim_results", "true"), ("smart_format", "true"), ("endpointing", "300"), ("mip_opt_out", "true"), ("keyterm", "Eevee")]
        ).map { URLQueryItem(name: $0.0, value: $0.1) }
        var r = URLRequest(url: c.url!)
        if eleven { r.setValue(keys.speechKey, forHTTPHeaderField: "xi-api-key") } else { r.setValue("Token \(keys.speechKey)", forHTTPHeaderField: "Authorization") }
        socket = session.webSocketTask(with: r)
    }

    func open() {
        socket.resume()
        reading = Task { [weak self, socket] in
            do { while true { let message = try await socket.receive(); guard let self, !self.over else { return }; if case .string(let text) = message { self.came(text) } } } catch { if let self, !self.over { self.over = true; self.onLost?() } }
        }
        if !eleven { alive = Task { [socket] in while !Task.isCancelled { try? await Task.sleep(for: .seconds(5)); try? await socket.send(.string(#"{"type":"KeepAlive"}"#)) } } }
    }

    func hear(_ sound: Data) {
        guard !over else { return }
        if eleven { socket.send(.string(#"{"message_type":"input_audio_chunk","audio_base_64":"\#(sound.base64EncodedString())","commit":false,"sample_rate":16000}"#)) { _ in } } else { socket.send(.data(sound)) { _ in } }
    }

    func close() {
        over = true
        [waiting, reading, alive].forEach { $0?.cancel() }
        socket.cancel(with: .normalClosure, reason: nil)
    }

    func came(_ text: String) {
        guard let e = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { return }
        if eleven {
            let words = (e["text"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            switch e["message_type"] as? String {
            case "partial_transcript": if !words.isEmpty { part(words) }
            case "committed_transcript": if !words.isEmpty { keep(words); if !said.isEmpty { settle(words) } }
            default: break
            }
            return
        }
        guard e["type"] as? String == "Results", let words = (((e["channel"] as? [String: Any])?["alternatives"] as? [[String: Any]])?.first?["transcript"] as? String)?.trimmingCharacters(in: .whitespaces) else { return }
        let final = e["is_final"] as? Bool == true
        if !words.isEmpty { if final { keep(words) } else { part(words) } }
        if e["speech_final"] as? Bool == true, !said.isEmpty { settle(said) }
    }

    private func part(_ words: String) { waiting?.cancel(); onPart?(said.isEmpty ? words : said + " " + words) }
    private func keep(_ heard: String) {
        waiting?.cancel()
        let words = onKept(heard)
        guard !words.isEmpty else { return }
        said += (said.isEmpty ? "" : " ") + words
        onPart?(said)
    }

    private func settle(_ words: String) {
        waiting?.cancel()
        let done = words.last.map { ".?!।".contains($0) } ?? false
        waiting = Task { [weak self] in
            try? await Task.sleep(for: .seconds(done ? Self.pause / 3 : Self.pause))
            guard !Task.isCancelled, let self, !self.over, !self.said.isEmpty else { return }
            let all = self.said
            self.said = ""
            self.onTurn?(all)
        }
    }
}

struct OwnMouth {
    let keys: OwnKeys
    let session: URLSession

    func sound(_ text: String) async throws -> Data {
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
        let (data, reply) = try await session.data(for: r)
        let status = (reply as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw Thinker.Problem(status: status, who: keys.speaks) }
        return data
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
