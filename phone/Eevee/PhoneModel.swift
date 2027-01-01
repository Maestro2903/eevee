import WidgetKit
import AVFoundation
import os
import SwiftUI
import UniformTypeIdentifiers
import UIKit
import UserNotifications

struct Moment: Identifiable, Equatable {
    var old = false
    enum Kind: Equatable { case user(String), eevee(String), card(String), photo(UIImage), failed(String, credit: String?) }
    enum Sent: Equatable { case yes, going, failed }
    var id = UUID()
    var kind: Kind
    var sent = Sent.yes
    var mine: Bool { switch kind { case .user, .photo: true; default: false } }
}

struct Talk: Identifiable, Equatable {
    let id: Int, title, last: String, started: Date, pinned: Bool
    var uid: String?
    var isKept: Bool { id < 0 }

    init(_ n: Int, _ uid: String, _ e: CloudChats.Entry) {
        (id, self.uid, self.title, last, started, pinned) = (-1 - n, uid, e.title, e.last, Date(timeIntervalSince1970: e.touched), e.pinned)
    }

    static func joined(_ old: [Talk], newest: [Talk], more: Bool) -> [Talk] {
        let have = Set(newest.map(\.id))
        guard more, let end = newest.last, let at = old.firstIndex(where: { $0.id == end.id }), old[..<at].allSatisfy({ have.contains($0.id) }) else { return newest }
        return newest + old[(at + 1)...].filter { !have.contains($0.id) }
    }

    init?(_ d: [String: Any]) {
        guard let id = d["id"] as? Int, let title = d["title"] as? String else { return nil }
        (self.id, self.title, last, uid) = (id, title, d["last"] as? String ?? "", (d["uid"] as? String).flatMap { KeptChat.isID($0) ? $0 : nil })
        (started, pinned) = (Date(timeIntervalSince1970: d["started"] as? Double ?? 0), d["pinned"] as? Bool ?? false)
    }

    static func grouped(_ talks: [Talk], now: Date = .now, calendar: Calendar = .current) -> [(name: String, talks: [Talk])] {
        let today = calendar.startOfDay(for: now)
        func name(_ t: Talk) -> String {
            if t.pinned { return "Pinned" }
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: t.started), to: today).day ?? 0
            return days <= 0 ? "Today" : days == 1 ? "Yesterday" : days < 7 ? "Last 7 days" : days < 30 ? "Last 30 days" : "Older"
        }
        let groups = Dictionary(grouping: talks, by: name)
        return ["Pinned", "Today", "Yesterday", "Last 7 days", "Last 30 days", "Older"].compactMap { n in groups[n].map { (n, $0) } }
    }
}

struct Track: Equatable {
    let title, artist, album, place: String, artwork: URL?
    var playing, shuffling, repeating: Bool
    var position, duration, volume: Double
    var asOf = Date.now

    init?(_ d: [String: Any]) {
        guard let title = d["title"] as? String, !title.isEmpty else { return nil }
        (self.title, artist, album, place) = (title, d["artist"] as? String ?? "", d["album"] as? String ?? "", (d["where"] as? String ?? "").isEmpty ? "On your Mac" : "On this iPhone")
        artwork = (d["artwork"] as? String).flatMap(URL.init(string:))
        (playing, shuffling, repeating) = (d["playing"] as? Bool ?? false, d["shuffling"] as? Bool ?? false, d["repeating"] as? Bool ?? false)
        (position, duration, volume) = (d["position"] as? Double ?? 0, d["duration"] as? Double ?? 0, d["volume"] as? Double ?? 50)
    }

    func elapsed(at now: Date) -> Double { min(duration, max(0, position + (playing ? now.timeIntervalSince(asOf) : 0))) }
}

struct Song: Identifiable, Equatable {
    let id, title, by: String, artwork: URL?

    init?(_ d: [String: Any]) {
        guard let id = d["uri"] as? String, let title = d["title"] as? String else { return nil }
        (self.id, self.title, by) = (id, title, d["by"] as? String ?? d["artist"] as? String ?? "")
        artwork = (d["artwork"] as? String).flatMap(URL.init(string:))
    }
}

struct Letter: Identifiable, Equatable {
    let id, from, address, subject, text: String
    let unread: Bool
    let date: Date?

    init?(_ d: [String: Any]) {
        guard let id = d["id"] as? String else { return nil }
        self.id = id
        (from, address, subject, text) = (d["from"] as? String ?? "", d["address"] as? String ?? "", d["subject"] as? String ?? "", d["text"] as? String ?? "")
        unread = d["unread"] as? Bool ?? false
        date = (d["date"] as? String).flatMap { try? Date($0, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: false).timeZone(separator: .colon)) }
    }
}

struct Row: Identifiable, Equatable {
    let id = UUID()
    let title, detail: String
    var picture: URL?
    var play: String?
    var link: URL?
    var file: String?
    static func == (a: Row, b: Row) -> Bool { a.title == b.title && a.file == b.file && a.detail == b.detail && a.play == b.play && a.link == b.link }
}

struct Card: Identifiable, Equatable {
    struct Approval: Equatable { let verb: String; let fields: [String: String]; let status, note: String }
    struct Job: Equatable { let title, status, step, summary, body: String; let helpers: [String]; let cost: Double }
    enum Content: Equatable {
        case approval(Approval), job(Job), web(WebRun), music(Track), letters([Letter]), letter(Letter)
        case list(icon: String, title: String, text: String, busy: Bool, [Row])
        case place(MacFile)
        case handover(UUID)
        case note(icon: String, String)
        case shown(Exhibit), widget(Interactive)
    }
    let id: String
    let content: Content

    init(id: String, _ content: Content) { (self.id, self.content) = (id, content) }

    init?(id: String, kind: String, data: [String: Any]) {
        self.id = id
        func text(_ key: String) -> String { data[key] as? String ?? "" }
        func items(_ key: String = "items") -> [[String: Any]] { data[key] as? [[String: Any]] ?? [] }
        func web(_ value: Any?) -> URL? { (value as? String).flatMap(URL.init(string:)).flatMap { ["https", "http"].contains($0.scheme) ? $0 : nil } }
        switch kind {
        case "approval":
            guard let fields = data["fields"] as? [String: String] else { return nil }
            content = .approval(Approval(verb: text("verb"), fields: fields, status: text("status"), note: text("note")))
        case "task":
            content = .job(Job(title: text("title"), status: text("status"), step: text("step"), summary: text("summary"), body: text("body"),
                               helpers: items("helpers").compactMap { $0["name"] as? String }, cost: data["cost"] as? Double ?? 0))
        case "web":
            guard let web = WebRun(data) else { return nil }
            content = .web(web)
        case "music":
            guard let track = Track(data) else { return nil }
            content = .music(track)
        case "inbox": content = .letters(items().compactMap(Letter.init))
        case "letter":
            guard let letter = Letter(data) else { return nil }
            content = .letter(letter)
        case "show":
            guard let shown = Exhibit(data) else { return nil }
            content = .shown(shown)
        case "widget":
            guard let card = Interactive(data) else { return nil }
            content = .widget(card)
        case "search":
            let failed = text("status") == "failed"
            content = .list(icon: "globe", title: text("query"), text: failed ? "The search didn’t work. Ask again in a moment." : text("answer"), busy: text("status") == "loading" || text("status").isEmpty,
                            items("sources").map { Row(title: $0["title"] as? String ?? "", detail: $0["site"] as? String ?? "", link: web($0["url"])) })
        case "github":
            content = .list(icon: "github", title: text("title"), text: text("answer"), busy: false,
                            items("sources").map { Row(title: $0["title"] as? String ?? "", detail: $0["about"] as? String ?? "", link: web($0["url"])) })
        case "songs":
            content = .list(icon: "spotify", title: text("query"), text: "", busy: false,
                            items().map { Row(title: $0["title"] as? String ?? "", detail: $0["by"] as? String ?? $0["artist"] as? String ?? "", picture: web($0["artwork"]), play: $0["uri"] as? String) })
        case "files":
            content = .list(icon: "folder", title: text("query"), text: "", busy: false, items().map { Row(title: $0["name"] as? String ?? "", detail: $0["text"] as? String ?? "", file: $0["path"] as? String) })
        case "place":
            guard let file = (data["file"] as? [String: Any]).flatMap(MacFile.init) else { return nil }
            content = .place(file)
        case "reply": content = .note(icon: Logo.of(text("app")) ?? "chat", "\(text("name")) wrote on \(text("app")): \(text("text"))")
        case "app": content = .note(icon: "desktop", "\(text("name")) is open on your Mac.")
        case "connect_mail", "connect_spotify": content = .note(icon: kind == "connect_mail" ? "gmail" : "spotify", "Connect \(kind == "connect_mail" ? "your email" : "Spotify") in Eevee’s Settings on your Mac first.")
        default: return nil
        }
    }

    var unfinished: Bool {
        switch content { case .approval(let a): ["waiting", "acting"].contains(a.status); case .job(let j): j.status == "working"; case .web(let w): w.working; default: false }
    }
    var ended: Bool? {
        switch content {
        case .approval(let a): a.status == "done" ? true : a.status == "failed" ? false : nil
        case .job(let j): j.status == "done" ? true : j.status == "failed" ? false : nil
        case .web(let w): w.status == "done" ? true : w.status == "failed" ? false : nil
        default: nil
        }
    }
    var waits: Bool { if case .approval(let a) = content { a.status == "waiting" } else { false } }
}

@MainActor @Observable
final class PhoneModel {
    static let shared = PhoneModel()

    private(set) var pairing = Keep.read()
    private(set) var link = Link.Status.off
    private(set) var phase = Phase.asleep
    private(set) var moments: [Moment] = []
    private(set) var cards: [String: Card] = [:]
    private(set) var talks: [Talk] = []
    private(set) var foundTalks: [Talk] = []
    private(set) var moreTalks = false
    @ObservationIgnored private var asksOlder: Int?
    @ObservationIgnored private var talkQuery = ""
    private(set) var here: Int?
    private(set) var hereOwn: String?
    private(set) var page = 0
    private(set) var turning = false
    private(set) var track: Track? { didSet { follow() } }
    private(set) var songs: [Song] = []
    private(set) var playlists: [Song] = []
    private(set) var letters: [Letter] = []
    private(set) var opened: [String: Letter] = [:]
    private(set) var cloudOn: Bool?
    private(set) var home = 0
    private(set) var closings = 0
    @ObservationIgnored var onScreen: [(name: String, words: [String])] = []
    private(set) var spending: Spending?
    private(set) var problems: [Page: String] = [:]
    private(set) var loading: Set<Page> = []
    enum Page { case music, mail, spending }
    private(set) var feeling: Feeling?
    private(set) var routines: [Routine] = []
    var routineProblem: String?
    var drafted: Routine?
    private(set) var draftingRoutine = false
    @ObservationIgnored private var draftsHere = false
    private(set) var savingRoutine = false
    private(set) var savedRoutines = 0
    private(set) var talking = false
    private(set) var muted = false
    private(set) var dictating = false
    private(set) var dictated = ""
    @ObservationIgnored private var dictation: AnyObject?
    @ObservationIgnored private var dictations = 0
    var live: String? {
        guard talking, case .user(let text)? = moments.last(where: { $0.id == liveUser })?.kind else { return nil }
        return text
    }
    private(set) var inCloud = false
    var notice: String?
    var wantsMusic = false
    var wantsMail = false
    var wantsRoutines = false
    private(set) var sharedIn: SharedIn?
    private(set) var glance = Glance.read()
    @ObservationIgnored private var glanced = Date.distantPast
    struct SharedIn: Equatable { let id = UUID(); let text: String, items: [Attached], asks: Bool }
    var letter: Letter?

    let audio = AudioIO()
    @ObservationIgnored private let log = Logger(subsystem: "com.eevee.phone", category: "voice")
    @ObservationIgnored private let line = Link()
    @ObservationIgnored let own = Alone()
    private(set) var ownKeys = Keep.readKeys()
    @ObservationIgnored private var box: [String: String]?
    @ObservationIgnored private var boxAt = Date.distantPast
    @ObservationIgnored private var filling: Task<Bool, Never>?
    @ObservationIgnored private var keyProblem: String?
    @ObservationIgnored private var afterKeys: [(Bool) -> Void] = []
    @ObservationIgnored private var outbox: [UUID: Posted] = [:]
    @ObservationIgnored private var asked: Posted?
    @ObservationIgnored private var uploads: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var givingUp: Task<Void, Never>?
    @ObservationIgnored private var reached: Set<UUID> = []
    @ObservationIgnored private var retrying: (row: Moment, mine: UUID)?
    @ObservationIgnored var announces: (String) -> Void = { said in
        var words = AttributedString(said)
        words.accessibilitySpeechAnnouncementPriority = .high
        AccessibilityNotification.Announcement(words).post()
    }
    @ObservationIgnored var keySession = Straight.session()
    private(set) var whyNoKeys: String?
    private(set) var googleKey = Keep.readGoogle()
    @ObservationIgnored private var proposed: [String: [String: Any]] = [:]
    @ObservationIgnored private var erased: Set<String> = []
    @ObservationIgnored private var filesOpened = Date.distantPast
    @ObservationIgnored private var byItself = false
    @ObservationIgnored private var session = Session.none
    private(set) var eager = false
    @ObservationIgnored private var hoping: Task<Void, Never>?
    static var hopes = 10.0
    @ObservationIgnored var mayHear: (@escaping @Sendable (Bool) -> Void) -> Void = { AVAudioApplication.requestRecordPermission(completionHandler: $0) }
    @ObservationIgnored private var broken: (at: Date, resumes: Bool?)?
    static var short = 30.0
    @ObservationIgnored private var liveUser: UUID?
    @ObservationIgnored private var liveEevee: UUID?
    @ObservationIgnored private var watching: [NSObjectProtocol] = []
    @ObservationIgnored private var felt: Task<Void, Never>?
    @ObservationIgnored private var clouded: Task<Void, Never>?
    @ObservationIgnored private var cleared: Set<String> = []
    private(set) var given: Set<String> = []
    @ObservationIgnored lazy var files = MacFiles(line: line)
    @ObservationIgnored private(set) lazy var shell = ShellLine(line: line)
    @ObservationIgnored private(set) lazy var handover = Handover(files: files, line: line)
    var showing: MacFile?
    private(set) var waitingForName = false
    private(set) var earReady = false
    private(set) var earProblem: String?
    @ObservationIgnored private var ear: AnyObject?
    @ObservationIgnored private var away = false
    @ObservationIgnored var leftAt: Date?
    @ObservationIgnored private var expected = false
    @ObservationIgnored private var lent = false
    @ObservationIgnored private(set) var leaving = false
    @ObservationIgnored private var mutedBefore = false
    @ObservationIgnored private var closing = 0
    @ObservationIgnored private var starting: Task<Void, Never>?
    @ObservationIgnored private var lingering: Task<Void, Never>?
    @ObservationIgnored private var tidying: Task<Void, Never>?
    @ObservationIgnored private var following: Task<Void, Never>?
    @ObservationIgnored private var sentBack: Set<String> = []
    @ObservationIgnored private var touched = Date.distantPast
    @ObservationIgnored private var askedMail = ""
    private(set) var unread: [String: String] = [:]
    private(set) var shortcut: Shortcut?
    struct Shortcut: Equatable { let name: String; var id = UUID() }
    @ObservationIgnored private var allowing: CheckedContinuation<Bool, Never>?
    static var patience = 12.0
    @ObservationIgnored private var trying: Task<Void, Never>?
    @ObservationIgnored private var called = ""
    @ObservationIgnored private var pen = false
    private(set) var glimpse: UIImage?
    var liveTurn: LiveTurn?
    @ObservationIgnored private var looking = false
    @ObservationIgnored private var recent: [Data] = []
    @ObservationIgnored private var hinted: Int?
    @ObservationIgnored private let plainVoice = PlainVoice()
    @ObservationIgnored private var stale: Set<String> = []
    @ObservationIgnored private var restarts = 0
    @ObservationIgnored let island = Island()
    private enum Session { case none, opening, open }

    var ready: Bool { link == .on }
    var macAway: Bool { [.waitingForMac, .offline, .unreachable].contains(link) }
    var connects: Bool { pairing != nil && [.off, .connecting].contains(link) }
    var pairs: Bool { pairing?.fresh == true }
    var alone: Bool { ownKeys != nil && (Prefs.shared.standalone || macAway) }
    var whyAway: String {
        switch link {
        case .offline: "There’s no internet."
        case .unreachable: "Your relay can’t be reached. Eevee keeps trying."
        case .refused where pairs: Self.expired
        case .refused: "Add it again in Eevee’s Settings on your Mac."
        case .waitingForMac where pairs: Self.unanswered
        case .waitingForMac: whyNoKeys ?? Self.howAlone
        default: "Still connecting to your Mac. Try again in a moment."
        }
    }
    static let expired = "That code has expired. Show a new one on your Mac."
    static let unanswered = "Your Mac didn’t answer. Show a new code on it."
    var canTalk: Bool { ready || alone }
    var canType: Bool { canTalk || inCloud }
    var waiting: [Card] { moments.compactMap { if case .card(let id) = $0.kind { cards[id] } else { nil } }.filter(\.waits) }

    init() {
        Attached.tidy()
        line.onStatus = { [weak self] in self?.changed($0) }
        line.onWords = { [weak self] in
            if let e = $0["event"] as? [String: Any], e["type"] as? String == "user_text", e["final"] as? Bool == true { self?.passOver() }
            self?.told($0)
        }
        line.onShell = { [weak self] in self?.shell.came($0) }
        line.onFile = { [weak self] in self?.files.came($0) }
        line.onGiven = { [weak self] in
            self?.given = $0
            if !$0.contains("keys") { self?.takeKeys(nil) }
            if !$0.contains("google") { self?.takeGoogle(nil) }
            if !$0.contains("chats") { self?.takeChats(nil) }
            if !$0.contains("logins") { self?.takeLogins(nil) }
        }
        own.newTalk()
        kept.place = { [weak self] in if let self, let pairing, let chatLock { (pairing, chatLock) } else { nil } }
        own.onKept = { [weak self] in
            guard let self else { return }
            if here == nil, hereOwn == nil { hereOwn = $0.id }
            kept.take($0)
        }
        if ownKeys?.vault == nil { own.use(ownKeys) } else { Task { await fillKeys() } }
        own.onWords = { [weak self] in self?.told($0) }
        own.onSound = { [weak self] in if let self, !self.dictating { self.clear(); self.audio.play($0) } }
        joinGoogle()
        joinLogins()
        own.asks = { [weak self] in await self?.ask($0, $1) ?? nil }
        own.hints = { [weak self] in self?.notice = "Say “go ahead”, or press Allow." }
        own.isAsking = { [weak self] in self?.asking.isEmpty == false }
        own.handsOver = { [weak self] in await self?.handOver($0) ?? false }
        own.onMusic = { [weak self] in self?.told(["event": ["type": "now_playing", "track": $0]]) }
        ownRoutines.logins = { [weak self] in self?.own.logins }
        ownRoutines.away = { [weak self] in self.map { !$0.ready && $0.ownKeys != nil } ?? false }
        ownRoutines.does = { [weak self] in
            guard let self else { throw CancellationError() }
            return try await own.carryOut($0, $1, $2)
        }
        ownRoutines.prepare = { [weak self] in
            guard let self else { return false }
            let before = notice
            guard await fillKeys() else { notice = before; return false }
            if let means = await own.could() { routineMeans = means }
            return true
        }
        ownRoutines.could = { [weak self] in self?.routineMeans ?? "" }
        ownRoutines.stays = { over in
            var id = UIBackgroundTaskIdentifier.invalid
            func end() { if id != .invalid { UIApplication.shared.endBackgroundTask(id); id = .invalid } }
            id = UIApplication.shared.beginBackgroundTask(withName: "routine") { over(); end() }
            return end
        }
        ownRoutines.tidies = { id in Task { await Reminders.clear(id) } }
        own.canOpenRoutines = { [weak self] in self?.canRoutines ?? false }
        ownRoutines.changed = { [weak self] in self?.tellRoutines() }
        ownRoutines.tells = { [weak self] in self?.routineEnded($0, $1, $2) }
        #if DEBUG
        if Demo.routinesAlone { ownRoutines = OwnRoutines(read: { nil }, write: { _ in }); ownRoutines.changed = { [weak self] in self?.tellRoutines() }; ownRoutines.does = { _, _, _ in try await Task.sleep(for: .seconds(1)); return .told("You have tea with Asha at four, and two new emails.", "- **Asha** at 4 PM\n- The bank sent your statement") } }
        #endif
        own.opensRoutines = { [weak self] words in
            guard let self else { return }
            wantsRoutines = true
            if !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { draft(routine: words) }
        }
        own.propose = { [weak self] in self?.propose($0, $1, $2) }
        own.passes = { [weak self] in self?.passOver(before: $0) }
        own.settles = { [weak self] text in guard let self else { return false }; return settle(text) }
        own.hears = { [weak self] in self?.talking ?? false }
        own.speaks = { [weak self] in self.map { $0.talking || Prefs.shared.readsAloud } ?? false }
        own.allows = { [weak self] in await self?.allow($0) ?? false }
        own.speaksFor = { [weak self] in self?.audio.speaksFor ?? 0 }
        line.onSound = { [weak self] in if let self, !self.dictating, self.talking || Prefs.shared.readsAloud { self.clear(); self.audio.play($0) } }
        line.onPairing = { [weak self] in self?.pairing = $0; Keep.write($0) }
        audio.onFail = { [weak self] error in Task { @MainActor in self?.soundFailed(error) } }
        audio.onMic = { [weak self] sound in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.heard(sound) } }
        }
        let center = NotificationCenter.default
        watching = [
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
                guard note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue else { return }
                MainActor.assumeIsolated { self?.interrupted() }
            },
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
                guard note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.ended.rawValue else { return }
                let options = AVAudioSession.InterruptionOptions(rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
                MainActor.assumeIsolated { self?.interruptionEnded(resumes: options.contains(.shouldResume)) }
            },
            center.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.mend() }
            },
        ]
        Buttons.press = { [weak self] in self?.pressed($0) }
    }

    #if DEBUG
    func rehearse() {
        let env = ProcessInfo.processInfo.environment
        guard link == .off, moments.isEmpty else { return }
        if Demo.on {
            pairing = Pairing(code: "eevee://pair?u=https%3A%2F%2Frelay.example&a=\(String(repeating: "b", count: 40))&i=0011223344556677&k=bW1tbW1tbW1tbW1tbW1tbW1tbW1tbW1tbW1tbW1tbW0&n=MacBook%20Air")
            pairing?.fresh = nil
            line.demo = { [weak self] in if let self { Demo.answer($0, $1, self) } }
            line.pretend()
            (link, given, cloudOn) = (.on, ["files", "google", "shell"], true)
            Demo.begin(self)
            if let act = env["EEVEE_ACT"].flatMap(Phase.init) { pretendToTalk(act) }
            return
        }
        if let code = env["EEVEE_PAIR"] { unpair(); _ = pair(code) }
        if let keys = env["EEVEE_KEYS"], let d = try? JSONSerialization.jsonObject(with: Data(keys.utf8)) as? [String: Any] { takeKeys(OwnKeys(d)) }
        if env["EEVEE_GIVEN"] != nil { given = ["google", "files"]; cloudOn = true }
        switch env["EEVEE_CARD"] {
        case "draft": put("own-demo", "send", ["to": "asha@example.com", "cc": "ravi@example.com", "subject": "Friday", "body": "Hi Asha,\n\nHere’s the plan for Friday.", "attached": "Plan.pdf"], "waiting")
        case "change": put("own-demo", "change_event", ["title": "Tea with Asha", "start": "2026-12-31T17:00", "end": "2026-12-31T18:00", "where": "Blue Door Café", "guests": "asha@example.com"], "waiting")
        case "delete": put("own-demo", "delete_event", ["what": "New Year’s Day, 2027-01-01\nGym, 2027-01-01 07:00", "guests": ""], "waiting")
        case "message": put("demo", "message", ["on": "WhatsApp", "to": "Asha", "text": "On my way"], "waiting")
        default: break
        }
        if let files = env["EEVEE_HAND"] {
            Task { while !ready { try? await Task.sleep(for: .milliseconds(100)) }; hand(files.split(separator: "|").map { URL(fileURLWithPath: String($0)) }) }
        }
        guard env["EEVEE_SAY"] != nil || env["EEVEE_TALK"] != nil else { return }
        Task {
            while !canType { try? await Task.sleep(for: .milliseconds(100)) }
            for said in (env["EEVEE_SAY"] ?? "").split(separator: "|") { type(String(said)); try? await Task.sleep(for: .seconds(4)) }
            if env["EEVEE_TALK"] != nil { pretendToTalk(.listening); try? await Task.sleep(for: .seconds(1)); island.show(self) }
        }
    }

    func pretendToBeGiven(_ all: Set<String>) { given = all }
    func pretendMacLeft() { link = .waitingForMac }
    func pretend(_ status: Link.Status) { link = status }
    func pretendUnsent() { outbox.keys.forEach(unsent) }
    func pretendToTalk(_ now: Phase) { talking = true; open(); phase = now }
    var isOpen: Bool { session == .open }
    #endif

    func pair(_ code: String) -> Bool {
        guard let new = Pairing(code: code) else { return false }
        pairing = new
        Keep.write(new)
        joinGoogle()
        line.open(new)
        Haptic.done.play()
        return true
    }

    func unpair() {
        stop()
        line.close()
        clouded?.cancel()
        inCloud = false
        Keep.write(nil)
        takeKeys(nil)
        takeGoogle(nil)
        takeChats(nil)
        takeLogins(nil)
        own.forget()
        outbox = [:]
        uploads.values.forEach { $0.cancel() }
        uploads = [:]
        (asked, retrying, broken) = (nil, nil, nil)
        Outbox.clear()
        (pairing, moments, cards, talks, here, given) = (nil, [], [:], [], nil, [])
        island.show(self)
        glance = Glance()
        if glance.write() { WidgetCenter.shared.reloadTimelines(ofKind: Glance.widget) }
        glanced = .distantPast
        routines = []
        (track, songs, playlists, letters, opened, spending, problems, loading, cloudOn) = (nil, [], [], [], [:], nil, [:], [], nil)
    }

    static let newAfter: TimeInterval = 300

    func appeared() {
        if let leftAt, Date.now.timeIntervalSince(leftAt) > Self.newAfter, !talking, !expected, waiting.isEmpty, !onNewPage { freshPage() }
        leftAt = nil
        (away, lent) = (false, false)
        lingering?.cancel()
        island.appeared(self)
        if ownKeys == nil, let kept = Keep.readKeys() { ownKeys = kept; if kept.vault == nil { own.use(kept) } }
        if chatLock == nil, pairing != nil { chatLock = Keep.readChatLock() }
        kept.wake()
        if loginLock == nil, pairing != nil { loginLock = Keep.readLoginLock(); joinLogins() } else { bringLogins() }
        if googleKey == nil, let kept = Keep.readGoogle() { googleKey = kept; joinGoogle() }
        if leaving {
            leaving = false
            if talking { muted = mutedBefore; audio.start(beside: audio.beside) }
        }
        if let pairing, link == .off { line.open(pairing) }
        if pairing != nil, Prefs.shared.wake != .off, AVAudioApplication.shared.recordPermission == .undetermined {
            AVAudioApplication.requestRecordPermission { [weak self] _ in Task { @MainActor in self?.listenForName() } }
        }
        listenForName()
        takeShared()
        refreshGlance()
        watchRoutines()
        if let broken, broken.resumes != nil || Date.now.timeIntervalSince(broken.at) > Self.short { goOn(broken.resumes == true) }
    }

    @ObservationIgnored private(set) var ownRoutines = OwnRoutines()
    @ObservationIgnored private var routineWatch: Task<Void, Never>?
    @ObservationIgnored private var routineSync: Task<Void, Never>?
    private var routineMeans = ""
    private(set) var remindersAllowed = true
    var canRoutines: Bool { ready || ownRoutinesReady }
    var ownRoutinesReady: Bool {
        #if DEBUG
        if Demo.routinesAlone { return true }
        #endif
        return ownKeys != nil && own.logins != nil
    }

    private func watchRoutines() {
        matchRoutines(after: 1)
        guard routineWatch == nil else { return }
        routineWatch = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            while !Task.isCancelled {
                await self?.ownRoutines.look()
                try? await Task.sleep(for: .seconds(20))
            }
        }
    }

    private func matchRoutines(after secs: Double = 0) {
        routineSync?.cancel()
        routineSync = Task { [weak self] in
            try? await Task.sleep(for: .seconds(secs))
            guard !Task.isCancelled, let self, own.logins != nil else { return }
            if hasWholeKeys, let means = await own.could() { routineMeans = means }
            do { try await ownRoutines.sync() } catch { if !ready, ownRoutines.all.isEmpty { routineProblem = error.localizedDescription } }
        }
    }

    private func tellRoutines() {
        if !ready { routines = ownRoutines.shown.compactMap(Routine.init) }
        Reminders.set(ownRoutines.all.filter { !ownRoutines.needsMac($0) }, on: Prefs.shared.reminds && own.logins != nil)
    }

    func setReminds(_ on: Bool) async {
        if on { remindersAllowed = await Reminders.allowed() }
        if on, !remindersAllowed { notice = "Notifications are off for Eevee. They’re in the iPhone’s Settings, under Apps, then Eevee."; return }
        Prefs.shared.reminds = on
        tellRoutines()
    }

    func checkReminders() async {
        guard ownRoutinesReady, Prefs.shared.reminds, !routines.isEmpty else { return }
        remindersAllowed = await Reminders.allowed()
        tellRoutines()
    }

    private func routineEnded(_ id: String, _ name: String, _ run: [String: Any]) {
        let line = run["line"] as? String ?? "", bad = run["how"] as? String == "failed"
        told(["event": ["type": "card", "id": "routine-\(id)", "kind": "task", "data": ["title": name, "status": bad ? "failed" : "done", "summary": line, "body": run["body"] ?? "", "helpers": [Any](), "documents": [Any](), "cost": 0]]])
        let active = UIApplication.shared.applicationState == .active
        Task {
            await Reminders.clear(id)
            guard !active, Prefs.shared.reminds else { return }
            let note = UNMutableNotificationContent()
            (note.title, note.body, note.sound, note.userInfo) = (name, line, .default, ["routine": id])
            try? await UNUserNotificationCenter.current().add(.init(identifier: Reminders.mark + id + "-now", content: note, trigger: nil))
        }
    }

    func open(_ url: URL) -> Bool {
        switch url {
        case TalkActivity.talk: talk()
        case Handed.open: takeShared()
        case URL(string: "eevee://mail"): wantsMail = true
        case URL(string: "eevee://music"): wantsMusic = true
        default: return false
        }
        return true
    }

    func takeShared() {
        guard pairing != nil || ownKeys != nil, let (note, files) = Handed.take() else { return }
        let items = files.compactMap(Attached.init(copying:))
        guard !items.isEmpty || !note.text.isEmpty else { notice = "What you shared couldn’t be opened."; return }
        sharedIn = SharedIn(text: note.text, items: items, asks: !note.words.isEmpty)
    }

    func tookShared() { sharedIn = nil }

    private func see(_ change: (inout Glance) -> Void) {
        var new = glance
        change(&new)
        (new.shape, new.tint) = (Prefs.shared.shape.rawValue, Prefs.shared.tint.hex)
        guard new != glance else { return }
        glance = new
        if new.write() { WidgetCenter.shared.reloadTimelines(ofKind: Glance.widget) }
    }

    private func refreshGlance() {
        guard let google = own.google else { see { ($0.events, $0.knowsCalendar) = ([], false) }; return }
        guard Date.now.timeIntervalSince(glanced) > 600 else { return }
        glanced = .now
        Task {
            let clock = ISO8601DateFormatter(), day = Calendar.current.startOfDay(for: .now)
            clock.timeZone = .current
            if let found = try? await google("events", ["from": clock.string(from: day), "to": clock.string(from: day.addingTimeInterval(8 * 86_400))]) {
                see { ($0.events, $0.knowsCalendar) = (Self.events(found), true) }
            } else { glanced = .distantPast }
            if let mail = try? await google("mail_find", ["query": "is:unread in:inbox", "limit": 40]) { see { ($0.unread, $0.mailAt) = ((mail["items"] as? [Any])?.count ?? 0, .now) } }
        }
    }

    static func events(_ found: [String: Any]) -> [Glance.Event] {
        let day = DateFormatter(), clock = ISO8601DateFormatter()
        (day.locale, day.dateFormat) = (Locale(identifier: "en_US_POSIX"), "yyyy-MM-dd")
        return (found["items"] as? [[String: Any]] ?? []).compactMap { e in
            let whole = e["all_day"] as? Bool == true
            func time(_ key: String) -> Date? { (e[key] as? String).flatMap { whole ? day.date(from: $0) : clock.date(from: $0) } }
            guard let title = e["title"] as? String, let start = time("start") else { return nil }
            return Glance.Event(title: String(title.prefix(120)), start: start, end: time("end") ?? start.addingTimeInterval(whole ? 86_400 : 3600), place: String((e["where"] as? String ?? "").prefix(120)), allDay: whole)
        }.prefix(20).map { $0 }
    }

    func left() {
        away = true
        routineWatch?.cancel()
        routineWatch = nil
        (leftAt, expected) = (.now, expects)
        hope(false)
        outbox.values.forEach(Outbox.keep)
        cutDictation()
        trying?.cancel()
        if talking, !Prefs.shared.staysTalking {
            guard [.thinking, .working, .speaking].contains(phase) else { goQuiet(); return }
            (leaving, mutedBefore, muted) = (true, muted, true)
            audio.stopHearing()
            return
        }
        if Prefs.shared.wake == .always, waitingForName { return }
        rest()
        if !talking { linger() }
    }

    private var expects: Bool { sending || session != .none && !talking && (moments.last?.mine == true || [.thinking, .working, .speaking].contains(phase)) || handover.busy }

    private func linger() {
        guard expects else { endTalk(); closeLine(); return }
        lingering?.cancel()
        let app = UIApplication.shared
        var task = UIBackgroundTaskIdentifier.invalid
        task = app.beginBackgroundTask { [weak self] in MainActor.assumeIsolated { self?.lingering?.cancel() } }
        lingering = Task {
            let end = Date.now.addingTimeInterval(25)
            while !Task.isCancelled, expects, Date.now < end { try? await Task.sleep(for: .milliseconds(250)) }
            if away, !talking { endTalk(); closeLine() }
            app.endBackgroundTask(task)
        }
    }

    private func goQuiet() {
        stop()
        if !waitingForName { closeLine() }
    }

    private func closeLine() { line.close(); clouded?.cancel(); clouded = nil }

    private func leaveNow() {
        guard leaving else { return }
        Task {
            try? await Task.sleep(for: .seconds(min(60, audio.speaksFor) + 0.2))
            guard away, leaving else { return }
            goQuiet()
        }
    }

    private func changed(_ now: Link.Status) {
        link = now
        watchCloud()
        if now == .refused { takeKeys(nil); takeGoogle(nil); takeChats(nil); takeLogins(nil) }
        kept.soon(now == .on ? 6 : 0.5)
        if now == .on {
            bringLogins()
            giveBack()
            tidy()
            if let logins = own.logins, logins.owes {
                Task { [weak self] in
                    for _ in 0..<30 where logins.owes { try? await Task.sleep(for: .milliseconds(100)) }
                    guard let self, self.link == .on else { return }
                    self.tellWhereMusicPlays()
                    self.music("refresh")
                }
            } else {
                tellWhereMusicPlays()
                music("refresh")
            }
            listenForName()
            if eager { hope(false); talk() }
            matchRoutines(after: 5)
        } else { if !draftsHere { draftingRoutine = false }; savingRoutine = false; tellRoutines(); loading = []; sentBack = []; tidying?.cancel(); files.lost() }
        if now != .on { for one in outbox.values where one.out { unsent(one.id) }; putRowBack() }
        defer { sendWaiting() }
        givingUp?.cancel()
        if macAway || now == .refused, !uploads.isEmpty {
            givingUp = Task {
                try? await Task.sleep(for: .seconds(Self.patience))
                if !Task.isCancelled { uploads.values.forEach { $0.cancel() } }
            }
        }
        if byItself, session != .none { return }
        if now != .on { closing = 0 }
        if now != .on, now != .connecting || session != .none || pen { finished() }
        if alone { listenForName(); if eager { hope(false); talk() } }
        if macAway || now == .refused, !alone, eager { hope(false); notice = whyAway }
    }

    private func hope(_ on: Bool) {
        hoping?.cancel()
        eager = on
        guard on else { return }
        Haptic.picked.play()
        hoping = Task {
            try? await Task.sleep(for: .seconds(Self.hopes))
            guard !Task.isCancelled, eager else { return }
            eager = false
            notice = whyAway
        }
    }

    static let cutShort = "Your conversation was interrupted. Start it again when you’re ready."

    private func interrupted() {
        if talking, !leaving { broken = (.now, nil) }
        lent = true
        stop()
        rest()
    }

    private func interruptionEnded(resumes: Bool) {
        takeBack(after: 1)
        guard let began = broken else { return }
        let back = resumes && Date.now.timeIntervalSince(began.at) < Self.short
        guard away, !(back && Prefs.shared.staysTalking) else { goOn(back); return }
        broken = (began.at, back)
    }

    private func goOn(_ may: Bool) {
        guard let began = broken else { return }
        broken = nil
        guard !talking else { return }
        guard may, Date.now.timeIntervalSince(began.at) < Self.short, canTalk || connects else { notice = Self.cutShort; return }
        trying?.cancel()
        lent = false
        talk()
    }

    private func tidy() {
        stale = Set(cards.filter { $0.value.unfinished && !$0.key.hasPrefix("cloud-") && !$0.key.hasPrefix("own-") }.keys)
        tidying?.cancel()
        tidying = Task {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, ready else { return }
            for id in stale { remove(id) }
            stale = []
        }
    }

    private var waitsForName: Bool {
        guard #available(iOS 26, *) else { return false }
        return canTalk && !talking && !dictating && Prefs.shared.wake != .off && (!away || Prefs.shared.wake == .always) && !lent && AVAudioApplication.shared.recordPermission == .granted
    }

    func listenForName() {
        guard #available(iOS 26, *), waitsForName, session == .none, !waitingForName else { return }
        if !audio.hearing { (recent, hinted) = ([], nil); audio.start(beside: true, plain: true) }
        (waitingForName, earReady) = (true, false)
        let wake = WakeWord { [weak self] call in Task { @MainActor in self?.wasCalled(call == .yes ? "yes" : "maybe") } } onHint: { [weak self] on in Task { @MainActor in if let self { self.hinted = on ? self.hinted ?? self.recent.count : nil } } } onFail: { [weak self] in Task { @MainActor in self?.lostName() } }
        ear = wake
        audio.onHeard = { wake.hear($0) }
        Task {
            do {
                try await wake.start()
                guard ear === wake else { return }
                (restarts, earReady, earProblem) = (0, true, nil)
                log.info("listening for its name")
            } catch { ear(failed: error, "recogniser"); lostName() }
            island.show(self)
        }
    }

    private func takeBack(after secs: Double) {
        trying?.cancel()
        trying = Task {
            try? await Task.sleep(for: .seconds(secs))
            guard !Task.isCancelled else { return }
            lent = false
            listenForName()
        }
    }

    private func soundFailed(_ error: Error) {
        log.error("the sound didn't start: \(error)")
        let words = "The microphone couldn’t be started. Close other apps that use it, then try again."
        if dictating { cutDictation(); notice = words } else if leaving { goQuiet() } else if talking { stop(); notice = words } else if waitingForName { ear(failed: error, "microphone"); hush(); takeBack(after: 5) }
    }

    private func clear() {
        guard talking, !leaving, audio.plain, audio.hearing else { return }
        audio.start(beside: true)
    }

    private func ear(failed error: Error, _ part: String) {
        log.error("can't listen for its name, \(part): \(error)")
        earProblem = part == "microphone" ? "Another app may be using the microphone." : "The iPhone’s speech recogniser didn’t start."
    }

    private func wasCalled(_ how: String) {
        log.info("heard its name: \(how), \(self.session == .none ? "answering" : "already talking")")
        guard waitingForName else { return }
        guard canTalk else { hush(); listenForName(); return }
        called = session == .none ? how : ""
        listen()
        if !talking, waitingForName { hush(); listenForName() }
    }

    private func lostName() {
        guard waitingForName else { return }
        hush()
        restarts += 1
        guard restarts < 6 else { audio.stop(); return }
        Task { try? await Task.sleep(for: .seconds(Double(restarts) * 1.5)); listenForName() }
    }

    private func hush() {
        (waitingForName, earReady) = (false, false)
        audio.onHeard = nil
        if #available(iOS 26, *), let wake = ear as? WakeWord { Task { await wake.stop() } }
        ear = nil
    }

    func rest(forFilm: Bool = false) {
        cutDictation()
        guard waitingForName else { return }
        hush()
        if !talking, !forFilm { audio.stop() }
        island.show(self)
    }

    func quiet(_ on: Bool) {
        guard on else {
            if session != .none, !talking, Prefs.shared.readsAloud { audio.start(listening: false) } else { listenForName() }
            return
        }
        rest(forFilm: !talking)
        if !talking { audio.film() }
    }

    private var before: ArraySlice<Data> { recent[Self.lead(recent.count, hinted)...] }
    static func lead(_ count: Int, _ hinted: Int?) -> Int { max(0, min(count, hinted ?? count) - 62) }

    private func heard(_ sound: Data) {
        if session == .open, talking { if !muted { hear(sound) }; return }
        recent.append(sound)
        if recent.count > 250 { recent.removeFirst(); hinted = hinted.map { max(0, $0 - 1) } }
    }

    private func mend() {
        guard audio.broken else { return }
        if dictating { cutDictation(); return }
        if talking { if leaving { audio.stopHearing() } else { audio.start(beside: audio.beside) } } else if waitingForName { hush(); audio.stop(); listenForName() }
    }

    private func pressed(_ button: Buttons) {
        switch button {
        case .talk: talk()
        case .mute: if talking { mute() }
        case .end: if talking { stop() } else if waitingForName { rest(); island.show(self) } else { island.hide() }
        }
    }

    func talk() {
        guard !talking else { return }
        guard canTalk else {
            if macAway || link == .refused { notice = whyAway } else { hope(true); appeared() }
            return
        }
        mayHear { [weak self] yes in
            Task { @MainActor in
                guard let self else { return }
                guard yes else { self.notice = "Eevee can’t hear you. Allow the microphone in the iPhone’s Settings, under Apps, then Eevee."; return }
                self.listen()
            }
        }
    }

    private func listen() {
        guard canTalk, !talking else { return }
        cutDictation()
        if !audio.hearing { (recent, hinted) = ([], nil); audio.start() }
        hush()
        (talking, muted, broken) = (true, false, nil)
        UIApplication.shared.isIdleTimerDisabled = Prefs.shared.staysOn
        Haptic.began.play()
        if session == .none { open(); return }
        if byItself { own.listen() }
        if session == .open { for sound in before { hear(sound) }; (recent, hinted) = ([], nil) }
        island.show(self)
    }

    private func open() {
        if pen { pen = false; closing += 1; line.say(["voice": "close"]) }
        session = .opening
        phase = .listening
        byItself = alone
        starting?.cancel()
        if !byItself {
            starting = Task {
                try? await Task.sleep(for: .seconds(Self.patience))
                guard !Task.isCancelled, session == .opening, !byItself else { return }
                finished()
                notice = "Your Mac didn’t answer. Try again in a moment."
                if let pairing { line.open(pairing) }
            }
        }
        if byItself { let how = called; whenKeysAreHere { [weak self] here in if here, self?.session == .opening { self?.bringAlong(); self?.own.open(called: how) } } } else { line.say(["voice": "open", "called": called, "talk": shows].filter { !$0.value.isEmpty }) }
        island.show(self)
    }

    func stop() {
        hope(false)
        guard talking || session != .none else { return }
        endTalk()
        finished()
        Haptic.ended.play()
    }

    func mute() { muted.toggle(); Haptic.picked.play(); island.show(self) }

    private func endTalk() {
        guard session != .none else { return }
        if byItself { byItself = false; session = .none; own.shut(); return }
        closing += 1
        line.ask("sleep")
        line.say(["voice": "close"])
    }

    private func hear(_ sound: Data) { if byItself { own.hear(sound) } else { line.hear(sound) } }

    var busy: Bool { [.thinking, .working, .speaking].contains(phase) }
    var running: [Card] { cards.values.filter { if case .job(let j) = $0.content { j.status == "working" } else { false } }.sorted { $0.id > $1.id } }

    func interrupt() {
        audio.hush()
        if byItself { own.interrupt() } else { line.ask("interrupt") }
        putRowBack()
        guard busy else { return }
        phase = session == .none ? .asleep : .listening
        Haptic.ended.play()
        island.show(self)
    }

    static var canDictate: Bool {
        #if DEBUG
        if Demo.on { return true }
        #endif
        if #available(iOS 26, *) { return true }
        return false
    }

    var loudness: Float {
        #if DEBUG
        if Demo.on { return Float(abs(sin(Date.now.timeIntervalSince1970 * 3.1) * sin(Date.now.timeIntervalSince1970 * 7.7))) * 0.6 }
        #endif
        return audio.micLevel
    }

    var voice: Float {
        #if DEBUG
        if Demo.on { return loudness }
        #endif
        return audio.outLevel
    }

    func dictate() {
        guard !talking, !dictating else { return }
        #if DEBUG
        if Demo.on { (dictating, dictated) = (true, ""); Demo.speak(to: self); return }
        #endif
        AVAudioApplication.requestRecordPermission { [weak self] yes in
            Task { @MainActor in
                guard let self else { return }
                guard yes else { self.notice = "Eevee can’t hear you. Allow the microphone in the iPhone’s Settings, under Apps, then Eevee."; return }
                self.beginDictation()
            }
        }
    }

    private func beginDictation() {
        guard #available(iOS 26, *), !talking, !dictating, !away else { return }
        audio.hush()
        hush()
        if !(audio.hearing && audio.plain) {
            audio.start(beside: true, plain: true)
        }
        (dictating, dictated) = (true, "")
        UIApplication.shared.isIdleTimerDisabled = true
        Haptic.began.play()
        dictations += 1
        let mine = dictations
        let writer = Dictation { [weak self] words in Task { @MainActor in if let self, self.dictating, self.dictations == mine { self.dictated = words } } }
            onFail: { [weak self] in Task { @MainActor in if let self, self.dictating, self.dictations == mine { self.cutDictation(); self.notice = "Dictation stopped. What you had said is in the box." } } }
        dictation = writer
        audio.onHeard = { writer.hear($0) }
        Task {
            do { try await writer.start(in: Locale.current.identifier) } catch {
                log.error("dictation didn't start: \(error)")
                guard dictating, dictations == mine else { return }
                cutDictation()
                notice = "The iPhone couldn’t start dictation. Try again in a moment."
            }
        }
    }

    func endDictation() async -> String {
        guard dictating else { return dictated }
        audio.onHeard = nil
        let mine = dictations
        if #available(iOS 26, *), let writer = dictation as? Dictation {
            let words = await writer.finish()
            guard dictating, dictations == mine else { return dictated }
            dictated = words
        }
        Haptic.picked.play()
        cutDictation()
        return dictated
    }

    func cutDictation() {
        guard dictating else { return }
        dictating = false
        audio.onHeard = nil
        if #available(iOS 26, *), let writer = dictation as? Dictation { Task { await writer.cancel() } }
        dictation = nil
        UIApplication.shared.isIdleTimerDisabled = false
        giveMicBack()
    }

    private func giveMicBack() {
        if session != .none, Prefs.shared.readsAloud { audio.start(listening: false); return }
        if session != .none || !waitsForName { audio.stop() }
        if session == .none { listenForName() }
    }

    #if DEBUG
    func pretendToHear(_ words: String) { if dictating { dictated = words } }
    #endif

    func isLive(_ id: UUID) -> Bool { talking && id == liveUser }

    let kept = CloudChats()
    @ObservationIgnored private var chatLock = Keep.readChatLock()

    private func takeChats(_ lock: String?) {
        guard lock != chatLock else { return }
        chatLock = lock.flatMap { Keep.writeChatLock($0) ? $0 : nil }
        if lock == nil { Keep.writeChatLock(nil); own.drop(Set(own.talks.filter { !$0.turns.isEmpty && kept.holds($0) && kept.chats[$0.key]?.waits != true }.map(\.key))); kept.forget() } else { own.talks.forEach(kept.take); kept.soon(0.2) }
    }

    var chatsInReach: [Talk] {
        if ready { return talks }
        return kept.chats.sorted { $0.value.touched > $1.value.touched }.enumerated().map { Talk($0.offset, $0.element.key, $0.element.value) }
    }

    private func open(kept id: String) {
        guard let chat = kept.chat(id) else { notice = "That chat isn’t on this iPhone yet."; return }
        stop()
        passOver()
        let cardsOf = Dictionary(grouping: chat.cards, by: \.after)
        var out: [Moment] = []
        for t in chat.turns {
            out.append(Moment(old: true, kind: t.who == "User" ? .user(t.text) : .eevee(t.text)))
            for c in cardsOf[t.u] ?? [] {
                guard let data = (try? JSONSerialization.jsonObject(with: c.data)) as? [String: Any], let card = Card(id: c.id, kind: c.kind, data: data) else { continue }
                cards[c.id] = card
                out.append(Moment(old: true, kind: .card(c.id)))
            }
        }
        var mine = AloneTalk()
        mine.id = id
        let had = kept.chats[id]?.waits != true
        mine.turns = chat.turns.map { .init(who: $0.who, text: $0.text, u: $0.u, old: had ? true : nil) }
        own.load(mine)
        moments = out + standing
        (here, hereOwn, turning) = (nil, id, false)
        page += 1
    }

    private func giveBack() {
        guard ready, !byItself else { return }
        if chatLock != nil { Task { own.talks.forEach(kept.take); if await kept.sync() { line.ask("chats_changed") } } }
        for talk in own.handBack() where sentBack.insert(talk.id).inserted { line.ask("alone", ["id": talk.id, "turns": talk.turns.filter { $0.old != true }.map { turn -> [String: Any] in
            guard let id = turn.card, let data = turn.data.flatMap({ try? JSONSerialization.jsonObject(with: $0) }) else { return ["who": turn.who, "text": turn.text, "u": turn.u ?? ""] }
            return ["who": turn.who, "text": "", "card": id, "data": data]
        }]) }
    }

    @ObservationIgnored private var loginLock = Keep.readLoginLock()

    private func takeLogins(_ lock: String?) {
        guard lock != loginLock else { return }
        loginLock = lock.flatMap { Keep.writeLoginLock($0) ? $0 : nil }
        own.logins?.end()
        if lock == nil { ownRoutines.forget(); Keep.writeLoginLock(nil); Keep.writeLoginMemory(nil); own.stopBrowsing() }
        joinLogins()
    }

    private func joinLogins() {
        own.logins = pairing.flatMap { pairing in loginLock.flatMap { CloudLogins(pairing: pairing, lock: $0) } }
        bringLogins()
    }

    private func bringLogins() { if let logins = own.logins { Task { await logins.deliver() } } }

    @ObservationIgnored private var asking: [String: CheckedContinuation<Bool?, Never>] = [:]
    static var cardPatience = 110.0, toRead = 1.5

    private func ask(_ verb: String, _ fields: [String: String]) async -> Bool? {
        let id = "own-" + UUID().uuidString.lowercased()
        let late = Task { [weak self] in
            try await Task.sleep(for: .seconds(Self.cardPatience))
            self?.answered(id, nil)
        }
        defer { late.cancel() }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { c in
                guard !Task.isCancelled else { c.resume(returning: nil); return }
                asking[id] = c
                proposed[id] = [:]
                shownAt[id] = .now
                put(id, verb, fields, "waiting")
                Haptic.asks.play()
            }
        } onCancel: { Task { @MainActor [weak self] in self?.answered(id, nil) } }
    }

    private func answered(_ id: String, _ yes: Bool?) {
        guard let c = asking.removeValue(forKey: id) else { return }
        proposed[id] = nil
        if yes == true, case .approval(let a)? = cards[id]?.content { put(id, a.verb, a.fields, "done") } else { remove(id) }
        c.resume(returning: yes)
    }

    @ObservationIgnored private var handing: CheckedContinuation<Bool, Never>?

    private func handOver(_ url: URL) async -> Bool {
        guard LiveTurn.ours(url) else { return false }
        let late = Task { [weak self] in try await Task.sleep(for: .seconds(900)); self?.handedBack(false) }
        defer { late.cancel() }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { c in
                guard !Task.isCancelled else { c.resume(returning: false); return }
                handing?.resume(returning: false)
                handing = c
                liveTurn = LiveTurn(id: "own", url: url)
            }
        } onCancel: { Task { @MainActor [weak self] in self?.handedBack(false) } }
    }

    private func handedBack(_ done: Bool) {
        if liveTurn?.id == "own" { liveTurn = nil }
        handing?.resume(returning: done)
        handing = nil
    }

    private func takeGoogle(_ key: GoogleKey?) {
        guard key != googleKey, Keep.writeGoogle(key) || key == nil else { return }
        googleKey = key
        joinGoogle()
    }

    private func joinGoogle() {
        guard let pairing, let googleKey else { own.google = nil; return }
        let there = CloudGoogle(pairing: pairing, key: googleKey)
        own.google = { try await there.ask($0, $1) }
    }

    private func propose(_ verb: String, _ fields: [String: String], _ more: [String: Any]) {
        let id = "own-" + UUID().uuidString.lowercased()
        proposed[id] = more
        shownAt = shownAt.filter { proposed[$0.key] != nil }
        shownAt[id] = .now
        put(id, verb, fields, "waiting")
        Haptic.asks.play()
    }

    private func put(_ id: String, _ verb: String, _ fields: [String: String], _ status: String, _ note: String = "") {
        if let card = Card(id: id, kind: "approval", data: ["verb": verb, "fields": fields, "status": status, "note": note]) { show(card) }
    }

    @ObservationIgnored private var shownAt: [String: Date] = [:]

    @ObservationIgnored private var passed: Set<String> = []
    static var fresh = 120.0

    private func settle(_ text: String) -> Bool? {
        let end = settled(text)
        if end == false, !CloudGoogle.isOnlyYes(text) { passOver() }
        return end
    }

    private func passOver(before: Date = .distantFuture) { passed.formUnion(shownAt.filter { $0.value < before }.keys) }

    private func settled(_ text: String) -> Bool? {
        let open = waiting.compactMap { card in if case .approval(let a) = card.content { (card: card, a: a, own: card.id.hasPrefix("own-")) } else { nil } }, mine = open.filter(\.own)
        if CloudGoogle.isNo(text) {
            guard mine.count == 1 else { return false }
            reject(mine[0].card)
            return true
        }
        let loose = CloudGoogle.isLoose(text)
        func old(_ id: String) -> Bool { passed.contains(id) || Date.now.timeIntervalSince(shownAt[id] ?? .distantPast) > Self.fresh }
        let fits = open.filter { CloudGoogle.isYes(text, to: $0.a.verb) && !(loose && $0.own && old($0.card.id)) }
        guard fits.contains(where: \.own) else {
            if loose, mine.contains(where: { old($0.card.id) }) { notice = "If you meant the card, press its button." }
            return false
        }
        guard fits.count == 1 else { notice = "Press the button on the one you mean."; return nil }
        let (card, a, _) = fits[0]
        guard Date.now.timeIntervalSince(shownAt[card.id] ?? .distantPast) > Self.toRead else { notice = "Read the card first, then say it again."; return nil }
        approve(card, a.fields)
        return true
    }

    private func carryOut(_ id: String, _ verb: String, _ fields: [String: String]) {
        if asking[id] != nil { answered(id, true); return }
        guard let google = own.google, let more = proposed.removeValue(forKey: id) else { return }
        put(id, verb, fields, "acting")
        Task {
            do {
                if verb == "send" {
                    let cc = fields["cc"] ?? "", names = Set((fields["attached"] ?? "").split(separator: "\n").map(String.init))
                    var what = more.merging(["once": String(id.dropFirst(4)), "to": fields["to"] ?? "", "subject": fields["subject"] ?? "", "body": fields["body"] ?? ""]) { $1 }
                    what["files"] = (more["files"] as? [[String: String]] ?? []).filter { names.contains($0["name"] ?? "") }
                    if !cc.isEmpty { what["cc"] = cc }
                    _ = try await google(cc.isEmpty ? "mail_send" : "mail_send_more", what)
                    own.learned("The email to \(fields["to"] ?? "") was sent.")
                } else if verb == "delete_event" {
                    for one in more["ids"] as? [String] ?? [] where !erased.contains(one) { _ = try await google("event_delete", ["id": one]); erased.insert(one) }
                    own.learned("Deleted from the calendar.")
                } else if verb == "change_event" {
                    let was = more["was"] as? [String: String] ?? [:]
                    var what: [String: Any] = ["id": more["id"] ?? "", "zone": TimeZone.current.identifier]
                    for key in ["title", "where"] where fields[key] != was[key] { what[key] = fields[key] ?? "" }
                    if fields["start"] != was["start"] || fields["end"] != was["end"] { (what["start"], what["end"]) = (fields["start"] ?? "", fields["end"] ?? "") }
                    if fields["guests"] != was["guests"] { what["guests"] = (fields["guests"] ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
                    _ = try await google("event_edit", what)
                    own.learned("\(fields["title"] ?? "The event") is changed.")
                } else {
                    let guests = (fields["guests"] ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                    _ = try await google("event_add", ["title": fields["title"] ?? "", "start": fields["start"] ?? "", "end": fields["end"] ?? "", "where": fields["where"] ?? "", "guests": guests, "zone": TimeZone.current.identifier])
                    own.learned("\(fields["title"] ?? "The event") is in the calendar.")
                }
                put(id, verb, fields, "done")
                Haptic.done.play()
            } catch {
                put(id, verb, fields, "failed", error.localizedDescription)
                own.learned("That didn’t work: \(error.localizedDescription)")
                Haptic.failed.play()
            }
        }
    }

    func attach(_ card: Card, _ fields: [String: String], _ urls: [URL]) {
        guard case .approval(let a) = card.content, a.status == "waiting", var more = proposed[card.id] else { return }
        var fields = fields, kept = more["files"] as? [[String: String]] ?? [], names = (fields["attached"] ?? "").split(separator: "\n").map(String.init)
        kept.removeAll { !names.contains($0["name"] ?? "") }
        for url in urls {
            let may = url.startAccessingSecurityScopedResource()
            defer { if may { url.stopAccessingSecurityScopedResource() } }
            let name = url.lastPathComponent, size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard !names.contains(name) else { continue }
            guard size + kept.reduce(0, { $0 + ($1["data"]?.count ?? 0) * 3 / 4 }) < 10_000_000 else { notice = "Those files are too large to email. Up to 10 MB in all."; break }
            guard let data = try? Data(contentsOf: url) else { notice = "\(name) couldn’t be opened."; continue }
            kept.append(["name": name, "type": UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream", "data": data.base64EncodedString()])
            names.append(name)
        }
        more["files"] = kept
        proposed[card.id] = more
        fields["attached"] = names.joined(separator: "\n")
        put(card.id, a.verb, fields, "waiting")
    }

    var hasWholeKeys: Bool { ownKeys.map { $0.vault == nil || box.flatMap($0.filled) != nil } ?? false }

    @discardableResult
    private func fillKeys(fresh: Bool = false) async -> Bool {
        guard let keys = ownKeys, let lock = keys.vault, let pairing else { return ownKeys != nil }
        if !fresh, let whole = box.flatMap(keys.filled), Date.now.timeIntervalSince(boxAt) < 3600 { own.use(whole); return true }
        if let going = filling {
            if await going.value { return true }
            if filling == going { filling = nil }
            return await fillKeys(fresh: fresh)
        }
        let work = Task { () -> Bool in
            do {
                let found = try await CloudKeys(pairing: pairing, lock: lock, session: keySession).fetch()
                guard let now = ownKeys, now.vault == lock else { return false }
                (box, boxAt) = (found, .now)
                guard let whole = now.filled(found) else { notice = "There’s no key for \(now.thinks) or \(now.speaks) on your Cloudflare."; return false }
                own.use(whole)
                return true
            } catch {
                if let whole = box.flatMap(keys.filled) { own.use(whole); return true }
                keyProblem = error.localizedDescription
                return false
            }
        }
        filling = work
        defer { if filling == work { filling = nil } }
        return await work.value
    }

    private func whenKeysAreHere(_ go: @escaping (Bool) -> Void) {
        if hasWholeKeys { go(true); if Date.now.timeIntervalSince(boxAt) > 3600 { Task { await fillKeys() } }; return }
        afterKeys.append(go)
        guard afterKeys.count == 1 else { return }
        phase = .thinking
        Task {
            let here = await fillKeys(), all = afterKeys
            afterKeys = []
            if session == .none { phase = .asleep }
            all.forEach { $0(here) }
            if !here {
                if session == .opening { finished() }
                notice = keyProblem ?? "Your keys couldn’t be fetched. Try again in a moment."; keyProblem = nil }
        }
    }

    private func takeKeys(_ keys: OwnKeys?) {
        if keys == nil { whyNoKeys = nil }
        guard keys != ownKeys else { return }
        let first = keys != nil && ownKeys == nil
        guard Keep.writeKeys(keys) || keys == nil else { whyNoKeys = "Set a passcode on this iPhone first. Without one, its keychain won’t keep them."; return }
        ownKeys = keys
        if keys?.vault == nil { (box, boxAt) = (nil, .distantPast); own.use(keys) } else if let whole = box.flatMap({ keys?.filled($0) }) { own.use(whole) } else { Task { await fillKeys() } }
        if first, ready { notice = "Eevee works on this iPhone now, even while your Mac sleeps." }
    }

    static let howAlone = "Your Mac is asleep. To talk to Eevee without it, turn on Works without this Mac in Eevee’s Settings on the Mac, under Phone."

    private func finished() {
        (talking, muted, session, phase, liveUser, liveEevee, called, recent) = (false, false, .none, .asleep, nil, nil, "", [])
        hinted = nil
        (leaving, byItself, pen) = (false, false, false)
        if waitingForName, !waitsForName { hush() }
        if !dictating, !(waitsForName && audio.hearing && audio.plain) { audio.stop() }
        UIApplication.shared.isIdleTimerDisabled = false
        giveBack()
        listenForName()
        island.show(self)
    }

    private func answerTyped() {
        if alone || Prefs.shared.readsAloud {
            if Prefs.shared.readsAloud { hush(); audio.start(listening: false) }
            open()
            return
        }
        phase = .thinking
        guard !pen else { return }
        pen = true
        starting?.cancel()
        starting = Task {
            try? await Task.sleep(for: .seconds(Self.patience))
            guard !Task.isCancelled, pen, session == .none else { return }
            finished()
            notice = "Your Mac didn’t answer. Try again in a moment."
            if let pairing { line.open(pairing) }
        }
        line.say(["voice": "open", "called": "written", "talk": shows].filter { !$0.value.isEmpty })
    }

    func type(_ text: String, tapped: Bool = false, own words: String? = nil) {
        post(text.trimmingCharacters(in: .whitespacesAndNewlines), tapped: tapped, own: words)
    }

    func type(_ text: String, with items: [Attached]) { post(text.trimmingCharacters(in: .whitespacesAndNewlines), items: items) }

    private func post(_ text: String, items: [Attached] = [], tapped: Bool = false, own words: String? = nil) {
        guard !text.isEmpty || !items.isEmpty else { return }
        moments.removeAll { if case .failed = $0.kind { true } else { false } }
        retrying = nil
        Haptic.sent.play()
        let photos = items.compactMap(\.picture).map { Moment(kind: .photo($0)) }
        let one = Posted(id: UUID(), text: text, tapped: tapped, own: words, items: items, photos: photos.map(\.id))
        outbox[one.id] = one
        moments += photos + [Moment(id: one.id, kind: .user(one.asks), sent: .going)]
        deliver(one.id)
    }

    private func mark(_ id: UUID, _ sent: Moment.Sent) { if let i = moments.firstIndex(where: { $0.id == id }), moments[i].sent != sent { moments[i].sent = sent } }
    private var sending: Bool { moments.contains { $0.sent == .going } }

    private func deliver(_ id: UUID) {
        guard let one = outbox[id] else { return }
        outbox[id]?.tries += 1
        mark(id, .going)
        if byItself || alone {
            guard hasWholeKeys else { whenKeysAreHere { [weak self] here in if here { self?.deliver(id) } else { self?.unsent(id) } }; return }
            audio.hush()
            bringAlong()
            let (words, pictures) = one.whole
            own.type(one.asks, sending: one.items.isEmpty ? nil : words, pictures: pictures, tapped: one.tapped, own: one.own)
            guard outbox[id] == nil else { unsent(id); return }
            if session == .none { answerTyped() }
        } else if ready {
            audio.hush()
            if one.items.isEmpty || !one.there.isEmpty { sendOut(id) } else { upload(id) }
        } else if inCloud, one.items.isEmpty { toCloud(id) } else if connects { expire(id) } else { unsent(id); notice = whyAway }
    }

    private func sendOut(_ id: UUID) {
        guard let one = outbox[id] else { return }
        outbox[id]?.out = true
        if !one.there.isEmpty { line.ask("handed", ["paths": one.there]) }
        passOver()
        line.ask("text", ["text": one.asks, "n": one.n].merging(one.tapped ? ["tapped": true] : [:]) { $1 })
        expire(id)
        if session == .none { answerTyped() }
    }

    private func expire(_ id: UUID) {
        let before = outbox[id]
        Task {
            try? await Task.sleep(for: .seconds(Self.patience))
            guard let one = outbox[id], one.out == before?.out, one.tries == before?.tries, !one.uploading, moments.contains(where: { $0.id == id && $0.sent == .going }) else { return }
            unsent(id)
            guard one.out, session == .none else { if !one.out { notice = whyAway }; return }
            finished()
            notice = "Your Mac didn’t answer. Try again in a moment."
            if let pairing { line.open(pairing) }
        }
    }

    private func sendWaiting() {
        guard canTalk || macAway || link == .refused else { return }
        for m in moments where m.sent == .going { if let one = outbox[m.id], !one.out, !one.uploading { deliver(m.id) } }
    }

    private func unsent(_ id: UUID) {
        guard var one = outbox[id] else { return }
        (one.out, one.uploading) = (false, false)
        outbox[id] = one
        Outbox.keep(one)
        guard moments.contains(where: { $0.id == id && $0.sent == .going }) else { return }
        mark(id, .failed)
        Haptic.failed.play()
        announces("Not sent: \(one.asks)")
    }

    private func arrived(_ id: UUID) {
        guard let one = outbox.removeValue(forKey: id) else { return }
        mark(id, .yes)
        reached.insert(id)
        asked = one
        Outbox.drop(id)
    }

    func sendAgain(_ id: UUID) {
        guard let one = outbox[id], moments.contains(where: { $0.id == id && $0.sent == .failed }) else { return }
        guard canType || connects else { notice = whyAway; return }
        if let group = one.group, one.there.isEmpty { remove("handover-\(group)") }
        let mine = moments.filter { $0.id == id || one.photos.contains($0.id) }
        moments.removeAll { m in mine.contains { $0.id == m.id } }
        moments.removeAll { if case .failed = $0.kind { true } else { false } }
        moments += mine
        Haptic.sent.play()
        deliver(id)
    }

    func discard(_ id: UUID) {
        guard let one = outbox[id] else { return }
        outbox[id] = nil
        uploads.removeValue(forKey: id)?.cancel()
        Outbox.drop(id)
        if ready { line.ask("unsend", ["n": one.n]) }
        moments.removeAll { $0.id == id || one.photos.contains($0.id) }
    }

    func rewrite(_ id: UUID) {
        guard let one = outbox[id] else { return }
        discard(id)
        sharedIn = SharedIn(text: one.text, items: one.items, asks: false)
    }

    func recover() {
        for one in Outbox.all() where outbox[one.id] == nil && pairing != nil {
            var one = one
            let photos = one.items.compactMap(\.picture).map { Moment(kind: .photo($0)) }
            one.photos = photos.map(\.id)
            outbox[one.id] = one
            moments += photos + [Moment(id: one.id, kind: .user(one.asks), sent: .failed)]
        }
    }

    func askAgain() {
        guard let one = asked, let i = moments.lastIndex(where: { if case .failed = $0.kind { true } else { false } }) else { return }
        guard canTalk else { notice = whyAway; return }
        let row = moments.remove(at: i)
        Haptic.sent.play()
        audio.hush()
        if byItself || alone {
            whenKeysAreHere { [weak self] here in
                guard let self else { return }
                guard here else { moments.append(row); return }
                bringAlong()
                let (words, pictures) = one.whole
                own.type(one.asks, sending: one.items.isEmpty ? nil : words, pictures: pictures, tapped: one.tapped, own: one.own, again: true)
                if session == .none { answerTyped() }
            }
            return
        }
        let mine = UUID()
        retrying = (row, mine)
        passOver()
        line.ask("text", ["text": one.asks, "again": true].merging(one.tapped ? ["tapped": true] : [:]) { $1 })
        Task {
            try? await Task.sleep(for: .seconds(Self.patience))
            guard retrying?.mine == mine else { return }
            putRowBack()
            if session == .none, pen { finished() }
            notice = "Your Mac didn’t answer. Try again in a moment."
        }
        if session == .none { answerTyped() }
    }

    private func putRowBack() {
        guard let row = retrying?.row else { return }
        retrying = nil
        moments.append(row)
    }

    private func answerFailed(_ why: String, _ credit: String?) {
        retrying = nil
        moments.removeAll { if case .failed = $0.kind { true } else { false } }
        moments.append(Moment(kind: .failed(why, credit: credit)))
        if session == .none { phase = .asleep }
        Haptic.failed.play()
        announces(why)
    }

    var suggested: String?
    private(set) var chosen = Chosen()
    private(set) var used: Int?
    private(set) var companies = ((UserDefaults.standard.data(forKey: "companies").flatMap { try? JSONSerialization.jsonObject(with: $0) }) as? [[String: Any]] ?? []).compactMap(Company.init)
    @ObservationIgnored private var laterModel: (String, String)?

    var shelves: [Company] {
        guard alone else { return companies }
        guard let ownKeys else { return [] }
        let mine = ownKeys.all ?? [OwnKeys.Other(id: ownKeys.mind, url: "", models: [ownKeys.model])]
        return mine.map { one in
            if let known = companies.first(where: { $0.id == one.id }), known.models?.isEmpty == false { return known }
            let models = one.id == ownKeys.mind && !one.models.contains(ownKeys.model) ? [ownKeys.model] + one.models : one.models
            return Company(id: one.id, name: OwnKeys.names[one.id] ?? one.id, models: models.map { Model(id: $0, name: Model.short($0)) })
        }
    }

    var thinksWith: Chosen {
        guard alone, let ownKeys else { return onNewPage ? chosen.onNewPage : chosen }
        var now = Chosen()
        (now.company, now.model, now.auto, now.effort) = (ownKeys.mind, ownKeys.model, false, Prefs.shared.effort)
        return now
    }

    func weigh(_ effort: String) {
        Haptic.picked.play()
        chosen.effort = effort
        Prefs.shared.effort = effort
        if ready { line.ask("choose_effort", ["effort": effort]) }
    }

    func lookUpModels() { if ready, !alone { line.ask("models") } }

    func makeDefault(_ company: String, _ id: String) { Haptic.picked.play(); line.ask("default_model", ["service": company, "model": id]) }

    func choose(_ company: String, _ id: String) {
        Haptic.picked.play()
        guard alone else { line.ask("choose_model", ["service": company, "model": id, "fresh": onNewPage]); return }
        guard let keys = ownKeys?.thinking(with: company, id) else { return }
        takeKeys(keys)
        if ready { line.ask("choose_model", ["service": company, "model": id]) } else { laterModel = (company, id) }
    }

    func tap(_ text: String) {
        guard canTalk else { notice = "Your Mac has to be awake for that."; return }
        type(text, tapped: true)
    }

    func broke(_ id: String, _ error: String) { if !byItself, !alone { line.ask("widget_failed", ["id": id, "error": error]) } }

    private func upload(_ id: UUID) {
        guard let items = outbox[id]?.items else { return }
        let pictures = items.compactMap(\.picture), files = items.compactMap { if case .file(let url) = $0.kind { url } else { nil } }
        let group = UUID(), folder = FileManager.default.temporaryDirectory.appending(path: "attached/\(group.uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let shots = pictures.enumerated().compactMap { i, p -> URL? in
            let url = folder.appending(path: "Photo \(Date.now.formatted(.iso8601.year().month().day())) \(group.uuidString.prefix(4)) \(i + 1).jpg")
            return (try? Attached.jpeg(p)?.write(to: url)) == nil ? nil : url
        }
        outbox[id]?.group = group
        outbox[id]?.uploading = true
        if !files.isEmpty { show(Card(id: "handover-\(group)", .handover(group))) }
        uploads[id] = Task {
            let there = await handover.give(files + shots, as: group)
            uploads[id] = nil
            guard outbox[id] != nil else { return }
            outbox[id]?.uploading = false
            if there.count < items.count { notice = "Not everything reached your Mac. Try again." }
            guard !there.isEmpty, ready else { unsent(id); return }
            outbox[id]?.there = there
            sendOut(id)
        }
    }

    private func allow(_ name: String) async -> Bool {
        answer(shortcut: false)
        guard !away else { return false }
        Haptic.asks.play()
        let asked = Shortcut(name: name)
        shortcut = asked
        Task { try? await Task.sleep(for: .seconds(45)); if shortcut == asked { answer(shortcut: false) } }
        return await withCheckedContinuation { allowing = $0 }
    }

    func answer(shortcut yes: Bool) {
        shortcut = nil
        allowing?.resume(returning: yes)
        allowing = nil
    }

    func newTalk() { freshPage(); line.ask("new_talk") }

    private func freshPage() {
        stop()
        passOver()
        cleared.formUnion(cards.filter { $0.key.hasPrefix("cloud-") && !$0.value.unfinished }.keys)
        (asked, retrying) = (nil, nil)
        moments = standing
        used = nil
        (here, hereOwn, turning) = (nil, nil, false)
        page += 1
        own.newTalk()
    }

    @ObservationIgnored private var joining: (Int, Int, Set<UUID>, Set<UUID>)?
    private static let once: Set<String> = ["files", "songs", "music"]

    private func past(_ e: [String: Any], _ most: Int = .max) -> [Moment] {
        var out: [Moment] = []
        var left = (e["shown"] as? [[String: Any]] ?? []).compactMap { one -> (Int, String)? in
            guard let name = one["id"] as? String, let after = one["after"] as? Int, after <= most else { return nil }
            let id = Self.once.contains(name) ? "\(name)-\(e["id"] as? Int ?? 0)" : name
            guard let card = Card(id: id, kind: one["kind"] as? String ?? "", data: one["data"] as? [String: Any] ?? [:]) else { return nil }
            cards[id] = card
            return (after, id)
        }[...]
        func place(_ upTo: Int) { while let next = left.first, next.0 <= upTo { out.append(Moment(old: true, kind: .card(next.1))); left.removeFirst() } }
        place(0)
        for (i, turn) in (e["turns"] as? [[String: Any]] ?? []).prefix(most).enumerated() {
            if let text = turn["text"] as? String { out.append(Moment(old: true, kind: turn["who"] as? String == "User" ? .user(text) : .eevee(text))) }
            place(i + 1)
        }
        place(.max)
        return out
    }

    var onNewPage: Bool { here == nil && hereOwn == nil && !moments.contains { switch $0.kind { case .user: $0.sent == .yes; case .eevee: true; default: false } } }
    var shows: String { onNewPage ? "new" : here.map(String.init) ?? hereOwn.map(AloneTalk.key) ?? "" }

    func bringAlong() {
        guard let there = here, hereOwn == nil, !own.answers else { return }
        let uid = talks.first { $0.id == there }?.uid
        var mine = AloneTalk()
        if let uid { mine.id = uid }
        if let uid, let chat = kept.chat(uid) { let had = kept.chats[uid]?.waits != true; mine.turns = chat.turns.map { .init(who: $0.who, text: $0.text, u: $0.u, old: had ? true : nil) } }
        let known = Set(mine.turns.map(\.text))
        let seen = moments.compactMap { m -> AloneTalk.Turn? in
            switch m.kind {
            case .user(let text) where !text.isEmpty && m.sent == .yes: .init(who: "User", text: text, u: nil, old: true)
            case .eevee(let text) where !text.isEmpty: .init(who: "Eevee", text: text, u: nil, old: true)
            default: nil
            }
        }.suffix(60)
        mine.turns += seen.lastIndex { known.contains($0.text) }.map { seen[($0 + 1)...] } ?? (known.isEmpty ? seen : [])
        guard !mine.turns.isEmpty else { return }
        own.load(mine)
        (here, hereOwn) = (nil, mine.id)
    }


    private var standing: [Moment] {
        let photos = outbox.values.flatMap(\.photos)
        return moments.filter {
            if outbox[$0.id] != nil || photos.contains($0.id) { return true }
            if case .failed = $0.kind { return asked != nil }
            guard case .card(let id) = $0.kind, let card = cards[id] else { return false }
            if case .handover(let group) = card.content { return handover.goes(group) }
            return card.unfinished
        }
    }

    func open(_ talk: Talk) {
        if let uid = talk.uid, talk.isKept { open(kept: uid); return }
        guard ready else { notice = "Your Mac has to be awake to open that."; return }
        stop()
        passOver()
        (asked, retrying) = (nil, nil)
        (moments, here, hereOwn, turning) = (standing, talk.id, nil, true)
        page += 1
        line.ask("talk", ["id": talk.id])
        line.ask("continue_talk", ["id": talk.id])
    }

    struct OwnTalk { let id, title: String }
    var ownTalks: [OwnTalk] {
        _ = page
        return ready && !Prefs.shared.standalone ? [] : own.talks.reversed().filter { kept.chats[$0.key] == nil }.compactMap { t in t.turns.first { $0.who == "User" }.map { OwnTalk(id: t.id, title: String($0.text.prefix(60))) } }
    }

    func open(own id: String) {
        stop()
        guard let turns = own.goBack(to: id) else { return }
        (asked, retrying) = (nil, nil)
        moments = turns.map { turn in
            if let id = turn.card, let data = turn.data.flatMap({ (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }), let card = Card(id: id, kind: "show", data: data) { cards[id] = card; return Moment(old: true, kind: .card(id)) }
            return Moment(old: true, kind: turn.who == "User" ? .user(turn.text) : .eevee(turn.text))
        } + standing
        (here, hereOwn, turning) = (nil, id, false)
        page += 1
    }

    func clearTalks() {
        outbox.keys.forEach(discard)
        Outbox.clear()
        newTalk()
        own.forget()
        kept.delete(Array(kept.chats.keys))
        if ready { line.ask("delete_talks"); (talks, foundTalks, moreTalks) = ([], [], false) }
        page += 1
        Haptic.done.play()
    }

    func olderTalks() {
        guard ready, moreTalks, asksOlder == nil, let last = talks.last else { return }
        asksOlder = last.id
        line.ask("talks_more", ["before": last.id])
    }

    func find(_ words: String) {
        talkQuery = String(words.trimmingCharacters(in: .whitespaces).prefix(200))
        foundTalks = []
        if ready, !talkQuery.isEmpty { line.ask("find_talks", ["query": talkQuery]) }
    }

    func delete(_ talk: Talk) {
        if let uid = talk.uid { if hereOwn.map(AloneTalk.key) == uid { newTalk() }; own.drop([uid]); kept.delete([uid]) }
        if talk.isKept { return }
        if here == talk.id { newTalk() }
        talks.removeAll { $0.id == talk.id }
        foundTalks.removeAll { $0.id == talk.id }
        line.ask("delete_talk", ["id": talk.id])
    }
    func pin(_ talk: Talk) { Haptic.picked.play(); if let uid = talk.uid, talk.isKept { kept.change(uid) { $0.pinned.toggle() }; return }; line.ask("pin_talk", ["id": talk.id, "on": !talk.pinned]) }
    func rename(_ talk: Talk, _ title: String) { if let uid = talk.uid, talk.isKept { kept.change(uid) { $0.title = String(title.prefix(80)) }; return }; line.ask("rename_talk", ["id": talk.id, "title": title]) }

    func approve(_ card: Card, _ fields: [String: String]) {
        guard case .approval(let a) = card.content else { return }
        let mine = card.id.hasPrefix("own-")
        guard mine ? a.status == "waiting" : ready else { return }
        if mine, !Prefs.shared.check.covers(a.verb) { Haptic.sent.play(); carryOut(card.id, a.verb, fields); return }
        Task {
            if mine {
                guard await Owner.confirm("Approve this") else { own.learned("They didn’t unlock the iPhone, so the card is still waiting."); return }
                guard proposed[card.id] != nil else { return }
                Haptic.sent.play()
                carryOut(card.id, a.verb, fields)
                return
            }
            if Prefs.shared.check.covers(a.verb) {
                guard await Owner.confirm("Approve this on your Mac"), ready, cards[card.id]?.waits == true else { return }
            }
            Haptic.sent.play()
            line.ask("approve", ["id": card.id, "fields": fields])
        }
    }

    @ObservationIgnored private var declined: Set<String> = []

    func reject(_ card: Card) {
        guard card.id.hasPrefix("own-") else {
            Haptic.picked.play()
            declined.insert(card.id)
            if ready { line.ask("reject", ["id": card.id]) }
            withAnimation(.fluid) { remove(card.id) }
            return
        }
        if asking[card.id] != nil { answered(card.id, false); return }
        guard proposed.removeValue(forKey: card.id) != nil else { return }
        own.learned("They said no to the card.")
        remove(card.id)
    }
    func cancelJob(_ card: Card) {
        if ready { line.ask("cancel_job", ["id": card.id]); return }
        guard let pairing else { return }
        Task {
            do { try await CloudJobs(pairing: pairing).stop(card.id); remove(card.id) } catch { notice = error.localizedDescription }
        }
    }
    func music(_ action: String, _ value: Double = 0) {
        switch action {
        case "toggle":
            if var now = track { (now.position, now.asOf, now.playing) = (now.elapsed(at: .now), .now, !now.playing); track = now }
            Haptic.picked.play()
        case "seek": if var now = track { (now.position, now.asOf) = (value, .now); track = now }
        case "volume": track?.volume = value
        case "refresh": break
        default: Haptic.picked.play()
        }
        if action != "refresh" { touched = .now }
        if !ready, let logins = own.logins {
            Task {
                let spotify = OwnSpotify(logins: logins)
                do {
                    if action != "refresh" { try await spotify.steer(action, value); try? await Task.sleep(for: .milliseconds(400)) }
                    if let now = try await spotify.now(), !ready { told(["event": ["type": "now_playing", "track": now]]) }
                } catch { if action != "refresh" { notice = error.localizedDescription } }
            }
            return
        }
        line.ask("music", ["action": action, "value": value])
    }

    private func follow() {
        following?.cancel()
        guard let track, track.playing, ready else { return }
        following = Task {
            try? await Task.sleep(for: .seconds(max(5, track.duration - track.elapsed(at: .now) + 1.5)))
            if !Task.isCancelled, ready { music("refresh") }
        }
    }
    func tellWhereMusicPlays() { if ready { line.ask("plays", ["here": Prefs.shared.playsHere]) } }

    func play(_ uri: String) {
        Haptic.picked.play()
        if ready { line.ask("play", ["uri": uri]); return }
        Task { if let problem = await PhoneApps.does(["action": "music", "what": uri])["problem"] as? String { notice = problem } }
    }
    func queue(_ uri: String) { Haptic.picked.play(); line.ask("queue", ["uri": uri]) }
    func findMusic(_ query: String, kind: String = "track") { fetch(.music, "music_find", ["query": query, "kind": query.isEmpty ? "playlist" : kind]) }
    func findMail(_ query: String = "") {
        askedMail = query
        if !ready, let google = own.google {
            loading.insert(.mail)
            Task {
                do { told(["event": try await google("mail_find", ["query": query, "limit": 30]).merging(["type": "mail_list", "query": query]) { $1 }]) }
                catch { told(["event": ["type": "mail_list", "query": query, "items": [], "problem": error.localizedDescription]]) }
            }
            return
        }
        fetch(.mail, "mail_list", ["query": query])
    }
    func askSpending() { fetch(.spending, "spending") }

    private func fetch(_ page: Page, _ type: String, _ more: [String: Any] = [:]) {
        guard ready else { return }
        loading.insert(page)
        line.ask(type, more)
    }

    func answer(_ letter: Letter, _ words: String) {
        self.letter = nil
        type("Reply to the email from \(letter.from) called “\(letter.subject)”: \(words)", own: words)
    }
    func read(_ letter: Letter) { self.letter = letter }
    func fetchLetter(_ letter: Letter) {
        guard opened[letter.id] == nil else { return }
        if !ready, let google = own.google {
            unread[letter.id] = nil
            Task {
                do { told(["event": try await google("mail_read", ["id": letter.id]).merging(["type": "mail_letter"]) { $1 }]) }
                catch { told(["event": ["type": "mail_letter", "id": letter.id, "problem": error.localizedDescription]]) }
            }
            return
        }
        guard ready else { return }
        unread[letter.id] = nil
        line.ask("mail_open", ["id": letter.id])
    }
    func leavePages() { home += 1 }

    @ObservationIgnored private var drafts = 0
    func draft(routine words: String) {
        (draftingRoutine, routineProblem) = (true, nil)
        drafts += 1
        let mine = drafts
        draftsHere = !ready
        if !ready {
            Task {
                guard await fillKeys() else { if drafts == mine { (draftingRoutine, routineProblem) = (false, "Eevee can’t get to your keys just now. Try again in a moment.") }; return }
                do { let made = try await own.draftRoutine(words); guard drafts == mine, draftingRoutine else { return }; (drafted, draftingRoutine) = (Routine(made), false) }
                catch { if drafts == mine, draftingRoutine { (draftingRoutine, routineProblem) = (false, error.localizedDescription) } }
            }
            return
        }
        line.ask("routine_draft", ["text": words, "n": drafts])
        Task { try? await Task.sleep(for: .seconds(60)); if draftingRoutine, drafts == mine { (draftingRoutine, routineProblem) = (false, "That took too long. Try again.") } }
    }
    private func own(_ doing: () throws -> Void) { routineProblem = nil; do { try doing(); matchRoutines() } catch { routineProblem = error.localizedDescription } }
    func saw(routine: Routine) { if !ready { own { ownRoutines.saw(routine.id) }; return }; line.ask("routine_seen", ["id": routine.id]) }
    func talk(about routine: Routine, _ run: Routine.Run) {
        if !ready {
            let text = "\(routine.name): \(run.line)" + (run.body.isEmpty ? "" : "\n\n" + run.body)
            freshPage()
            var mine = AloneTalk()
            (mine.turns, mine.notes) = ([.init(who: "Eevee", text: text)], "What your routine told them:\n\(text)")
            own.load(mine)
            moments = [Moment(old: true, kind: .eevee(text))] + standing
            hereOwn = mine.id
            leavePages()
            return
        }
        line.ask("routine_talk", ["id": routine.id, "at": run.at.timeIntervalSince1970])
    }
    func askRoutines() { if ready { line.ask("routines") } else { tellRoutines(); matchRoutines() } }
    @ObservationIgnored private var saving: (n: String, routine: Routine)?
    func save(routine: Routine) {
        if Prefs.shared.reminds, own.logins != nil { Task { _ = await Reminders.allowed(); tellRoutines() } }
        if !ready {
            own { try ownRoutines.put(routine.sent) }
            if routineProblem == nil { savedRoutines += 1 }
            return
        }
        (savingRoutine, routineProblem, saving) = (true, nil, (UUID().uuidString, routine))
        line.ask("routine_save", ["routine": routine.sent, "n": saving?.n ?? ""])
    }
    func turn(routine: Routine, _ on: Bool) { if !ready { own { try ownRoutines.turn(routine.id, on) }; return }; line.ask("routine_turn", ["id": routine.id, "on": on]) }
    func remove(routine: Routine) { if !ready { own { ownRoutines.remove(routine.id) }; return }; line.ask("routine_remove", ["id": routine.id]) }
    func run(routine: Routine) { if !ready { Task { if let said = await ownRoutines.run(routine.id) { notice = said } }; return }; line.ask("routine_run", ["id": routine.id]) }

    func checkCloud() async {
        guard let pairing else { return }
        if let (on, _) = try? await CloudJobs(pairing: pairing).list() { cloudOn = on }
    }

    func told(_ words: [String: Any]) {
        if words["file"] != nil { files.ended(words); return }
        if let word = words["shell"] as? String { shell.said(word); return }
        if let voice = words["voice"] as? String {
            switch voice {
            case "open":
                if pen, session == .none, closing == 0 {
                    starting?.cancel()
                    for one in outbox.values where one.out { outbox[one.id]?.tries += 1; expire(one.id) }
                    return
                }
                guard session == .opening, closing == 0 else { return }
                session = .open
                starting?.cancel()
                if talking, !muted { for sound in before { hear(sound) } }
                (recent, hinted) = ([], nil)
            case "flush": plainVoice.stop(); audio.hush()
            case "busy":
                if closing > 0 { closing -= 1; return }
                for one in outbox.values where one.out { unsent(one.id) }
                putRowBack()
                if pen, session == .none { (pen, phase) = (false, .asleep); notice = "Eevee is busy on your Mac. Try again in a moment."; return }
                let unsure = called == "maybe"
                finished()
                if !unsure { notice = "Eevee is busy on your Mac. Try again in a moment." }
            case "closed":
                if closing > 0 { closing -= 1; return }
                for one in outbox.values where one.out { unsent(one.id) }
                putRowBack()
                if pen, session == .none { (pen, phase) = (false, .asleep); return }
                finished()
            default: break
            }
        }
        if let keys = words["keys"] as? [String: Any] {
            if let why = keys["why"] as? String { takeKeys(nil); whyNoKeys = why } else if given.contains("keys"), let mine = OwnKeys(keys) { whyNoKeys = nil; takeKeys(mine) }
            if let (company, id) = laterModel { laterModel = nil; line.ask("choose_model", ["service": company, "model": id]) }
            return
        }
        if let lock = words["chats"] as? String { if given.contains("chats") { takeChats(lock) }; return }
        if let lock = words["logins"] as? String { if given.contains("logins") { takeLogins(lock) }; return }
        if let key = words["google"] as? [String: Any] { if given.contains("google") { takeGoogle(GoogleKey(key)) }; return }
        guard let e = words["event"] as? [String: Any] else { return }
        switch e["type"] as? String {
        case "alone_kept":
            guard let id = e["id"] as? String else { return }
            own.given(id)
            sentBack.remove(id)
            if let mine = e["talk"] as? Int, hereOwn.map(AloneTalk.key) == AloneTalk.key(id) { (here, hereOwn) = (mine, nil) }
        case "say" where session != .open || dictating || !(talking || Prefs.shared.readsAloud): break
        case "say":
            clear()
            let sound = plainVoice.sound(e["text"] as? String ?? "", language: ownKeys?.language ?? "en-IN")
            Task { for await piece in sound { audio.play(piece) } }
        case "state":
            guard let next = Phase(rawValue: e["state"] as? String ?? "") else { return }
            if next == .thinking || next == .working { retrying = nil }
            if session == .none, pen { phase = next == .thinking || next == .working ? next : .asleep; if next == .thinking { liveEevee = nil }; return }
            guard session != .none, next != .asleep else { return }
            phase = next
            island.show(self)
            if next == .listening { leaveNow() }
            if next == .thinking { liveEevee = nil; clear() }
        case "user_text":
            liveEevee = nil
            let text = e["text"] as? String ?? ""
            if let n = (e["n"] as? String).flatMap(UUID.init(uuidString:)), reached.contains(n) { return }
            if e["final"] as? Bool == true, let mine = echoed(e["n"] as? String, text) {
                if let feeling = Feeling(hearing: text) { feel(feeling) }
                arrived(mine)
                return
            }
            if liveUser == nil { asked = nil; moments.removeAll { if case .failed = $0.kind { true } else { false } } }
            if let i = moments.lastIndex(where: { $0.id == liveUser }) { moments[i].kind = .user(text) } else { liveUser = add(.user(text)) }
            if e["final"] as? Bool == true { liveUser = nil }
            if let feeling = Feeling(hearing: text) { feel(feeling) }
        case "false_wake": island.show(self); if let last = moments.last, case .user = last.kind, last.sent == .yes { moments.removeLast() }; liveUser = nil
        case "eevee_line":
            if let i = moments.lastIndex(where: { $0.id == liveEevee }), let text = e["text"] as? String, !text.isEmpty { moments[i].kind = .eevee(text) }
            liveEevee = nil
        case "eevee_done":
            let said = (e["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !said.isEmpty, e["interrupted"] as? Bool != true, !talking, !Prefs.shared.readsAloud { announces("Eevee: " + String(Words.inline(said).characters)) }
        case "eevee_text":
            retrying = nil
            let written = e["written"] as? Bool == true
            let piece = written ? e["text"] as? String ?? "" : (e["text"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            guard !piece.isEmpty, liveEevee != nil || !piece.allSatisfy(\.isWhitespace) else { return }
            if let i = moments.lastIndex(where: { $0.id == liveEevee }), case .eevee(let said) = moments[i].kind { moments[i].kind = .eevee(written ? said + piece : Exhibit.unlinked(said + " " + piece)) } else { liveEevee = add(.eevee(written ? piece : Exhibit.unlinked(piece))) }
        case "card":
            guard let id = e["id"] as? String, let card = Card(id: id, kind: e["kind"] as? String ?? "", data: e["data"] as? [String: Any] ?? [:]) else { return }
            let before = cards[id]
            if case .music(let t) = card.content { track = t }
            if case .web(let w) = card.content, !w.working || w.turn.isEmpty, let open = liveTurn { finishTurn(open, done: false) }
            show(card)
            if before == nil, card.waits { Haptic.asks.play() }
            if let before, before.ended == nil, let well = card.ended { (well ? Haptic.done : .failed).play() }
        case "card_removed": if let id = e["id"] as? String { remove(id) }
        case "talks":
            let newest = (e["items"] as? [[String: Any]] ?? []).compactMap(Talk.init), more = e["more"] as? Bool ?? false
            let all = Talk.joined(talks, newest: newest, more: more)
            if all.count == newest.count { moreTalks = more }
            (talks, asksOlder) = (all, nil)
            if session != .none { here = e["current"] as? Int ?? here }
        case "talks_older":
            guard asksOlder != nil, asksOlder == e["before"] as? Int else { return }
            asksOlder = nil
            let have = Set(talks.map(\.id))
            talks += (e["items"] as? [[String: Any]] ?? []).compactMap(Talk.init).filter { !have.contains($0.id) }
            moreTalks = e["more"] as? Bool ?? false
        case "talks_found": if e["query"] as? String == talkQuery { foundTalks = (e["items"] as? [[String: Any]] ?? []).compactMap(Talk.init) }
        case "now_playing":
            track = (e["track"] as? [String: Any]).flatMap(Track.init)
            see { ($0.song, $0.songAt) = track?.playing == true ? (.init(title: track!.title, artist: track!.artist), $0.song?.title == track!.title && Date.now.timeIntervalSince($0.songAt ?? .distantPast) < 600 ? $0.songAt : .now) : (nil, nil) }
        case "music_found":
            loading.remove(.music)
            problems[.music] = e["problem"] as? String
            let found = (e["items"] as? [[String: Any]] ?? []).compactMap(Song.init)
            if (e["query"] as? String ?? "").isEmpty { playlists = found } else { songs = found }
        case "mail_list":
            guard (e["query"] as? String ?? askedMail) == askedMail else { return }
            loading.remove(.mail)
            problems[.mail] = e["problem"] as? String
            letters = (e["items"] as? [[String: Any]] ?? []).compactMap(Letter.init)
        case "routine_drafted":
            guard e["n"] as? Int ?? drafts == drafts, draftingRoutine else { return }
            draftingRoutine = false
            if let made = (e["routine"] as? [String: Any]).flatMap(Routine.init) { drafted = made } else { routineProblem = e["problem"] as? String }
        case "routine_talk": if let id = e["talk"] as? Int, let talk = talks.first(where: { $0.id == id }) { open(talk); leavePages() }
        case "routines":
            routines = (e["items"] as? [[String: Any]] ?? []).compactMap(Routine.init)
            matchRoutines(after: 3)
            if let n = e["unsaved"] as? String, n != saving?.n { return }
            routineProblem = e["problem"] as? String
            if savingRoutine, let saving, routineProblem == nil, e["saved"] as? String == saving.n || e["saved"] == nil && routines.contains(where: { $0.same(as: saving.routine) }) { savedRoutines += 1; savingRoutine = false }
            if routineProblem != nil { savingRoutine = false }
        case "spending":
            loading.remove(.spending)
            spending = Spending(e)
        case "show_file":
            guard let id = e["id"] as? String, let file = (e["file"] as? [String: Any]).flatMap(MacFile.init) else { return }
            let here = UIApplication.shared.applicationState == .active
            if here { showing = file }
            reply(id, here ? ["ok": true] : ["ok": false, "problem": "It’s on a card on the iPhone. Eevee isn’t in front there, so it isn’t open yet."])
        case "close_shown":
            guard let id = e["id"] as? String else { return }
            let which = e["which"] as? String ?? "latest", open = onScreen
            let at = open.isEmpty ? nil : ["latest", "all"].contains(which) ? 0 : Named.pick(which, from: open)
            if at != nil { closings += 1 }
            reply(id, ["closed": at.map { open[$0].name } ?? ""])
        case "take_files":
            guard let id = e["id"] as? String else { return }
            let wanted = (e["files"] as? [[String: Any]] ?? []).compactMap(MacFile.init), group = UUID()
            show(Card(id: "handover-\(group)", .handover(group)))
            Task {
                let problem = await handover.take(wanted, as: group)
                (problem == nil ? Haptic.done : .failed).play()
                reply(id, problem.map { ["ok": false, "problem": $0] } ?? ["ok": true])
            }
        case "use_phone":
            guard let id = e["id"] as? String else { return }
            Task { reply(id, await PhoneApps.does(e)) }
        case "model_now": if let now = Chosen(e) { chosen = now; if Prefs.shared.effort != now.effort { Prefs.shared.effort = now.effort } }
        case "room": used = e["used"] as? Int
        case "models":
            let all = (e["companies"] as? [[String: Any]] ?? []).compactMap(Company.init)
            guard !all.isEmpty else { return }
            companies = all
            UserDefaults.standard.set(try? JSONSerialization.data(withJSONObject: all.map(\.said)), forKey: "companies")
        case "talk_now":
            let id = e["id"] as? Int
            guard id != here || moments.isEmpty || e["same"] as? Bool != true else { return }
            guard let id else {
                let kept = standing, given = Array(moments.reversed().prefix { if case .photo = $0.kind { true } else { false } }.reversed()).filter { m in !kept.contains { $0.id == m.id } }
                if here != nil || moments.contains(where: \.old) { moments = kept + given; page += 1 }
                here = nil
                return
            }
            let unsure = id == here || onNewPage ? outbox.values.filter { one in !moments.contains { $0.sent == .yes && $0.kind == .user(one.asks) } }.map(\.id) : []
            joining = (id, e["turns"] as? Int ?? 0, Set(moments.map(\.id)).subtracting(outbox.values.flatMap { $0.photos + [$0.id] }), Set(unsure))
            line.ask("talk", ["id": id])
        case "talk":
            if let (id, turns, known, unsure) = joining, e["id"] as? Int == id {
                joining = nil
                let there = (e["turns"] as? [[String: Any]] ?? []).prefix(turns).filter { $0["who"] as? String == "User" }.compactMap { $0["text"] as? String }
                for one in unsure { if let post = outbox[one], there.contains(where: post.isEcho) { discard(one) } }
                let kept = standing, since = moments.filter { m in !known.contains(m.id) && !kept.contains { $0.id == m.id } }
                moments = past(e, turns) + kept + since
                (here, hereOwn, turning, page) = (id, nil, false, page + 1)
                return
            }
            guard (e["id"] as? Int ?? here) == here else { return }
            turning = false
            page += 1
            moments = past(e) + standing
        case "mail_letter":
            guard let full = (e["letter"] as? [String: Any]).flatMap(Letter.init) else {
                if let id = e["id"] as? String { unread[id] = e["problem"] as? String ?? "That email couldn’t be opened." }
                return
            }
            unread[full.id] = nil
            opened[full.id] = full
            if full.id == letter?.id { letter = full }
        case "browse_seen":
            looking = false
            if let image = (e["image"] as? String).flatMap({ Data(base64Encoded: $0) }).flatMap(UIImage.init(data:)) { glimpse = image } else { glimpse = nil }
        case "browse_live":
            guard let id = e["id"] as? String else { return }
            guard given.contains("shell"), let url = (e["url"] as? String).flatMap(URL.init(string:)), LiveTurn.ours(url) else { reply(id, ["done": false]); return }
            liveTurn = LiveTurn(id: id, url: url)
        case "error" where e["failed"] as? Bool == true && asked != nil && !talking:
            answerFailed(e["message"] as? String ?? "That didn’t work. Try again.", e["credit"] as? String)
        case "notice", "error":
            if e["failed"] as? Bool == true { putRowBack() }
            notice = e["message"] as? String ?? e["text"] as? String
            if e["type"] as? String == "error", Date.now.timeIntervalSince(touched) < 12 { touched = .distantPast; music("refresh") }
        default: break
        }
    }

    struct LiveTurn: Identifiable {
        let id: String, url: URL
        static func ours(_ url: URL) -> Bool { url.scheme == "https" && url.user() == nil && (url.host() == "browserbase.com" || url.host()?.hasSuffix(".browserbase.com") == true) }
    }

    private(set) var frames: [String: UIImage] = [:]
    func keep(_ picture: UIImage, for id: String) { if frames.count > 6, frames[id] == nil { frames = [:] }; frames[id] = picture }
    var browsing: Bool { cards.values.contains { if case .web(let w) = $0.content { w.working } else { false } } }
    var ownBrowsing: Bool { own.browser != nil }
    var watchesWeb: Bool { ownBrowsing || given.contains("shell") }

    func lookAtBrowser() async {
        if let mine = own.browser { glimpse = mine.latest.flatMap(UIImage.init(data:)); return }
        guard watchesWeb, ready, !looking else { return }
        looking = true
        line.ask("browse_look")
        for _ in 0..<80 where looking { try? await Task.sleep(for: .milliseconds(100)) }
        looking = false
    }

    func stopBrowsing() { Haptic.ended.play(); if ownBrowsing { own.stopBrowsing() } else { line.ask("browse_stop") } }
    func takeOver() { if let live = own.browser?.live, handing != nil { liveTurn = LiveTurn(id: "own", url: live) } else { line.ask("browse_take") } }

    func finishTurn(_ turn: LiveTurn, done: Bool) {
        guard liveTurn?.id == turn.id else { return }
        if turn.id == "own" { handedBack(done); return }
        liveTurn = nil
        reply(turn.id, ["done": done])
    }

    private func reply(_ id: String, _ more: [String: Any]) { line.ask("phone_reply", more.merging(["id": id]) { $1 }) }

    func unlockFiles() async -> Bool {
        guard Prefs.shared.locksFiles, Date.now.timeIntervalSince(filesOpened) > 300 else { return true }
        guard await Owner.prove("See your Mac’s files") ?? true else { return false }
        filesOpened = .now
        return true
    }

    func look(at path: String) {
        guard given.contains("files") else { notice = "Turn on Files for this iPhone on your Mac first: Eevee, Settings, Phone."; return }
        Task {
            guard await unlockFiles() else { return }
            do { showing = try await files.items("about", ["path": path]).compactMap(MacFile.init).first } catch { notice = error.localizedDescription }
        }
    }

    func hand(_ urls: [URL]) {
        guard ready, !urls.isEmpty else { return }
        let group = UUID()
        show(Card(id: "handover-\(group)", .handover(group)))
        Task {
            let there = await handover.give(urls, as: group)
            if !there.isEmpty { line.ask("handed", ["paths": there]); Haptic.done.play() } else { Haptic.failed.play() }
        }
    }

    private func show(_ card: Card) {
        stale.remove(card.id)
        if declined.contains(card.id), card.waits { if ready { line.ask("reject", ["id": card.id]) }; return }
        if cards[card.id] != card { cards[card.id] = card }
        if !moments.contains(where: { $0.kind == .card(card.id) }) { add(.card(card.id)) }
    }

    private func remove(_ id: String) {
        moments.removeAll { $0.kind == .card(id) }
        cards[id] = nil
    }

    private func toCloud(_ id: UUID) {
        guard let pairing, let one = outbox[id] else { return }
        outbox[id]?.uploading = true
        Task {
            do { try await CloudJobs(pairing: pairing).start(one.asks); arrived(id); asked = nil; watchCloud(again: true) } catch {
                unsent(id)
                notice = error.localizedDescription
            }
        }
    }

    private func echoed(_ n: String?, _ text: String) -> UUID? {
        if let n, let id = UUID(uuidString: n), outbox[id] != nil { return id }
        guard n == nil || n == "" else { return nil }
        let same = moments.filter { outbox[$0.id]?.isEcho(text) == true }
        return same.first { $0.sent == .going }?.id ?? (talking ? nil : same.first?.id)
    }

    private func starter(_ pairing: Pairing) -> (String) async -> String {
        { [weak self] task in
            do { try await CloudJobs(pairing: pairing).start(task) } catch { return error.localizedDescription }
            self?.watchCloud(again: true)
            return "Started. Its card is on the screen."
        }
    }

    private func watchCloud(again: Bool = false) {
        guard link == .waitingForMac, let pairing else {
            if link != .connecting { clouded?.cancel(); clouded = nil; inCloud = false }
            return
        }
        guard clouded == nil || again else { return }
        clouded?.cancel()
        clouded = Task {
            while !Task.isCancelled {
                var busy = false
                if let (on, there) = try? await CloudJobs(pairing: pairing).list(), !Task.isCancelled {
                    (inCloud, cloudOn) = (on, on)
                    own.cloud = on ? starter(pairing) : nil
                    for card in there where !cleared.contains(card.id) { show(card) }
                    for (id, card) in cards where id.hasPrefix("cloud-") && card.unfinished && !there.contains(where: { $0.id == id }) { remove(id) }
                    busy = there.contains(where: \.unfinished)
                }
                try? await Task.sleep(for: .seconds(busy ? 4 : 30))
            }
        }
    }

    @discardableResult
    private func add(_ kind: Moment.Kind) -> UUID {
        let new = Moment(kind: kind)
        moments.append(new)
        return new.id
    }

    private func feel(_ new: Feeling) {
        feeling = new
        felt?.cancel()
        felt = Task { try? await Task.sleep(for: .seconds(2.6)); if !Task.isCancelled { feeling = nil } }
    }
}
