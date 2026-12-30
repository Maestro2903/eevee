import Foundation

struct AloneTalk: Codable, Equatable {
    struct Turn: Codable, Equatable { let who, text: String }
    var id = UUID().uuidString
    var turns: [Turn] = []

    private static let file = URL.applicationSupportDirectory.appending(path: "alone.json")

    static func read() -> [AloneTalk] { (try? JSONDecoder().decode([AloneTalk].self, from: Data(contentsOf: file))) ?? [] }

    static func write(_ talks: [AloneTalk]) {
        let kept = talks.filter { !$0.turns.isEmpty }.suffix(30)
        guard !kept.isEmpty, let data = try? JSONEncoder().encode(Array(kept)) else { try? FileManager.default.removeItem(at: file); return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: [.atomic, .completeFileProtection])
        var here = file, no = URLResourceValues()
        no.isExcludedFromBackup = true
        try? here.setResourceValues(no)
    }
}

@MainActor
final class Alone {
    var onWords: (([String: Any]) -> Void)?
    var onSound: ((Data) -> Void)?
    var hears: () -> Bool = { false }
    var speaks: () -> Bool = { false }
    var speaksFor: () -> Double = { 0 }
    var allows: (String) async -> Bool = { _ in false }
    private var now = ""
    private var answered = false
    var cloud: ((String) async -> String)?
    var uses: ([String: Any]) async -> [String: Any] = { await PhoneApps.does($0) }
    var session = Straight.session()
    var earsAt: String?
    static var idle = 15.0

    private(set) var talks = AloneTalk.read()
    private var keys: OwnKeys?
    private var talk: [Thinker.Said] = []
    private var ears: OwnEars?
    private var answering: Task<Void, Never>?
    private var resting: Task<Void, Never>?
    private var isOpen = false
    private var spoken = ""

    func use(_ keys: OwnKeys?) {
        guard keys != self.keys else { return }
        if keys == nil, isOpen { shut() }
        self.keys = keys
        if keys == nil { forget() }
    }

    func forget() { (talk, talks) = ([], []); AloneTalk.write([]) }
    func newTalk() { interrupt(); talk = []; if talks.last?.turns.isEmpty == false { talks.append(AloneTalk()) } }
    func handBack() -> [AloneTalk] {
        if talks.last?.turns.isEmpty == false { talks.append(AloneTalk()) }
        return talks.filter { !$0.turns.isEmpty }
    }
    func given(_ id: String) { talks.removeAll { $0.id == id }; talk = []; AloneTalk.write(talks) }

    func open() {
        guard keys != nil, !isOpen else { return }
        isOpen = true
        listen()
        tell(["voice": "open"])
        rest()
    }

    func listen() {
        guard let keys, isOpen, ears == nil, hears() else { return }
        let made = OwnEars(keys, session: session, at: earsAt)
        made.onPart = { [weak self] in self?.heard($0) }
        made.onTurn = { [weak self] in self?.type($0, spoken: true) }
        made.onLost = { [weak self] in
            guard let self, self.isOpen else { return }
            self.event("error", ["message": "\(keys.speaks) couldn’t hear you. Check your connection and its key."])
            self.shut()
        }
        ears = made
        made.open()
        if answering == nil, speaksFor() <= 0 { state("listening") }
        rest()
    }

    func shut() {
        guard isOpen else { return }
        (isOpen, now, answered) = (false, "", false)
        stopAnswer()
        resting?.cancel()
        ears?.close()
        ears = nil
        tell(["voice": "closed"])
    }

    func hear(_ sound: Data) { ears?.hear(sound) }

    func interrupt() {
        guard answering != nil || now == "speaking" else { return }
        stopAnswer()
        tell(["voice": "flush"])
        if isOpen { state("listening"); rest() }
    }

    private func stopAnswer() {
        guard answering != nil else { return }
        answering?.cancel()
        answering = nil
        if !spoken.isEmpty { keep("Eevee", spoken) }
        settle(spoken.isEmpty ? "(Stopped before an answer.)" : spoken)
        spoken = ""
    }

    private func settle(_ said: String) {
        while let last = talk.last { if case .user = last { break }; talk.removeLast() }
        if !talk.isEmpty { talk.append(.eevee(said, raw: nil)) }
    }

    private func heard(_ text: String) {
        resting?.cancel()
        if answering != nil || speaksFor() > 0.1 {
            guard text.split(separator: " ").count >= 2 || speaksFor() < 0.1 else { return }
            stopAnswer()
            tell(["voice": "flush"])
        }
        event("user_text", ["text": text, "final": false])
        state("listening")
        rest()
    }

    static func onlyName(_ text: String) -> Bool {
        text.lowercased().filter { $0.isLetter || $0 == " " }.split(separator: " ").allSatisfy { ["hey", "hi", "okay", "ok", "eevee", "evie", "eve", "ivy", "evi", "baby", "tv"].contains($0) }
    }

    func type(_ text: String, spoken aloud: Bool = false) {
        guard keys != nil else { return }
        if answering != nil { stopAnswer(); tell(["voice": "flush"]) }
        event("user_text", ["text": text, "final": true])
        if aloud, Self.onlyName(text) { state("listening"); rest(); return }
        keep("User", text)
        talk.append(.user("(\(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide).year().hour().minute())))\n\(text)"))
        resting?.cancel()
        answered = true
        answering = Task { [weak self] in await self?.answer() }
    }

    private func answer() async {
        guard let keys else { return }
        await Task.yield()
        state("thinking")
        let (lines, line) = AsyncStream.makeStream(of: (String, Task<Data, Error>?).self)
        let mouth = OwnMouth(keys: keys, session: session), aloud = speaks()
        let saying = Task { [weak self] in
            for await (text, sound) in lines {
                if let sound {
                    let data = try await sound.value
                    try Task.checkCancellation()
                    self?.state("speaking")
                    self?.onSound?(data)
                }
                guard let self, !Task.isCancelled else { return }
                self.spoken += (self.spoken.isEmpty ? "" : " ") + text
                self.event("eevee_text", ["text": text])
            }
        }
        var left = ""
        func say(_ end: Bool = false) { for s in OwnMouth.sentences(&left, end: end) { line.yield((s, aloud ? Task { try await mouth.sound(s) } : nil)) } }
        do {
            try await withTaskCancellationHandler {
                try await think(keys) { left += $0; say() } between: { say(true) }
                say(true)
                line.finish()
                try await saying.value
            } onCancel: { saying.cancel() }
            guard !Task.isCancelled else { return }
            if !spoken.isEmpty { keep("Eevee", spoken) }
            settle(spoken.isEmpty ? "(Nothing to add.)" : spoken)
            event("eevee_done", ["text": spoken, "interrupted": false])
        } catch {
            line.finish()
            saying.cancel()
            guard !Task.isCancelled, !(error is CancellationError) else { return }
            settle("(This answer failed.)")
            event("error", ["message": (error as? Thinker.Problem)?.errorDescription ?? "That didn’t work. Try again."])
        }
        spoken = ""
        answering = nil
        if isOpen { rest() }
    }

    private func think(_ keys: OwnKeys, _ onText: (String) -> Void, between: () -> Void) async throws {
        let thinker = Thinker(keys: keys, session: session)
        var tools = [Thinker.Tool(name: "use_iphone", about: "Do something on the user's iPhone. Calls and messages are only got ready, and they press the last button themselves.", needs: [
            "action": ["type": "string", "enum": ["open_app", "music", "directions", "call", "text", "whatsapp", "timer", "battery", "flashlight", "run_shortcut"]],
            "what": ["type": "string", "description": "The app, song, artist, place, person, shortcut or name of the timer. For the flashlight, on or off."],
            "words": ["type": "string", "description": "The exact message, for text and whatsapp."], "minutes": ["type": "number", "description": "For a timer."]], required: ["action"])]
        if keys.mind == "gemini" { tools.append(.init(name: "web_search", about: "Search the web for current facts.", needs: ["query": ["type": "string"]], required: ["query"])) }
        if cloud != nil { tools.append(.init(name: "start_cloud_agent", about: "Start longer research that goes on in the cloud by itself. Its result shows as a card. Only when they ask for research or an agent.", needs: ["task": ["type": "string", "description": "The whole task, complete on its own."]], required: ["task"])) }
        var box: String?
        for step in 0..<8 {
            let (turn, kept) = try await thinker.stream(sent(), tools: step == 7 ? [] : tools, box: box, onText: onText)
            try Task.checkCancellation()
            box = kept
            if turn.calls.isEmpty, !turn.goesOn { return }
            between()
            talk.append(.eevee(turn.text, raw: turn.raw))
            guard !turn.calls.isEmpty else { continue }
            state("working")
            var results: [(id: String, text: String)] = []
            for call in turn.calls {
                let text: String = switch call.name {
                case "use_iphone":
                    if call.input["action"] as? String == "run_shortcut", !(await allows(call.input["what"] as? String ?? "")) { "They didn’t say yes, so it hasn’t run." } else { Self.words(await uses(call.input)) }
                case "web_search": await thinker.find(call.input["query"] as? String ?? "")
                case "start_cloud_agent": await cloud?(call.input["task"] as? String ?? "") ?? "Cloud agents aren’t on."
                default: "There’s no such tool."
                }
                results.append((call.id, text))
            }
            try Task.checkCancellation()
            talk.append(.results(results))
        }
    }

    private func sent() -> [Thinker.Said] {
        var some = Array(talk.suffix(40))
        while let first = some.first, !{ if case .user = first { true } else { false } }() { some.removeFirst() }
        return some
    }

    private static func words(_ d: [String: Any]) -> String { (try? JSONSerialization.data(withJSONObject: d)).map { String(decoding: $0, as: UTF8.self) } ?? "Done." }

    private func rest() {
        resting?.cancel()
        resting = Task { [weak self] in
            while let more = self?.speaksFor(), more > 0 {
                try? await Task.sleep(for: .seconds(more + 0.05))
                if Task.isCancelled { return }
            }
            guard let self, self.answering == nil else { return }
            guard self.hears() || !self.answered else { self.shut(); return }
            if self.hears() { self.state("listening") }
            try? await Task.sleep(for: .seconds(Self.idle))
            if !Task.isCancelled, self.answering == nil { self.shut() }
        }
    }

    private func keep(_ who: String, _ text: String) {
        if talks.isEmpty { talks = [AloneTalk()] }
        talks[talks.count - 1].turns.append(.init(who: who, text: text))
        AloneTalk.write(talks)
    }

    private func tell(_ words: [String: Any]) { onWords?(words) }
    private func event(_ type: String, _ more: [String: Any] = [:]) { tell(["event": more.merging(["type": type]) { $1 }]) }
    private func state(_ new: String) { now = new; event("state", ["state": new]) }
}
