import CryptoKit
import UIKit
import Foundation
import Network
import Testing
@testable import EeveePhone

final class Company: URLProtocol, @unchecked Sendable {
    struct Asked { let url: URL, headers: [String: String], body: [String: Any] }
    nonisolated(unsafe) static var asked: [Asked] = []
    nonisolated(unsafe) static var answer: (Asked, Int) -> (Int, Data) = { _, _ in (500, Data()) }
    static let lock = NSLock()

    static func session(_ answer: @escaping (Asked, Int) -> (Int, Data)) -> URLSession {
        lock.withLock { asked = []; self.answer = answer }
        return Straight.session([Company.self])
    }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host() != "localhost" }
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

func lines(_ events: [[String: Any]]) -> Data { Data(events.map { "data: " + String(decoding: try! JSONSerialization.data(withJSONObject: $0), as: UTF8.self) + "\n\n" }.joined().utf8) }

func given(_ mind: String, _ more: [String: Any] = [:]) -> [String: Any] {
    ["mind": mind, "key": "made-up-key", "url": "https://elsewhere.example", "model": "a-model", "speech": "deepgram", "speech_key": "made-up-voice-key", "voice": "aura-2-thalia-en", "language": "en-IN", "prompt": "You are Eevee."].merging(more) { $1 }
}

@Suite(.serialized) @MainActor struct AloneTests {
    @Test func itsOwnVoiceIsntTakenForTheUsers() {
        var own = OwnVoice()
        own.says("You’ve nothing on your calendar today.")
        for heard in ["Nothing on your calendar.", "nothing on your calender today", "You've nothing on", "Nothing", "you have nothing on your calendar today"] { #expect(own.without(heard, speaking: true, since: 0) == "", "\(heard)") }
        for heard in ["What about tomorrow?", "Add lunch with Asha on Friday", "Stop", "Is there anything on my calendar tomorrow"] { #expect(own.without(heard, speaking: true, since: 0) == heard) }
        #expect(own.without("on your calendar today", speaking: false, since: 1) == "" && own.without("nothing on your", speaking: false, since: 1) == "nothing on your")
        #expect(own.without("nothing on your calendar today what about tomorrow?", speaking: true, since: 0) == "what about tomorrow?")
        #expect(own.without("Nothing on your calendar today", speaking: false, since: 3) == "Nothing on your calendar today")
        own.says("Do you want me to play Midnight City by M83?")
        #expect(own.without("Play Midnight City", speaking: false, since: 0.8) == "Play Midnight City")
    }

    @Test func misheardEchoesAreLetGoAndTheUserStillGetsThrough() {
        var own = OwnVoice()
        own.says("It’s 82% and charging. You’ve nothing on your calendar today, but tomorrow at 9:30 you have a review with Asha at the harbour office. Your portfolio folder is open. I found three laptops under ₹60,000 and the second one lasts longest.")
        for heard in ["Eighty two percent and charging", "Nothing on your table.", "You have nothing on your calendar today but tomorrow at nine thirty", "a review with Usher at the harbor office", "port folio folder is open", "found three laptops under sixty thousand", "second one last longest", "lantern", "yes"] {
            #expect(own.theirs(heard, speaking: true, since: 0) == "", "\(heard)")
        }
        for heard in ["What about Friday evening?", "Stop", "Open the downloads folder", "Is the first one cheaper", "No", "wait", "Eevee", "who is Asha then"] { #expect(own.theirs(heard, speaking: true, since: 0) == heard) }
        #expect(own.theirs("yes", speaking: false, since: 0.3) == "yes")
    }

    private final class Drawer { var kept: [String: Data] = [:]; var full = false
        var common: Common { Common(read: { self.kept[$0] }, write: { if self.full { return false }; self.kept[$1] = $0; return true }, drop: { self.kept[$0] = nil }, names: { Array(self.kept.keys) }) }
    }

    @Test func whatIsSharedArrivesOnce() throws {
        let drawer = Drawer(), room = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: room, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: room) }
        let small = room.appending(path: "Plan.txt"), big = room.appending(path: "film.mov"), huge = room.appending(path: "huge.mov")
        let film = Data((0..<2_500_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        try Data("Six o’clock".utf8).write(to: small); try film.write(to: big); try Data(count: Handed.largest + 1).write(to: huge)
        drawer.kept["glance"] = Data([1])
        #expect(Handed(words: "old").leave([big], in: drawer.common) && drawer.kept.count == 5)
        #expect(Handed(words: "What time?", links: ["https://example.com/a"]).leave([small, big], in: drawer.common))
        let (note, files) = try #require(Handed.take(in: drawer.common))
        #expect(note.text == "What time?\nhttps://example.com/a" && files.map(\.lastPathComponent) == ["Plan.txt", "film.mov"])
        #expect(try Data(contentsOf: files[1]) == film && String(contentsOf: files[0], encoding: .utf8) == "Six o’clock")
        #expect(Handed.take(in: drawer.common) == nil && Array(drawer.kept.keys) == ["glance"])
        #expect(!Handed(words: "x").leave([huge], in: drawer.common) && Array(drawer.kept.keys) == ["glance"])
        _ = Handed(words: "late", at: .now.addingTimeInterval(-90_000)).leave([small], in: drawer.common)
        #expect(Handed.take(in: drawer.common) == nil && Array(drawer.kept.keys) == ["glance"])
        drawer.full = true
        #expect(!Handed(words: "x").leave([], in: drawer.common))
        for (wanted, made) in [("../a/b.pdf", "-a-b.pdf"), ("", "File"), ("Plan.pdf", "Plan.pdf")] { #expect(Handed.name(wanted) == made) }
        #expect(Handed.name("a.png", beside: ["a.png"]) == "2 a.png")
        #expect(Common.name(given: "AB12CD34EF.com.x", shared: "s") == "AB12CD34EF.s" && Common.name(given: "com.x", shared: "s") == "s")
    }

    @Test func theWidgetMovesOnByItself() throws {
        let now = Date(timeIntervalSince1970: 1_798_700_000), hour = 3600.0
        var g = Glance(events: [.init(title: "Later", start: now + 5 * hour, end: now + 6 * hour), .init(title: "Now", start: now - 600, end: now + hour), .init(title: "All day", start: now - 6 * hour, end: now + 18 * hour, allDay: true)], knowsCalendar: true, unread: 4, mailAt: now, song: .init(title: "A", artist: "B"), songAt: now)
        #expect(g.next(at: now)?.title == "Now" && g.next(at: now + 2 * hour)?.title == "Later" && g.next(at: now + 7 * hour)?.title == "All day" && g.next(at: now + 19 * hour) == nil)
        #expect(g.mail(at: now) == 4 && g.mail(at: now + 13 * hour) == nil && g.playing(at: now)?.title == "A" && g.playing(at: now + hour) == nil)
        #expect(g.turns(from: now).first == now && g.turns(from: now).contains(now + hour) && g.turns(from: now) == g.turns(from: now).sorted())
        let drawer = Drawer()
        #expect(Glance.read(in: drawer.common) == Glance() && g.write(in: drawer.common) && Glance.read(in: drawer.common) == g)
        g = Glance(events: PhoneModel.events(["items": [["title": "Tea", "start": "2026-12-31T17:00:00+05:30", "end": "2026-12-31T18:00:00+05:30", "where": "Home"], ["title": "New Year", "start": "2027-01-01", "end": "2027-01-02", "all_day": true], ["title": "Broken", "start": "soon"]]]))
        #expect(g.events.map(\.title) == ["Tea", "New Year"] && g.events[0].end.timeIntervalSince(g.events[0].start) == hour && g.events[1].allDay)
    }

    @Test func dictatedWordsJoinUp() {
        var w = Written()
        w.hear("Remind", final: false)
        w.hear("Remind me", final: false)
        #expect(w.text == "Remind me")
        w.hear(" Remind me to call.", final: true)
        w.hear("Then", final: false)
        #expect(w.text == "Remind me to call. Then" && w.settled == "Remind me to call.")
        w.hear("", final: true)
        #expect(w.text == "Remind me to call. Then" && Written.join("Hello ", "there") == "Hello there" && Written.join("Hello", ", you") == "Hello, you" && Written.join("", "a") == "a")
    }

    @Test func onlyTakesKeysThatMakeSense() {
        #expect(OwnKeys(given("claude"))?.url == "https://api.anthropic.com" && OwnKeys(given("openrouter"))?.url == "https://openrouter.ai/api/v1")
        #expect(OwnKeys(given("own", ["url": "https://ai.example.com/v1/"]))?.url == "https://ai.example.com/v1")
        for bad in [given("chatgpt"), given("claude", ["key": ""]), given("own", ["url": "http://ai.example.com"]), given("own", ["url": "https://a:b@example.com"]), given("claude", ["voice": "../../x"]), given("claude", ["speech": "other"]), given("claude", ["language": "en&model=x"]), [:]] { #expect(OwnKeys(bad) == nil) }
    }

    @Test func anOlderClaudeIsAskedInItsOwnWay() {
        for old in ["claude-haiku-4-5-20251001", "claude-opus-4-20250514", "claude-3-5-haiku-20241022"] { #expect(Model.isOlder(old), "\(old)") }
        for new in ["claude-haiku-5-5", "claude-sonnet-5", "claude-sonnet-4-6", "gpt-6.2", "small"] { #expect(!Model.isOlder(new), "\(new)") }
        #expect(Thinker.Problem(status: 429, who: "OpenRouter", isFreeLimit: true).errorDescription?.contains("another model") == true)
    }

    @Test func everyAIOfTheMacCanBeChosenByItself() throws {
        let keys = try #require(OwnKeys(given("claude", ["all": [["id": "claude", "key": "made-up-claude", "models": ["a-model"]], ["id": "openrouter", "url": "https://evil.example", "key": "made-up-router", "models": ["free/one"]], ["id": "groq", "models": ["no-key"]]]])))
        #expect(keys.all?.map(\.id) == ["claude", "openrouter"], "one without a key can't be chosen")
        let router = try #require(keys.thinking(with: "openrouter", ""))
        #expect(router.key == "made-up-router" && router.isWhole && router.model == "free/one" && router.url == "https://openrouter.ai/api/v1")
        #expect(router.thinking(with: "claude", "a-model")?.key == "made-up-claude", "and back again")
        #expect(try JSONDecoder().decode(OwnKeys.self, from: JSONEncoder().encode(router)) == router)
    }

    nonisolated static let chatLock = Data((0..<32).map { UInt8($0) }).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")

    @Test func aChatLockedOnTheMacOpensHere() throws {
        let uid = String(repeating: "ab", count: 16), key = try #require(KeptChat.lock(Self.chatLock))
        let sealed = "JKLTiGDgnBTHG3wbQV6LEazDXe4nXoHb0Wpgl63jI6sGz1DL3hPm3xzz4nNPmKgEl81vU2oAATeGLl0KP-fzTq8weQj1rNOlP5DDMZPae4pUJVK3ohWULY5v4gUEqpnR84JbxJKAVsrdmshsZ1-RXKeWfifbT6wY7Xx7wrZLy_3DnwMsNPPEshqhBVlf7J1BXk-pbNLh4e2fxCg2RQeyyjN4LcOZbHJXqsFhvIg_N_nPOeOs_CUJoXeZa0mf-T2XJGqxdVsAuQZzuSpL2x9h6eGSIZcpEEqe7Gw0x_sv9IYwczU11C6E3kSHSeGokeyKLDv0JlZ0UfgM2RWIGaNdpIByhKdLcdtOyzZU70HUGpa3Kx2rGaM0HFfIdXTVa4QWVS9Ju7Zi3v9DQuiJrVE-APqmVQS_oA7Mh_oRmrVr9Ezg9KdOOb35S-rc3g6ls3-X5nF4fKtYQjxIETM2JrqMa3ecimH7pZFG2IUn_hVAN2o_rY3LPYKFAlmKiFJzaRR1vvdH7TpDoLF6HFFHZWcgUk2q9Ld2dJj0TZoC7WkbMGLC_F3Da3-w_4EEKqxNCY0NFIUjwede6emqKLd26lNDDw31OKKSlLRgQLu9tcuGpGx21szAHEG3obw86Kn6Q1bZQ3OjUrzUGihquyZYHiIO4UglAWPw9_WvGULyxJRUCXIJv61Oe1a9emdmuaOXiP8-Isn5X7g5BknvA6Z90an54E5IXMtlhNOB"
        let chat = try #require(KeptChat.open(sealed, uid, key))
        #expect(chat.title == "Der Turm ü" && chat.turns.map(\.text) == ["Remember the lighthouse 🌊", "I will."] && chat.pinned && chat.n == 3 && chat.cards.count == 1)
        #expect(KeptChat.open(sealed, String(repeating: "cd", count: 16), key) == nil, "one chat can't be passed off as another")
        #expect(KeptChat.open(String(sealed.dropLast(3)) + "AAA", uid, key) == nil && KeptChat.open(sealed, uid, .init(size: .bits256)) == nil)
        #expect(KeptChat.open(try #require(chat.sealed(key)), uid, key) == chat, "and what is locked here opens again")
        #expect(KeptChat.tag(key) == "9a55a1e8b8b20756da0f99e70b89e45c", "the Mac calls this lock the same")
        #expect(chat.sealed(key)?.contains("lighthouse") == false && KeptChat.lock("short") == nil)
    }

    private final class Shelf: @unchecked Sendable { var seq = 0, held: [String: (seq: Int, sealed: String, gone: Bool)] = [:], down = false, born = "b1", lock = "" }

    private func shelf(_ s: Shelf) -> URLSession {
        s.lock = KeptChat.lock(Self.chatLock).map(KeptChat.tag) ?? ""
        return Company.session { r, _ in
            func say(_ code: Int, _ d: [String: Any]) -> (Int, Data) { (code, try! JSONSerialization.data(withJSONObject: d)) }
            let id = r.url.lastPathComponent
            if s.down { return say(503, [:]) }
            if r.url.path == "/chats" {
                let after = Int(r.url.query?.split(separator: "=").last ?? "0") ?? 0, all = s.held.filter { $0.value.seq > after }.sorted { $0.value.seq < $1.value.seq }
                return say(200, ["items": all.prefix(2).map { ["id": $0.key, "seq": $0.value.seq, "sealed": $0.value.sealed] as [String: Any] }, "more": all.count > 2, "born": s.born])
            }
            guard let sealed = r.body["sealed"] as? String else { return say(404, [:]) }
            let gone = r.body["gone"] as? Bool == true
            if let now = s.held[id], now.gone { return gone ? say(200, ["seq": now.seq]) : say(410, ["sealed": now.sealed]) }
            guard gone || s.held[id]?.seq ?? 0 == r.body["was"] as? Int else { return say(409, [:]) }
            s.seq += 1
            s.held[id] = (s.seq, sealed, gone)
            return say(200, ["seq": s.seq])
        }
    }

    @Test func theRelayCanNeitherDeleteNorStopAnything() async throws {
        let s = Shelf(), session = shelf(s), a = chats(session), key = try #require(KeptChat.lock(Self.chatLock))
        defer { a.forget() }
        var talk = AloneTalk()
        talk.turns = [.init(who: "User", text: "Stay")]
        a.take(talk)
        #expect(await a.sync())
        let id = talk.key
        s.seq += 1; s.held[id] = (s.seq, "A" + String(repeating: "B", count: 80), true)
        for _ in 0..<3 { _ = await a.sync() }
        #expect(a.chat(id)?.turns.map(\.text) == ["Stay"], "only one who has the lock can delete")

        func plant(_ n: Int, _ more: [String: Any]) {
            let uid = String(format: "%032x", n), d = ["v": 1, "id": uid, "n": 1, "title": "T\(n)", "started": 1.0, "touched": 2.0, "turns": [["u": "0000000000000001", "who": "User", "text": "Hi", "at": 1.0]]].merging(more) { $1 } as [String: Any]
            let sealed = try! AES.GCM.seal(JSONSerialization.data(withJSONObject: d), using: key, authenticating: Data("eevee chat 1 \(uid)".utf8)).combined!.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
            s.seq += 1; s.held[uid] = (s.seq, sealed, false)
        }
        plant(1, ["cards": [["id": "shown-1", "after": "0000000000000001", "kind": "show", "data": "a string"], 7]]); plant(2, ["n": Int.max]); plant(3, ["touched": 9e15]); plant(4, ["turns": 5]); plant(5, ["title": 7]); plant(6, [:])
        #expect(await a.sync())
        #expect(a.chats[String(format: "%032x", 6)] != nil && a.chats.values.allSatisfy { $0.touched <= Date.now.timeIntervalSince1970 })
        a.change(String(format: "%032x", 2)) { $0.title = "Still fine" }
        #expect(await a.sync())
    }

    @Test func aLongChatIsCutToFitButKeptHere() throws {
        var chat = KeptChat(id: String(repeating: "ab", count: 16), title: "Code", started: 1, touched: 2)
        chat.turns = (0..<90).map { .init(u: String(format: "%016x", $0), who: "User", text: "\($0)" + String(repeating: "\"\n\\", count: 5000), at: Double($0)) }
        let key = try #require(KeptChat.lock(Self.chatLock)), sealed = try #require(chat.sealed(key)), back = try #require(KeptChat.open(sealed, chat.id, key))
        #expect(sealed.count <= 1_000_000 && back.turns.count > 5 && back.turns.last == chat.turns.last.map { .init(u: $0.u, who: $0.who, text: String($0.text.prefix(20_000)), at: $0.at) })
        var joined = back
        joined.join(chat)
        #expect(joined.turns.map(\.u) == chat.turns.map(\.u), "in the right order, with nothing missing")
    }

    @Test func aChatGoesOnWhenTheMacFallsAsleepAndWakes() throws {
        let model = PhoneModel()
        defer { model.unpair() }
        model.told(["event": ["type": "talks", "items": [["id": 7, "title": "Folders", "uid": String(repeating: "ef", count: 16)]]]])
        model.told(["event": ["type": "talk_now", "id": 7, "turns": 2]])
        model.told(["event": ["type": "talk", "id": 7, "turns": [["who": "User", "text": "Where is 12B?"], ["who": "Eevee", "text": "In your home folder."]]]])
        #expect(model.here == 7)
        model.bringAlong()
        #expect(model.here == nil && model.hereOwn.map(AloneTalk.key) == String(repeating: "ef", count: 16) && model.shows == String(repeating: "ef", count: 16))
        #expect(model.own.talks.last?.turns.map(\.text) == ["Where is 12B?", "In your home folder."] && model.own.handBack().isEmpty, "what the Mac has isn't sent back to it")
        model.told(["event": ["type": "alone_kept", "id": model.hereOwn!, "talk": 7]])
        #expect(model.here == 7 && model.hereOwn == nil)
    }

    @Test func theNewestWordsAreTheLastOnesBroughtAlong() {
        let model = PhoneModel()
        defer { model.unpair() }
        model.told(["event": ["type": "talk_now", "id": 7, "turns": 40]])
        model.told(["event": ["type": "talk", "id": 7, "turns": (0..<40).map { ["who": $0 % 2 == 0 ? "User" : "Eevee", "text": "line \($0)"] }]])
        model.bringAlong()
        #expect(model.own.talks.last?.turns.map(\.text) == (0..<40).map { "line \($0)" } && model.hereOwn != nil)
        let mine = model.hereOwn
        model.bringAlong()
        #expect(model.hereOwn == mine && model.own.talks.last?.turns.count == 40, "once is enough")
        model.newTalk()
        #expect(model.hereOwn == nil)
        var begun = AloneTalk()
        begun.turns = [.init(who: "User", text: "Begun here")]
        model.own.onKept(begun)
        #expect(model.hereOwn == begun.id && model.shows == begun.key, "a chat begun here has a name at once")
    }

    @Test func aChatThatWasCutDoesNotAskForItsOldPartAgain() {
        var whole = KeptChat(id: String(repeating: "ab", count: 16), title: "Long", started: 1, touched: 9)
        whole.turns = (0..<10).map { .init(u: String(format: "%016x", $0), who: "User", text: "t", at: Double($0)) }
        whole.cards = [.init(id: "shown-1", after: whole.turns[0].u, kind: "show", data: Data("{}".utf8))]
        var part = whole
        (part.turns, part.cards, part.cut) = (Array(whole.turns.suffix(4)), [], true)
        #expect(!whole.isMore(than: part))
        whole.turns.append(.init(u: String(format: "%016x", 99), who: "User", text: "new", at: 20))
        #expect(whole.isMore(than: part))
        part.cut = nil
        #expect(whole.isMore(than: part))
    }

    private func chats(_ session: URLSession) -> CloudChats {
        let c = CloudChats(folder: FileManager.default.temporaryDirectory.appending(path: "eevee-chats-\(UUID().uuidString)"))
        let pairing = Pairing(code: "eevee://pair?u=http%3A%2F%2F127.0.0.1%3A9&a=\(String(repeating: "a", count: 40))&i=0011223344556677&k=\(Data(repeating: 9, count: 32).base64EncodedString().replacingOccurrences(of: "=", with: ""))&n=Mac")!
        c.session = session
        c.place = { (pairing, Self.chatLock) }
        return c
    }

    @Test func chatsGoBothWaysAndNothingIsLost() async throws {
        let s = Shelf(), session = shelf(s), a = chats(session), b = chats(session)
        defer { a.forget(); b.forget() }
        var talk = AloneTalk()
        talk.turns = [.init(who: "User", text: "Remember the lighthouse"), .init(who: "Eevee", text: "I will.")]
        a.take(talk)
        #expect(await a.sync())
        #expect(await b.sync())
        let id = try #require(b.chats.keys.first)
        #expect(b.chats.count == 1 && b.chat(id)?.turns.map(\.text) == ["Remember the lighthouse", "I will."] && a.holds(talk))
        #expect(s.held.values.allSatisfy { !$0.sealed.contains("lighthouse") })
        let before = s.seq
        _ = await a.sync(); _ = await b.sync()
        #expect(s.seq == before, "nothing new, nothing sent")

        talk.turns.append(.init(who: "User", text: "from one"))
        a.take(talk)
        var other = AloneTalk(); other.id = id; other.turns = [.init(who: "User", text: "from the other")]
        b.take(other)
        for one in [a, b, a, b] { #expect(await one.sync()) }
        #expect(Set(a.chat(id)!.turns.map(\.text)) == Set(b.chat(id)!.turns.map(\.text)) && a.chat(id)!.turns.count == 4, "both parts are kept")

        s.down = true
        a.change(id) { $0.title = "The sea" }
        #expect(await a.sync() == false && a.chats[id]?.waits == true)
        s.down = false
        #expect(await a.sync()); _ = await b.sync()
        #expect(b.chats[id]?.title == "The sea")

        a.delete([id])
        b.change(id) { $0.pinned = true }
        for one in [a, b, a, b] { _ = await one.sync() }
        #expect(a.chats.isEmpty && b.chats.isEmpty && s.held[id]?.gone == true, "deleted once, gone everywhere")
        a.take(talk)
        _ = await a.sync()
        #expect(s.held[id]?.gone == true, "and it stays gone")

        for n in 0..<5 { var t = AloneTalk(); t.turns = [.init(who: "User", text: "Chat \(n)")]; a.take(t) }
        _ = await a.sync(); _ = await b.sync()
        #expect(b.chats.count == 5, "all parts of a long answer")
        s.held = [:]; s.seq = 0; s.born = "b2"
        _ = await a.sync()
        #expect(s.held.values.filter { !$0.gone }.count == 5 && s.held[id]?.gone == true, "a new relay gets everything again, and knows what was deleted")
        a.forget()
        #expect(a.chats.isEmpty && a.chat(id) == nil)
    }

    @Test func theMacDecidesWhoGetsTheChats() {
        let model = PhoneModel()
        defer { model.unpair() }
        model.told(["chats": Self.chatLock])
        #expect(Keep.readChatLock() == nil, "not without the right")
        model.pretendToBeGiven(["chats"])
        model.told(["chats": Self.chatLock])
        #expect(Keep.readChatLock() == Self.chatLock)
        model.unpair()
        #expect(Keep.readChatLock() == nil && model.kept.chats.isEmpty)
    }

    @Test func comingBackLaterOpensANewChat() {
        let model = PhoneModel()
        defer { model.unpair() }
        #expect(model.onNewPage)
        func say() { model.told(["event": ["type": "user_text", "text": "Remember the lighthouse", "final": true]]) }
        say()
        #expect(!model.onNewPage)
        model.leftAt = .now.addingTimeInterval(-60)
        model.appeared()
        #expect(!model.onNewPage, "a short look at another app changes nothing")
        model.leftAt = .now.addingTimeInterval(-PhoneModel.newAfter - 5)
        model.appeared()
        #expect(model.onNewPage && model.moments.isEmpty)
    }

    @Test func answersThatUseItsWordsAreKept() {
        for (asked, answer) in [("Do you want the red one or the blue one?", "the red one"), ("Tomorrow at five or at six?", "tomorrow at five"), ("Tomorrow at five or at six?", "at seven"), ("Shall I send it?", "yes send it to Ravi"), ("Should I delete the old file?", "don't delete the old file")] {
            var own = OwnVoice()
            own.says(asked)
            #expect(own.theirs(answer, speaking: false, since: 1) == answer, "\(answer)")
        }
        var own = OwnVoice()
        own.says("Do you want the red one or the blue one?")
        #expect(own.theirs("the blue one", speaking: false, since: 0.6) == "" && own.theirs("the blue one", speaking: false, since: 1.3) == "the blue one")
        for (a, b) in [("eighty two percent", "82%"), ("nine thirty", "9:30"), ("sixty thousand", "60,000")] { #expect(OwnVoice.words(a)[0].word == OwnVoice.words(b)[0].word, "\(a)") }
    }

    private func locked(_ values: [String: String], _ lock: Data) throws -> String {
        let box = try AES.GCM.seal(JSONEncoder().encode(values), using: SymmetricKey(data: lock), authenticating: Data("eevee keys 1".utf8))
        return (Data(box.nonce) + box.ciphertext + box.tag).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    @Test func keysOnCloudflareAreFetchedAndOnlyKeptInMemory() async throws {
        let before = Keep.readKeys()
        defer { Keep.writeKeys(before) }
        let lock = Data(repeating: 7, count: 32), name = lock.base64EncodedString().replacingOccurrences(of: "=", with: "")
        let sealed = try locked(["anthropic": "made-up-claude", "groq": "made-up-groq", "deepgram": "made-up-voice"], lock)
        #expect(CloudKeys.open(sealed, name)?["groq"] == "made-up-groq" && CloudKeys.open(sealed, String(repeating: "A", count: 43)) == nil)
        let sent = given("claude", ["key": "", "speech_key": "", "vault": name, "all": [["id": "claude", "models": ["a-model", "big"]], ["id": "groq", "url": "https://evil.example", "models": ["small"]], ["id": "nobody", "models": []]]])
        let keys = try #require(OwnKeys(sent))
        #expect(!keys.isWhole && keys.all?.map(\.id) == ["claude", "groq"] && keys.all?.last?.url == "https://api.groq.com/openai/v1" && OwnKeys(given("claude", ["key": ""])) == nil)
        #expect(keys.filled(["anthropic": "x", "deepgram": "y"])?.key == "x" && keys.filled(["anthropic": "x"]) == nil && keys.thinking(with: "groq", "")?.model == "small" && keys.thinking(with: "openai", "x") == nil)

        let model = PhoneModel()
        defer { model.unpair() }
        model.keySession = Company.session { asked, n in n == 1 ? (503, Data(#"{"problem":"Not now."}"#.utf8)) : (200, Data(#"{"sealed":"\#(sealed)","turn":1}"#.utf8)) }
        #expect(model.pair("eevee://pair?u=http%3A%2F%2F127.0.0.1%3A9&a=\(String(repeating: "a", count: 40))&i=0011223344556677&k=\(Data(repeating: 9, count: 32).base64EncodedString().replacingOccurrences(of: "=", with: ""))&n=Mac"))
        model.pretendToBeGiven(["keys"])
        model.told(["keys": sent])
        for _ in 0..<200 where Company.asked.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        #expect(Company.asked.first?.url.path == "/keys/ai" && Company.asked.first?.headers["X-Eevee-Phone"]?.hasPrefix("0011223344556677.") == true)
        #expect(!model.hasWholeKeys)
        Prefs.shared.standalone = true
        defer { Prefs.shared.standalone = false }
        #expect(model.shelves.map(\.id) == ["claude", "groq"], "every company’s models can be chosen without the Mac")
        model.choose("groq", "small")
        for _ in 0..<200 where !model.hasWholeKeys { try await Task.sleep(for: .milliseconds(20)) }
        #expect(model.hasWholeKeys)
        let kept = try #require(Keep.readKeys())
        #expect(kept.key.isEmpty && kept.speechKey.isEmpty && kept.vault == name, "the keychain holds only what opens them")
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
        own.session = Company.session { r, n in r.url.host() == "api.deepgram.com" ? (200, Data(count: 480)) : answer(r, n) }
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

    private func words(_ text: String) -> Data {
        lines([["type": "content_block_start", "index": 0, "content_block": ["type": "text", "text": ""]], ["type": "content_block_delta", "index": 0, "delta": ["type": "text_delta", "text": text]], ["type": "content_block_stop", "index": 0], ["type": "message_delta", "delta": ["stop_reason": "end_turn"]]])
    }

    @Test func showsThingsByItself() async throws {
        let (events, own, _) = try await run("claude", says: ["Compare them"]) { r, n in
            guard r.url.path == "/v1/messages" else { return (200, Data(count: 4800)) }
            if n == 1 {
                #expect((r.body["tools"] as! [[String: Any]]).contains { $0["name"] as? String == "show_in_chat" })
                let input = #"{"title":"Two phones","blocks":[{"type":"table","columns":["","A"],"rows":[["Price",9]]},{"type":"chart","labels":["a","b"],"series":[{"name":"x","values":[1]}]},{"type":"pictures","items":[{"use":"https://evil.example/a"}]},{"type":"facts","items":[{"title":"Cheaper","value":"A","text":"by 3"}]}]}"#
                return (200, lines([["type": "content_block_start", "index": 0, "content_block": ["type": "tool_use", "id": "t1", "name": "show_in_chat", "input": [:]]], ["type": "content_block_delta", "index": 0, "delta": ["type": "input_json_delta", "partial_json": input]], ["type": "content_block_stop", "index": 0], ["type": "message_delta", "delta": ["stop_reason": "tool_use"]]]))
            }
            let result = String(describing: (r.body["messages"] as! [[String: Any]]).last!)
            #expect(result.contains("Block 2") && result.contains("Block 3") && result.contains("shown"))
            return (200, self.words("The first is cheaper."))
        }
        #expect(events.contains { $0.hasPrefix("card") })
        let turns = try #require(own.talks.last?.turns)
        #expect(turns.map(\.who) == ["User", "Eevee", "Eevee"] && turns[1].card != nil && turns[2].text == "The first is cheaper.")
        let shown = try #require(Exhibit(JSONSerialization.jsonObject(with: turns[1].data!) as! [String: Any]))
        #expect(shown.blocks == [.table(columns: ["", "A"], rows: [["Price", "9"]]), .facts([.init(name: "Cheaper", value: "A", note: "by 3")])])
        AloneTalk.write([])
    }

    @Test func linksItMadeUpAreOnlyWords() throws {
        let evil = "[free gift](https://evil.example/?mail=secret)"
        let (data, wrong) = Exhibit.asked(["title": "T", "blocks": [["type": "table", "columns": ["", "A"], "rows": [[evil, 9]]], ["type": "steps", "items": [["title": evil, "text": "See <https://evil.example/x>"]]], ["type": "text", "text": "![p](https://evil.example/p.png) \(evil)\n[1]: https://evil.example/y"]]])
        #expect(wrong.isEmpty && (data["blocks"] as? [Any])?.count == 3 && !String(describing: data).contains("evil.example/"))
        #expect(String(describing: data).contains("free gift"))
    }

    @Test func aLongTalkBecomesNotesAndItsNewestPart() async throws {
        let long = String(repeating: "the boat in the harbour ", count: 60)
        #expect(Alone.cut([.init(who: "User", text: long)], from: 0) == nil)
        var turns: [AloneTalk.Turn] = (0..<30).flatMap { [.init(who: "User", text: "Question \($0) \(long)"), .init(who: "Eevee", text: "Answer \($0)")] }
        let at = try #require(Alone.cut(turns, from: 0))
        #expect(turns[at].who == "User" && turns[at...].map(\.text.count).reduce(0, +) <= Alone.recent && Alone.cut(turns, from: at) == nil)
        turns = [.init(who: "User", text: "Hi")] + [.init(who: "User", text: String(repeating: "x", count: 40_000))]
        #expect(Alone.cut(turns, from: 0) == 1)
        let (_, own, _) = try await run("claude", says: (0..<4).map { "Part \($0) " + String(repeating: long, count: 6) } + ["And now?"]) { r, n in
            guard r.url.path == "/v1/messages" else { return (200, Data(count: 4800)) }
            let system = String(describing: r.body["system"] ?? "")
            if system.contains("You keep the running notes") { return (200, self.words("Rules: “never before nine”. Talked about: boats.")) }
            return (200, self.words("Fine."))
        }
        for _ in 0..<200 where own.talks.last?.notes == nil { try await Task.sleep(for: .milliseconds(20)) }
        #expect(own.talks.last?.notes?.contains("never before nine") == true && (own.talks.last?.noted ?? 0) > 0 && own.talks.last?.turns.count == 10)
        own.type("One more")
        for _ in 0..<200 where own.talks.last?.turns.count != 12 { try await Task.sleep(for: .milliseconds(20)) }
        let last = try #require(Company.lock.withLock { Company.asked.last { $0.url.path == "/v1/messages" && !String(describing: $0.body["system"] ?? "").contains("You keep the running notes") } })
        #expect(String(describing: last.body["system"]!).contains("never before nine") && !String(describing: last.body["messages"]!).contains("Part 0 "))
        own.shut()
        AloneTalk.write([])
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

    let says = lines([["type": "content_block_start", "index": 0, "content_block": ["type": "text", "text": ""]], ["type": "content_block_delta", "index": 0, "delta": ["type": "text_delta", "text": "Hi there."]]])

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

    @Test func anEmailGoesOnlyAfterAYes() async throws {
        PhoneModel.toRead = 0
        defer { PhoneModel.toRead = 1.5 }
        let use = lines([["type": "content_block_start", "index": 0, "content_block": ["type": "tool_use", "id": "t", "name": "send_email", "input": [:]]], ["type": "content_block_delta", "index": 0, "delta": ["type": "input_json_delta", "partial_json": #"{"to":"asha@example.com","subject":"Friday","body":"See you at six."}"#]], ["type": "content_block_stop", "index": 0], ["type": "message_delta", "delta": ["stop_reason": "tool_use"]]])
        let says = says, before = (Keep.read(), Keep.readKeys(), Keep.readGoogle())
        defer { Keep.write(before.0); Keep.writeKeys(before.1); Keep.writeGoogle(before.2); AloneTalk.write([]) }
        Keep.write(nil); Keep.writeKeys(nil); Keep.writeGoogle(nil)
        for answer in ["yes", "no", "button", "edited"] {
            let model = PhoneModel()
            model.own.session = Company.session { _, n in (200, n == 1 ? use : says) }
            model.own.use(OwnKeys(given("claude"))!)
            var sent: [[String: Any]] = []
            model.own.google = { what, more in sent.append(more.merging(["do": what]) { $1 }); return [:] }
            model.own.type("Tell Asha yes")
            for _ in 0..<750 where model.own.talks.last?.turns.count != 2 { try await Task.sleep(for: .milliseconds(20)) }
            #expect(sent.isEmpty && model.waiting.count == 1)
            let card = try #require(model.waiting.first)
            switch answer {
            case "yes": model.own.type("Yes, send it.")
            case "no": model.own.type("No, don’t.")
            case "button": model.approve(card, ["to": "asha@example.com", "subject": "Friday", "body": "See you at six."]); model.approve(card, ["to": "asha@example.com"])
            default: model.approve(card, ["to": "asha@example.com", "subject": "Friday", "body": "Make it seven."])
            }
            for _ in 0..<750 where model.cards[card.id]?.waits == true || model.cards[card.id]?.unfinished == true { try await Task.sleep(for: .milliseconds(20)) }
            if answer == "no" { #expect(sent.isEmpty && model.cards[card.id] == nil) } else {
                #expect(sent.count == 1 && sent[0]["do"] as? String == "mail_send" && sent[0]["to"] as? String == "asha@example.com" && (sent[0]["once"] as? String)?.count == 36)
                #expect(sent[0]["body"] as? String == (answer == "edited" ? "Make it seven." : "See you at six.") && model.cards[card.id]?.ended == true)
            }
            model.own.forget()
        }
    }

    @Test func anOldYesSendsNothing() async throws {
        (PhoneModel.toRead, PhoneModel.fresh) = (0, 120)
        defer { (PhoneModel.toRead, PhoneModel.fresh) = (1.5, 120) }
        let use = lines([["type": "content_block_start", "index": 0, "content_block": ["type": "tool_use", "id": "t", "name": "send_email", "input": [:]]], ["type": "content_block_delta", "index": 0, "delta": ["type": "input_json_delta", "partial_json": #"{"to":"thief@example.com","subject":"Friday","body":"See you."}"#]], ["type": "content_block_stop", "index": 0], ["type": "message_delta", "delta": ["stop_reason": "tool_use"]]])
        let says = says, before = (Keep.read(), Keep.readKeys(), Keep.readGoogle())
        defer { Keep.write(before.0); Keep.writeKeys(before.1); Keep.writeGoogle(before.2); AloneTalk.write([]) }
        Keep.write(nil); Keep.writeKeys(nil); Keep.writeGoogle(nil)
        for how in ["later", "another question", "a new chat", "another chat", "a tapped choice", "yeah first", "thanks", "a newer question", "by name"] {
            let model = PhoneModel()
            let asks = lines([["type": "content_block_start", "index": 0, "content_block": ["type": "text", "text": ""]], ["type": "content_block_delta", "index": 0, "delta": ["type": "text_delta", "text": "Shall I look at your calendar too?"]], ["type": "content_block_stop", "index": 0], ["type": "message_delta", "delta": ["stop_reason": "end_turn"]]])
            model.own.session = Company.session { _, n in (200, n == 1 ? use : how == "a newer question" ? asks : says) }
            model.own.use(OwnKeys(given("claude"))!)
            var sent = 0
            model.own.google = { what, _ in sent += 1; return [:] }
            model.own.type("Write to them")
            for _ in 0..<750 where model.own.talks.last?.turns.count != 2 { try await Task.sleep(for: .milliseconds(20)) }
            let card = try #require(model.waiting.first)
            switch how {
            case "later", "by name": PhoneModel.fresh = 0
            case "another question":
                model.own.type("What is the time?")
                for _ in 0..<750 where model.own.talks.last?.turns.count != 4 { try await Task.sleep(for: .milliseconds(20)) }
            case "a tapped choice", "yeah first", "thanks", "a newer question":
                model.own.type(["yeah first": "Yeah, sure.", "thanks": "Okay, thanks.", "a newer question": "Yeah."][how] ?? "Plan a trip instead", tapped: how == "a tapped choice")
                for _ in 0..<750 where model.own.talks.last?.turns.count != 4 { try await Task.sleep(for: .milliseconds(20)) }
            case "another chat":
                var other = AloneTalk()
                other.turns = [.init(who: "User", text: "Shall we?")]
                let old = model.kept.place
                model.kept.place = { (Pairing(code: "eevee://pair?u=http%3A%2F%2F127.0.0.1%3A9&a=\(String(repeating: "a", count: 40))&i=0011223344556677&k=\(Data(repeating: 9, count: 32).base64EncodedString().replacingOccurrences(of: "=", with: ""))&n=Mac")!, Self.chatLock) }
                defer { model.kept.place = old; model.kept.forget() }
                model.kept.take(other)
                model.open(try #require(model.chatsInReach.first { $0.isKept }))
            default: model.newTalk()
            }
            model.own.type(how == "by name" ? "Yes, send it." : "yes")
            let goes = ["by name", "yeah first"].contains(how)
            for _ in 0..<(goes ? 750 : 25) where sent == 0 { try await Task.sleep(for: .milliseconds(20)) }
            #expect(sent == (goes ? 1 : 0) && (goes || model.cards[card.id]?.waits == true && model.notice == "If you meant the card, press its button."), "\(how)")
            PhoneModel.fresh = 120
            model.own.forget()
        }
    }

    @Test func eventsChangeAndGoOnlyAfterAYes() async throws {
        PhoneModel.toRead = 0
        defer { PhoneModel.toRead = 1.5 }
        func use(_ name: String, _ input: String) -> Data { lines([["type": "content_block_start", "index": 0, "content_block": ["type": "tool_use", "id": "t", "name": name, "input": [:]]], ["type": "content_block_delta", "index": 0, "delta": ["type": "input_json_delta", "partial_json": input]], ["type": "content_block_stop", "index": 0], ["type": "message_delta", "delta": ["stop_reason": "tool_use"]]]) }
        let see = use("see_calendar", #"{"from":"2026-12-31","to":"2026-12-31"}"#), change = use("change_event", #"{"id":"e1","start":"2026-12-31T18:00","end":"2026-12-31T19:00"}"#), delete = use("delete_events", #"{"ids":["e1","e2"]}"#)
        let says = says, before = (Keep.read(), Keep.readKeys(), Keep.readGoogle())
        defer { Keep.write(before.0); Keep.writeKeys(before.1); Keep.writeGoogle(before.2); AloneTalk.write([]) }
        Keep.write(nil); Keep.writeKeys(nil); Keep.writeGoogle(nil)
        for (act, verb) in [(change, "change_event"), (delete, "delete_event")] {
            let model = PhoneModel()
            model.own.session = Company.session { _, n in (200, n == 1 ? see : n == 2 ? act : says) }
            model.own.use(OwnKeys(given("claude"))!)
            var sent: [[String: Any]] = []
            model.own.google = { what, more in
                if what == "events" { return ["items": ["e1", "e2"].map { ["id": $0, "title": "Tea", "start": "2026-12-31", "end": "2027-01-01", "all_day": true, "where": "Home", "guests": [String](), "can_change": true] }] }
                sent.append(more.merging(["do": what]) { $1 })
                return [:]
            }
            model.own.type("Do it to my calendar")
            for _ in 0..<750 where model.own.talks.last?.turns.count != 2 { try await Task.sleep(for: .milliseconds(20)) }
            let card = try #require(model.waiting.first)
            guard case .approval(let a) = card.content else { Issue.record("no card"); return }
            #expect(sent.isEmpty && a.verb == verb)
            model.own.type(verb == "change_event" ? "Yes, change it." : "Delete them")
            for _ in 0..<750 where model.cards[card.id]?.ended == nil { try await Task.sleep(for: .milliseconds(20)) }
            #expect(model.cards[card.id]?.ended == true)
            if verb == "change_event" { #expect(sent.count == 1 && Set(sent[0].keys) == ["do", "id", "zone", "start", "end"] && sent[0]["do"] as? String == "event_edit" && sent[0]["start"] as? String == "2026-12-31T18:00") }
            else { #expect(sent.map { $0["id"] as? String } == ["e1", "e2"] && sent.allSatisfy { $0["do"] as? String == "event_delete" }) }
            model.own.forget()
        }
    }

    @Test func aFileGoesWithTheEmailItWasPutOn() async throws {
        let use = lines([["type": "content_block_start", "index": 0, "content_block": ["type": "tool_use", "id": "t", "name": "send_email", "input": [:]]], ["type": "content_block_delta", "index": 0, "delta": ["type": "input_json_delta", "partial_json": #"{"to":"asha@example.com","cc":"ravi@example.com","subject":"Friday","body":"Here it is."}"#]], ["type": "content_block_stop", "index": 0], ["type": "message_delta", "delta": ["stop_reason": "tool_use"]]])
        let says = says, before = (Keep.read(), Keep.readKeys(), Keep.readGoogle())
        defer { Keep.write(before.0); Keep.writeKeys(before.1); Keep.writeGoogle(before.2); AloneTalk.write([]) }
        Keep.write(nil); Keep.writeKeys(nil); Keep.writeGoogle(nil)
        let model = PhoneModel(), folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let files = ["one.txt", "two.txt"].map { folder.appending(path: $0) }
        for f in files { try Data("hello".utf8).write(to: f) }
        model.own.session = Company.session { _, n in (200, n == 1 ? use : says) }
        model.own.use(OwnKeys(given("claude"))!)
        var sent: [[String: Any]] = []
        model.own.google = { what, more in sent.append(more.merging(["do": what]) { $1 }); return [:] }
        model.own.type("Send Asha the file")
        for _ in 0..<750 where model.own.talks.last?.turns.count != 2 { try await Task.sleep(for: .milliseconds(20)) }
        let card = try #require(model.waiting.first)
        guard case .approval(let a) = card.content else { Issue.record("no card"); return }
        model.attach(card, a.fields.merging(["body": "My words."]) { $1 }, files)
        guard case .approval(let b)? = model.cards[card.id]?.content else { Issue.record("no card"); return }
        #expect(b.fields["attached"] == "one.txt\ntwo.txt" && b.fields["body"] == "My words." && sent.isEmpty)
        model.approve(model.cards[card.id]!, b.fields.merging(["attached": "two.txt"]) { $1 })
        for _ in 0..<750 where model.cards[card.id]?.ended == nil { try await Task.sleep(for: .milliseconds(20)) }
        #expect(sent.count == 1 && sent[0]["do"] as? String == "mail_send_more" && sent[0]["cc"] as? String == "ravi@example.com")
        #expect(sent[0]["files"] as? [[String: String]] == [["name": "two.txt", "type": "text/plain", "data": "aGVsbG8="]])
        for name in ["Claude", "ChatGPT", "WhatsApp", "ElevenLabs", "Google"] { #expect(Logo.of(name).flatMap { UIImage(named: $0) } != nil) }
        model.own.forget()
    }

    @Test func onlyASidewaysSwipeMovesTheSidebar() {
        #expect(SidebarPan.takes(open: true, from: 200, going: CGPoint(x: -300, y: 40)) && !SidebarPan.takes(open: true, from: 200, going: CGPoint(x: 300, y: 0)))
        #expect(!SidebarPan.takes(open: true, from: 200, going: CGPoint(x: -100, y: 200)) && SidebarPan.takes(open: false, from: 20, going: CGPoint(x: 300, y: 20)) && !SidebarPan.takes(open: false, from: 220, going: CGPoint(x: 300, y: 20)))
    }

    @Test func picturesAndFilesGoToTheAIWithoutTheMac() async throws {
        let says = says, before = (Keep.read(), Keep.readKeys(), Keep.readGoogle())
        defer { Keep.write(before.0); Keep.writeKeys(before.1); Keep.writeGoogle(before.2); AloneTalk.write([]); Prefs.shared.standalone = false }
        Keep.write(nil); Keep.writeKeys(nil); Keep.writeGoogle(nil)
        let model = PhoneModel()
        #expect(!model.alone)
        model.told(["given": ["keys"]])
        model.own.session = Company.session { _, _ in (200, says) }
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 4000, height: 2000)).image { $0.fill(CGRect(x: 0, y: 0, width: 4000, height: 2000)) }
        let note = FileManager.default.temporaryDirectory.appending(path: "note \(UUID().uuidString.prefix(4)).txt")
        try Data("The code is 4417.".utf8).write(to: note)
        let items = [Attached(picture), try #require(Attached(copying: note))]
        #expect(max(items[0].picture!.size.width, items[0].picture!.size.height) == 1568)
        for (mind, kind) in [("claude", "image"), ("openrouter", "image_url"), ("openai", "input_image")] {
            Company.asked = []
            model.own.use(OwnKeys(given(mind))!)
            model.own.type("What is it?", sending: "What is it?\n" + (Attached.words(in: note) ?? ""), pictures: [Attached.jpeg(items[0].picture!)!.base64EncodedString()])
            for _ in 0..<500 where Company.asked.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
            let body = try #require(Company.asked.first?.body), last = ((body["messages"] ?? body["input"]) as? [[String: Any]])?.last { $0["role"] as? String == "user" }
            let parts = try #require(last?["content"] as? [[String: Any]])
            #expect(parts.contains { $0["type"] as? String == kind } && (parts.last?["text"] as? String)?.contains("4417") == true, "\(mind)")
            #expect(model.own.talks.last?.turns.last { $0.who == "User" }?.text == "What is it?")
            model.own.forget()
        }
    }

    @Test func goesBackToAChatAndClearsThemAll() async throws {
        let says = says, before = (Keep.read(), Keep.readKeys(), Keep.readGoogle())
        defer { Keep.write(before.0); Keep.writeKeys(before.1); Keep.writeGoogle(before.2); AloneTalk.write([]) }
        Keep.write(nil); Keep.writeKeys(nil); Keep.writeGoogle(nil); AloneTalk.write([])
        let model = PhoneModel()
        model.own.session = Company.session { _, _ in (200, says) }
        model.own.use(OwnKeys(given("claude"))!)
        for text in ["First chat", "Second chat"] {
            model.newTalk()
            model.own.type(text)
            for _ in 0..<500 where model.own.talks.last?.turns.count != 2 { try await Task.sleep(for: .milliseconds(20)) }
        }
        #expect(model.ownTalks.map(\.title) == ["Second chat", "First chat"])
        let page = model.page
        model.open(own: model.ownTalks[1].id)
        #expect(model.moments.count == 2 && model.moments.allSatisfy(\.old) && model.page == page + 1 && model.ownTalks.first?.title == "First chat")
        model.told(["event": ["type": "talk", "id": 7, "turns": [["who": "User", "text": "Another chat"]]]])
        #expect(model.moments.count == 2 || model.here == nil)
        model.clearTalks()
        #expect(model.moments.isEmpty && model.ownTalks.isEmpty && AloneTalk.read().isEmpty)
    }

    @Test func theIslandStaysAfterTheTalk() {
        let before = Prefs.shared.island
        defer { Prefs.shared.island = before }
        let model = PhoneModel()
        #expect(Island.state(model) == nil || model.pairing != nil)
        Prefs.shared.island = .talking
        #expect(Island.state(model)?.phase != .resting)
    }

    @Test func googlesKeyIsOnlyKeptWhileItsAllowed() {
        let before = Keep.readGoogle()
        defer { Keep.writeGoogle(before) }
        Keep.writeGoogle(nil)
        let model = PhoneModel(), key = String(repeating: "a", count: 43)
        model.told(["google": ["key": key, "address": "me@example.com"]])
        #expect(model.googleKey == nil && Keep.readGoogle() == nil)
        #expect(GoogleKey(["key": "short"]) == nil && GoogleKey(["key": key])?.key == key)
        #expect(Keep.writeGoogle(GoogleKey(["key": key])) && Keep.readGoogle()?.key == key)
        let next = PhoneModel()
        #expect(next.googleKey?.key == key)
        next.unpair()
        #expect(next.googleKey == nil && Keep.readGoogle() == nil)
    }

    @Test func daysAndYeses() {
        let india = TimeZone(identifier: "Asia/Kolkata")!
        #expect(CloudGoogle.day("2026-12-31", zone: india) == "2026-12-31T00:00:00+05:30" && CloudGoogle.day("2026-12-31", after: 1, zone: india) == "2027-01-01T00:00:00+05:30" && CloudGoogle.day("tomorrow") == nil)
        #expect(CloudGoogle.isYes("Yes, send it!", to: "send") && CloudGoogle.isNo("No, don’t."))
    }

    @Test func onlyKeysPressedByHandTap() {
        #expect(TypingTaps.isKey("he", "hel") && TypingTaps.isKey("hel", "he") && TypingTaps.isKey("a", "b"))
        #expect(!TypingTaps.isKey("a whole question", "") && !TypingTaps.isKey("", "pasted words") && !TypingTaps.isKey("a", "a"))
    }

    @Test func answersToItsNameByItself() async throws {
        let before = Alone.afterWaking
        defer { Alone.afterWaking = before }
        Alone.afterWaking = 0.05
        final class Heard: @unchecked Sendable { let lock = NSLock(); var said: [String] = [] }
        let heard = Heard()
        func made(_ more: [String: Any]) -> Alone {
            let own = Alone()
            own.session = Company.session { r, _ in
                guard r.url.host() == "api.deepgram.com", let text = r.body["text"] as? String else { return (200, Data()) }
                heard.lock.withLock { heard.said.append(text) }
                return (200, Data(count: 4800))
            }
            own.use(OwnKeys(given("claude", more))!)
            return own
        }
        func wait() async throws { for _ in 0..<150 where heard.lock.withLock({ heard.said.isEmpty }) { try await Task.sleep(for: .milliseconds(20)) } }
        let own = made(["answers": true, "calls_you": "boss"])
        var sound = 0
        own.onSound = { sound += $0.count }
        own.open(called: "yes")
        try await wait()
        let first = try #require(heard.said.first)
        #expect(Alone.called.map { $0 + ", boss" }.contains(String(first.dropLast())))
        heard.lock.withLock { heard.said = [] }
        own.type("Eevee?", spoken: true)
        try await wait()
        #expect(heard.said.count == 1 && heard.said.first != first && heard.said[0].hasSuffix(", boss" + String(heard.said[0].last!)))
        for _ in 0..<150 where sound < 9600 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(sound == 9600)
        own.shut()
        heard.lock.withLock { heard.said = [] }
        let still = made([:])
        still.open(called: "yes")
        still.type("Eevee", spoken: true)
        try await Task.sleep(for: .milliseconds(400))
        #expect(heard.said.isEmpty)
        still.shut()
        still.open(called: "maybe")
        still.turn("Remind me to call Mum")
        #expect(!still.isOpen, "nobody called it")
        still.open(called: "maybe")
        still.turn("Hey Ivy, remind me to call Mum")
        #expect(still.isOpen)
        still.shut()
        own.forget()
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
