import AVFoundation
import CryptoKit
import Foundation
import MetalKit
import Network
import SwiftUI
import Testing
import UIKit
@testable import EeveePhone

private final class TalkingMac: @unchecked Sendable {
    let listener: NWListener
    private let key: Data, lock = NSLock()
    private var all: [NWConnection] = [], there: NWConnection?, seal: Seal?, heard: [[String: Any]] = [], echoing = true, awake = true, forgets = false

    init(key: Data, port: NWEndpoint.Port = .any) throws {
        self.key = key
        let p = NWParameters.tcp
        p.allowLocalEndpointReuse = true
        p.defaultProtocolStack.applicationProtocols.insert(NWProtocolWebSocket.Options(), at: 0)
        listener = try NWListener(using: p, on: port)
        listener.newConnectionHandler = { [weak self] c in
            guard let self else { return }
            c.start(queue: .global())
            lock.withLock { self.all.append(c) }
            Self.send(c, Data((isAwake ? #"{"mac":true}"# : #"{"mac":false}"#).utf8), .text)
            read(c)
        }
        listener.start(queue: .global())
    }

    var asks: [[String: Any]] { lock.withLock { heard } }
    func asks(_ type: String) -> [[String: Any]] { asks.filter { $0["type"] as? String == type } }
    var echoes: Bool { get { lock.withLock { echoing } } set { lock.withLock { echoing = newValue } } }
    var isAwake: Bool { get { lock.withLock { awake } } set { lock.withLock { awake = newValue } } }
    var forgot: Bool { get { lock.withLock { forgets } } set { lock.withLock { forgets = newValue } } }
    func cut() { lock.withLock { all }.forEach { $0.cancel() } }
    func stop() { listener.cancel(); cut() }

    private static func send(_ c: NWConnection, _ data: Data, _ kind: NWProtocolWebSocket.Opcode) {
        c.send(content: data, contentContext: .init(identifier: "m", metadata: [NWProtocolWebSocket.Metadata(opcode: kind)]), completion: .idempotent)
    }

    func say(_ words: [String: Any]) {
        let data = try! JSONSerialization.data(withJSONObject: words)
        lock.withLock { if let there, let sealed = try? seal?.seal(Data([0]) + data) { Self.send(there, sealed, .binary) } }
    }
    func tell(_ event: [String: Any]) { say(["event": event]) }

    private func read(_ c: NWConnection) {
        c.receiveMessage { [weak self] data, _, _, error in
            guard let self, error == nil, let data else { return }
            if data.first == 1, data.count == 73, isAwake {
                if forgot { Self.send(c, Data([4]), .binary) } else {
                    let mine = Curve25519.KeyAgreement.PrivateKey(), pub = Data(data[9..<41]), own = mine.publicKey.rawRepresentation
                    Self.send(c, Data([2]) + own + Seal.prove(key, "mac", pub, own), .binary)
                    lock.withLock { self.there = c; self.seal = try! Seal(mine: mine, theirs: pub, key: self.key, phone: pub, mac: own, isPhone: false) }
                    say(["ready": true, "mac": "Test Mac"])
                }
            } else if data.first == 3, let inside = lock.withLock({ try? self.seal?.open(data) }), inside.first == 0, let words = (try? JSONSerialization.jsonObject(with: inside.dropFirst())) as? [String: Any] {
                if let ask = words["ask"] as? [String: Any] {
                    lock.withLock { self.heard.append(ask) }
                    if ask["type"] as? String == "text", echoes, ask["again"] as? Bool != true { tell(["type": "user_text", "text": ask["text"] ?? "", "final": true, "n": ask["n"] ?? ""]) }
                } else if words["voice"] as? String == "open" { say(["voice": "open"]) } else { lock.withLock { self.heard.append(["type": "more"]) } }
            }
            read(c)
        }
    }
}

@Suite(.serialized) @MainActor final class SendingTests {
    private let key = Data(repeating: 5, count: 32)
    private let before = (Keep.read(), Keep.readKeys(), Prefs.shared.wake, PhoneModel.patience, PhoneModel.hopes, EeveePhone.Link.patience, EeveePhone.Link.doubt, Outbox.folder, Prefs.shared.standalone)
    private var models: [PhoneModel] = []

    init() {
        Keep.writeKeys(nil)
        (Prefs.shared.wake, Prefs.shared.standalone) = (.off, false)
        Outbox.folder = FileManager.default.temporaryDirectory.appending(path: "unsent-\(UUID().uuidString)")
    }

    private func putBack() {
        models.forEach { $0.unpair() }
        Outbox.clear()
        Keep.write(before.0)
        Keep.writeKeys(before.1)
        (Prefs.shared.wake, PhoneModel.patience, PhoneModel.hopes, EeveePhone.Link.patience, EeveePhone.Link.doubt, Outbox.folder, Prefs.shared.standalone) = (before.2, before.3, before.4, before.5, before.6, before.7, before.8)
    }

    private func until(_ what: String = "", _ done: () -> Bool) async throws {
        for _ in 0..<2000 where !done() { try await Task.sleep(for: .milliseconds(20)) }
        #expect(done(), "\(what)")
    }

    private func port(_ mac: TalkingMac) async throws -> NWEndpoint.Port {
        try await until("a port") { (mac.listener.port ?? 0) != 0 }
        return try #require(mac.listener.port)
    }

    private func code(_ port: NWEndpoint.Port) -> String {
        "eevee://pair?u=http%3A%2F%2F127.0.0.1%3A\(port.rawValue)&a=\(String(repeating: "a", count: 40))&i=0011223344556677&k=\(key.base64EncodedString().replacingOccurrences(of: "=", with: "").replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_"))&n=Mac"
    }

    private func made() -> PhoneModel { let m = PhoneModel(); models.append(m); return m }

    private func paired() async throws -> (TalkingMac, PhoneModel) {
        let mac = try TalkingMac(key: key), model = made()
        try #require(model.pair(code(try await port(mac))))
        try await until("connected") { model.ready }
        return (mac, model)
    }

    private func words(_ model: PhoneModel) -> [Moment.Kind] { model.moments.map(\.kind) }
    private func rows(_ model: PhoneModel) -> Int { model.moments.count { if case .failed = $0.kind { true } else { false } } }

    @Test func whatIsTypedShowsAtOnceAndOnlyOnce() async throws {
        defer { putBack() }
        let (mac, model) = try await paired()
        defer { mac.stop() }
        mac.echoes = false
        model.type("  Is it raining?  ")
        #expect(words(model) == [.user("Is it raining?")] && model.moments[0].sent == .going && model.shows == "new")
        try await until("asked") { mac.asks("text").count == 1 }
        let n = try #require(mac.asks("text")[0]["n"] as? String)
        for _ in 0..<2 { mac.tell(["type": "user_text", "text": "Is it raining?", "final": true, "n": n]) }
        mac.tell(["type": "eevee_text", "text": "No."])
        try await until("answered") { model.moments.count > 1 }
        #expect(words(model) == [.user("Is it raining?"), .eevee("No.")] && model.moments[0].sent == .yes)
        model.type("And tomorrow?")
        try await until("asked twice") { mac.asks("text").count == 2 }
        mac.tell(["type": "user_text", "text": "And tomorrow?", "final": true])
        try await until("an older Mac names no message") { model.moments.last?.sent == .yes }
        #expect(model.moments.count == 3)
    }

    @Test func whatDidNotArriveStaysAndCanBeSentAgain() async throws {
        defer { putBack() }
        PhoneModel.patience = 0.4
        let (mac, model) = try await paired()
        defer { mac.stop() }
        mac.echoes = false
        model.type("Don’t lose me")
        try await until("not sent") { model.moments.first?.sent == .failed }
        #expect(try Outbox.folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        #expect(words(model) == [.user("Don’t lose me")] && Outbox.all().map(\.text) == ["Don’t lose me"] && model.onNewPage)
        try await until("back") { model.ready }
        mac.tell(["type": "talk_now", "id": 7, "turns": 1])
        try await until("looks at the chat") { !mac.asks("talk").isEmpty }
        mac.tell(["type": "talk", "id": 7, "turns": [["who": "User", "text": "Something older"]]])
        try await until("the chat is here") { model.here == 7 }
        #expect(words(model) == [.user("Something older"), .user("Don’t lose me")] && model.moments[1].sent == .failed)
        mac.echoes = true
        PhoneModel.patience = 12
        model.sendAgain(model.moments[1].id)
        try await until("sent") { model.moments.last?.sent == .yes }
        #expect(words(model) == [.user("Something older"), .user("Don’t lose me")] && Outbox.all().isEmpty)
        #expect(Set(mac.asks("text").compactMap { $0["n"] as? String }).count == 1, "the Mac can tell it’s the same one")
    }

    @Test func whatIsDeletedIsTakenBackOnTheMacToo() async throws {
        defer { putBack() }
        PhoneModel.patience = 0.4
        let (mac, model) = try await paired()
        defer { mac.stop() }
        mac.echoes = false
        for words in ["One", "Two"] { model.type(words) }
        try await until("not sent") { model.moments.count == 2 && model.moments.allSatisfy { $0.sent == .failed } }
        try await until("back") { model.ready }
        let first = model.moments[0].id
        model.discard(first)
        try await until("taken back") { mac.asks("unsend").first?["n"] as? String == first.uuidString.lowercased() }
        #expect(Outbox.all().map(\.text) == ["Two"])
        model.clearTalks()
        #expect(Outbox.all().isEmpty && model.moments.isEmpty)
    }

    @Test func aMessageThatArrivedAfterAllIsNotShownTwice() async throws {
        defer { putBack() }
        PhoneModel.patience = 0.4
        let (mac, model) = try await paired()
        defer { mac.stop() }
        mac.echoes = false
        model.type("Hello")
        try await until("not sent") { model.moments.first?.sent == .failed }
        try await until("back") { model.ready }
        mac.tell(["type": "talk_now", "id": 7, "turns": 2])
        try await until("looks at the chat") { !mac.asks("talk").isEmpty }
        mac.tell(["type": "talk", "id": 7, "turns": [["who": "User", "text": "Hello"], ["who": "Eevee", "text": "Hi."]]])
        try await until("the chat is here") { model.here == 7 }
        #expect(words(model) == [.user("Hello"), .eevee("Hi.")] && Outbox.all().isEmpty)
    }

    @Test func aLineThatDropsKeepsTheWordsAndWhatCameWithThem() async throws {
        defer { putBack() }
        let (mac, model) = try await paired()
        defer { mac.stop() }
        mac.echoes = false
        model.type("First")
        try await until("asked") { mac.asks("text").count == 1 }
        mac.cut()
        try await until("not sent") { model.moments.first?.sent == .failed }
        try await until("back") { model.ready }
        let note = FileManager.default.temporaryDirectory.appending(path: "Plan \(UUID().uuidString.prefix(4)).txt")
        try Data("At six.".utf8).write(to: note)
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { UIColor.red.setFill(); $0.fill(CGRect(x: 0, y: 0, width: 20, height: 20)) }
        let n = mac.asks.count
        model.type("What is in these?", with: [Attached(picture), try #require(Attached(copying: note))])
        #expect(words(model).contains(.user("What is in these?")), "at once, not after the files")
        try await until("the files are on their way") { mac.asks.count > n }
        (PhoneModel.patience, EeveePhone.Link.doubt) = (0.4, 0.4)
        mac.stop()
        try await until("not sent either") { model.moments.contains { $0.kind == .user("What is in these?") && $0.sent == .failed } }
        let kept = Outbox.all()
        #expect(kept.map(\.text) == ["First", "What is in these?"] && kept.last?.items.count == 2 && kept.last?.whole.words.contains("At six.") == true)

        let later = made()
        #expect(later.pair(code(9)))
        later.recover()
        #expect(later.moments.filter { $0.sent == .failed }.map(\.kind) == [.user("First"), .user("What is in these?")], "a new start brings them back")
        later.rewrite(later.moments.last!.id)
        #expect(later.sharedIn?.text == "What is in these?" && later.sharedIn?.items.count == 2)
        later.discard(later.moments[0].id)
        #expect(later.moments.isEmpty && Outbox.all().isEmpty)
    }

    @Test func wordsTypedWhileConnectingGoOnceItIsConnected() async throws {
        defer { putBack() }
        let mac = try TalkingMac(key: key), model = made()
        defer { mac.stop() }
        #expect(model.pair(code(try await port(mac))) && !model.ready)
        model.type("Early")
        #expect(words(model) == [.user("Early")])
        try await until("sent") { model.moments.first?.sent == .yes }
        #expect(mac.asks("text").count == 1 && model.moments.count == 1)
    }

    @Test func keysThatCannotBeFetchedLoseNothing() async throws {
        defer { putBack() }
        let model = made(), lock = Data(repeating: 3, count: 32).base64EncodedString().replacingOccurrences(of: "=", with: "").replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        model.keySession = Company.session { _, _ in (500, Data("{}".utf8)) }
        #expect(model.pair(code(9)))
        model.pretendToBeGiven(["keys"])
        model.told(["keys": given("claude", ["vault": lock, "key": "", "speech_key": ""])])
        Prefs.shared.standalone = true
        try #require(model.alone && !model.hasWholeKeys)
        model.type("Keep this")
        try await until("not sent") { model.moments.first?.sent == .failed }
        #expect(words(model) == [.user("Keep this")] && model.phase == .asleep)
        model.own.forget()
    }

    private nonisolated static func sse(_ text: String) -> Data {
        lines([["type": "content_block_start", "index": 0, "content_block": ["type": "text", "text": ""]], ["type": "content_block_delta", "index": 0, "delta": ["type": "text_delta", "text": text]], ["type": "content_block_stop", "index": 0], ["type": "message_delta", "delta": ["stop_reason": "end_turn"]]])
    }

    @Test func aFailedAnswerStaysUntilTheNextQuestion() async throws {
        defer { putBack() }
        let (mac, model) = try await paired()
        defer { mac.stop() }
        model.type("What’s new?")
        try await until("sent") { model.moments.first?.sent == .yes }
        mac.tell(["type": "error", "message": "Your Claude account is out of credit.", "failed": true, "credit": "claude"])
        try await until("the row") { self.rows(model) == 1 }
        #expect(model.moments.last?.kind == .failed("Your Claude account is out of credit.", credit: "claude") && model.notice == nil && !model.busy)
        mac.tell(["type": "state", "state": "asleep"])
        model.askAgain()
        #expect(rows(model) == 0 && model.moments.count == 1)
        try await until("asked again") { mac.asks("text").count == 2 }
        #expect(mac.asks("text")[1]["again"] as? Bool == true && mac.asks("text")[1]["text"] as? String == "What’s new?")
        mac.tell(["type": "state", "state": "thinking"])
        mac.tell(["type": "error", "message": "Claude is busy.", "failed": true])
        try await until("the row again") { self.rows(model) == 1 }
        model.askAgain()
        try await until("and again") { mac.asks("text").count == 3 }
        mac.cut()
        try await until("the line dropped, so it’s back") { self.rows(model) == 1 }
        try await until("back") { model.ready }
        model.type("Something else")
        #expect(rows(model) == 0)
        for (id, place) in OwnKeys.billing { #expect(URL(string: place)?.scheme == "https", "\(id)") }
    }

    @Test func aFailedAnswerIsAskedAgainWithoutTheMac() async throws {
        defer { putBack() }
        let model = made()
        #expect(model.pair(code(9)))
        model.pretendToBeGiven(["keys"])
        model.told(["keys": given("claude")])
        nonisolated(unsafe) var bodies: [String] = []
        model.own.session = Company.session { asked, n in
            if asked.url.host() == "api.anthropic.com", asked.body["messages"] != nil { bodies.append(String(decoding: try! JSONSerialization.data(withJSONObject: asked.body["messages"] ?? []), as: UTF8.self)) }
            return n == 1 ? (400, Data(#"{"error":{"message":"Your credit balance is too low to access the Anthropic API."}}"#.utf8)) : (200, Self.sse("Far."))
        }
        Prefs.shared.standalone = true
        try #require(model.alone)
        model.type("How far is the moon?")
        #expect(words(model) == [.user("How far is the moon?")])
        try await until("the row") { self.rows(model) == 1 }
        #expect(model.moments.last?.kind == .failed("Your Claude account is out of credit.", credit: "claude"))
        model.askAgain()
        try await until("the answer") { model.moments.contains { $0.kind == .eevee("Far.") } }
        #expect(words(model) == [.user("How far is the moon?"), .eevee("Far.")])
        #expect(bodies.count == 2 && bodies[1].components(separatedBy: "How far is the moon?").count == 2, "the question is there once")
        #expect(model.own.talks.last?.turns.filter { $0.who == "User" }.count == 1)
        model.own.forget()
    }

    @Test func aRelayThatCannotBeReachedIsSaidAndTriedAgain() async throws {
        defer { putBack() }
        EeveePhone.Link.doubt = 0.4
        let first = try TalkingMac(key: key), place = try await port(first)
        first.stop()
        try await Task.sleep(for: .milliseconds(200))
        let model = made()
        #expect(model.pair(code(place)) && model.status.title == "Pairing")
        try await until("unreachable") { model.link == .unreachable }
        #expect(model.status.line == "Your relay can’t be reached" && !model.canTalk)
        model.talk()
        #expect(model.notice == "Your relay can’t be reached. Eevee keeps trying." && !model.eager)
        model.pretendToBeGiven(["keys"])
        model.told(["keys": given("claude")])
        #expect(model.alone && model.canTalk, "its own keys are used")
        let second = try TalkingMac(key: key, port: place)
        defer { second.stop() }
        try await until("connected after all") { model.ready }
    }

    @Test func noInternetIsSaid() async throws {
        defer { putBack() }
        let mac = try TalkingMac(key: key), link = EeveePhone.Link()
        defer { mac.stop(); link.close() }
        link.open(try #require(Pairing(code: code(try await port(mac)))))
        try await until("on") { link.status == .on }
        try await Task.sleep(for: .milliseconds(300))
        link.moved(to: "", online: false)
        mac.listener.cancel()
        try await until("offline") { link.status == .offline }
        link.moved(to: "wifi en9", online: true)
        #expect(link.status == .connecting)
    }

    @Test func aTapWhileConnectingIsForgottenAfterAWhile() async throws {
        defer { putBack() }
        PhoneModel.hopes = 0.3
        let first = try TalkingMac(key: key), place = try await port(first), model = made()
        var starts = 0
        model.mayHear = { _ in starts += 1 }
        first.stop()
        #expect(model.pair(code(place)))
        model.talk()
        #expect(model.eager && !model.talking, "the page says it will listen")
        try await until("given up") { !model.eager }
        #expect(model.notice == "Still connecting to your Mac. Try again in a moment.")
        let second = try TalkingMac(key: key, port: place)
        defer { second.stop() }
        try await until("connected") { model.ready }
        try await Task.sleep(for: .milliseconds(400))
        #expect(starts == 0 && !model.talking && !model.audio.hearing)
        model.talk()
        #expect(starts == 1)
    }

    @Test func aCodeThatExpiredIsNotARemovedPhone() async throws {
        defer { putBack() }
        EeveePhone.Link.patience = 0.3
        let mac = try TalkingMac(key: key), place = try await port(mac), model = made()
        defer { mac.stop() }
        mac.forgot = true
        #expect(model.pair(code(place)) && model.status.title == "Pairing")
        try await until("refused") { model.link == .refused }
        #expect(model.status.title == "Not paired" && model.whyAway == PhoneModel.expired)
        mac.forgot = false
        mac.isAwake = false
        #expect(model.pair(code(place)))
        try await until("nobody there") { model.link == .waitingForMac }
        #expect(model.whyAway == PhoneModel.unanswered)
        mac.isAwake = true
        mac.cut()
        try await until("paired") { model.ready }
        #expect(model.pairing?.fresh == nil && Keep.read()?.fresh == nil && Keep.read() != nil)
        mac.forgot = true
        mac.cut()
        try await until("removed") { model.link == .refused }
        #expect(model.status.title == "Removed" && model.whyAway.hasPrefix("Add it again"))
        let old = Data(#"{"url":"https://relay.example","access":"a","id":"0011223344556677","key":"AAAA","mac":"Mac"}"#.utf8)
        #expect(try JSONDecoder().decode(Pairing.self, from: old).fresh == nil, "phones paired before go on")
    }

    @Test func typedAnswersAreReadByVoiceOver() {
        defer { putBack() }
        let model = made(), reads = Prefs.shared.readsAloud
        defer { Prefs.shared.readsAloud = reads }
        Prefs.shared.readsAloud = false
        var heard: [String] = []
        model.announces = { heard.append($0) }
        model.told(["event": ["type": "eevee_done", "text": "It’s **dry** all day.", "interrupted": false]])
        #expect(heard == ["Eevee: It’s dry all day."])
        model.told(["event": ["type": "eevee_done", "text": "It’s", "interrupted": true]])
        model.told(["event": ["type": "eevee_done", "text": "", "interrupted": false]])
        Prefs.shared.readsAloud = true
        model.told(["event": ["type": "eevee_done", "text": "Aloud already.", "interrupted": false]])
        Prefs.shared.readsAloud = false
        model.pretendToTalk(.speaking)
        model.told(["event": ["type": "eevee_done", "text": "Spoken already.", "interrupted": false]])
        #expect(heard.count == 1)
        model.stop()
    }

    @Test func theHiddenSidebarDrawsNothing() async throws {
        defer { putBack() }
        let model = made(), scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: Root(model: model))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        func orbs(_ view: UIView) -> [MTKView] { ((view as? MTKView).map { [$0] } ?? []) + view.subviews.flatMap(orbs) }
        try await until("both are there") { orbs(window).count == 2 }
        try await Task.sleep(for: .milliseconds(300))
        let small = try #require(orbs(window).min { $0.bounds.width < $1.bounds.width }), large = try #require(orbs(window).max { $0.bounds.width < $1.bounds.width })
        #expect(small.isPaused && !large.isPaused)
        model.wantsMusic = true
        try await until("covered by a page") { large.isPaused }
        model.leavePages()
        try await until("seen again") { !large.isPaused }
    }

    private func interrupt(_ type: AVAudioSession.InterruptionType, resumes: Bool = false) {
        NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: nil, userInfo: [AVAudioSessionInterruptionTypeKey: type.rawValue, AVAudioSessionInterruptionOptionKey: resumes ? AVAudioSession.InterruptionOptions.shouldResume.rawValue : 0])
    }

    @Test func aShortCallIsGoneBackFromAndALongOneIsSaid() async throws {
        defer { putBack(); PhoneModel.short = 30 }
        let (mac, model) = try await paired()
        defer { mac.stop() }
        var starts = 0
        model.mayHear = { _ in starts += 1 }
        for (short, resumes, goesOn) in [(30.0, true, true), (30, false, false), (0, true, false)] {
            PhoneModel.short = short
            model.notice = nil
            model.pretendToTalk(.listening)
            interrupt(.began)
            try await until("stopped") { !model.talking }
            #expect(model.notice == nil)
            starts = 0
            interrupt(.ended, resumes: resumes)
            if goesOn { try await until("goes on") { starts == 1 } } else {
                try await until("said") { model.notice == PhoneModel.cutShort }
                #expect(starts == 0 && !model.talking)
            }
            model.stop()
        }
        (model.notice, starts) = (nil, 1)
        interrupt(.began)
        interrupt(.ended, resumes: true)
        try await Task.sleep(for: .milliseconds(300))
        #expect(starts == 1 && model.notice == nil, "nothing was going on, so nothing starts")
    }
}

@MainActor struct ThisPhoneSpeaksTests {
    @Test func aMacWithoutAVoiceServiceCanStillLendItsKeys() {
        let lent: [String: Any] = ["mind": "claude", "key": "k", "model": "m", "speech": "mac", "speech_key": "", "voice": "com.apple.voice.premium.en-IN.Isha", "language": "en-IN"]
        let keys = OwnKeys(lent)
        #expect(keys?.isWhole == true && keys?.speaks == "This iPhone")
        #expect(OwnKeys(lent.merging(["speech": "deepgram"]) { $1 }) == nil && OwnKeys(lent.merging(["speech": "other"]) { $1 }) == nil)
        #expect(OwnKeys(lent.merging(["key": "", "vault": String(repeating: "a", count: 43)]) { $1 })?.filled(["anthropic": "k"])?.isWhole == true)
    }

    @Test func speechAndSilenceAreToldApartInNoiseToo() {
        func sound(_ loud: Double, _ secs: Double) -> [Data] {
            (0..<Int(secs / 0.1)).map { _ in (0..<1600).map { Int16(loud * sin(Double($0) * 0.3) * 1.414) }.withUnsafeBytes { Data($0) } }
        }
        for noise in [0.0, 40, 400] {
            var silence = Silence()
            sound(noise, 12).forEach { _ = silence.hears($0, for: 0.1) }
            #expect(!sound(noise, 1).contains { silence.hears($0, for: 0.1) }, "\(noise)")
            #expect(sound(noise + 2500, 2).allSatisfy { silence.hears($0, for: 0.1) }, "\(noise)")
            #expect(!sound(noise, 0.8).contains { silence.hears($0, for: 0.1) }, "\(noise)")
            #expect(sound(noise + 900, 1).dropFirst().allSatisfy { silence.hears($0, for: 0.1) }, "\(noise)")
        }
        var silence = Silence()
        #expect(sound(0, 0.02 * 50).allSatisfy { !silence.hears($0, for: 0.1) } && !silence.hears(Data(), for: 0))
    }

    @Test func anOlderPhoneSaysItCannotListen() async throws {
        if #available(iOS 26, *) { return }
        let keys = try #require(OwnKeys(["mind": "claude", "key": "k", "model": "m", "speech": "mac", "language": "en-US"]))
        let ears = OwnEars(keys, session: .shared)
        var lost = false
        ears.onLost = { lost = true }
        ears.open()
        for _ in 0..<100 where !lost { try await Task.sleep(for: .milliseconds(20)) }
        #expect(lost)
        for try await _ in OwnMouth(keys: keys, session: .shared).sound("Hello") { Issue.record("nothing is fetched") }
    }

    @Test func olderChatsStayWhenTheNewestComeAgain() {
        func talks(_ ids: [Int]) -> [Talk] { ids.compactMap { Talk(["id": $0, "title": "\($0)"]) } }
        #expect(Talk.joined(talks([9, 8, 7, 6]), newest: talks([10, 9, 8]), more: true).map(\.id) == [10, 9, 8, 7, 6])
        #expect(Talk.joined(talks([9, 8, 7]), newest: talks([9]), more: false).map(\.id) == [9])
    }
}
