import Foundation
import Network
import Testing
@testable import EeveePhone

private final class Company: URLProtocol, @unchecked Sendable {
    struct Asked { let url: URL, headers: [String: String], body: [String: Any] }
    nonisolated(unsafe) static var asked: [Asked] = []
    nonisolated(unsafe) static var answer: (Asked, Int) -> (Int, Data) = { _, _ in (500, Data()) }
    static let lock = NSLock()

    static func session(_ answer: @escaping (Asked, Int) -> (Int, Data)) -> URLSession {
        lock.withLock { asked = []; self.answer = answer }
        return Straight.session([Company.self])
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        var body = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open(); var part = [UInt8](repeating: 0, count: 65_536)
            while case let n = stream.read(&part, maxLength: part.count), n > 0 { body += part[..<n] }
        }
        let one = Asked(url: request.url!, headers: request.allHTTPHeaderFields ?? [:], body: (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:])
        let (code, data) = Self.lock.withLock { Self.asked.append(one); return Self.answer(one, Self.asked.filter { $0.url.path == one.url.path }.count) }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}

private func lines(_ events: [[String: Any]]) -> Data { Data(events.map { "data: " + String(decoding: try! JSONSerialization.data(withJSONObject: $0), as: UTF8.self) + "\n\n" }.joined().utf8) }

private func given(_ mind: String, _ more: [String: Any] = [:]) -> [String: Any] {
    ["mind": mind, "key": "made-up-key", "url": "https://elsewhere.example", "model": "a-model", "speech": "deepgram", "speech_key": "made-up-voice-key", "voice": "aura-2-thalia-en", "language": "en-IN", "prompt": "You are Eevee."].merging(more) { $1 }
}

@Suite(.serialized) @MainActor struct AloneTests {
    @Test func onlyTakesKeysThatMakeSense() {
        #expect(OwnKeys(given("claude"))?.url == "https://api.anthropic.com" && OwnKeys(given("openrouter"))?.url == "https://openrouter.ai/api/v1")
        #expect(OwnKeys(given("own", ["url": "https://ai.example.com/v1/"]))?.url == "https://ai.example.com/v1")
        for bad in [given("chatgpt"), given("claude", ["key": ""]), given("own", ["url": "http://ai.example.com"]), given("own", ["url": "https://a:b@example.com"]), given("claude", ["voice": "../../x"]), given("claude", ["speech": "other"]), given("claude", ["language": "en&model=x"]), [:]] { #expect(OwnKeys(bad) == nil) }
    }

    @Test func keysAreKeptOnThisPhoneOnlyAndGoWhenTheyAreTakenBack() throws {
        let before = Keep.readKeys()
        defer { Keep.writeKeys(before) }
        let keys = OwnKeys(given("claude"))!
        #expect(Keep.writeKeys(keys) && Keep.readKeys() == keys)
        var out: CFTypeRef?
        #expect(SecItemCopyMatching([kSecClass: kSecClassGenericPassword, kSecAttrService: "com.eevee.phone", kSecAttrAccount: "keys", kSecReturnAttributes: true] as CFDictionary, &out) == errSecSuccess)
        let about = out as? [String: Any]
        #expect((about?[kSecAttrAccessible as String] as? String)?.hasSuffix("u") == true && about?[kSecAttrSynchronizable as String] as? Bool != true)
        let model = PhoneModel()
        #expect(model.ownKeys == keys)
        model.unpair()
        #expect(model.ownKeys == nil && Keep.readKeys() == nil)
        model.told(["keys": given("claude")])
        #expect(model.ownKeys == nil && Keep.readKeys() == nil)
    }

    @Test func aRedirectIsNotFollowed() async {
        let next = await Straight().urlSession(.shared, task: URLSession.shared.dataTask(with: URL(string: "https://example.com")!), willPerformHTTPRedirection: HTTPURLResponse(), newRequest: URLRequest(url: URL(string: "https://elsewhere.example")!))
        #expect(next == nil)
    }

    private func run(_ mind: String, says: [String], _ answer: @escaping (Company.Asked, Int) -> (Int, Data)) async throws -> (events: [String], own: Alone, used: [[String: Any]]) {
        AloneTalk.write([])
        let own = Alone()
        own.session = Company.session(answer)
        own.use(OwnKeys(given(mind))!)
        nonisolated(unsafe) var used: [[String: Any]] = []
        var events: [String] = []
        own.uses = { used.append($0); return ["opened": "Maps"] }
        own.onWords = { w in
            if let v = w["voice"] as? String { events.append("voice \(v)") }
            if let e = w["event"] as? [String: Any], let type = e["type"] as? String { events.append(type + " " + (e["state"] as? String ?? e["text"] as? String ?? e["message"] as? String ?? "")) }
        }
        for text in says {
            let n = events.filter { $0 == "voice closed" }.count
            own.type(text)
            own.open()
            for _ in 0..<750 where events.filter({ $0 == "voice closed" }).count == n { try await Task.sleep(for: .milliseconds(20)) }
        }
        return (events, own, used)
    }

    @Test func talksWithClaudeAndUsesThePhone() async throws {
        let (events, own, used) = try await run("claude", says: ["Take me home", "Thanks"]) { r, n in
            #expect(r.url.absoluteString == "https://api.anthropic.com/v1/messages" && r.headers["x-api-key"] == "made-up-key" && r.headers["Authorization"] == nil)
            let messages = r.body["messages"] as! [[String: Any]]
            if n == 1 {
                return (200, lines([["type": "content_block_start", "index": 0, "content_block": ["type": "thinking", "thinking": "", "signature": ""]], ["type": "content_block_delta", "index": 0, "delta": ["type": "signature_delta", "signature": "sig"]],
                                    ["type": "content_block_start", "index": 1, "content_block": ["type": "tool_use", "id": "t1", "name": "use_iphone", "input": [:]]],
                                    ["type": "content_block_delta", "index": 1, "delta": ["type": "input_json_delta", "partial_json": #"{"action":"directions","#]], ["type": "content_block_delta", "index": 1, "delta": ["type": "input_json_delta", "partial_json": #""what":"home"}"#]],
                                    ["type": "content_block_stop", "index": 1], ["type": "message_delta", "delta": ["stop_reason": "tool_use"]]]))
            }
            if n == 2 {
                let blocks = messages[1]["content"] as! [[String: Any]], result = (messages[2]["content"] as! [[String: Any]])[0]
                #expect(blocks[0]["signature"] as? String == "sig" && (blocks[1]["input"] as? [String: String])?["what"] == "home" && result["tool_use_id"] as? String == "t1")
            }
            return (200, lines([["type": "content_block_start", "index": 0, "content_block": ["type": "text", "text": ""]]] + ["The way ho", "me is up. It’s ", "4.5 km."].map { ["type": "content_block_delta", "index": 0, "delta": ["type": "text_delta", "text": $0]] } + [["type": "message_delta", "delta": ["stop_reason": "end_turn"]]]))
        }
        #expect(used.first?["action"] as? String == "directions")
        #expect(events.contains("eevee_text The way home is up.") && events.contains("eevee_text It’s 4.5 km.") && events.contains("state working") && !events.contains { $0.hasPrefix("error") })
        #expect(own.talks.count == 1 && own.talks[0].turns.map(\.who) == ["User", "Eevee", "User", "Eevee"] && AloneTalk.read() == own.talks)
        own.given(own.talks[0].id)
        #expect(own.talks.isEmpty && AloneTalk.read().isEmpty)
    }

    @Test func talksInTheOtherFormats() async throws {
        for mind in ["openrouter", "gemini", "groq", "nvidia"] {
            let (events, _, used) = try await run(mind, says: ["Open Maps"]) { r, n in
                #expect(r.headers["Authorization"] == "Bearer made-up-key" && r.url.path.hasSuffix("/chat/completions") && !r.url.absoluteString.contains("elsewhere"))
                if n == 1 {
                    return (200, lines([["choices": [["delta": ["tool_calls": [["index": 0, "id": "c1", "function": ["name": "use_iphone", "arguments": ""], "extra_content": ["google": ["thought_signature": "s"]]]]]]]],
                                        ["choices": [["delta": ["tool_calls": [["index": 0, "function": ["arguments": #"{"action":"open_app","what":"Maps"}"#]]]]]]]]))
                }
                let messages = r.body["messages"] as! [[String: Any]], call = (messages[2]["tool_calls"] as! [[String: Any]])[0]
                #expect(call["extra_content"] != nil && messages[3]["tool_call_id"] as? String == "c1")
                return (200, lines([["choices": [["delta": ["content": "Maps is open."]]]]]))
            }
            #expect(used.count == 1 && events.contains("eevee_text Maps is open."), "\(mind) \(events)")
        }
        let (events, _, _) = try await run("openai", says: ["Hi"]) { r, _ in
            #expect(r.url.path == "/v1/responses" && r.body["store"] as? Bool == false)
            return (200, lines([["type": "response.output_text.delta", "delta": "Hello."], ["type": "response.completed", "response": [:]]]))
        }
        #expect(events.contains("eevee_text Hello."))
    }

    @Test func aRefusedKeyIsSaidPlainlyAndTheNextQuestionStillWorks() async throws {
        let (events, _, _) = try await run("openrouter", says: ["Hi", "Again"]) { _, n in n == 1 ? (401, Data("made-up-key is wrong".utf8)) : (200, lines([["choices": [["delta": ["content": "Here."]]]]])) }
        let error = try #require(events.first { $0.hasPrefix("error") })
        #expect(error.contains("OpenRouter didn’t accept its key") && !error.contains("made-up-key") && events.contains("eevee_text Here."))
    }

    @Test func whatItSendsStaysInOrderAfterToolsFailuresAndStops() async throws {
        let use = lines([["type": "content_block_start", "index": 0, "content_block": ["type": "tool_use", "id": "t", "name": "use_iphone", "input": [:]]], ["type": "content_block_delta", "index": 0, "delta": ["type": "input_json_delta", "partial_json": #"{"action":"battery"}"#]], ["type": "content_block_stop", "index": 0], ["type": "message_delta", "delta": ["stop_reason": "tool_use"]]])
        let done = lines([["type": "content_block_start", "index": 0, "content_block": ["type": "text", "text": ""]], ["type": "content_block_delta", "index": 0, "delta": ["type": "text_delta", "text": "Done."]]])
        let (_, own, _) = try await run("claude", says: ["One", "Two", "Three"]) { r, n in
            let messages = r.body["messages"] as! [[String: Any]], roles = messages.map { $0["role"] as! String }
            #expect(zip(roles, roles.dropFirst()).allSatisfy { $0 != $1 } && roles.last == "user")
            if [1, 3, 5].contains(n) {
                #expect(messages.allSatisfy { m in m["content"] is String || (m["content"] as! [[String: Any]]).allSatisfy { $0["type"] as? String == "text" } })
            }
            return switch n { case 1, 3: (200, use); case 4: (500, Data()); default: (200, done) }
        }
        #expect(own.talks.last?.turns.map(\.text) == ["One", "Done.", "Two", "Three", "Done."])
        own.session = Company.session { r, n in
            let messages = r.body["messages"] as! [[String: Any]]
            if n == 1 { return (200, use) }
            #expect((messages.last?["content"] as? String)?.hasSuffix("Five") == true && !messages.contains { ($0["content"] as? [[String: Any]])?.contains { $0["type"] as? String == "tool_use" } == true })
            return (200, done)
        }
        var using = false
        own.uses = { _ in using = true; try? await Task.sleep(for: .milliseconds(200)); return [:] }
        own.type("Four")
        for _ in 0..<750 where !using { try await Task.sleep(for: .milliseconds(20)) }
        own.type("Five")
        for _ in 0..<750 where own.talks.last?.turns.last?.text != "Done." { try await Task.sleep(for: .milliseconds(20)) }
        #expect(own.talks.last?.turns.suffix(2).map(\.text) == ["Five", "Done."])
        try await Task.sleep(for: .milliseconds(250))
        own.forget()
    }

    private let says = lines([["type": "content_block_start", "index": 0, "content_block": ["type": "text", "text": ""]], ["type": "content_block_delta", "index": 0, "delta": ["type": "text_delta", "text": "Hi there."]]])

    @Test func itFinishesSpeakingBeforeItListensOrCloses() async throws {
        let own = Alone(), says = says
        own.session = Company.session { r, _ in r.url.host() == "api.deepgram.com" ? (200, Data(count: 4800)) : (200, says) }
        own.use(OwnKeys(given("claude"))!)
        var until = Date.distantPast, closed: Date?, spoke = false
        own.speaks = { true }
        own.speaksFor = { max(0, until.timeIntervalSinceNow) }
        own.onSound = { _ in spoke = true; until = .now.addingTimeInterval(0.6) }
        own.onWords = { if $0["voice"] as? String == "closed" { closed = .now } }
        own.type("Hello")
        own.open()
        for _ in 0..<750 where !spoke { try await Task.sleep(for: .milliseconds(20)) }
        try await Task.sleep(for: .milliseconds(150))
        #expect(closed == nil)
        own.use(OwnKeys(given("claude", ["prompt": "You are Eevee. They like tea."]))!)
        #expect(closed == nil)
        for _ in 0..<750 where closed == nil { try await Task.sleep(for: .milliseconds(20)) }
        #expect(try #require(closed) >= until)
        #expect(own.talks.last?.turns.map(\.text) == ["Hello", "Hi there."])
        let first = own.handBack()
        #expect(first.count == 1 && own.handBack().map(\.id) == first.map(\.id))
        own.type("More")
        for _ in 0..<750 where own.talks.last?.turns.count != 2 { try await Task.sleep(for: .milliseconds(20)) }
        own.given(first[0].id)
        #expect(own.talks.last?.turns.map(\.text) == ["More", "Hi there."])
        own.forget()
    }

    @Test func aShortcutOnlyRunsAfterAYes() async throws {
        let use = lines([["type": "content_block_start", "index": 0, "content_block": ["type": "tool_use", "id": "t", "name": "use_iphone", "input": [:]]], ["type": "content_block_delta", "index": 0, "delta": ["type": "input_json_delta", "partial_json": #"{"action":"run_shortcut","what":"Unlock the door"}"#]], ["type": "content_block_stop", "index": 0], ["type": "message_delta", "delta": ["stop_reason": "tool_use"]]])
        for yes in [false, true] {
            let own = Alone(), says = says
            own.session = Company.session { _, n in (200, n == 1 ? use : says) }
            own.use(OwnKeys(given("claude"))!)
            var ran = 0, asked: [String] = []
            own.uses = { _ in ran += 1; return [:] }
            own.allows = { asked.append($0); return yes }
            own.type("Run it")
            for _ in 0..<750 where own.talks.last?.turns.count != 2 { try await Task.sleep(for: .milliseconds(20)) }
            #expect(asked == ["Unlock the door"] && ran == (yes ? 1 : 0))
            own.forget()
        }
    }

    @Test func onlyKeysPressedByHandTap() {
        #expect(TypingTaps.isKey("he", "hel") && TypingTaps.isKey("hel", "he") && TypingTaps.isKey("a", "b"))
        #expect(!TypingTaps.isKey("a whole question", "") && !TypingTaps.isKey("", "pasted words") && !TypingTaps.isKey("a", "a"))
    }

    @Test func speaksInSentences() {
        var text = "It’s 4.5 km. Shall we go? Not y"
        #expect(OwnMouth.sentences(&text) == ["It’s 4.5 km.", "Shall we go?"] && text == "Not y")
        #expect(OwnMouth.sentences(&text, end: true) == ["Not y"] && text.isEmpty)
        #expect(Alone.onlyName("Hey, Eevee!") && Alone.onlyName("Eevee") && !Alone.onlyName("Eevee, what’s up?"))
    }

    @Test func hearsWholeTurns() async throws {
        let before = OwnEars.pause
        defer { OwnEars.pause = before }
        OwnEars.pause = 0.15
        let ears = OwnEars(OwnKeys(given("claude"))!, session: Straight.session())
        var parts: [String] = [], turns: [String] = []
        ears.onPart = { parts.append($0) }
        ears.onTurn = { turns.append($0) }
        func say(_ text: String, final: Bool, over: Bool) { ears.came(#"{"type":"Results","is_final":\#(final),"speech_final":\#(over),"channel":{"alternatives":[{"transcript":"\#(text)"}]}}"#) }
        say("What is", final: false, over: false)
        say("What is the", final: true, over: true)
        say("weather", final: false, over: false)
        try await Task.sleep(for: .milliseconds(300))
        #expect(turns.isEmpty && parts.last == "What is the weather")
        say("weather in Chennai?", final: true, over: true)
        for _ in 0..<750 where turns.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        #expect(turns == ["What is the weather in Chennai?"])
        ears.close()
    }

    @Test func theLineToDeepgramCarriesSoundAndWords() async throws {
        let p = NWParameters.tcp
        p.defaultProtocolStack.applicationProtocols.insert(NWProtocolWebSocket.Options(), at: 0)
        let server = try NWListener(using: p, on: .any)
        defer { server.cancel() }
        server.newConnectionHandler = { c in
            c.start(queue: .global())
            @Sendable func read() {
                c.receiveMessage { data, _, _, error in
                    guard error == nil else { return }
                    if data?.count == 1280 {
                        let text = #"{"type":"Results","is_final":true,"speech_final":true,"channel":{"alternatives":[{"transcript":"Hello there."}]}}"#
                        c.send(content: Data(text.utf8), contentContext: .init(identifier: "m", metadata: [NWProtocolWebSocket.Metadata(opcode: .text)]), completion: .idempotent)
                    }
                    read()
                }
            }
            read()
        }
        server.start(queue: .global())
        for _ in 0..<750 where (server.port?.rawValue ?? 0) == 0 { try await Task.sleep(for: .milliseconds(20)) }
        let own = Alone()
        own.session = Company.session { r, _ in r.url.host() == "api.deepgram.com" ? (200, Data(count: 4800)) : (200, lines([["type": "content_block_start", "index": 0, "content_block": ["type": "text", "text": ""]], ["type": "content_block_delta", "index": 0, "delta": ["type": "text_delta", "text": "Hi."]]])) }
        let ears = OwnEars(OwnKeys(given("claude"))!, session: URLSession(configuration: .ephemeral), at: "ws://127.0.0.1:\(server.port!.rawValue)/")
        var turns: [String] = []
        ears.onTurn = { turns.append($0) }
        ears.open()
        ears.hear(Data(count: 1280))
        for _ in 0..<750 where turns.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        #expect(turns == ["Hello there."])
        ears.close()
        own.use(OwnKeys(given("claude"))!)
        own.speaks = { true }
        var sound = 0, states: [String] = []
        own.onSound = { sound += $0.count }
        own.onWords = { if let e = $0["event"] as? [String: Any], let s = e["state"] as? String { states.append(s) } }
        own.type("Hello")
        for _ in 0..<750 where sound == 0 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(sound == 4800 && states.starts(with: ["thinking", "speaking"]))
        own.forget()
    }
}
