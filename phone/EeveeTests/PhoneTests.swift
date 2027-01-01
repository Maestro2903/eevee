import CryptoKit
import SwiftUI
import Foundation
import Network
import Testing
@testable import EeveePhone

private func bytes(_ range: Range<UInt8>) -> Data { Data(range) }
private let phone = try! Curve25519.KeyAgreement.PrivateKey(rawRepresentation: bytes(0..<32)), mac = try! Curve25519.KeyAgreement.PrivateKey(rawRepresentation: bytes(32..<64))
private let key = bytes(64..<96)

@Test func bothEndsAgreeOnTheSums() throws {
    let a = phone.publicKey.rawRepresentation, b = mac.publicKey.rawRepresentation
    #expect(a == Data(hex: "8f40c5adb68f25624ae5b214ea767a6ec94d829d3d7b5e1ad1ba6f3e2138285f"))
    #expect(b == Data(hex: "358072d6365880d1aeea329adf9121383851ed21a28e3b75e965d0d2cd166254"))
    #expect(Seal.prove(key, "phone", Data(count: 8), a) == Data(hex: "f787b2c5d64dc0ef673d85ce84b91f3cf13a8a3a90fa3f422cc108026058269e"))
    var up = try Seal(mine: phone, theirs: b, key: key, phone: a, mac: b), down = try Seal(mine: mac, theirs: a, key: key, phone: a, mac: b, isPhone: false)
    let first = try up.seal(Data([0]) + Data("{}".utf8)), second = try up.seal(Data([1]) + Data("ab".utf8))
    #expect(first == Data(hex: "0344ef467196d06d3c418a56fe50555199033ff2"))
    #expect(second == Data(hex: "03e378093820ca753d9bcc8a6f7e9e3560d98b5e"))
    #expect(try down.seal(Data([0]) + Data("{}".utf8)) == Data(hex: "0337d36766ddd9d9cacc244bd4cb5ef880ec2634"))
    #expect(try down.open(first) == Data([0]) + Data("{}".utf8))
    _ = try down.open(second)
    #expect(throws: (any Error).self) { try down.open(second) }
    #expect(throws: (any Error).self) { try down.open(Data([3, 1])) }
}

@Test func onlyEeveesOwnCodePairs() {
    let access = String(repeating: "a", count: 40), secret = key.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    let good = "eevee://pair?u=https%3A%2F%2Feevee-link.example.workers.dev&a=\(access)&i=0011223344556677&k=\(secret)&n=Test%20Mac"
    let pairing = Pairing(code: good)
    #expect(pairing?.url == "https://eevee-link.example.workers.dev" && pairing?.key == key && pairing?.mac == "Test Mac")
    for bad in ["https://example.com", good.replacingOccurrences(of: "https%3A", with: "http%3A"), good.replacingOccurrences(of: "0011223344556677", with: "zz11223344556677"), good.replacingOccurrences(of: secret, with: "short")] {
        #expect(Pairing(code: bad) == nil)
    }
}

@MainActor @Test func aConversationAndItsCards() {
    let model = PhoneModel()
    func event(_ e: [String: Any]) { model.told(["event": e]) }
    event(["type": "user_text", "text": "send asha", "final": false])
    event(["type": "user_text", "text": "Send Asha a note", "final": true])
    event(["type": "eevee_text", "text": "Here it is."])
    event(["type": "eevee_text", "text": "Shall I send it?"])
    event(["type": "card", "id": "card-1", "kind": "approval", "data": ["verb": "message", "fields": ["to": "Asha", "text": "Hi", "on": "WhatsApp"], "status": "waiting", "note": ""]])
    #expect(model.moments.map(\.kind) == [.user("Send Asha a note"), .eevee("Here it is. Shall I send it?"), .card("card-1")])
    #expect(model.waiting.count == 1)
    model.newTalk()
    #expect(model.moments.map(\.kind) == [.card("card-1")])
    event(["type": "card_removed", "id": "card-1"])
    #expect(model.moments.isEmpty && model.cards.isEmpty)
    event(["type": "card", "id": "card-2", "kind": "something_new", "data": [:]])
    #expect(model.moments.isEmpty)
}

@Test func aCloudJobIsACard() throws {
    #expect(CloudJobs.pass(key) == "97f0b2e56a361f77615d76a2681c48009d438aefc282200c496204480401ba19")
    let card = try #require(CloudJobs.card(["id": "1", "title": "Trains", "status": "working", "step": "Searching the web", "summary": "", "body": "", "helpers": [["name": "Fares", "state": "working"]]]))
    #expect(card.id == "cloud-1" && card.unfinished)
    #expect(card.content == .job(.init(title: "Trains", status: "working", step: "Searching the web", summary: "", body: "", helpers: ["Fares"], cost: 0)))
}

@Test func chatsAreGroupedByHowLongAgo() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "Asia/Kolkata"))
    let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: 0, minute: 20)))
    func talk(_ id: Int, minutes: Double, pinned: Bool = false) -> Talk { Talk(["id": id, "title": "t", "started": now.timeIntervalSince1970 - minutes * 60, "pinned": pinned])! }
    let groups = Talk.grouped([talk(1, minutes: 9000, pinned: true), talk(2, minutes: 10), talk(3, minutes: 30), talk(4, minutes: 3 * 1440), talk(5, minutes: 90 * 1440)], now: now, calendar: calendar)
    #expect(groups.map(\.name) == ["Pinned", "Today", "Yesterday", "Last 7 days", "Older"])
    #expect(groups.map { $0.talks.map(\.id) } == [[1], [2], [3], [4], [5]])
}

@Test func faceIDIsAskedForWhatItShouldBe() {
    #expect(Prefs.Check.commands.covers("run") && Prefs.Check.commands.covers("control") && Prefs.Check.commands.covers("tool") && !Prefs.Check.commands.covers("send"))
    #expect(Prefs.Check.always.covers("send") && !Prefs.Check.never.covers("run"))
}

@MainActor @Test func pagesFillFromTheMac() {
    let model = PhoneModel()
    func event(_ e: [String: Any]) { model.told(["event": e]) }
    event(["type": "now_playing", "track": ["title": "Song", "artist": "Band", "playing": true, "position": 10.0, "duration": 60.0, "volume": 40.0]])
    #expect(model.track?.elapsed(at: .now.addingTimeInterval(5)) ?? 0 > 14.9 && model.track?.elapsed(at: .now.addingTimeInterval(500)) == 60)
    event(["type": "now_playing", "track": NSNull()])
    #expect(model.track == nil)
    event(["type": "mail_list", "query": "", "items": [], "problem": "Gmail isn't connected."])
    #expect(model.problems[.mail] == "Gmail isn't connected.")
    event(["type": "mail_list", "query": "", "items": [["id": "i1", "from": "Asha", "subject": "Hi", "text": "Hello", "unread": true, "date": "2026-12-30T09:41:00+05:30"]]])
    #expect(model.problems[.mail] == nil && model.letters.first?.unread == true && model.letters.first?.date != nil)
}

@Test func aFileOnTheMac() {
    let film = MacFile(["name": "a.mov", "path": "/x/a.mov", "kind": "film", "size": 5_000_000_000, "changed": 1_800_000_000.0])
    #expect(film?.kind == .film && film?.size == 5_000_000_000 && film?.shows == true)
    #expect(MacFile(["name": "no path"]) == nil && MacFile(["name": "Desktop", "path": "/x/Desktop"])?.kind == .folder)
}

@MainActor @Test func aFileIsNotAskedForWithoutTheMac() async {
    let model = PhoneModel()
    await #expect(throws: MacFiles.Problem.self) { try await model.files.items("places") }
    model.files.came(Data([0, 0, 0, 9, 1, 2]))
    model.files.ended(["file": 9])
}

@MainActor @Test func theShellSaysWhenItHasEnded() {
    let model = PhoneModel()
    #expect(!model.shell.ended && model.given.isEmpty)
    model.told(["shell": "closed"])
    #expect(model.shell.ended)
}

@MainActor @Test func openingAppsAndFindingPeople() {
    #expect(PhoneApps.address(of: "WhatsApp")?.scheme == "whatsapp" && PhoneApps.address(of: "the Maps app") == nil && PhoneApps.address(of: "Maps app")?.scheme == "maps")
    #expect(PhoneApps.known.values.allSatisfy { URL(string: $0) != nil })
    if case .success(let p) = PhoneApps.choose([("Asha Rao", "+911"), ("Asha", "+912")], "asha") { #expect(p.number == "+912") } else { Issue.record("the exact name wins") }
    if case .failure(let p) = PhoneApps.choose([("Asha Rao", "+911"), ("Asha Nair", "+912")], "asha") { #expect(p.errorDescription?.contains("Asha Nair") == true) } else { Issue.record("two fit, so it asks") }
    if case .success = PhoneApps.choose([], "Nobody") { Issue.record("nobody was found") }
}

@Test func aCopyNeverTakesAnothersPlace() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    #expect(Handover.free("a/b.jpg", in: folder).lastPathComponent == "a-b.jpg")
    try Data([1]).write(to: folder.appending(path: "a.jpg"))
    #expect(Handover.free("a.jpg", in: folder).lastPathComponent == "a 2.jpg" && Handover.free("notes", in: folder).lastPathComponent == "notes")
}

@MainActor @Test func whatEeveeFindsIsACardThatOpensHere() {
    let model = PhoneModel()
    model.told(["event": ["type": "card", "id": "c1", "kind": "place", "data": ["file": ["name": "17a", "path": "/x/17a", "kind": "folder"]]]])
    if case .place(let file)? = model.cards["c1"]?.content { #expect(file.name == "17a" && file.kind == .folder) } else { Issue.record("no card") }
    #expect(model.moments.count == 1)
}

@MainActor @Test func leavingTurnsTheMicrophoneOff() async throws {
    let before = Prefs.shared.staysTalking
    defer { Prefs.shared.staysTalking = before }
    Prefs.shared.staysTalking = false
    let model = PhoneModel()
    model.pretendToTalk(.listening)
    model.left()
    #expect(!model.talking && !model.audio.hearing)
    model.pretendToTalk(.speaking)
    model.left()
    #expect(!model.talking || model.muted && !model.audio.hearing)
    if model.talking {
        model.told(["event": ["type": "state", "state": "listening"]])
        for _ in 0..<750 where model.talking { try await Task.sleep(for: .milliseconds(100)) }
        #expect(!model.talking)
    }
    Prefs.shared.staysTalking = true
    model.pretendToTalk(.listening)
    model.left()
    #expect(model.talking)
    model.stop()
}

@MainActor @Test func comingBackDuringAnAnswerLetsThemTalkAgain() async throws {
    let before = Prefs.shared.staysTalking
    defer { Prefs.shared.staysTalking = before }
    Prefs.shared.staysTalking = false
    let model = PhoneModel()
    model.pretendToTalk(.speaking)
    model.left()
    guard model.talking else { return }
    #expect(model.muted)
    model.told(["event": ["type": "state", "state": "listening"]])
    model.appeared()
    #expect(!model.leaving && !model.muted)
    try await Task.sleep(for: .milliseconds(600))
    #expect(model.talking || !model.audio.hearing)
    model.stop()
}

@MainActor @Test func theEndOfOneConversationIsNotTheEndOfTheNext() {
    let model = PhoneModel()
    model.pretendToTalk(.listening)
    model.told(["voice": "open"])
    #expect(model.isOpen)
    model.stop()
    model.pretendToTalk(.listening)
    model.told(["voice": "closed"])
    #expect(model.talking && !model.isOpen)
    model.told(["voice": "open"])
    #expect(model.talking && model.isOpen)
    model.told(["voice": "closed"])
    #expect(!model.talking)
}

private final class SmallRelay: @unchecked Sendable {
    enum Mac { case asleep, awake, forgot }
    let listener: NWListener, key: Data
    private let lock = NSLock()
    private var kind = Mac.asleep
    private var there: NWConnection?
    func again() { if let c = lock.withLock({ there }) { Self.send(c, Data(#"{"mac":true}"#.utf8), .text) } }
    var mac: Mac { get { lock.withLock { kind } } set { lock.withLock { kind = newValue } } }

    init(key: Data) throws {
        self.key = key
        let p = NWParameters.tcp
        p.defaultProtocolStack.applicationProtocols.insert(NWProtocolWebSocket.Options(), at: 0)
        listener = try NWListener(using: p, on: .any)
        listener.newConnectionHandler = { [weak self] c in
            c.start(queue: .global())
            self?.lock.withLock { self?.there = c }
            Self.send(c, Data(#"{"mac":true}"#.utf8), .text)
            self?.read(c)
        }
        listener.start(queue: .global())
    }

    static func send(_ c: NWConnection, _ data: Data, _ kind: NWProtocolWebSocket.Opcode) {
        c.send(content: data, contentContext: .init(identifier: "m", metadata: [NWProtocolWebSocket.Metadata(opcode: kind)]), completion: .idempotent)
    }

    private func read(_ c: NWConnection) {
        c.receiveMessage { [weak self] data, _, _, error in
            guard let self, error == nil else { return }
            if let data, data.first == 1, data.count == 73 {
                switch mac {
                case .asleep: break
                case .forgot: Self.send(c, Data([4]), .binary)
                case .awake:
                    let mine = Curve25519.KeyAgreement.PrivateKey(), pub = Data(data[9..<41]), own = mine.publicKey.rawRepresentation
                    Self.send(c, Data([2]) + own + Seal.prove(key, "mac", pub, own), .binary)
                    var seal = try! Seal(mine: mine, theirs: pub, key: key, phone: pub, mac: own, isPhone: false)
                    Self.send(c, try! seal.seal(Data([0]) + Data(#"{"ready":true,"mac":"Test Mac"}"#.utf8)), .binary)
                }
            }
            read(c)
        }
    }
}

@MainActor @Test func aSleepingMacIsNotARemoval() async throws {
    let key = Data(repeating: 7, count: 32), relay = try SmallRelay(key: key)
    defer { relay.listener.cancel(); EeveePhone.Link.patience = 6 }
    EeveePhone.Link.patience = 0.3
    for _ in 0..<750 where relay.listener.port == nil || relay.listener.port == 0 { try await Task.sleep(for: .milliseconds(20)) }
    let b64 = key.base64EncodedString().replacingOccurrences(of: "=", with: "").replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
    let pairing = try #require(Pairing(code: "eevee://pair?u=http%3A%2F%2F127.0.0.1%3A\(relay.listener.port!.rawValue)&a=\(String(repeating: "a", count: 40))&i=0011223344556677&k=\(b64)&n=Mac"))
    let link = EeveePhone.Link()
    var seen: [EeveePhone.Link.Status] = []
    link.onStatus = { seen.append($0) }
    func until(_ status: EeveePhone.Link.Status) async throws { for _ in 0..<750 where link.status != status { try await Task.sleep(for: .milliseconds(20)) }; #expect(link.status == status) }
    link.open(pairing)
    try await until(.waitingForMac)
    try await Task.sleep(for: .seconds(1))
    #expect(!seen.contains(.refused))
    relay.mac = .awake
    try await until(.on)
    link.close()
    relay.mac = .forgot
    link.open(pairing)
    try await until(.refused)
    link.close()
}

@MainActor @Test func everyMusicButtonWorks() {
    let before = Prefs.shared.playsHere
    defer { Prefs.shared.playsHere = before }
    Prefs.shared.playsHere = false
    let model = PhoneModel()
    for action in ["toggle", "seek", "volume", "next", "previous", "shuffle", "repeat", "refresh"] { model.music(action, 12) }
    model.told(["event": ["type": "now_playing", "track": ["title": "Song", "artist": "Band", "playing": true, "position": 10.0, "duration": 60.0, "volume": 40.0]]])
    model.music("toggle")
    #expect(model.track?.playing == false && (model.track?.position ?? 0) >= 10)
    model.music("toggle")
    #expect(model.track?.playing == true)
    model.music("seek", 30)
    #expect((model.track?.elapsed(at: .now) ?? 0) >= 30)
    model.music("volume", 70)
    #expect(model.track?.volume == 70)
    for action in ["next", "previous", "shuffle", "repeat", "refresh"] { model.music(action) }
    model.play("spotify:track:0123456789abcdefghijkl")
    model.queue("spotify:track:0123456789abcdefghijkl")
}

@MainActor @Test func aSongOpensOnThePhone() {
    #expect(PhoneApps.song("spotify:track:0123456789abcdefghijkl")?.absoluteString == "spotify:track:0123456789abcdefghijkl")
    #expect(PhoneApps.song("Kesariya & more")?.absoluteString == "spotify:search:Kesariya%20%26%20more")
    #expect(PhoneApps.song("  ") == nil && PhoneApps.song("https://example.com")?.scheme == "spotify")
}

@MainActor private func fill(_ model: PhoneModel) {
    func event(_ e: [String: Any]) { model.told(["event": e]) }
    let long = "A very long name that goes on for quite a while, to see what happens when it doesn’t fit"
    event(["type": "now_playing", "track": ["title": long, "artist": long, "playing": true, "position": 10.0, "duration": 0.0, "volume": 40.0]])
    event(["type": "music_found", "query": "", "items": [["id": "spotify:playlist:0123456789abcdefghijkl", "title": long, "by": "Me"]]])
    event(["type": "mail_list", "query": "", "items": [["id": "i1", "from": long, "subject": long, "text": "Hello", "unread": true, "date": "2026-12-30T09:41:00+05:30"]]])
    event(["type": "talks", "items": [["id": 1, "title": long, "at": 1_800_000_000.0]]])
    event(["type": "spending", "days": [], "models": []])
    event(["type": "user_text", "text": long, "final": true])
    event(["type": "eevee_text", "text": long])
    event(["type": "card", "id": "m", "kind": "music", "data": ["title": "Song", "artist": "Band", "playing": true, "position": 1.0, "duration": 60.0]])
    event(["type": "card", "id": "a", "kind": "approval", "data": ["verb": "send", "fields": ["to": "asha@example.com", "subject": "Hi", "body": long], "status": "waiting", "note": ""]])
    event(["type": "card", "id": "t", "kind": "task", "data": ["id": "t", "title": long, "status": "working", "step": "Searching", "summary": "", "body": "", "helpers": [["name": "One", "state": "working"]]]])
}

@MainActor private func open(_ pages: [(String, AnyView)]) async throws {
    let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
    for size in [DynamicTypeSize.large, .accessibility5] {
        for (name, page) in pages {
            let window = UIWindow(windowScene: scene), host = UIHostingController(rootView: page.environment(\.dynamicTypeSize, size))
            window.rootViewController = host
            window.makeKeyAndVisible()
            try await Task.sleep(for: .milliseconds(180))
            #expect(host.view.window != nil && host.view.bounds.width > 0, "\(name)")
            window.isHidden = true
        }
    }
}

@MainActor private func pages(_ model: PhoneModel) throws -> [(String, AnyView)] {
    let letter = try #require(Letter(["id": "i1", "from": "Asha", "subject": "Hi", "text": "Hello"]))
    return [("root", AnyView(Root(model: model))), ("music", AnyView(MusicPage(model: model))), ("mail", AnyView(MailPage(model: model))), ("letter", AnyView(LetterPage(model: model, letter: letter))),
            ("files", AnyView(FilesPage(model: model))), ("settings", AnyView(SettingsPage(model: model))), ("waiting", AnyView(WaitingPage(model: model))), ("terminal", AnyView(TerminalPage(model: model))), ("pair", AnyView(PairView(model: model)))]
}

@MainActor @Test func everyPageOpensWithAndWithoutTheMac() async throws {
    let before = (Keep.read(), Prefs.shared.wake, Prefs.shared.check, EeveePhone.Link.patience)
    defer { Keep.write(before.0); (Prefs.shared.wake, Prefs.shared.check, EeveePhone.Link.patience) = (before.1, before.2, before.3) }
    let kept = Keep.readKeys()
    defer { Keep.writeKeys(kept) }
    Keep.writeKeys(nil)
    (Prefs.shared.wake, EeveePhone.Link.patience) = (.off, 0.3)
    let key = Data(repeating: 7, count: 32), relay = try SmallRelay(key: key)
    defer { relay.listener.cancel() }
    for _ in 0..<750 where relay.listener.port == nil || relay.listener.port == 0 { try await Task.sleep(for: .milliseconds(20)) }
    let b64 = key.base64EncodedString().replacingOccurrences(of: "=", with: "").replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
    let model = PhoneModel()
    #expect(model.pair("eevee://pair?u=http%3A%2F%2F127.0.0.1%3A\(relay.listener.port!.rawValue)&a=\(String(repeating: "a", count: 40))&i=0011223344556677&k=\(b64)&n=Mac"))
    for _ in 0..<750 where model.link != .waitingForMac { try await Task.sleep(for: .milliseconds(20)) }
    #expect(model.link == .waitingForMac && !model.canTalk)
    model.notice = nil
    model.talk()
    #expect(model.notice == PhoneModel.unanswered && !model.talking)
    try await open(pages(model))
    relay.mac = .awake
    for _ in 0..<750 where !model.ready { try await Task.sleep(for: .milliseconds(20)) }
    #expect(model.ready)
    fill(model)
    try await open(pages(model))
    for card in Array(model.cards.values) { model.reject(card); model.cancelJob(card) }
    model.type("Hello")
    model.interrupt()
    model.newTalk()
    model.unpair()
    #expect(model.pairing == nil && !model.ready)
}

@MainActor @Test func aSilentOrReplacedMacNeverLeavesItHanging() async throws {
    let before = (Keep.read(), Prefs.shared.wake, PhoneModel.patience)
    defer { Keep.write(before.0); (Prefs.shared.wake, PhoneModel.patience) = (before.1, before.2) }
    (Prefs.shared.wake, PhoneModel.patience) = (.off, 0.4)
    let key = Data(repeating: 9, count: 32), relay = try SmallRelay(key: key)
    defer { relay.listener.cancel() }
    relay.mac = .awake
    for _ in 0..<750 where relay.listener.port == nil || relay.listener.port == 0 { try await Task.sleep(for: .milliseconds(20)) }
    let b64 = key.base64EncodedString().replacingOccurrences(of: "=", with: "").replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
    let model = PhoneModel()
    #expect(model.pair("eevee://pair?u=http%3A%2F%2F127.0.0.1%3A\(relay.listener.port!.rawValue)&a=\(String(repeating: "a", count: 40))&i=0011223344556677&k=\(b64)&n=Mac"))
    func ready() async throws { for _ in 0..<750 where !model.ready { try await Task.sleep(for: .milliseconds(20)) }; #expect(model.ready) }
    try await ready()
    model.pretendToTalk(.listening)
    model.told(["voice": "open"])
    relay.again()
    for _ in 0..<750 where model.talking { try await Task.sleep(for: .milliseconds(20)) }
    #expect(!model.talking)
    try await ready()
    model.type("Hello?")
    for _ in 0..<750 where model.notice == nil { try await Task.sleep(for: .milliseconds(20)) }
    #expect(model.notice?.hasPrefix("Your Mac didn’t answer") == true)
    try await ready()
    model.unpair()
}

@MainActor @Test func anEmailThatCannotBeReadSaysSo() {
    let model = PhoneModel()
    model.told(["event": ["type": "mail_letter", "id": "gone", "problem": "That email was deleted."]])
    #expect(model.unread["gone"] == "That email was deleted.")
    model.findMail("asha")
    model.told(["event": ["type": "mail_list", "query": "old", "items": [["id": "1", "from": "X", "subject": "Old"]]]])
    #expect(model.letters.isEmpty)
    model.told(["event": ["type": "mail_list", "query": "asha", "items": [["id": "2", "from": "Asha", "subject": "New"]]]])
    #expect(model.letters.map(\.id) == ["2"])
}

@MainActor @Test func openingAnOldChatKeepsWhatWaitsForAYes() {
    let model = PhoneModel()
    model.told(["event": ["type": "card", "id": "a", "kind": "approval", "data": ["verb": "send", "fields": ["to": "x"], "status": "waiting", "note": ""]]])
    model.told(["event": ["type": "card", "id": "j", "kind": "task", "data": ["id": "j", "title": "T", "status": "working", "step": "", "summary": "", "body": ""]]])
    model.told(["event": ["type": "card", "id": "m", "kind": "music", "data": ["title": "Song", "artist": "Band"]]])
    model.told(["event": ["type": "talk", "id": 9, "turns": [["who": "User", "text": "One they left"]]]])
    #expect(model.moments.count == 3)
    model.told(["event": ["type": "talk", "turns": [["who": "User", "text": "Old"], ["who": "Eevee", "text": "Answer"]]]])
    #expect(model.moments.map(\.kind) == [.user("Old"), .eevee("Answer"), .card("a"), .card("j")] && model.waiting.count == 1)
}
