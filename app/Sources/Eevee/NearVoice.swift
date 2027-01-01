import AVFoundation

@MainActor
final class NearVoice {
    var send: (String, [String: Any]) -> Void = { _, _ in }
    var slow: () -> Void = {}
    private struct Ear { let id, language: String; var names: [String]; var now: Dictation; var opening: Task<Void, Never> }
    private var ear: Ear?
    private var turns: Task<Void, Never>?

    static func voices(for language: String) -> [Voices] {
        let all = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix(language.prefix(2)) && !$0.voiceTraits.contains(.isNoveltyVoice) && !$0.identifier.contains("eloquence") }
        return all.sorted { ($0.quality.rawValue, $0.language == language ? 1 : 0, $1.name) > ($1.quality.rawValue, $1.language == language ? 1 : 0, $0.name) }.map {
            let place = Locale(identifier: "en").localizedString(forRegionCode: Locale(identifier: $0.language).region?.identifier ?? "") ?? $0.language
            return Voices(id: $0.identifier, name: $0.name.replacing(#/ \((Enhanced|Premium)\)$/#, with: ""), about: [place, $0.quality == .premium ? "Premium" : $0.quality == .enhanced ? "Enhanced" : ""].filter { !$0.isEmpty }.joined(separator: ", "))
        }
    }

    func handle(_ type: String, _ e: [String: Any]) {
        let id = e["of"] as? String ?? ""
        switch type {
        case "hear":
            guard let sound = (e["audio"] as? String).flatMap({ Data(base64Encoded: $0) }), !id.isEmpty else { return }
            if ear?.id != id { open(id, e["language"] as? String ?? "en-US", e["names"] as? [String] ?? []) }
            if let buffer = AVAudioPCMBuffer.speech(sound) { ear?.now.hear(buffer) }
        case "hear_names": if ear?.id == id { ear?.names = e["names"] as? [String] ?? [] }
        case "hear_out":
            guard let old = ear, old.id == id else { return }
            let before = turns, next = listen(id, old.language, old.names)
            ear?.now = next.0
            ear?.opening = next.1
            turns = Task {
                await before?.value
                await old.opening.value
                let text = await old.now.finish(within: 3)
                guard ear?.id == id else { return }
                if !text.isEmpty { send("heard", ["of": id, "text": text, "final": true]) }
                send("heard", ["of": id, "out": true])
            }
        case "hear_end":
            if ear?.id == id { stop() }
        case "speak_out": speak(e)
        default: break
        }
    }

    func stop() {
        if let old = ear { Task { await old.now.cancel() } }
        ear = nil
    }

    private func open(_ id: String, _ language: String, _ names: [String]) {
        stop()
        let first = listen(id, language, names)
        ear = Ear(id: id, language: language, names: names, now: first.0, opening: first.1)
        let wait = Task { try? await Task.sleep(for: .seconds(2)); if !Task.isCancelled { slow() } }
        Task { await first.1.value; wait.cancel() }
    }

    private func listen(_ id: String, _ language: String, _ names: [String]) -> (Dictation, Task<Void, Never>) {
        let (words, line) = AsyncStream.makeStream(of: String?.self, bufferingPolicy: .bufferingNewest(1))
        let new = Dictation(onWords: { line.yield($0) }, onFail: { line.yield(nil) })
        Task { [weak new] in
            for await text in words {
                guard let new, ear?.id == id, ear?.now === new else { return }
                if let text { if !text.isEmpty { send("heard", ["of": id, "text": text, "final": false]) } } else { send("heard", ["of": id, "problem": "listening stopped"]) }
            }
        }
        return (new, Task { do { try await new.start(in: language, expecting: names) } catch { line.yield(nil) } })
    }

    private func speak(_ e: [String: Any]) {
        guard let id = e["id"] as? String else { return }
        let text = e["text"] as? String ?? "", voice = e["voice"] as? String ?? "", language = e["language"] as? String ?? "en-US"
        let one = PlainVoice(), sound = one.sound(text, language: language, voice: voice.isEmpty ? Self.voices(for: language).first?.id ?? "" : voice)
        Task {
            var all = Data()
            for await piece in sound { all.append(piece) }
            withExtendedLifetime(one) { send("answer", ["id": id, "audio": all.base64EncodedString()]) }
        }
    }
}
