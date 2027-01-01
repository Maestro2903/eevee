import Foundation
import Network
import Testing
@testable import EeveePhone

extension AloneTests {
    private func answers(_ text: String) -> Data { lines([["type": "content_block_start", "index": 0, "content_block": ["type": "text", "text": ""]], ["type": "content_block_delta", "index": 0, "delta": ["type": "text_delta", "text": text]]]) }

    @Test func stopOnlyStops() async throws {
        #expect(OwnVoice.isStop("Stop.") && OwnVoice.isStop("Stop that, please") && OwnVoice.isStop("Eevee, stop!") && !OwnVoice.isStop("Stop the music") && !OwnVoice.isStop("") && OwnVoice.counts("Stop.") && !OwnVoice.counts("lamp"))
        let own = Alone(), body = answers("One sentence. Two sentences. Three sentences.")
        own.session = Company.session { r, _ in r.url.host() == "api.deepgram.com" ? (200, Data(count: 1_440_000)) : (200, body) }
        func asked() -> [Company.Asked] { Company.lock.withLock { Company.asked.filter { $0.url.host() != "api.deepgram.com" } } }
        own.use(OwnKeys(given("claude"))!)
        var until = Date.distantPast, flushed = 0
        own.speaks = { true }
        own.speaksFor = { max(0, until.timeIntervalSinceNow) }
        own.onSound = { until = max(.now, until).addingTimeInterval(Double($0.count) / 48_000) }
        own.onWords = { if $0["voice"] as? String == "flush" { flushed += 1; until = .now } }
        own.type("Tell me three things")
        for _ in 0..<750 where own.talks.last?.turns.count != 2 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(own.speaksFor() > 1)
        own.type("Stop.", spoken: true)
        #expect(flushed == 1 && own.speaksFor() == 0 && own.talks.last?.turns.count == 2)
        own.type("What was the first one?", spoken: true)
        for _ in 0..<750 where asked().count < 2 { try await Task.sleep(for: .milliseconds(20)) }
        let sent = "\(asked()[1].body)"
        #expect(sent.contains("One sentence.") && sent.contains("never heard the rest") && !sent.contains("Three sentences"))
        own.forget()
    }

    @Test func whenItsVoiceFailsThePhonesOwnSpeaks() async throws {
        let own = Alone(), body = answers("Here it is. All of it.")
        own.session = Company.session { r, _ in r.url.host() == "api.deepgram.com" ? (500, Data()) : (200, body) }
        own.use(OwnKeys(given("claude"))!)
        var plain: [String] = [], sound = 0, problems = 0
        own.plainly = { text, _ in plain.append(text); return AsyncStream { $0.yield(Data(count: 960)); $0.finish() } }
        own.speaks = { true }
        own.onSound = { sound += $0.count }
        own.onWords = { if ($0["event"] as? [String: Any])?["type"] as? String == "error" { problems += 1 } }
        own.type("Show me")
        for _ in 0..<750 where own.talks.last?.turns.count != 2 || sound < 1920 || problems == 0 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(plain == ["Here it is.", "All of it."] && sound == 1920 && problems == 1)
        #expect(own.talks.last?.turns.last?.text == "Here it is. All of it.")
        own.forget()
    }

    @Test func aNoisyRoomStillGetsAnAnswer() async throws {
        let before = OwnEars.pause
        defer { OwnEars.pause = before }
        OwnEars.pause = 0.1
        let ears = OwnEars(OwnKeys(given("claude"))!, session: Straight.session())
        var turns: [String] = []
        ears.onTurn = { turns.append($0) }
        ears.came(#"{"type":"Results","is_final":true,"speech_final":false,"channel":{"alternatives":[{"transcript":"What time is it"}]}}"#)
        try await Task.sleep(for: .milliseconds(250))
        #expect(turns.isEmpty)
        ears.came(#"{"type":"UtteranceEnd","last_word_end":2.1}"#)
        for _ in 0..<250 where turns.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        #expect(turns == ["What time is it"])
        ears.close()
    }

    @Test func aDroppedLineOpensAgainAndKeepsWhatWasSaid() async throws {
        let p = NWParameters.tcp
        p.defaultProtocolStack.applicationProtocols.insert(NWProtocolWebSocket.Options(), at: 0)
        let server = try NWListener(using: p, on: .any)
        defer { server.cancel() }
        final class Seen: @unchecked Sendable { let lock = NSLock(); var lines = 0, bytes = 0 }
        let seen = Seen()
        server.newConnectionHandler = { c in
            let n = seen.lock.withLock { () -> Int in seen.lines += 1; return seen.lines }
            c.start(queue: .global())
            @Sendable func read() {
                c.receiveMessage { data, _, _, error in
                    guard error == nil else { return }
                    if n == 1, data?.count == 640 { c.cancel(); return }
                    if n == 2, let data { seen.lock.withLock { seen.bytes += data.count } }
                    read()
                }
            }
            read()
        }
        server.start(queue: .global())
        for _ in 0..<750 where (server.port?.rawValue ?? 0) == 0 { try await Task.sleep(for: .milliseconds(20)) }
        let before = OwnEars.tries
        defer { OwnEars.tries = before }
        OwnEars.tries = [0.3, 0.3, 0.3]
        let ears = OwnEars(OwnKeys(given("claude"))!, session: URLSession(configuration: .ephemeral), at: "ws://127.0.0.1:\(server.port!.rawValue)/")
        var lost = false
        ears.onLost = { lost = true }
        ears.open()
        ears.hear(Data(count: 640))
        for _ in 0..<60 { try await Task.sleep(for: .milliseconds(20)); ears.hear(Data(count: 1280)) }
        for _ in 0..<250 where seen.lock.withLock({ seen.bytes }) < 50 * 1280 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(seen.lock.withLock { seen.lines } == 2 && seen.lock.withLock { seen.bytes } >= 50 * 1280 && !lost)
        ears.close()
    }

    @Test func whatWasntFinalIsHeardAgainAndNothingTwice() async throws {
        let p = NWParameters.tcp
        p.defaultProtocolStack.applicationProtocols.insert(NWProtocolWebSocket.Options(), at: 0)
        let server = try NWListener(using: p, on: .any)
        defer { server.cancel() }
        final class Seen: @unchecked Sendable { let lock = NSLock(); var lines = 0, first = 0, again: [UInt8] = [] }
        let seen = Seen()
        server.newConnectionHandler = { c in
            let n = seen.lock.withLock { () -> Int in seen.lines += 1; return seen.lines }
            c.start(queue: .global())
            @Sendable func say(_ text: String, _ then: @escaping @Sendable () -> Void) {
                c.send(content: Data(text.utf8), contentContext: .init(identifier: "t", metadata: [NWProtocolWebSocket.Metadata(opcode: .text)]), completion: .contentProcessed { _ in then() })
            }
            @Sendable func read() {
                c.receiveMessage { data, _, _, error in
                    guard error == nil, let data else { return }
                    if n == 2 { seen.lock.withLock { seen.again += data } }
                    if n == 1, seen.lock.withLock({ seen.first += data.count; return seen.first == 20 * 1280 }) {
                        say(#"{"type":"Results","is_final":true,"start":0.0,"duration":0.4,"channel":{"alternatives":[{"transcript":"Open the"}]}}"#) {
                            say(#"{"type":"Results","is_final":false,"start":0.4,"duration":0.4,"channel":{"alternatives":[{"transcript":"door"}]}}"#) { DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { c.cancel() } }
                        }
                    }
                    read()
                }
            }
            read()
        }
        server.start(queue: .global())
        for _ in 0..<750 where (server.port?.rawValue ?? 0) == 0 { try await Task.sleep(for: .milliseconds(20)) }
        let ears = OwnEars(OwnKeys(given("claude"))!, session: URLSession(configuration: .ephemeral), at: "ws://127.0.0.1:\(server.port!.rawValue)/")
        ears.open()
        for n in 0..<20 { ears.hear(Data(repeating: UInt8(n), count: 1280)) }
        for _ in 0..<500 where seen.lock.withLock({ seen.again.count }) < 10 * 1280 { try await Task.sleep(for: .milliseconds(20)) }
        let again = seen.lock.withLock { seen.again }
        #expect(again.count == 10 * 1280 && again.first == 10 && again.last == 19)
        ears.close()
    }

    @Test func aFailedMicrophoneIsSaidAndASilentOneDoesntBlock() async throws {
        let audio = AudioIO(), began = ContinuousClock.now
        audio.start(listening: false)
        #expect(ContinuousClock.now - began < .milliseconds(800) && !audio.hearing && !audio.broken)
        audio.stop()
        #expect(!audio.broken && audio.speaksFor == 0)
    }

    @Test func aShortLineStopsToo() async throws {
        let own = Alone()
        own.session = Company.session { _, _ in (401, Data()) }
        own.use(OwnKeys(given("claude", ["answers": true]))!)
        var played = 0, state = ""
        own.plainly = { _, _ in AsyncStream { line in Task { for _ in 0..<40 { line.yield(Data(count: 4800)); try? await Task.sleep(for: .milliseconds(20)) }; line.finish() } } }
        own.onSound = { played += $0.count }
        own.onWords = { if let e = $0["event"] as? [String: Any], let s = e["state"] as? String { state = s } }
        own.open()
        own.type("Eevee", spoken: true)
        for _ in 0..<500 where played == 0 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(state == "speaking")
        own.interrupt()
        let then = played
        try await Task.sleep(for: .milliseconds(300))
        #expect(played == then)
        own.shut()
        own.forget()
    }

    @Test func callingAgainAfterNobodyAnsweredDoesntStopTheApp() {
        #expect(PhoneModel.lead(50, 240) == 0 && PhoneModel.lead(0, 240) == 0 && PhoneModel.lead(250, 100) == 38 && PhoneModel.lead(250, nil) == 188)
    }
}
