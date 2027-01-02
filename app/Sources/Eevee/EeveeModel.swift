import AppKit
import CryptoKit
import LocalAuthentication
import AVFoundation
import EventKit
import SwiftUI
import UniformTypeIdentifiers
import Observation

enum Place: Hashable {
    case chat, mail, music, files, routines, settings
    case past(Int)
}

struct Moment: Identifiable, Equatable {
    enum Kind: Equatable { case user(String), eevee(String), card(String), given([URL]), failed(String, credit: Service?) }
    let id: Int
    var kind: Kind
    var old = false
    var mine: Bool { switch kind { case .user, .given: true; default: false } }
}

struct Talk: Identifiable, Equatable {
    let id: Int
    let title: String
    let started: Date
    var pinned = false
    var last = ""

    static func read(_ e: [String: Any]) -> Talk? {
        guard let id = e["id"] as? Int, let title = e["title"] as? String else { return nil }
        return Talk(id: id, title: title, started: Date(timeIntervalSince1970: e["started"] as? Double ?? 0), pinned: e["pinned"] as? Bool ?? false, last: e["last"] as? String ?? "")
    }

    static func joined(_ old: [Talk], newest: [Talk], more: Bool) -> [Talk] {
        let have = Set(newest.map(\.id))
        guard more, let end = newest.last, let at = old.firstIndex(where: { $0.id == end.id }), old[..<at].allSatisfy({ have.contains($0.id) }) else { return newest }
        return newest + old[(at + 1)...].filter { !have.contains($0.id) }
    }
}

struct Word: Identifiable, Equatable {
    let id: Int
    let heard, meant: String
}

struct Turn: Identifiable, Equatable {
    let id: Int
    let who, text: String

    static func woven(_ turns: [Turn], _ cards: [(id: String, after: Int)]) -> [Moment.Kind] {
        var out: [Moment.Kind] = [], left = cards.sorted { $0.after < $1.after }[...]
        func place(_ upTo: Int) { while let next = left.first, next.after <= upTo { out.append(.card(next.id)); left.removeFirst() } }
        place(0)
        for (i, turn) in turns.enumerated() {
            if turn.who == "User", case .user(let before)? = out.last { out[out.count - 1] = .user(before + " " + turn.text) } else { out.append(turn.who == "User" ? .user(turn.text) : .eevee(turn.text)) }
            place(i + 1)
        }
        place(.max)
        return out
    }
}

struct Letter: Identifiable, Equatable {
    let id, from, address, subject: String
    let replyTo: String
    let date: Date?
    let unread: Bool
    var text = ""
    var attachments: [String] = []

    init?(_ d: [String: Any]) {
        guard let id = d["id"] as? String else { return nil }
        self.id = id
        from = d["from"] as? String ?? ""
        address = d["address"] as? String ?? ""
        replyTo = (d["reply_to"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? address
        subject = d["subject"] as? String ?? ""
        date = (d["date"] as? String).flatMap {
            try? Date($0, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: false).timeZone(separator: .colon))
        }
        unread = d["unread"] as? Bool ?? false
        text = d["text"] as? String ?? ""
        attachments = d["attachments"] as? [String] ?? []
    }
}

struct Draft: Equatable {
    var to = "", cc = "", bcc = "", subject = "", body = ""
    var files: [URL] = []
    var replyTo: String?
    var sending = false
    var problem: String?

    init() {}

    init(answering l: Letter) {
        to = l.replyTo
        subject = l.subject.lowercased().hasPrefix("re:") ? l.subject : "Re: \(l.subject)"
        replyTo = l.id
    }
}

struct Repo: Identifiable, Equatable {
    let id: URL
    let name, about, language: String
    let stars: Int
    let isPrivate: Bool

    init?(_ d: [String: Any]) {
        guard let name = d["title"] as? String, let url = (d["url"] as? String).flatMap(URL.init(string:)), url.scheme == "https" else { return nil }
        (id, self.name, about, language) = (url, name, d["about"] as? String ?? "", d["site"] as? String ?? "")
        (stars, isPrivate) = (d["stars"] as? Int ?? 0, d["private"] as? Bool ?? false)
    }
}

struct Computer: Identifiable, Equatable, Codable {
    var id: String { name }
    let name, address: String
}

struct Reply: Equatable {
    let app, name, text: String
    let moods: [String]
    var writing: String?
    var problem = ""

    static func label(_ mood: String) -> String {
        switch mood { case "nice": "Nice"; case "like_me": "Like me"; case "blunt": "Blunt"; case "explicit": "Explicit"; default: mood }
    }
}

struct Approval: Equatable {
    enum Status: String { case waiting, acting, done, failed }
    let verb: String
    var fields: [String: String]
    let status: Status
    let note: String
}

struct SearchSource: Identifiable, Equatable {
    let title: String, site: String, url: URL
    var id: URL { url }
}

struct Song: Identifiable, Equatable {
    let id: String
    let title, by: String
    let artwork: URL?
    let duration: Double

    init?(_ d: [String: Any]) {
        guard let uri = d["uri"] as? String, let title = d["title"] as? String else { return nil }
        id = uri
        self.title = title
        by = d["by"] as? String ?? ""
        artwork = (d["artwork"] as? String).flatMap(URL.init(string:))
        duration = d["duration"] as? Double ?? 0
    }
}

struct FileHit: Identifiable, Equatable {
    let name, text: String
    let url: URL
    var id: URL { url }
}

struct Job: Equatable {
    enum Status: String { case working, done, failed }
    var title: String
    var status: Status
    var step = "", summary = "", body = ""
    var documents: [URL] = []
    var helpers: [Helper] = []
    var cost = 0.0

    var finished: String {
        "Finished" + (helpers.count > 1 ? " with \(helpers.count) helpers" : "") + (cost > 0 ? ", for \(cost < 0.01 ? "" : "about ")\(Spending.dollars(cost))" : "")
    }

    struct Helper: Equatable {
        let name: String, status: Status, step: String
        init?(_ d: [String: Any]) {
            guard let name = d["name"] as? String else { return nil }
            (self.name, status, step) = (name, Status(rawValue: d["state"] as? String ?? "") ?? .working, d["step"] as? String ?? "")
        }
    }
}

struct Memory: Identifiable, Equatable {
    let id: Int
    let text: String
    var talk: Int?
}

struct KnownFile: Identifiable, Equatable {
    let name: String
    let problem: String?
    var id: String { name }
}

struct Track: Equatable {
    var title, artist, album: String
    var artwork: URL?
    var playing: Bool
    var position, duration: Double
    var volume = 50.0
    var shuffling = false, repeating = false
    var asOf = Date()

    init(title: String, artist: String, album: String, playing: Bool, position: Double, duration: Double, asOf: Date = Date()) {
        (self.title, self.artist, self.album) = (title, artist, album)
        (self.playing, self.position, self.duration, self.asOf) = (playing, position, duration, asOf)
    }

    init?(_ d: [String: Any]) {
        guard let title = d["title"] as? String else { return nil }
        self.init(title: title, artist: d["artist"] as? String ?? "", album: d["album"] as? String ?? "",
                  playing: d["playing"] as? Bool ?? false,
                  position: d["position"] as? Double ?? 0, duration: d["duration"] as? Double ?? 0)
        artwork = (d["artwork"] as? String).flatMap(URL.init(string:))
        volume = d["volume"] as? Double ?? 50
        shuffling = d["shuffling"] as? Bool ?? false
        repeating = d["repeating"] as? Bool ?? false
    }

    func elapsed(at date: Date) -> Double {
        min(duration, max(0, position + (playing ? date.timeIntervalSince(asOf) : 0)))
    }
}

struct Card: Identifiable, Equatable {
    enum Search: Equatable { case loading, failed, done(answer: String, sources: [SearchSource]) }
    enum Content: Equatable {
        case search(query: String, Search)
        case music(Track)
        case app(name: String)
        case songs(query: String, [Song])
        case connectSpotify
        case files(query: String, [FileHit])
        case job(Job)
        case web(WebRun)
        case approval(Approval)
        case reply(Reply)
        case inbox(query: String, [Letter])
        case letter(Letter)
        case connectMail
        case offerPhone(id: String, name: String)
        case browse(URL)
        case timer(Countdown)
        case agenda([Plan])
        case added(Plan)
        case github(title: String, about: String, [Repo])
        case shown(Exhibit)
        case widget(Interactive)
    }
    let id: String
    var content: Content

    init(id: String, content: Content) { (self.id, self.content) = (id, content) }

    var waits: Bool {
        switch content {
        case .job(let j): j.status == .working
        case .web(let w): w.working
        case .approval(let a): a.status == .waiting || a.status == .acting
        case .timer(let t): t.ringing
        case .reply, .offerPhone: true
        default: false
        }
    }

    var isShown: Bool { switch content { case .shown, .widget: true; default: false } }

    var isLookedAt: Bool {
        switch content {
        case .shown, .widget, .browse, .letter: true
        default: false
        }
    }

    var heading: (icon: String, title: String) {
        switch content {
        case .search: ("globe", "Web search")
        case .music: ("music_note_2", "Now playing")
        case .songs: ("music_note_2", "Songs")
        case .app: ("window", "App")
        case .connectSpotify: ("spotify", "Spotify")
        case .reply(let r): (r.app.lowercased(), r.app)
        case .files: ("search", "Files")
        case .job: ("document_text", "Background job")
        case .web: ("globe", "On the web")
        case .approval(let a): a.verb == "send" ? ("send", "Email draft") : a.verb == "event" ? ("calendar_ltr", "Invitation") : a.verb.hasSuffix("_event") ? ("calendar_ltr", "Calendar") : ["message", "unsend"].contains(a.verb) ? (a.fields["on"]?.lowercased() ?? "chat", a.fields["on"] ?? "Message") : a.verb == "run" ? ("window_console", "Command") : ("cursor", "Eevee asks")
        case .inbox: ("mail_inbox", "Mail")
        case .letter: ("mail", "Email")
        case .connectMail: ("gmail", "Gmail")
        case .offerPhone(_, let name): ("phone", name)
        case .browse(let url): (FileItem(url)?.isFolder == true ? "folder" : "document", url.lastPathComponent)
        case .timer: ("clock", "Timer")
        case .agenda: ("calendar_ltr", "Calendar")
        case .added(let p): p.kind == .event ? ("calendar_ltr", p.google ? "Added to Google Calendar" : "Added to Calendar") : ("alert", "Added to Reminders")
        case .github: ("github", "GitHub")
        case .shown(let s): ("eye", s.title)
        case .widget(let w): ("cursor", w.title)
        }
    }

    init?(id: String, kind: String, data: [String: Any]) {
        self.id = id
        switch kind {
        case "search":
            guard let query = data["query"] as? String else { return nil }
            switch data["status"] as? String {
            case "done":
                let sources = (data["sources"] as? [[String: Any]] ?? []).compactMap { s -> SearchSource? in
                    guard let text = s["url"] as? String, let url = URL(string: text),
                          ["http", "https"].contains(url.scheme) else { return nil }
                    return SearchSource(title: s["title"] as? String ?? text, site: s["site"] as? String ?? "", url: url)
                }
                content = .search(query: query, .done(answer: data["answer"] as? String ?? "", sources: sources))
            case "failed": content = .search(query: query, .failed)
            default: content = .search(query: query, .loading)
            }
        case "music":
            guard let track = Track(data) else { return nil }
            content = .music(track)
        case "songs":
            let songs = (data["items"] as? [[String: Any]] ?? []).compactMap(Song.init)
            guard !songs.isEmpty else { return nil }
            content = .songs(query: data["query"] as? String ?? "", songs)
        case "files":
            let hits = (data["items"] as? [[String: Any]] ?? []).compactMap { f -> FileHit? in
                guard let name = f["name"] as? String, let path = f["path"] as? String else { return nil }
                return FileHit(name: name, text: f["text"] as? String ?? "", url: URL(filePath: path))
            }
            guard !hits.isEmpty else { return nil }
            content = .files(query: data["query"] as? String ?? "", hits)
        case "task":
            guard let title = data["title"] as? String else { return nil }
            content = .job(Job(
                title: title, status: Job.Status(rawValue: data["status"] as? String ?? "") ?? .working,
                step: data["step"] as? String ?? "", summary: data["summary"] as? String ?? "",
                body: data["body"] as? String ?? "",
                documents: (data["documents"] as? [String] ?? []).map { URL(filePath: $0) },
                helpers: (data["helpers"] as? [[String: Any]] ?? []).compactMap(Job.Helper.init), cost: data["cost"] as? Double ?? 0))
        case "web":
            guard let web = WebRun(data) else { return nil }
            content = .web(web)
        case "reply":
            content = .reply(Reply(app: data["app"] as? String ?? "", name: data["name"] as? String ?? "", text: data["text"] as? String ?? "", moods: data["moods"] as? [String] ?? []))
        case "approval":
            guard let fields = data["fields"] as? [String: String] else { return nil }
            content = .approval(Approval(
                verb: data["verb"] as? String ?? "run", fields: fields,
                status: Approval.Status(rawValue: data["status"] as? String ?? "") ?? .failed,
                note: data["note"] as? String ?? ""))
        case "inbox":
            let letters = (data["items"] as? [[String: Any]] ?? []).compactMap(Letter.init)
            guard !letters.isEmpty else { return nil }
            content = .inbox(query: data["query"] as? String ?? "", letters)
        case "letter":
            guard let letter = Letter(data) else { return nil }
            content = .letter(letter)
        case "github":
            let repos = (data["sources"] as? [[String: Any]] ?? []).compactMap(Repo.init)
            content = .github(title: data["title"] as? String ?? "", about: data["answer"] as? String ?? "", repos)
        case "show":
            guard let shown = Exhibit(data) else { return nil }
            content = .shown(shown)
        case "widget":
            guard let widget = Interactive(data) else { return nil }
            content = .widget(widget)
        case "connect_mail": content = .connectMail
        case "connect_spotify": content = .connectSpotify
        case "app":
            guard let name = data["name"] as? String else { return nil }
            content = .app(name: name)
        default: return nil
        }
    }
}

@MainActor @Observable
final class EeveeModel {
    enum Setup: Equatable { case starting, needsKeys, ready, failed(String) }

    private(set) var setup = Setup.starting
    let updates = Updates()
    @ObservationIgnored private(set) lazy var browser: Browser = {
        let it = Browser()
        it.stop = { [weak self] in self?.brain.send("browse_stop") }
        it.hires = { [weak self] in try await self?.browsePlace.hire() }
        return it
    }()
    @ObservationIgnored private(set) lazy var browsePlace = BrowsePlace(key: UserDefaults.demo ? "" : Keychain.read(.browserbase)) { Keychain.write(.browserbase, $0) }
    @ObservationIgnored private(set) lazy var plugs: Plugs = {
        let it = Plugs(kept: UserDefaults.demo ? "" : Keychain.read(.plugs)) { Keychain.write(.plugs, $0) }
        it.send = { [weak self] in self?.brain.send($0, $1) }
        it.locked = { [weak self] in self?.needsKeys() ?? false }
        return it
    }()
    private(set) var skills: [Skill] = []
    var editingSkill: Skill? { didSet { skillProblem = nil } }
    private(set) var skillProblem: String?
    @ObservationIgnored private var savingSkill = false
    func save(skill: Skill) { savingSkill = true; brain.send("skill_save", ["id": skill.id, "name": skill.name, "about": skill.about, "how": skill.how]) }
    func turn(skill: Skill, _ on: Bool) { brain.send("skill_turn", ["id": skill.id, "on": on]) }
    func remove(skill: Skill) { brain.send("skill_remove", ["id": skill.id]) }
    func bring(skill url: URL) { brain.send("skill_bring", ["path": url.path(percentEncoded: false)]) }
    func fetch(skill link: String) { skillProblem = nil; brain.send("skill_fetch", ["address": link]) }
    private(set) var routines: [Routine] = []
    var editingRoutine: Routine? { didSet { routineProblem = nil } }
    private(set) var routineProblem: String?
    @ObservationIgnored private var savingRoutine = false
    private(set) var draftingRoutine = false
    func askRoutines() { brain.send("routines") }
    @ObservationIgnored private var drafts = 0
    func draft(routine words: String) {
        (draftingRoutine, routineProblem) = (true, nil)
        drafts += 1
        brain.send("routine_draft", ["text": words, "n": drafts])
        let mine = drafts
        Task { try? await Task.sleep(for: .seconds(60)); if draftingRoutine, drafts == mine { (draftingRoutine, routineProblem) = (false, "That took too long. Try again.") } }
    }
    func saw(routine: Routine) { brain.send("routine_seen", ["id": routine.id]) }
    func talk(about routine: Routine, _ run: Routine.Run) { brain.send("routine_talk", ["id": routine.id, "at": run.at.timeIntervalSince1970]) }
    @ObservationIgnored private var savingAs = ""
    func save(routine: Routine) { (savingRoutine, savingAs) = (true, UUID().uuidString); brain.send("routine_save", ["routine": routine.sent, "n": savingAs]) }
    func turn(routine: Routine, _ on: Bool) { brain.send("routine_turn", ["id": routine.id, "on": on]) }
    func remove(routine: Routine) { brain.send("routine_remove", ["id": routine.id]) }
    func run(routine: Routine) { brain.send("routine_run", ["id": routine.id]) }
    var readsTexts = UserDefaults.own.bool(forKey: "readsTexts") { didSet { UserDefaults.own.set(readsTexts, forKey: "readsTexts"); brain.send("texts", ["on": readsTexts]) } }
    private(set) var textsProblem = ""
    private(set) var coders: [Coder] = []
    func lookForCoders() { brain.send("coders") }
    @ObservationIgnored private(set) lazy var near: NearVoice = {
        let it = NearVoice()
        it.slow = { [weak self] in self?.report(Dictation.fetching) }
        it.send = { [weak self] in self?.brain.send($0, $1) }
        return it
    }()
    private(set) var watches: [Watch] = []
    func turn(watch: Watch, _ on: Bool) { brain.send("watch_turn", ["id": watch.id, "on": on]) }
    func remove(watch: Watch) { brain.send("watch_remove", ["id": watch.id]) }
    @ObservationIgnored private(set) lazy var backup: Backup = {
        let it = Backup()
        it.send = { [weak self] in self?.brain.send($0, $1) }
        return it
    }()
    @ObservationIgnored private(set) lazy var dictating: Dictating = {
        let it = Dictating()
        it.language = { [weak self] in self?.english ?? "en-US" }
        it.known = { [weak self] in self?.vocabulary.map { ($0.heard, $0.meant) } ?? [] }
        it.send = { [weak self] message in
            guard let self, setup == .ready, !keysAway else { return false }
            brain.send("touch_up", message)
            return true
        }
        it.makeWay = { [weak self] in
            guard let self else { return false }
            if voice != nil { audio.hush(); endVoice() }
            stopReading()
            hushNews()
            Task { await self.wake.stop() }
            return audioRunning
        }
        it.over = { [weak self] in Task { await self?.refreshListening() } }
        return it
    }()

    @ObservationIgnored private(set) lazy var selected: Selected = {
        let it = Selected()
        it.send = { [weak self] in self?.brain.send("touch_up", $0) }
        it.report = { [weak self] in self?.report($0) }
        return it
    }()
    var idle: Bool {
        phase == .asleep && composing.isEmpty && timers.isEmpty && !phones.items.contains(where: \.on) && !cards.values.contains(where: \.waits) && !routines.contains(where: \.running) && !browser.working && !dictating.on
    }
    private(set) var phase = Phase.asleep
    private(set) var moments: [Moment] = []
    private(set) var cards: [String: Card] = [:]
    private(set) var notice: String?
    private(set) var overlaid = false
    @ObservationIgnored private var saidBefore = ""
    @ObservationIgnored private var heardAt = Date.distantPast
    private var spoken = false
    var talking: Bool { calling && spoken && phase != .asleep && !overlaid }
    var calling: Bool { voice != nil }
    var writing: Bool { voice == nil && [.thinking, .working].contains(phase) }
    @ObservationIgnored private var pen: URLSessionWebSocketTask?
    @ObservationIgnored private var unheard = false
    private(set) var reading: String?
    @ObservationIgnored private var readingID = ""
    @ObservationIgnored private var aloud: [NSSound] = []
    @ObservationIgnored private var readOut: Task<Void, Never>?
    private(set) var floating: [String] = [] { didSet { for id in oldValue where !floating.contains(id) { Tube.shared.stop(in: id) } } }
    private(set) var turnsOf: Int?
    var deleting: Talk?
    private(set) var page = 0
    var orbAt = CGPoint(x: 430, y: 66)
    var inNotch = UserDefaults.own.object(forKey: "notch") as? Bool ?? (!UserDefaults.demo || ProcessInfo.processInfo.environment["EEVEE_DEMO_NOTCH"] != nil) {
        didSet { UserDefaults.own.set(inNotch, forKey: "notch"); home?.settle(); overlay?.settle() }
    }
    var notchMusic = UserDefaults.own.object(forKey: "notchMusic") as? Bool ?? true { didSet { UserDefaults.own.set(notchMusic, forKey: "notchMusic") } }
    var notchHover = UserDefaults.own.object(forKey: "notchHover") as? Bool ?? true { didSet { UserDefaults.own.set(notchHover, forKey: "notchHover") } }
    enum Theme: String, CaseIterable {
        case system, light, dark
        var name: String { ["System", "Light", "Dark"][Self.allCases.firstIndex(of: self)!] }
        @MainActor func wear() { NSApp?.appearance = self == .system ? nil : NSAppearance(named: self == .dark ? .darkAqua : .aqua) }
    }
    var theme = UserDefaults.own.string(forKey: "theme").flatMap(Theme.init) ?? .system { didSet { UserDefaults.own.set(theme.rawValue, forKey: "theme"); theme.wear() } }
    var inDock = UserDefaults.own.object(forKey: "inDock") as? Bool ?? true { didSet { UserDefaults.own.set(inDock, forKey: "inDock"); settleIcons?() } }
    var inMenuBar = UserDefaults.own.object(forKey: "inMenuBar") as? Bool ?? true { didSet { UserDefaults.own.set(inMenuBar, forKey: "inMenuBar"); settleIcons?() } }
    @ObservationIgnored var settleIcons: (() -> Void)?
    var notch: CGSize?
    var nearNotch = false
    var notchDepth: CGFloat = 0
    var notched = false
    var orbMoved = UserDefaults.own.array(forKey: "orbSpot") != nil
    var fullScreen = false
    private(set) var pinned: Set<String> = []
    @ObservationIgnored private var tucked: Set<String> = []
    @ObservationIgnored private var known: [String: Plan] = [:]
    @ObservationIgnored private var gone: Set<String> = []
    @ObservationIgnored private var saidBye = false
    private(set) var timers: [Countdown] = []
    var searching = false
    private(set) var today: [Plan] = []
    private(set) var todayIs = Calendar.current.startOfDay(for: .now)
    private(set) var calendarAllowed = Planner.allowed
    private(set) var computers: [Computer] = (UserDefaults.own.data(forKey: "computers"))
        .flatMap { try? JSONDecoder().decode([Computer].self, from: $0) } ?? []
    @ObservationIgnored private let clock = Timers()
    @ObservationIgnored private let planner = Planner()
    private(set) var greeting = false
    private(set) var perked = false
    @ObservationIgnored private var perking: Task<Void, Never>?
    var filesNear = false
    private(set) var typing = false
    private(set) var caption: String?
    var line: String? { caption ?? using.map { "Working in \($0). Move the mouse to stop." } }
    @ObservationIgnored private var asking: String?
    var captions = UserDefaults.own.object(forKey: "captions") as? Bool ?? true {
        didSet { UserDefaults.own.set(captions, forKey: "captions") }
    }
    var bodyShape = (UserDefaults.own.object(forKey: "eeveeShape") as? Int).flatMap(BodyShape.init) ?? .flower {
        didSet { UserDefaults.own.set(bodyShape.rawValue, forKey: "eeveeShape") }
    }
    var bodyColor = (UserDefaults.own.object(forKey: "eeveeColor") as? Int).flatMap(BodyColor.init) ?? .lavender {
        didSet { UserDefaults.own.set(bodyColor.rawValue, forKey: "eeveeColor") }
    }
    private(set) var feeling: Feeling?
    @ObservationIgnored private var calmingDown: Task<Void, Never>?
    private func feel(_ new: Feeling) {
        feeling = new
        calmingDown?.cancel()
        calmingDown = Task {
            try? await Task.sleep(for: .seconds(2.6))
            if !Task.isCancelled { feeling = nil }
        }
    }
    private(set) var problem: String?
    var name = UserDefaults.own.string(forKey: "name") ?? "" {
        didSet { UserDefaults.own.set(name, forKey: "name"); sendSpeech() }
    }
    var voiceName = UserDefaults.own.string(forKey: "voice") ?? "aura-2-thalia-en" {
        didSet { UserDefaults.own.set(voiceName, forKey: "voice"); sendSpeech() }
    }
    var english = UserDefaults.own.string(forKey: "english") ?? EeveeModel.usualEnglish() {
        didSet { UserDefaults.own.set(english, forKey: "english"); sendSpeech() }
    }
    @ObservationIgnored private var sample: NSSound?
    @ObservationIgnored private var planTimer: Timer?
    var macVoice = UserDefaults.own.string(forKey: "macVoice") ?? "" { didSet { UserDefaults.own.set(macVoice, forKey: "macVoice"); sendSpeech() } }
    var elevenVoice = UserDefaults.own.string(forKey: "elevenVoice") ?? Voices.usual { didSet { UserDefaults.own.set(elevenVoice, forKey: "elevenVoice"); sendSpeech() } }
    var voiceHere: String {
        get { switch ring.speech { case .elevenlabs: elevenVoice; case .mac: macVoice.isEmpty ? NearVoice.voices(for: english).first?.id ?? "" : macVoice; default: voiceName } }
        set { switch ring.speech { case .elevenlabs: elevenVoice = newValue; case .mac: macVoice = newValue; default: voiceName = newValue } }
    }

    nonisolated static func usualEnglish(_ region: String? = Locale.current.region?.identifier) -> String {
        switch region { case "IN", "LK", "NP", "BD", "PK": "en-IN"; case "GB", "IE": "en-GB"; case "AU", "NZ": "en-AU"; default: "en-US" }
    }

    private func sendSpeech() { brain.send("speech", ["name": name, "voice": voiceHere, "language": english, "expect": expectsNames, "answers": answersAloud, "calls_you": callsYou]) }
    var answersAloud = UserDefaults.own.object(forKey: "answersAloud") as? Bool ?? true { didSet { UserDefaults.own.set(answersAloud, forKey: "answersAloud"); sendSpeech() } }
    var callsYou = UserDefaults.own.string(forKey: "callsYou") ?? "boss" { didSet { UserDefaults.own.set(callsYou, forKey: "callsYou"); sendSpeech() } }
    var expectsNames = UserDefaults.own.object(forKey: "expectsNames") as? Bool ?? true { didSet { UserDefaults.own.set(expectsNames, forKey: "expectsNames"); sendSpeech() } }
    func hearVoice(_ id: String) { brain.send("voice_sample", ["voice": id]) }
    private(set) var micDenied = false
    @ObservationIgnored private var echo: Task<Void, Never>?
    private(set) var wakeReady = false { didSet { if wakeReady != oldValue { settleEar() } } }
    @ObservationIgnored private var steady: Task<Void, Never>?
    static var steadyAfter = 10.0

    private func settleEar() {
        steady?.cancel()
        guard wakeReady else { return }
        hasHeard = true
        steady = Task { try? await Task.sleep(for: .seconds(Self.steadyAfter)); if !Task.isCancelled { (earProblem, deafTries) = (false, 0) } }
    }

    private var hasHeard = false
    private(set) var earProblem = false
    @ObservationIgnored private var deafTries = 0
    @ObservationIgnored private var hearingAgain: Task<Void, Never>?

    var hearing: Hearing {
        Hearing(away: keysAway, denied: micDenied, other: micWith, wanted: wakeEnabled, ready: wakeReady || hasHeard && !earProblem, broken: earProblem)
    }

    private(set) var spotifyConnected = false
    private(set) var spending: Spending?
    var phones = Phones([:])
    let google = GoogleLink(access: GoogleAccess.read())
    let vault = KeyVault()
    @ObservationIgnored private var opening: Task<Void, Never>?
    @ObservationIgnored private var offered: Set<String> = []
    var phoneCode = ""
    var place = Place.chat {
        didSet { if case .past(let id) = place, place != oldValue { pastMoments = []; brain.send("talk", ["id": id]) } }
    }
    private(set) var talks: [Talk] = []
    private(set) var pastMoments: [Moment] = [] {
        didSet { let now = Self.shown(in: moments + pastMoments); for id in Self.shown(in: oldValue).subtracting(now) where !floating.contains(id) { cards[id] = nil } }
    }
    private static func shown(in all: [Moment]) -> Set<String> { Set(all.compactMap { if case .card(let id) = $0.kind { id } else { nil } }) }
    @ObservationIgnored private var joining: (Int, Int, Int)?
    private(set) var currentTalk: Int?
    private(set) var foundTalks: [(talk: Talk, text: String)] = []
    private(set) var moreTalks = false
    @ObservationIgnored private var asksOlder: Int?
    private var pickedTalk: Talk?
    private(set) var vocabulary: [Word] = []
    var composing = ""
    var giving: [URL] = []
    var correcting: String?
    @ObservationIgnored private var resuming: Int?
    @ObservationIgnored private var endedAt = Date.distantPast
    private(set) var letters: [Letter] = []
    private(set) var letter: Letter?
    private(set) var letterLoading = false
    private(set) var letterProblem: String?
    private(set) var mailLoading = false
    private(set) var unread = 0
    private(set) var listProblem: String?
    var draft: Draft?
    private(set) var track: Track?
    private(set) var songs: [Song] = []
    private(set) var playlists: [Song] = []
    private(set) var musicLoading = false
    private(set) var musicProblem: String?
    var folder = FileManager.default.homeDirectoryForCurrentUser
    var chosen: URL?
    private(set) var found: [URL]?
    private(set) var finding = false
    @ObservationIgnored private var mailQuery = ""
    @ObservationIgnored private var musicQuery = ""
    @ObservationIgnored private var musicKind = ""
    @ObservationIgnored private var fileQuery = ""
    @ObservationIgnored private var talkQuery = ""
    @ObservationIgnored private var lettersToFloat: Set<String> = []
    private(set) var mailAddress = ""
    private(set) var mailProblem: String?
    private(set) var mailConnecting = false
    private(set) var memories: [Memory] = []
    private(set) var files: [KnownFile] = []
    var learns = UserDefaults.own.object(forKey: "learns") as? Bool ?? true {
        didSet {
            UserDefaults.own.set(learns, forKey: "learns")
            brain.send("learn", ["on": learns])
        }
    }
    var keyStatus: [String: String]?
    var wakeEnabled = UserDefaults.own.object(forKey: "wake") as? Bool ?? true {
        didSet {
            UserDefaults.own.set(wakeEnabled, forKey: "wake")
            Task { await refreshListening() }
        }
    }

    @ObservationIgnored let audio = AudioIO()
    @ObservationIgnored var showWindow: (() -> Void)?
    @ObservationIgnored var closeWindow: ((Bool) -> Bool)?
    @ObservationIgnored var windowIsOpen: () -> Bool = { false }
    @ObservationIgnored private var opened: Opened?
    @ObservationIgnored private var pageIsNewest = false
    @ObservationIgnored var inWindow: () -> Bool = { false }
    enum News: String, CaseIterable {
        case off, who, all
        var name: String { switch self { case .off: "Off"; case .who: "Say who it’s from"; case .all: "Read it aloud" } }
    }
    var news = UserDefaults.own.string(forKey: "news").flatMap(News.init) ?? .off { didSet { UserDefaults.own.set(news.rawValue, forKey: "news"); sendNews() } }
    var newsGroups = UserDefaults.own.bool(forKey: "newsGroups") { didSet { UserDefaults.own.set(newsGroups, forKey: "newsGroups"); sendNews() } }
    var newsInstagram = UserDefaults.own.bool(forKey: "newsInstagram") { didSet { UserDefaults.own.set(newsInstagram, forKey: "newsInstagram"); sendNews() } }
    var newsAsks = UserDefaults.own.bool(forKey: "newsAsks") { didSet { UserDefaults.own.set(newsAsks, forKey: "newsAsks"); sendNews() } }
    var explicit = UserDefaults.own.bool(forKey: "explicit") { didSet { UserDefaults.own.set(explicit, forKey: "explicit"); sendNews() } }
    private func sendSpot() {
        Task {
            let lent = phones.items.contains(where: \.logins) ? await browsePlace.lent() : [:]
            brain.send("browses", lent.merging(["spot": browsePlace.spot]) { $1 })
        }
    }
    private func sendNews() {
        brain.send("news", ["how": news.rawValue, "groups": newsGroups, "instagram": newsInstagram, "asks": newsAsks, "explicit": explicit])
    }
    @ObservationIgnored private var announcing = false
    @ObservationIgnored private var newsSound: NSSound?
    @ObservationIgnored private var newsTimer: Task<Void, Never>?

    struct WhatsApp: Equatable {
        var connected = false, linked = false
        var name = "", code = "", problem = ""
        var asked = false
    }
    var whatsapp = WhatsApp()
    struct Instagram: Equatable {
        var connected = false, busy = false
        var name = "", problem = ""
    }
    var instagram = Instagram()
    @ObservationIgnored private var signingIn: InstagramSignIn?
    @ObservationIgnored var overlay: Overlay?
    @ObservationIgnored var home: Notch?
    @ObservationIgnored private(set) lazy var board: Board = {
        let b = Board(model: self)
        b.acted = { [weak self] in self?.brain.send("lesson_did") }
        b.stopped = { [weak self] in self?.brain.send("lesson_stop") }
        b.drew = { [weak self] in self?.circled() }
        b.home = { [weak self] in self?.overlay?.orb(on: $0) }
        return b
    }()
    @ObservationIgnored private lazy var hands: Hands = {
        let h = Hands()
        h.onStop = { [weak self] in self?.brain.send("hands_stopped") }
        return h
    }()
    private(set) var using: String?
    @ObservationIgnored private var shot: Shot?
    @ObservationIgnored private var clearing: Task<Void, Never>?
    @ObservationIgnored private var held = false
    @ObservationIgnored private let brain = Brain()
    @ObservationIgnored private var wake: WakeWord!
    @ObservationIgnored private let uplink = Uplink()
    @ObservationIgnored private var voice: URLSessionWebSocketTask?
    @ObservationIgnored private var liveUser: Int?
    @ObservationIgnored private var liveEevee: Int?
    @ObservationIgnored private var momentCount = 0
    @ObservationIgnored private var musicPoll: Task<Void, Never>?
    @ObservationIgnored private var problemTimer: Task<Void, Never>?
    @ObservationIgnored private var restarts = 0
    @ObservationIgnored private var launches = 0
    @ObservationIgnored private var healthy: Task<Void, Never>?
    @ObservationIgnored private var dark = false
    @ObservationIgnored private var screens: [NSObjectProtocol] = []
    @ObservationIgnored private var audioRunning = false
    @ObservationIgnored private let sharing = MicShare()
    let ring = KeyRing()
    let awake = Awake()
    var lidAwake = UserDefaults.own.bool(forKey: "lidAwake") {
        didSet { UserDefaults.own.set(lidAwake, forKey: "lidAwake"); keepAwake() }
    }
    var stayAwake = StayAwake(rawValue: UserDefaults.own.string(forKey: "stayAwake") ?? "") ?? .plugged {
        didSet { UserDefaults.own.set(stayAwake.rawValue, forKey: "stayAwake"); keepAwake() }
    }
    var introducing = UserDefaults.own.bool(forKey: "introducing") { didSet { UserDefaults.own.set(introducing, forKey: "introducing"); if introducing, !oldValue { onStep = firstStep } } }
    private var onStep: SetupStep?
    var setupStep: SetupStep { get { onStep ?? firstStep } set { onStep = newValue } }
    var pastCloud: Bool { vault.on || UserDefaults.own.bool(forKey: "askedCloud") || UserDefaults.own.bool(forKey: "hadKeys") && !ring.works(ring.mind) }
    private var firstStep: SetupStep { .first(cloud: pastCloud, mind: ring.works(ring.mind), voice: ring.works(ring.speech)) }
    func endSetup() { (introducing, onStep) = (false, nil); UserDefaults.own.set(true, forKey: "askedCloud") }
    @ObservationIgnored private var takingBack: Task<Void, Never>?
    @ObservationIgnored private var mending: Task<Void, Never>?
    @ObservationIgnored private var changes = 0
    @ObservationIgnored private var ears = Ears()
    @ObservationIgnored private var listening: Timer?
    @ObservationIgnored private let plainVoice = PlainVoice()
    private(set) var micWith: String?
    var sharesMic = UserDefaults.own.object(forKey: "sharesMic") as? Bool ?? true { didSet { UserDefaults.own.set(sharesMic, forKey: "sharesMic"); othersListen(sharing.users) } }

    init() {
        wake = WakeWord(onWake: { [weak self] call in Task { @MainActor in self?.woke(call) } },
                        onHint: { [weak self, uplink] on in uplink.hint(on); Task { @MainActor in self?.perk(on) } },
                        onFail: { [weak self] in Task { @MainActor in await self?.wakeFailed() } })
        let wake = wake!, uplink = uplink
        let tap = dictating.tap
        audio.onMic = { buffer in
            if tap.took(buffer) { return }
            wake.hear(buffer)
            uplink.push(buffer)
        }
        watchEars()
        audio.onDeviceChange = { [weak self] in Task { @MainActor in self?.deviceChanged() } }
        brain.onEvent = { [weak self] in self?.handle($0) }
        brain.onExit = { [weak self] in self?.brainStopped() }
        let spaces = NSWorkspace.shared.notificationCenter
        screens = [spaces.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.screen(off: true) } },
                   spaces.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.screen(off: false) } },
                   DistributedNotificationCenter.default().addObserver(forName: .init("com.spotify.client.PlaybackStateChanged"), object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.spotifySaid() } }]
        if !UserDefaults.demo {
            awake.onHold = { [weak self] in self?.restInTheDark() }
            awake.onSleep = { [weak self] in self?.brain.send("mac_sleeps") }
            awake.onWake = { [weak self] in self?.brain.send("mac_wakes") }
            awake.start()
            keepAwake()
        }
        Keychain.vault = vault.values
        vault.onMove = { [weak self] in self?.keysMoved() }
        ring.onKey = { [weak self] service, key in self?.gotKey(service, key) }
        ring.onTake = { [weak self] in self?.vault.mayReplace() }
        ring.onRelay = { [weak self] anew in guard let self else { return }; anew || !phones.ready ? relayChanged() : vault.relayUpdated() }
        google.onChange = { [weak self] in
            guard let self else { return }
            letters = []
            endVoice()
            Task { await self.launch() }
        }
        ring.onChoice = { [weak self] in self?.choiceChanged() }
        if !UserDefaults.demo {
            planTimer = .scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in Task { @MainActor in if let self, self.ring.works(.chatgpt) { await self.renewPlan() } } }
        }
    }

    func launch(again: Bool = false) async {
        let demo = ProcessInfo.processInfo.environment["EEVEE_DEMO"] == "1"
        launches += 1
        let mine = launches
        opening?.cancel()
        healthy?.cancel()
        if !keysAway { stopReading(); browser.quit() }
        if !demo, vault.on, !vault.isOpen {
            if case .failed = setup { retrying = true } else if !keysAway { setup = .starting }
            retrying = retrying || keysAway
            defer { retrying = false }
            do {
                try await vault.open()
                guard mine == launches else { return }
                readKeysAgain()
            } catch {
                guard mine == launches else { return }
                if (error as? KeyVault.Trouble)?.away == true { await openWithoutKeys(mine) } else { setup = .failed(error.localizedDescription) }
                guard mine == launches else { return }
                opening = Task { await Signal.change(within: 15); guard !Task.isCancelled else { return }; if case .failed = setup {} else if !keysAway { return }; opening = nil; await launch(again: again) }
                return
            }
        }
        if introducing, onStep == nil { onStep = firstStep }
        guard demo || ring.enough else { setup = .needsKeys; introducing = true; return }
        if !demo, !vault.on, !vault.hasRelay, !introducing, !UserDefaults.own.bool(forKey: "askedCloud") { introducing = true; UserDefaults.own.set(true, forKey: "hadKeys") }
        if !demo, ring.works(.chatgpt) { await renewPlan() }
        guard mine == launches else { return }
        if !again && !keysAway || setup != .ready { setup = .starting }
        keysAway = false
        do {
            let spotify = demo ? "refresh-0" : Keychain.read(.spotify)
            spotifyConnected = !spotify.isEmpty
            let saved = demo ? [] : Keychain.read(.gmail).split(separator: "\n").map(String.init)
            let mail = saved.count == 2 ? (address: saved[0], password: saved[1]) : (address: demo ? "you@gmail.com" : "", password: "")
            mailAddress = mail.address
            near.stop()
            backup.stopped()
            try await brain.start(keys: demo ? ["deepgram_key": "good", "anthropic_key": "good"] : keysForBrain(), spotify: spotify, mail: mail, learn: learns, phones: demo ? "" : Keychain.read(.phones))
            guard mine == launches else { return }
            setup = .ready
            healthy = Task { try? await Task.sleep(for: .seconds(60)); if !Task.isCancelled { restarts = 0 } }
            if !demo { Task { await vault.asWished() }; keepRelayNew() }
            speaksWith = ring.speech
            (draftingRoutine, savingRoutine) = (false, false)
            checkKeys()
            askPhones()
            sendComputers()
            plugs.tell()
            brain.send("skills")
            if readsTexts { brain.send("texts", ["on": true]) }
            sendNews()
            browsePlace.onChange = { [weak self] in self?.sendSpot() }
            sendSpot()
            sendSpeech()
            if spotifyConnected { brain.send("music", ["action": "refresh"]) }
        } catch {
            guard mine == launches else { return }
            setup = .failed(error.localizedDescription)
            return
        }
        await startAudio()
    }

    private(set) var keysAway = false

    private func openWithoutKeys(_ mine: Int) async {
        guard !keysAway || setup != .ready else { return }
        do {
            near.stop()
            backup.stopped()
            try await brain.start(keys: ["away": true], spotify: "", mail: (address: "", password: ""), learn: false, phones: "")
            guard mine == launches else { return }
            (keysAway, setup) = (true, .ready)
            brain.send("skills")
        } catch {
            guard mine == launches else { return }
            setup = .failed(error.localizedDescription)
        }
    }

    func needsKeys() -> Bool {
        if keysAway { report("Your keys are on your Cloudflare, which can’t be reached right now.") }
        return keysAway
    }

    private func readKeysAgain() {
        ring.refresh()
        google.again(GoogleAccess.read())
        plugs.again(Keychain.read(.plugs))
        browsePlace.again(Keychain.read(.browserbase))
    }

    private func keysMoved() {
        readKeysAgain()
        endVoice()
        Task { await launch() }
    }

    @ObservationIgnored private var renewing: Task<Void, Never>?

    private func keepRelayNew() {
        guard renewing == nil, vault.hasRelay, ring.hasToken else { return }
        renewing = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                if !idle { try? await Task.sleep(for: .seconds(300)); continue }
                guard ring.keepsToken, let there = await vault.version(), idle else { try? await Task.sleep(for: .seconds(1800)); continue }
                if there >= RelaySetup.version { return }
                await ring.renew()
                try? await Task.sleep(for: .seconds(7200))
            }
        }
    }

    func relayIsOld(for what: String) async -> Bool? {
        guard let there = await vault.version() else { report("Your Cloudflare couldn’t be reached. Check your connection."); return nil }
        return there < (what == "logins" ? 6 : 5)
    }

    static func loginLock() -> String { chatLock(read: { Keychain.here(.logins) }, write: { Keychain.keep(.logins, $0) }) }
    static func keep(loginLock new: String, write: (String) -> Bool = { Keychain.keep(.logins, $0) }) -> String { Data(web: new)?.count == 32 && write(new) ? new : "" }

    static func chatLock(read: () -> String = { Keychain.here(.chats) }, write: (String) -> Bool = { Keychain.keep(.chats, $0) }) -> String {
        let kept = read()
        if Data(web: kept)?.count == 32 { return kept }
        let new = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }.web
        return write(new) ? new : ""
    }

    private func keysForBrain() -> [String: Any] {
        let mind = ring.mind, pick = ring.model(mind)
        return ["mind": mind.rawValue, "mind_key": mind == .claude ? "" : mind == .chatgpt ? ChatGPTPlan.read()?.access ?? "" : Keychain.read(mind.kept), "mind_url": mind == .own ? ring.own.address : "",
                "effort": UserDefaults.standard.string(forKey: "effort") ?? "low", "mind_talk": pick, "accounts": ring.accounts, "work_mind": ring.work?.service.rawValue ?? "", "work_model": ring.work?.model ?? "", "speech": ring.speech.rawValue, "anthropic_key": mind == .claude ? Keychain.read(.anthropic) : "",
                "deepgram_key": ring.speech == .deepgram ? Keychain.read(.deepgram) : "", "eleven_key": ring.speech == .elevenlabs ? Keychain.read(.elevenlabs) : "", "vault_key": vault.lockForPhones, "chat_lock": Self.chatLock(), "login_lock": Self.loginLock(), "google_key": google.access?.lock ?? "", "google_address": google.access?.address ?? ""]
    }

    private func renewPlan() async {
        guard let plan = ChatGPTPlan.read(), plan.until < .now.addingTimeInterval(900) else { return }
        do {
            let new = try await plan.renewed()
            new.keep()
            brain.send("mind_key", ["key": new.access, "service": "chatgpt"])
        } catch SignInProblem.declined { ring.signedOut(.chatgpt) } catch {}
    }

    private func gotKey(_ service: Service, _ key: String) {
        guard !service.takesKey || Keychain.write(service.kept, key) else { report("The keychain didn’t take the key. Unlock it, then paste the key again."); return }
        keyStatus = nil
        guard ring.enough else { return }
        if service.thinks, setup == .ready, ring.speech == speaksWith { tellAccounts(); return }
        guard service == ring.mind || service == ring.speech else { return }
        endVoice()
        Task { await launch() }
    }

    private var thinksNow = Chosen()
    func weigh(_ effort: String) { brain.send("choose_effort", ["effort": effort]) }
    var thinksWith: Chosen { onNewPage ? thinksNow.onNewPage : thinksNow }
    private(set) var used: Int?
    @ObservationIgnored private var speaksWith: Service?

    func think(_ company: String, _ id: String) { brain.send("choose_model", ["service": company, "model": id, "fresh": onNewPage]) }

    var onNewPage: Bool { currentTalk == nil && !moments.contains { switch $0.kind { case .user, .eevee: true; default: false } } }
    private var shows: String { onNewPage ? "new" : currentTalk.map(String.init) ?? "" }

    private func choiceChanged() {
        keyStatus = nil
        if ring.speech == .mac, speaksWith != .mac, !UserDefaults.demo { Task { [english] in await Dictation.prepare(english) } }
        guard ring.enough else { return }
        guard setup == .ready, ring.speech == speaksWith else { endVoice(); Task { await launch(again: true) }; return }
        tellAccounts()
    }

    private func tellAccounts() {
        Task {
            if ring.works(.chatgpt) { await renewPlan() }
            brain.send("minds", keysForBrain().filter { ["accounts", "mind", "mind_talk", "work_mind", "work_model"].contains($0.key) })
            checkKeys()
        }
    }

    private func relayChanged() {
        vault.relayUpdated()
        guard !introducing else { if ring.enough { Task { endVoice(); await launch(again: true) } }; return }
        Task {
            endVoice()
            await launch(again: true)
        }
    }

    func checkKeys() { brain.send("check_keys") }

    private func startAudio() async {
        let simulated = ProcessInfo.processInfo.environment["EEVEE_MIC_FILE"] != nil
        let allowed = simulated ? true : await AVCaptureDevice.requestAccess(for: .audio)
        micDenied = !allowed
        guard allowed else { return }
        if !simulated, sharing.onChange == nil {
            sharing.onChange = { [weak self] in self?.othersListen($0) }
            sharing.start()
        }
        guard micWith == nil || voice != nil, dictating.state != .hearing else { return }
        guard wakeEnabled && (!dark || awake.held) || voice != nil else { return }
        starting = true
        defer { starting = false }
        do {
            try await audio.wait()
            audioRunning = true
            await refreshListening()
        } catch {
            audioRunning = false
            report("Eevee can't use the microphone. \(error.localizedDescription)")
        }
    }

    private func othersListen(_ users: [MicShare.User]) {
        takingBack?.cancel()
        let before = micWith
        guard sharesMic, let first = users.first else {
            guard before != nil else { return }
            takingBack = Task {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                micWith = nil
                audio.mayHear = true
                if audioRunning { await refreshListening() } else { await startAudio() }
            }
            return
        }
        micWith = first.name
        guard before == nil else { return }
        if voice != nil, spoken { audio.hush(); brain.send("sleep") } else { letGo() }
    }

    private func screen(off: Bool) {
        dark = off
        if off { musicPoll?.cancel(); restInTheDark() } else {
            Task { await refreshListening() }
            if track != nil { brain.send("music", ["action": "refresh"]) }
        }
    }

    private func restInTheDark() {
        guard dark, voice == nil, phase == .asleep, dictating.state != .hearing else { return }
        if awake.held { Task { await refreshListening() }; return }
        guard audioRunning else { return }
        audioRunning = false
        wakeReady = false
        audio.stop()
        Task { await wake.stop() }
    }

    private func letGo() {
        guard micWith != nil, voice == nil || !spoken, dictating.state != .hearing else { return }
        audioRunning = false
        wakeReady = false
        perk(false)
        audio.mayHear = false
        audio.stop()
        Task { await wake.stop() }
    }

    @ObservationIgnored private var starting = false

    private func refreshListening() async {
        if dictating.state == .hearing { return }
        if voice == nil, phase == .asleep, audioRunning {
            let left = await audio.speaksFor
            if left > 0 { try? await Task.sleep(for: .seconds(left + 0.1)) }
            if voice == nil, micWith == nil { try? await audio.wait() }
        }
        if micWith != nil, voice == nil { letGo() }
        if !wakeEnabled, audioRunning, voice == nil, phase == .asleep { audioRunning = false; audio.stop() }
        if dark, !awake.held { restInTheDark() }
        if wakeEnabled, !audioRunning, voice == nil, micWith == nil, !micDenied, setup == .ready, !keysAway, !starting, !dark || awake.held { await startAudio(); return }
        guard audioRunning, wakeEnabled, voice == nil else {
            wakeReady = false
            await wake.stop()
            return
        }
        do {
            try await wake.start()
            wakeReady = voice == nil && wakeEnabled
        } catch {
            wakeReady = false
            await wake.stop()
            lostName()
        }
    }

    private func wakeFailed() async {
        wakeReady = false
        lostName()
    }

    private func lostName() {
        earProblem = deafTries > 0
        let wait = Hearing.pause(after: deafTries)
        deafTries += 1
        hearingAgain?.cancel()
        hearingAgain = Task {
            try? await Task.sleep(for: .seconds(wait))
            if !Task.isCancelled, voice == nil, !wakeReady { await refreshListening() }
        }
    }

    func lookAtMicrophone() {
        guard micDenied, AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { return }
        micDenied = false
        Task { await refreshListening() }
    }

    private func deviceChanged() {
        guard audioRunning else { return }
        changes += 1
        ears.changed()
        guard mending == nil else { return }
        mending = Task {
            defer { mending = nil }
            var waits = [1.0, 3, 10][...], afresh = false
            while audioRunning {
                var seen: Int
                repeat { seen = changes; try? await Task.sleep(for: .seconds(0.3)) } while seen != changes
                guard audioRunning else { return }
                do {
                    if voice == nil { try await audio.wait(afresh: afresh) } else { try await audio.converse(afresh: afresh) }
                    if seen == changes { return }
                    afresh = false
                } catch {
                    guard let wait = waits.popFirst() else { report("The microphone changed and Eevee couldn't switch to it."); return }
                    afresh = true
                    try? await Task.sleep(for: .seconds(wait))
                }
            }
        }
    }

    private func watchEars() {
        listening?.invalidate()
        listening = .scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.audioRunning, self.mending == nil, !self.micDenied, self.micWith == nil, self.voice == nil || self.spoken else { return }
                guard self.ears.restarts(deaf: self.audio.deafFor, heard: self.audio.hasCome) else { return }
                let seen = self.changes
                Brain.note("no sound came from the microphone, so it starts again")
                self.mending = Task {
                    do { if self.voice == nil { try await self.audio.wait(afresh: true) } else { try await self.audio.converse(afresh: true) } } catch { Brain.note("the microphone didn't start again") }
                    self.mending = nil
                    if self.changes != seen { self.deviceChanged() }
                }
            }
        }
    }

    private func brainStopped() {
        backup.stopped()
        near.stop()
        stopReading()
        browser.quit()
        endVoice()
        healthy?.cancel()
        guard restarts < 5 else {
            setup = .failed("Eevee's brain keeps stopping. The log is at ~/Library/Logs/Eevee.log.")
            return
        }
        restarts += 1
        let wait = pow(2, Double(restarts - 1)), now = launches
        setup = .starting
        Task { try? await Task.sleep(for: .seconds(wait)); if now == launches { await launch() } }
    }

    private(set) var retrying = false

    func retry() {
        restarts = 0
        Task { await launch() }
    }

    func quit() {
        awake.stop()
        audio.stop()
        brain.stop()
    }

    func demoOffer() {
        overlay?.show()
        overlaid = true
        present(Card(id: "offer-a", content: .offerPhone(id: "a", name: "iPhone")))
    }

    func demoUnsend() {
        overlay?.show()
        overlaid = true
        present(Card(id: "unsend", content: .approval(Approval(verb: "unsend", fields: ["on": "Instagram", "to": "Nachos (@nachos)", "at": "Wed 30 Dec, 1:08 AM", "text": "See you at six, I'll bring the tickets."], status: .waiting, note: ""))))
    }

    func demoStay() async {
        let video = Exhibit(["title": "Paper Boat", "blocks": [["type": "video", "items": [["id": "aqz-KE-bpKQ", "title": "Winter slop", "by": "Paper Boat"]]]]])!
        func now(_ what: String) { print("STAY \(what): \(floating.joined(separator: ", "))"); fflush(stdout) }
        for card in [Card(id: "video", content: .shown(video)), Card(id: "agenda", content: .agenda([]))] { cards[card.id] = card; float(card.id) }
        now("shown")
        clearFloating(after: 0.2)
        try? await Task.sleep(for: .seconds(1))
        now("after the wait")
        float("agenda")
        Tube.shared.play("aqz-KE-bpKQ", in: "video", UUID())
        putAway()
        now("after bye, while it plays")
        makeWay()
        now("after another app opened")
        try? await Task.sleep(for: .seconds(9))
        print("STAY played \(await Tube.shared.seconds()) seconds in \(Tube.shared.place)")
        let player = Tube.shared.web
        openInChat("video")
        try? await Task.sleep(for: .seconds(4))
        print("STAY moved: \(await Tube.shared.seconds()) seconds in \(Tube.shared.place), same player \(Tube.shared.web === player), on screen \(player?.window != nil)")
        cards["video"].map { float($0.id) }
        Tube.shared.move(to: "video")
        close("video")
        let left = player.map { p in p }, playing = try? await left?.evaluateJavaScript("document.querySelector('iframe') ? 1 : 0") as? Int
        now("after closing it")
        print("STAY after closing: playing \(Tube.shared.code ?? "nothing"), page left \(playing ?? -1), browsers \(Browsers.all().map(Browsers.name).joined(separator: ", "))"); fflush(stdout)
    }

    func demoNews() {
        greeting = true
        caption = "Asha on WhatsApp: Are we still on for six?"
        overlay?.show()
        overlaid = true
        present(Card(id: "reply", content: .reply(Reply(app: "WhatsApp", name: "Asha Menon", text: "Are we still on for six? The table is only held till quarter past.", moods: ["nice", "like_me", "blunt", "explicit"]))))
    }

    private func announce(_ line: String, sound: Data?, listen: Bool) {
        guard voice == nil, !dictating.on, !line.isEmpty else { return }
        newsTimer?.cancel()
        newsSound?.stop()
        newsSound = sound.flatMap(NSSound.init(data:))
        let lasts = newsSound?.duration ?? 0
        if newsSound != nil { announcing = true; perk(false) }
        greeting = true
        caption = line
        overlay?.show()
        if !UserDefaults.demo { newsSound?.play() }
        newsTimer = Task {
            try? await Task.sleep(for: .seconds(listen ? lasts + 0.5 : max(6, lasts + 0.8)))
            guard !Task.isCancelled else { return }
            hushNews()
            if listen && Quiet.now == .free && !UserDefaults.demo { startTalking(withWhatWasJustSaid: false); return }
            guard greeting else { return }
            greeting = false
            caption = nil
            clearFloating(after: 0)
        }
    }

    private func hushNews() {
        newsTimer?.cancel()
        newsSound?.stop()
        newsSound = nil
        guard announcing else { return }
        announcing = false
        endedAt = .now
        uplink.forget()
        if voice == nil { Task { await refreshListening() } }
    }

    private func perk(_ on: Bool) {
        perking?.cancel()
        guard on else {
            if perked { perked = false; clearFloating(after: 0) }
            return
        }
        guard voice == nil, wakeEnabled, setup == .ready, !greeting, !announcing, reading == nil, !inWindow(), Date.now.timeIntervalSince(endedAt) > 1.2 else { return }
        perked = true
        overlay?.show()
        perking = Task {
            try? await Task.sleep(for: .seconds(1.8))
            if !Task.isCancelled { perk(false) }
        }
    }

    private func woke(_ call: WakeWord.Call) {
        guard voice == nil, wakeEnabled, !dictating.on else { return }
        guard !announcing, reading == nil else { Task { await refreshListening() }; return }
        guard Date.now.timeIntervalSince(endedAt) > 1.2 else { Task { await refreshListening() }; return }
        startTalking(withWhatWasJustSaid: true, unsure: call == .maybe)
    }

    func toggleTalk() {
        guard setup == .ready else { showWindow?(); return }
        if voice == nil { startTalking(withWhatWasJustSaid: false) } else { brain.send("sleep") }
    }

    private func startTalking(withWhatWasJustSaid: Bool, unsure: Bool = false) {
        let inside = inWindow()
        if inside, case .past(let id) = place { carryOn(id) }
        spoken = true
        begin(withWhatWasJustSaid: withWhatWasJustSaid, overlaid: !inside, unsure: unsure)
    }

    func leftWindow() {
        guard voice != nil, spoken, !overlaid else { return }
        clearing?.cancel()
        overlaid = true
        overlay?.show()
    }

    func enteredWindow() {
        guard voice != nil, overlaid, !typing else { return }
        moveInside()
    }

    private func moveInside() {
        overlaid = false
        greeting = false
        caption = nil
        clearFloating(after: 0)
    }

    func endTalk() {
        greeting = false
        if voice != nil { audio.hush(); brain.send("sleep") }
        clearFloating(after: 0)
    }

    func interrupt() {
        audio.hush()
        brain.send("interrupt")
    }

    func tap(_ text: String) { type(text, overScreen: overlaid, tapped: true) }

    func broke(_ id: String, _ error: String) { brain.send("widget_failed", ["id": id, "error": error]) }

    static let mostGiven = 8
    static func isPicture(_ url: URL) -> Bool { UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true }

    func give(_ urls: [URL]) {
        let new = urls.filter { $0.isFileURL && !giving.contains($0) }
        if giving.count + new.count > Self.mostGiven { report("Up to \(Self.mostGiven) at a time.") }
        giving = Array((giving + new).prefix(Self.mostGiven))
    }

    func paste() -> Bool {
        do {
            guard let found = try Self.pasted(from: .general, into: Self.folder.appending(path: "Pasted")) else { return false }
            give(found)
        } catch { report("That picture couldn’t be kept. \(error.localizedDescription)") }
        return true
    }

    static func pasted(from board: NSPasteboard, into folder: URL) throws -> [URL]? {
        let files = (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        if !files.isEmpty { return files }
        guard board.string(forType: .string) == nil, let picture = NSImage(pasteboard: board)?.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?.representation(using: .png, properties: [:]) else { return nil }
        let url = folder.appending(path: "Pasted \(Date.now.formatted(.iso8601.year().month().day())) \(UUID().uuidString.prefix(6)).png")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try picture.write(to: url)
        return [url]
    }

    private func failed(_ why: String, credit: Service?) {
        forgetFailure()
        add(.failed(why, credit: credit))
        AccessibilityNotification.Announcement(why).post()
    }

    private func forgetFailure() { moments.removeAll { if case .failed = $0.kind { true } else { false } } }

    func askAgain() {
        guard case .user(let text)? = moments.last(where: { if case .user = $0.kind { true } else { false } })?.kind else { return }
        forgetFailure()
        audio.hush()
        brain.send("text", ["text": text, "again": true])
        if voice == nil { write(overScreen: false) }
    }

    func type(_ text: String, overScreen: Bool = false, tapped: Bool = false, with given: [URL] = [], letter: String = "") {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty, !given.isEmpty { text = given.allSatisfy(Self.isPicture) ? "Look at this." : "Look at this file." }
        guard !text.isEmpty, setup == .ready, !needsKeys() else { return }
        forgetFailure()
        audio.hush()
        if !overScreen {
            if case .past(let id) = place { carryOn(id) }
            place = .chat
        }
        if !given.isEmpty {
            brain.send("handed", ["paths": given.map { $0.path(percentEncoded: false) }])
            add(.given(given))
        }
        var message: [String: Any] = ["text": text]
        if tapped { message["tapped"] = true } else if let correcting { message["instead_of"] = correcting }
        if !letter.isEmpty { message["letter"] = letter }
        correcting = nil
        brain.send("text", message)
        if voice == nil { write(overScreen: overScreen) }
    }

    private func write(overScreen: Bool) {
        spoken = false
        hushNews()
        stopReading()
        overlaid = overScreen
        if overScreen { clearing?.cancel(); overlay?.show() }
        guard pen == nil else { unheard = true; return }
        let socket = brain.openVoice(written: true, talk: shows)
        pen = socket
        unheard = false
        Task { [weak self] in
            while (try? await socket.receive()) != nil {}
            guard let self, self.pen === socket else { return }
            self.pen = nil
            guard self.voice == nil else { return }
            if self.unheard, self.setup == .ready { self.write(overScreen: self.overlaid) } else { self.wrote() }
        }
    }

    private func wrote() {
        if phase != .asleep, NSWorkspace.shared.isVoiceOverEnabled, case .eevee(let said)? = moments.last(where: { if case .eevee = $0.kind { true } else { false } })?.kind {
            AccessibilityNotification.Announcement(said).post()
        }
        phase = .asleep
        guard overlaid, voice == nil else { return }
        overlaid = false
        clearFloating(after: 20)
    }

    func readAloud(_ text: String) {
        guard reading != text else { stopReading(); return }
        stopReading()
        guard voice == nil else { return }
        (reading, readingID) = (text, UUID().uuidString)
        brain.send("read_aloud", ["text": text, "id": readingID])
    }

    func stopReading() {
        readOut?.cancel()
        aloud.forEach { $0.stop() }
        if reading != nil { endedAt = .now }
        (aloud, readOut, reading) = ([], nil, nil)
    }

    private func heardAloud(_ e: [String: Any]) {
        guard reading != nil, e["of"] as? String == readingID else { return }
        if let sound = (e["audio"] as? String).flatMap({ Data(base64Encoded: $0) }).flatMap(NSSound.init(data:)) { aloud.append(sound) }
        let last = e["last"] as? Bool == true
        if last, aloud.isEmpty { stopReading(); return }
        let before = readOut, sound = aloud.last
        readOut = Task {
            await before?.value
            guard !Task.isCancelled, let sound else { return }
            if !UserDefaults.demo { sound.play() }
            try? await Task.sleep(for: .seconds(sound.duration))
            if last, !Task.isCancelled { stopReading() }
        }
    }

    func talkOn(_ id: Int) {
        guard setup == .ready else { return }
        carryOn(id)
        spoken = true
        begin(withWhatWasJustSaid: false, overlaid: false)
    }

    private func carryOn(_ id: Int) {
        if voice != nil { audio.hush(); endVoice(); Task { await refreshListening() } }
        brain.send("continue_talk", ["id": id])
        let said = pastMoments, theirs = cards.filter { Self.shown(in: said).contains($0.key) }
        clearChat()
        cards.merge(theirs) { $1 }
        moments = said + moments
        page += 1
        currentTalk = id
        place = .chat
    }

    func resume(_ talk: Talk) {
        guard talk.id != currentTalk || moments.isEmpty else { return }
        resuming = talk.id
        brain.send("talk", ["id": talk.id])
    }

    func showPlayer() {
        guard let track else { return }
        cards["music"] = Card(id: "music", content: .music(track))
        float("music")
    }

    func written(_ moment: Moment) -> String? {
        switch moment.kind {
        case .user(let text): "You: " + text
        case .eevee(let text): "Eevee: " + text
        case .card(let id): if case .shown(let shown)? = cards[id]?.content { "\(shown.title)\n\(shown.plain)" } else { nil }
        case .given, .failed: nil
        }
    }

    func talk(_ id: Int) -> Talk { talks.first { $0.id == id } ?? (pickedTalk?.id == id ? pickedTalk : nil) ?? Talk(id: id, title: "Chat", started: .now) }
    func olderTalks() {
        guard moreTalks, asksOlder == nil, let last = talks.last else { return }
        asksOlder = last.id
        brain.send("talks_more", ["before": last.id])
    }
    func open(_ talk: Talk) { pickedTalk = talk; place = talk.id == currentTalk && !moments.isEmpty ? .chat : .past(talk.id) }

    private func begin(withWhatWasJustSaid: Bool, overlaid: Bool, unsure: Bool = false) {
        guard setup == .ready, voice == nil, !needsKeys() else { return }
        if spoken, dictating.on { dictating.cancel() }
        if spoken { lookAtMicrophone() }
        if spoken, micDenied { spoken = false; if overlaid { openWindow() }; report("Turn on the microphone for Eevee in System Settings to talk."); return }
        hushNews()
        stopReading()
        if !audioRunning, !micDenied, spoken {
            audioRunning = true
            audio.mayHear = true
            Task { do { try await audio.wait() } catch { audioRunning = false; report("Eevee can't use the microphone. \(error.localizedDescription)") } }
        }
        let socket = brain.openVoice(unsure: unsure, called: withWhatWasJustSaid, talk: shows)
        voice = socket
        wakeReady = false
        liveUser = nil
        saidBefore = ""
        heardAt = .distantPast
        liveEevee = nil
        phase = .listening
        perking?.cancel()
        perked = false
        self.overlaid = overlaid
        greeting = false
        caption = nil
        if overlaid {
            clearing?.cancel()
            overlay?.show()
        }
        uplink.open(socket, includingRecent: withWhatWasJustSaid)
        Task { await wake.stop() }
        Task { [weak self] in
            while let message = try? await socket.receive() {
                guard let self, self.voice === socket else { return }
                switch message {
                case .data(let pcm): self.audio.speak(pcm)
                case .string(let text) where text.contains("flush"): self.audio.hush()
                default: break
                }
            }
            guard let self, self.voice === socket else { return }
            self.endVoice()
            await self.refreshListening()
        }
    }

    private func endVoice() {
        uplink.close()
        voice?.cancel(with: .normalClosure, reason: nil)
        if voice != nil { endedAt = .now }
        voice = nil
        phase = .asleep
        asking = nil
        if !typing { caption = nil }
        if overlaid || !floating.isEmpty { clearFloating(after: saidBye ? 0.4 : 20) }
        saidBye = false
        board.talkEnded()
        overlaid = false
    }

    func greet() {
        greeting = true
        caption = hearing.calls ? "Say “Eevee” any time" : "Press \(HotKey.label) any time"
        overlay?.show()
        Task {
            try? await Task.sleep(for: .seconds(4))
            guard greeting else { return }
            greeting = false
            caption = nil
            clearFloating(after: 0)
        }
    }

    func startTyping() {
        greeting = false
        typing = true
        caption = nil
        clearing?.cancel()
        overlay?.show()
        overlay?.takeKeys()
    }

    func stopTyping() {
        typing = false
        caption = nil
        if phase == .asleep { clearFloating(after: 0) }
    }

    private func float(_ id: String) {
        pageIsNewest = false
        if !(floating.contains(id) && cards[id]?.waits == true) {
            floating.removeAll { $0 == id }
            floating.append(id)
        }
        while floating.count > 2, let i = floating.dropLast().firstIndex(where: { !stays($0) }) { floating.remove(at: i) }
        overlay?.show()
    }

    private func stays(_ id: String) -> Bool { pinned.contains(id) || Tube.shared.place == id || cards[id]?.waits == true }

    private func lasts(_ id: String) -> Bool { stays(id) || cards[id]?.isLookedAt == true }

    func openInChat(_ id: String) {
        guard cards[id] != nil else { return }
        if !moments.contains(where: { $0.kind == .card(id) }) { add(.card(id)) }
        if Tube.shared.place == id { Tube.shared.move(to: Tube.chat) }
        pinned.remove(id)
        withAnimation(.fluid) { floating.removeAll { $0 == id } }
        openWindow(.chat)
    }

    func pin(_ id: String) {
        if pinned.remove(id) == nil { pinned.insert(id) }
    }

    func close(_ id: String) {
        held = false
        pinned.remove(id)
        if let card = cards[id] {
            switch card.content {
            case .approval(let a) where a.status == .waiting: dismiss(card)
            case .timer(let t) where t.ringing:
                clock.cancel(id)
                timers = clock.all
                remove(id)
            default: if card.waits { tucked.insert(id) }
            }
        }
        floating.removeAll { $0 == id }
        if floating.isEmpty && phase == .asleep { clearFloating(after: 0) }
    }

    func closeAll() {
        board.clear()
        floating.forEach(close)
    }

    private func putAway() {
        saidBye = true
        held = false
        board.clear()
        QuickLookPanel.shared.close()
        let keeps = floating.filter { pinned.contains($0) || cards[$0]?.waits != true && lasts($0) }
        for id in floating where !keeps.contains(id) && cards[id]?.waits == true { tucked.insert(id) }
        withAnimation(.fluid) { floating = keeps }
    }

    func makeWay() {
        held = false
        QuickLookPanel.shared.close()
        floating.filter { !stays($0) }.forEach(close)
    }

    func hand(_ urls: [URL]) {
        filesNear = false
        let files = urls.filter(\.isFileURL).prefix(8)
        guard setup == .ready, let first = files.first else { return }
        brain.send("handed", ["paths": files.map { $0.path(percentEncoded: false) }])
        if voice == nil { startTalking(withWhatWasJustSaid: false) }
        asking = files.count == 1 ? "Ask about \(first.lastPathComponent)" : "Ask about these \(files.count) files"
        if overlaid { caption = asking }
    }

    private func circled() {
        brain.send("circled")
        if voice == nil { startTalking(withWhatWasJustSaid: false) }
    }

    private func marks(_ found: Any?, in shot: Shot) -> [Mark] {
        var number = 0
        return (found as? [[String: Any]] ?? []).enumerated().compactMap { i, m in
            guard let kind = Mark.Kind(rawValue: m["kind"] as? String ?? ""), let box = m["box"] as? [Int], var (from, to) = shot.place(box) else { return nil }
            if kind == .point || kind == .step || kind == .box, let exact = Exactly.control(near: CGRect(x: from.x, y: from.y, width: to.x - from.x, height: to.y - from.y), on: shot.screen) {
                (from, to) = (CGPoint(x: exact.minX, y: exact.minY), CGPoint(x: exact.maxX, y: exact.maxY))
            }
            if kind == .step { number += 1 }
            return Mark(id: shot.id * 100 + i, kind: kind, from: from, to: to, label: m["label"] as? String ?? "", number: number)
        }
    }

    func leave() {
        closeAll()
        typing = false
        caption = nil
        endTalk()
    }

    private struct Opened { let place: Place, before: Place, away: Bool }

    private func opening(_ to: Place) {
        let away = !inWindow()
        opened = Opened(place: to, before: opened.map { $0.place == place ? $0.before : place } ?? place, away: opened.map { $0.away || away } ?? away)
        pageIsNewest = true
    }

    private static func words(for card: Card) -> [String] {
        switch card.content {
        case .shown(let s): ["card"] + (s.blocks.contains { if case .videos = $0 { true } else { false } } ? ["video", "videos", "youtube", "clip"] : s.blocks.contains { if case .pictures = $0 { true } else { false } } ? ["picture", "pictures", "photo", "photos", "image", "images"] : ["chart", "table", "list"])
        case .browse(let url): FileItem(url)?.isFolder == true ? ["folder", "files"] : ["file", "document"]
        case .letter, .inbox: ["email", "emails", "mail", "letter"]
        case .search: ["search", "results"]
        case .timer: ["timer", "clock"]
        case .agenda, .added: ["calendar"]
        case .music, .songs: ["music", "song", "songs", "player"]
        case .web: ["browser", "website", "page"]
        default: ["card"]
        }
    }

    private var openThings: [(name: String, words: [String], close: () -> String)] {
        var all: [(name: String, words: [String], close: () -> String)] = []
        if let url = QuickLookPanel.shared.current { all.append((url.lastPathComponent, ["preview", "file", "document", "picture", "photo", "video"], { QuickLookPanel.shared.close(); return url.lastPathComponent })) }
        let cards = floating.reversed().compactMap { id in self.cards[id].map { card in (name: card.heading.title, words: Self.words(for: card), close: { self.close(id); return card.heading.title }) } }
        var page: [(name: String, words: [String], close: () -> String)] = []
        if windowIsOpen() || opened != nil {
            switch place {
            case .files: page = [(folder.lastPathComponent, ["folder", "files", "file", "finder", "window", "tab", "page"], { self.leavePage() })]
            case .mail: page = [("Mail", ["mail", "email", "emails", "window", "tab", "page"], { self.leavePage() })]
            case .music: page = [("Music", ["music", "window", "tab", "page"], { self.leavePage() })]
            case .routines: page = [("Routines", ["routines", "window", "tab", "page"], { self.leavePage() })]
            case .settings: page = [("Settings", ["settings", "window", "tab", "page"], { self.leavePage() })]
            case .chat, .past: page = [("Eevee", ["window", "chat", "app", "tab"], { _ = self.putWindowAway(anywhere: true); return "Eevee's window" })]
            }
        }
        all += pageIsNewest ? page + cards : cards + page
        if !board.isEmpty { all.append(("drawings", ["drawing", "drawings", "arrow", "circle"], { self.board.clear(); return "the drawings" })) }
        if typing { all.append(("chat box", ["box", "bubble"], { self.stopTyping(); return "the chat box" })) }
        return all
    }

    private func leavePage() -> String {
        let name: String, back = opened?.place == place ? opened : nil
        switch place {
        case .files:
            name = folder.lastPathComponent
            QuickLookPanel.shared.close()
            (folder, chosen, found, finding) = (FileManager.default.homeDirectoryForCurrentUser, nil, nil, false)
        case .mail: name = "Mail"
        case .music: name = "Music"
        case .routines: name = "Routines"
        case .settings: name = "Settings"
        case .chat, .past: name = "Eevee's window"
        }
        (opened, pageIsNewest) = (nil, false)
        if back?.away ?? !inWindow() { _ = putWindowAway(anywhere: true) }
        place = back.map { $0.before == place ? .chat : $0.before } ?? .chat
        return name
    }

    func close(called said: String) -> (closed: String?, open: [String]) {
        let all = openThings
        guard let i = Named.pick(said, from: all.map { ($0.name, $0.words) }) else { return (nil, all.map(\.name)) }
        return (all[i].close(), [])
    }

    @discardableResult
    func closeLatest(anywhere: Bool = false) -> String? {
        if !board.isEmpty { board.clear(); return "the drawings" }
        if QuickLookPanel.shared.isOpen { QuickLookPanel.shared.close(); return "the preview" }
        if typing { stopTyping(); return "the chat box" }
        if pageIsNewest, opened?.place == place, place != .chat { return leavePage() }
        if let last = floating.last {
            let title = cards[last]?.heading.title ?? "the panel"
            close(last)
            return title
        }
        if opened?.place == place, place != .chat { return leavePage() }
        return putWindowAway(anywhere: anywhere) ? "Eevee's window" : nil
    }

    private func clearScreen(anywhere: Bool = false) -> String? {
        let any = !board.isEmpty || QuickLookPanel.shared.isOpen || typing || !floating.isEmpty
        QuickLookPanel.shared.close()
        if typing { stopTyping() }
        closeAll()
        if opened?.place == place, place != .chat { _ = leavePage() }
        return putWindowAway(anywhere: anywhere) || any ? "everything" : nil
    }

    private func putWindowAway(anywhere: Bool = false) -> Bool {
        guard closeWindow?(anywhere) == true else { return false }
        leftWindow()
        return true
    }

    func hold(_ on: Bool) {
        held = on
        if !on && phase == .asleep { clearFloating(after: 6) }
    }

    private func clearFloating(after seconds: Double) {
        clearing?.cancel()
        clearing = Task { [weak self] in
            if seconds > 0 { try? await Task.sleep(for: .seconds(seconds)) }
            guard let self, !Task.isCancelled, !self.held else { return }
            self.floating.removeAll { !self.lasts($0) }
            try? await Task.sleep(for: .seconds(0.5))
            if !Task.isCancelled, self.voice == nil || !self.overlaid, self.floating.isEmpty, !self.greeting, !self.perked, self.using == nil, !self.typing { self.overlay?.hide() }
        }
    }

    func pretend(_ card: Card) { present(card) }

    private func present(_ card: Card) {
        cards[card.id] = card
        moments.removeAll { $0.kind == .card(card.id) }
        add(.card(card.id))
        if overlaid || card.waits { float(card.id) }
    }

    private func plan(_ e: [String: Any]) async throws -> [String: Any] {
        let title = e["title"] as? String ?? ""
        switch e["type"] as? String {
        case "timer": return runTimer(e)
        case "quit_app": return quitApp(e["name"] as? String ?? "")
        case "calendar":
            guard let first = Planner.date(e["first_day"] as? String ?? "") else { throw Planner.Problem("That isn't a date.") }
            let (plans, missing) = try await agenda(from: first, days: e["days"] as? Int ?? 1)
            for p in plans where p.kind == .event { known[p.handle] = p }
            if !plans.isEmpty { present(Card(id: "agenda", content: .agenda(plans))) }
            return ["plans": plans.map(\.spoken), "google_calendar": google.access == nil ? "Not connected. The user can connect Google in Eevee's Settings, under Accounts." : "Connected and included.",
                    "note": "Information only."].merging(missing.isEmpty ? [:] : ["missing": missing.joined(separator: " ")]) { $1 }
        case "coming":
            let hours = min(48, max(1, e["hours"] as? Int ?? 26)), now = Date.now, until = now.addingTimeInterval(Double(hours) * 3600)
            let (plans, _) = try await agenda(from: now, days: hours / 24 + 2)
            return ["events": Watch.coming(plans, from: now, until: until)]
        case "find_event":
            let plan = try event(e["event"])
            return ["fields": plan.fields, "line": plan.line, "repeats": plan.repeats]
        case "change_event":
            let plan = try event(e["event"])
            try await change(plan, PlanEdit(plan, fields: e["fields"] as? [String: String] ?? [:]))
            return ["changed": true]
        case "delete_events":
            let plans = try (e["events"] as? [String] ?? []).filter { !gone.contains($0) }.map(event)
            for plan in plans { try await delete(plan) }
            return ["deleted": plans.count]
        case "add_event":
            guard let start = Planner.date(e["start"] as? String ?? "") else { throw Planner.Problem("That isn't a date and time.") }
            let minutes = e["minutes"] as? Int ?? 60, place = e["place"] as? String ?? "", guests = e["guests"] as? [String] ?? []
            guard guests.isEmpty || google.access != nil else { throw Planner.Problem("Inviting people needs Google. Connect it in Settings, under Accounts.") }
            let added = google.access != nil ? try await google.add(title, start: start, minutes: minutes, place: place, guests: guests)
                : try await planner.addEvent(title, start: start, minutes: minutes, place: place)
            if guests.isEmpty { present(Card(id: "added-" + added.id, content: .added(added))) }
            refreshToday()
            return ["added": added.spoken]
        default:
            let text = e["due"] as? String ?? ""
            let due = Planner.date(text)
            if !text.isEmpty {
                guard let due else { throw Planner.Problem("That isn't a date and time.") }
                guard due > .now else { throw Planner.Problem("That time has already passed.") }
            }
            let added = try await planner.addReminder(title, due: due)
            present(Card(id: "added-" + added.id, content: .added(added)))
            return ["added": added.spoken]
        }
    }

    private func event(_ handle: Any?) throws -> Plan {
        guard let plan = known[handle as? String ?? ""] else { throw Planner.Problem("There’s no event with that id. Look with see_calendar first.") }
        guard plan.canChange else { throw Planner.Problem("“\(plan.title)” is in \(plan.calendar.isEmpty ? "a calendar" : "the calendar “\(plan.calendar)”"), which Eevee can’t change.") }
        return plan
    }

    func change(_ plan: Plan, _ edit: PlanEdit) async throws {
        if plan.google { try await google.change(plan, edit) } else { try planner.change(plan, edit) }
        var new = plan
        (new.title, new.start, new.end, new.allDay, new.place, new.guests) = (edit.title, edit.start, edit.end, edit.allDay, edit.place, edit.guests)
        (known[plan.handle], known[new.handle]) = (new, new)
        redraw { $0.handle == plan.handle ? new : $0 }
    }

    func delete(_ plan: Plan) async throws {
        if plan.google { try await google.remove(plan) } else { try planner.remove(plan) }
        gone.insert(plan.handle)
        known[plan.handle] = nil
        redraw { $0.handle == plan.handle ? nil : $0 }
    }

    private func redraw(_ new: (Plan) -> Plan?) {
        if case .agenda(let plans)? = cards["agenda"]?.content {
            let left = plans.compactMap(new)
            withAnimation(.fluid) { if left.isEmpty { remove("agenda") } else { cards["agenda"] = Card(id: "agenda", content: .agenda(left)) } }
        }
        refreshToday()
    }

    private func agenda(from first: Date, days: Int) async throws -> ([Plan], [String]) {
        let from = Calendar.current.startOfDay(for: first)
        guard google.access != nil, let to = Calendar.current.date(byAdding: .day, value: days, to: from) else { return (try await planner.plans(from: first, days: days), []) }
        async let theirs = google.plans(from: from, to: to)
        var mine: [Plan] = [], missing: [String] = []
        do { mine = try await planner.plans(from: first, days: days) } catch { missing.append("This Mac's own calendar wasn't read: \(error.localizedDescription)") }
        do { return (Planner.only(Planner.joined(mine, try await theirs), from: from, to: to), missing) } catch {
            guard missing.isEmpty else { throw error }
            return (mine, ["Google Calendar wasn't read: \(error.localizedDescription)"])
        }
    }

    private func quitApp(_ name: String) -> [String: Any] {
        let running = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0 != .current && $0.bundleIdentifier != "com.apple.finder"
        }
        guard let app = running.first(where: { $0.localizedName?.localizedCaseInsensitiveCompare(name) == .orderedSame })
            ?? running.first(where: { name.count > 2 && $0.localizedName?.localizedCaseInsensitiveContains(name) == true })
        else { return ["error": "\(name) isn't open.", "open_apps": running.compactMap(\.localizedName)] }
        return app.terminate() ? ["closed": app.localizedName ?? name] : ["error": "\(name) didn't close."]
    }

    private func runTimer(_ e: [String: Any]) -> [String: Any] {
        let label = e["label"] as? String ?? ""
        func left(_ t: Countdown) -> [String: Any] { ["label": t.title, "seconds_left": max(0, Int(t.end.timeIntervalSinceNow.rounded()))] }
        switch e["action"] as? String {
        case "start":
            let seconds = e["seconds"] as? Int ?? 0
            guard (1...86_400).contains(seconds) else { return ["error": "A timer runs from one second to a day. Use a reminder for longer."] }
            let t = clock.start(seconds: seconds, label: label)
            timers = clock.all
            present(Card(id: t.id, content: .timer(t)))
            return ["started": left(t)]
        case "cancel":
            let matching = clock.all.filter { label.isEmpty || $0.label.localizedCaseInsensitiveContains(label) }
            matching.forEach { cancelTimer($0.id) }
            return matching.isEmpty ? ["error": "There is no such timer."] : ["cancelled": matching.map(\.title)]
        default: return ["timers": clock.all.map(left)]
        }
    }

    func cancelTimer(_ id: String) {
        clock.cancel(id)
        timers = clock.all
        remove(id)
    }

    func askPhones() { brain.send("phones") }
    private func keepAwake() {
        guard !UserDefaults.demo else { return }
        awake.update(stayAwake, paired: !phones.items.isEmpty, connected: phones.items.contains(where: \.on), lid: lidAwake)
    }

    func addPhone() {
        Task {
            var alone = UserDefaults.demo
            if !alone {
                let context = LAContext()
                do { alone = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "add a phone that can use your keys, chats and accounts, also while this Mac is off") } catch LAError.passcodeNotSet { alone = false } catch { return }
            }
            brain.send("phone_pair", ["alone": alone])
        }
    }
    func dropCode() {
        guard !phoneCode.isEmpty else { return }
        phoneCode = ""
        brain.send("phone_pair_end")
    }
    func removePhone(_ id: String) { brain.send("phone_remove", ["id": id]) }

    var lentAccounts: [String] {
        (spotifyConnected ? ["Spotify"] : []) + (browsePlace.hasKey ? ["Browserbase"] : []) + plugs.all.filter { $0.on && $0.url?.hasPrefix("https://") == true }.map(\.name) + ["routines"]
    }

    func give(_ phone: Phones.One, _ what: String, _ on: Bool) {
        Task {
            if on {
                let context = LAContext()
                let reason = switch what {
                case "shell": "let \(phone.name) run commands on this Mac"
                case "keys": "copy your AI and voice keys to \(phone.name)"
                case "google": "let \(phone.name) use your Gmail and calendar"
                case "chats": "keep your chats locked on your Cloudflare, for \(phone.name) too"
                case "logins": "let \(phone.name) use your accounts: \(lentAccounts.formatted(.list(type: .and)))"
                default: "let \(phone.name) see the files on this Mac"
                }
                guard (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) == true else { return }
            }
            brain.send("phone_give", ["id": phone.id, "what": what, "on": on])
        }
    }

    func askSpending() { brain.send("spending") }

    func refreshHome() {
        if !mailAddress.isEmpty && letters.isEmpty && !mailLoading { loadMail() }
        if spotifyConnected && playlists.isEmpty { findMusic("", kind: "playlist") }
        calendarAllowed = Planner.allowed
        refreshToday()
    }

    private func refreshToday() {
        guard calendarAllowed || google.access != nil else { return }
        Task {
            let day = Calendar.current.startOfDay(for: .now), end = Calendar.current.date(byAdding: .day, value: 1, to: day) ?? day
            async let theirs = google.plans(from: day, to: end)
            let mine = calendarAllowed ? (try? await planner.plans(from: .now, days: 1)) ?? [] : []
            let plans = Planner.only(Planner.joined(mine, (try? await theirs) ?? []), from: day, to: end)
            withAnimation(.fluid) { today = plans; todayIs = Calendar.current.startOfDay(for: .now) }
        }
    }

    private func watchToday() {
        for name in [Notification.Name.NSCalendarDayChanged, .EKEventStoreChanged, NSApplication.didBecomeActiveNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refreshToday(); self?.todayIs = Calendar.current.startOfDay(for: .now) }
            }
        }
    }

    func allowCalendar() {
        Task {
            do { today = try await planner.plans(from: .now, days: 1) } catch { report(error.localizedDescription) }
            calendarAllowed = Planner.allowed
        }
    }

    func watchTimers() {
        watchToday()
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard app?.activationPolicy == .regular, app?.processIdentifier != getpid() else { return }
            Task { @MainActor in self?.makeWay() }
        }
        clock.onRing = { [weak self] t in
            guard let self else { return }
            timers = clock.all
            tucked.remove(t.id)
            present(Card(id: t.id, content: .timer(t)))
        }
        clock.restore()
        timers = clock.all
    }

    func undo(_ card: Card) {
        guard case .added(let plan) = card.content else { return }
        guard plan.google else {
            do { try planner.remove(plan); remove(card.id) } catch { report(error.localizedDescription) }
            return
        }
        Task { do { try await google.remove(plan); remove(card.id); refreshToday() } catch { report(error.localizedDescription) } }
    }

    func addComputer(name: String, address: String) -> Bool {
        let name = name.trimmingCharacters(in: .whitespaces), address = address.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !computers.contains(where: { $0.name.lowercased() == name.lowercased() }),
              address.wholeMatch(of: #/(?:[A-Za-z0-9_][A-Za-z0-9._\-]*@)?[A-Za-z0-9][A-Za-z0-9._\-]*(?::\d{1,5})?/#) != nil else { return false }
        computers.append(Computer(name: name, address: address))
        sendComputers()
        return true
    }

    func removeComputer(_ c: Computer) {
        computers.removeAll { $0 == c }
        sendComputers()
    }

    private func sendComputers() {
        UserDefaults.own.set(try? JSONEncoder().encode(computers), forKey: "computers")
        brain.send("computers", ["items": computers.map { ["name": $0.name, "address": $0.address] }])
    }

    var settingsPart = UserDefaults.own.string(forKey: "settingsTab").flatMap(SettingsPart.init) ?? .general {
        didSet { UserDefaults.own.set(settingsPart.rawValue, forKey: "settingsTab") }
    }

    func showSettings(_ part: SettingsPart) {
        settingsPart = part
        place = .settings
    }

    func openWindow(_ to: Place? = nil) {
        if let to { place = to }
        typing = false
        held = false
        QuickLookPanel.shared.close()
        if voice == nil { endTalk() } else { moveInside() }
        NSApp.activate()
        showWindow?()
    }

    private func open(part: String) {
        let pages: [String: Place] = ["mail": .mail, "music": .music, "files": .files, "routines": .routines, "settings": .settings, "window": .chat]
        let settings: [String: SettingsPart] = ["memory": .memory, "tools": .tools, "skills": .skills, "spending": .spending]
        if let one = settings[part] { opening(.settings); showSettings(one); openWindow() } else if let page = pages[part] { opening(page); openWindow(page) } else { startTyping() }
    }

    func comeUp(_ e: [String: Any]) -> [String: Any] {
        if let c = e["card"] as? [String: Any] {
            guard let id = c["id"] as? String, let kind = c["kind"] as? String, let card = cards[id] ?? Card(id: id, kind: kind, data: c["data"] as? [String: Any] ?? [:]) else { return ["problem": "That can’t be shown on the Mac."] }
            cards[id] = card
            tucked.remove(id)
            withAnimation(.fluid) { float(id) }
        } else if let path = e["path"] as? String {
            guard FileManager.default.fileExists(atPath: path) else { return ["problem": "That isn’t on the Mac any more."] }
            opening(.files)
            openWindow(.files)
            show(URL(filePath: path))
        } else { open(part: e["part"] as? String == "chat_bubble" ? "window" : e["part"] as? String ?? "window") }
        Awake.lightUp()
        return ["shown": true, "locked": Awake.isLocked]
    }

    func reveal(_ url: URL) { if floating.isEmpty && !overlaid { show(url) } else { browse(url) } }

    func browse(_ url: URL) {
        cards["browse"] = Card(id: "browse", content: .browse(url))
        float("browse")
    }

    func openInMail(_ l: Letter) {
        openWindow(.mail)
        if letters.isEmpty { loadMail() }
        read(l)
    }

    private func handle(_ e: [String: Any]) {
        switch e["type"] as? String {
        case "state":
            if let next = Phase(rawValue: e["state"] as? String ?? "") {
                if next == .asleep, voice == nil { wrote() } else if next != .asleep, voice != nil || next == .thinking || next == .working { phase = next }
                if next == .thinking, voice != nil { Task { try? await audio.converse() } }
                if next == .thinking { (liveEevee, unheard) = (nil, false) }
                if next == .thinking || next == .speaking { asking = nil }
                if next == .listening && !typing { caption = overlaid ? asking : nil }
            }
        case "say" where voice == nil: break
        case "say":
            let sound = plainVoice.sound(e["text"] as? String ?? "", language: english), audio = audio
            Task { for await piece in sound { audio.speak(piece) } }
        case "user_text":
            plainVoice.stop()
            let final = e["final"] as? Bool == true
            if liveUser == nil, !final, let last = moments.last, case .user(let before) = last.kind, Date.now.timeIntervalSince(heardAt) < 8 {
                (liveUser, saidBefore) = (last.id, before + " ")
            }
            heardAt = .now
            asking = nil
            let text = saidBefore + (e["text"] as? String ?? "")
            if final { saidBefore = "" }
            liveEevee = nil
            if let i = moments.lastIndex(where: { $0.id == liveUser }) {
                moments[i].kind = .user(text)
            } else { liveUser = add(.user(text)) }
            if final { liveUser = nil } else { spoken = true }
            if let feeling = Feeling(hearing: text) { feel(feeling) }
            if overlaid && captions && !typing { caption = text }
        case "false_wake":
            if case .user = moments.last?.kind { moments.removeLast() }
            liveUser = nil
            caption = nil
            clearFloating(after: 0)
        case "vocabulary":
            vocabulary = (e["items"] as? [[String: Any]] ?? []).compactMap {
                guard let id = $0["id"] as? Int, let meant = $0["meant"] as? String else { return nil }
                return Word(id: id, heard: $0["heard"] as? String ?? "", meant: meant)
            }
        case "talks_found":
            guard e["query"] as? String == talkQuery else { return }
            foundTalks = (e["items"] as? [[String: Any]] ?? []).compactMap { t in
                Talk.read(t).map { ($0, t["text"] as? String ?? "") }
            }
        case "talks_older":
            guard asksOlder == e["before"] as? Int else { return }
            asksOlder = nil
            let have = Set(talks.map(\.id))
            talks += (e["items"] as? [[String: Any]] ?? []).compactMap(Talk.read).filter { !have.contains($0.id) }
            moreTalks = e["more"] as? Bool ?? false
        case "eevee_line":
            if let i = moments.lastIndex(where: { $0.id == liveEevee }), let text = e["text"] as? String, !text.isEmpty { moments[i].kind = .eevee(text) }
            liveEevee = nil
        case "read_out": heardAloud(e)
        case "eevee_text":
            let written = e["written"] as? Bool == true
            let piece = written ? e["text"] as? String ?? "" : (e["text"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            guard !piece.isEmpty, liveEevee != nil || !piece.allSatisfy(\.isWhitespace) else { return }
            if let i = moments.lastIndex(where: { $0.id == liveEevee }), case .eevee(let said) = moments[i].kind {
                moments[i].kind = .eevee(written ? said + piece : Exhibit.unlinked(said + " " + piece))
            } else { liveEevee = add(.eevee(written ? piece : Exhibit.unlinked(piece))) }
            if overlaid && typing, let i = moments.lastIndex(where: { $0.id == liveEevee }), case .eevee(let said) = moments[i].kind {
                caption = said
            } else if overlaid && captions { caption = piece }
        case "card":
            guard let id = e["id"] as? String, let kind = e["kind"] as? String,
                  let card = Card(id: id, kind: kind, data: e["data"] as? [String: Any] ?? [:]) else { return }
            let known = cards[id] != nil
            cards[id] = card
            if !card.waits { tucked.remove(id) }
            let wanted = kind != "app" && (kind != "music" || (e["data"] as? [String: Any])?["asked"] as? Bool == true)
            if kind == "app" { makeWay() }
            if wanted, !tucked.contains(id), overlaid || floating.contains(id) || (phase == .asleep && kind == "task" && !NSApp.isActive) { float(id) }
            if known, ["songs", "inbox", "files", "music"].contains(kind) { moments.removeAll { $0.kind == .card(id) } }
            if !known || !moments.contains(where: { $0.kind == .card(id) }) { add(.card(id)) }
            if wanted, !known, talking, inWindow() { place = .chat }
        case "now_playing":
            track = (e["track"] as? [String: Any]).flatMap(Track.init)
            watchMusic()
        case "music_found":
            let query = e["query"] as? String ?? ""
            let items = (e["items"] as? [[String: Any]] ?? []).compactMap(Song.init)
            if query.isEmpty { playlists = items } else if query != musicQuery || e["kind"] as? String != musicKind { return } else {
                musicLoading = false
                songs = items
            }
            musicProblem = e["problem"] as? String
        case "mail_list":
            guard e["query"] as? String == mailQuery else { return }
            mailLoading = false
            listProblem = e["problem"] as? String
            letters = (e["items"] as? [[String: Any]] ?? []).compactMap(Letter.init)
            if mailQuery.isEmpty && listProblem == nil { unread = letters.count { $0.unread } }
        case "mail_letter":
            let opened = (e["letter"] as? [String: Any]).flatMap(Letter.init)
            guard let id = opened?.id ?? e["id"] as? String else { return }
            if lettersToFloat.remove(id) != nil {
                if let opened {
                    cards["mail-\(id)"] = Card(id: "mail-\(id)", content: .letter(opened))
                    float("mail-\(id)")
                } else { report(e["problem"] as? String ?? "That email couldn’t be opened.") }
            }
            if letter?.id == id {
                letterLoading = false
                letterProblem = e["problem"] as? String
                if let opened { letter = opened }
            }
        case "mail_sent":
            if e["ok"] as? Bool == true { draft = nil; say(e["note"] as? String ?? "Sent.") }
            else { draft?.sending = false; draft?.problem = e["note"] as? String }
        case "capture":
            let id = e["id"] as? String ?? ""
            Task {
                do {
                    let shot = try await Screen.capture(circled: board.circled)
                    self.shot = shot
                    brain.send("answer", ["id": id, "image": shot.image, "shot": shot.id, "width": shot.width, "height": shot.height, "circled": shot.circled])
                }
                catch { brain.send("answer", ["id": id, "problem": error.localizedDescription]) }
            }
        case "hands_begin":
            Task {
                var reply: [String: Any] = ["id": e["id"] as? String ?? ""]
                do {
                    board.clear()
                    let name = try await hands.begin(e["app"] as? String ?? "")
                    using = name
                    overlay?.show()
                    reply.merge(["ok": true, "app": name]) { $1 }
                } catch { reply["problem"] = error.localizedDescription }
                brain.send("answer", reply)
            }
        case "hands_see":
            Task {
                var reply: [String: Any] = ["id": e["id"] as? String ?? ""]
                do {
                    let s = try await hands.see((e["region"] as? [NSNumber])?.map(\.intValue))
                    reply.merge(["image": s.image, "width": s.width, "height": s.height]) { $1 }
                } catch is CancellationError { reply["stopped"] = true } catch { reply["problem"] = error.localizedDescription }
                brain.send("answer", reply)
            }
        case "hands_do":
            Task {
                var reply = await hands.act(e["action"] as? String ?? "", e["input"] as? [String: Any] ?? [:], sure: e["sure"] as? Bool == true ? e["was"] as? String : nil)
                reply["id"] = e["id"] as? String ?? ""
                brain.send("answer", reply)
            }
        case "hands_over":
            hands.end()
            using = nil
            clearFloating(after: 0)
        case "hear", "hear_out", "hear_end", "hear_names", "speak_out": near.handle(e["type"] as? String ?? "", e)
        case "coders": coders = (e["items"] as? [[String: Any]] ?? []).compactMap(Coder.init)
        case "texts": textsProblem = e["problem"] as? String ?? ""
        case "watches": watches = (e["items"] as? [[String: Any]] ?? []).compactMap(Watch.init)
        case "backed_up": backup.came(e)
        case "touched_up": if !dictating.came(e) { selected.came(e) }
        case "voice_sample":
            sample?.stop()
            sample = (e["audio"] as? String).flatMap { Data(base64Encoded: $0) }.flatMap(NSSound.init(data:))
            sample?.play()
        case "marks":
            Task {
                var drawn = 0
                if let shot, e["shot"] as? Int == shot.id {
                    let marks = marks(e["marks"], in: shot)
                    board.show(marks, on: shot.screen)
                    drawn = await board.isShown() ? marks.count : 0
                }
                brain.send("answer", ["id": e["id"] as? String ?? "", "drawn": drawn])
            }
        case "lesson":
            guard let shot, e["shot"] as? Int == shot.id else { return }
            board.show(marks(e["marks"], in: shot), on: shot.screen,
                       lesson: .init(step: e["step"] as? Int ?? 1, text: e["text"] as? String ?? "", finished: e["finished"] as? Bool ?? false))
        case "lesson_over": board.lessonOver()
        case "draw_mode": board.draw()
        case "put_away": putAway()
        case "model_now": if let now = Chosen(e) { thinksNow = now; UserDefaults.standard.set(now.effort, forKey: "effort") }
        case "room": used = e["used"] as? Int
        case "prices": ring.prices = e["of"] as? [String: String] ?? [:]
        case "models_wanted":
            Task { await ring.stock(); brain.send("answer", ["id": e["id"] ?? "", "companies": ring.companies.map(\.said)]) }
        case "default_wanted":
            Task {
                let (company, id) = (e["service"] as? String ?? "", e["model"] as? String ?? "")
                await ring.stock()
                if ring.has(company, id) { ring.choose(company, id) }
            }
        case "close":
            let which = e["which"] as? String ?? "latest", far = e["anywhere"] as? Bool == true
            let done = which == "all" ? (closed: clearScreen(anywhere: far), open: []) : which == "latest" ? (closed: closeLatest(anywhere: far), open: []) : close(called: which)
            brain.send("answer", ["id": e["id"] ?? "", "closed": done.closed ?? "", "open": done.open])
        case "copy":
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(e["text"] as? String ?? "", forType: .string)
        case "timer", "calendar", "coming", "add_event", "add_reminder", "quit_app", "find_event", "change_event", "delete_events":
            Task {
                var reply: [String: Any]
                do { reply = try await plan(e) } catch { reply = ["error": error.localizedDescription] }
                reply["id"] = e["id"]
                brain.send("answer", reply)
            }
        case "open_eevee": open(part: e["part"] as? String ?? "")
        case "routines":
            routines = (e["items"] as? [[String: Any]] ?? []).compactMap(Routine.init)
            if let n = e["unsaved"] as? String, n != savingAs { break }
            routineProblem = e["problem"] as? String
            if savingRoutine, e["saved"] as? String == savingAs { editingRoutine = nil; savingRoutine = false }
            if routineProblem != nil { savingRoutine = false }
        case "browse":
            Task {
                let reply = await browser.act(e)
                if let id = e["id"] as? String, !id.isEmpty { brain.send("answer", ["id": id].merging(reply) { $1 }) }
            }
        case "plugs": plugs.came(e)
        case "plug_secret": plugs.secret(e)
        case "open_link": if let url = (e["url"] as? String).flatMap(URL.init(string:)), Plug.safe(url.absoluteString) { NSWorkspace.shared.open(url) }
        case "skills":
            skills = (e["items"] as? [[String: Any]] ?? []).compactMap(Skill.init)
            skillProblem = e["problem"] as? String
            if skillProblem == nil, savingSkill { editingSkill = nil }
            savingSkill = false
        case "skill_found": if let one = (e["skill"] as? [String: Any]).flatMap(Skill.init) { editingSkill = one } else { skillProblem = e["problem"] as? String }
        case "routine_drafted":
            guard e["n"] as? Int ?? drafts == drafts, draftingRoutine else { break }
            draftingRoutine = false
            if let made = (e["routine"] as? [String: Any]).flatMap(Routine.init) { editingRoutine = made } else { routineProblem = e["problem"] as? String }
        case "routine_talk": if let id = e["talk"] as? Int { place = .past(id) }
        case "open_path":
            if let path = e["path"] as? String { if overlaid { browse(URL(filePath: path)) } else { opening(.files); if !UserDefaults.demo, !NSApp.isActive { openWindow(.files) }; show(URL(filePath: path)) } }
        case "show_here": brain.send("answer", comeUp(e).merging(["id": e["id"] ?? ""]) { $1 })
        case "music_quietly": StayPut.shared.keep("com.spotify.client")
        case "login_lock_wanted": brain.send("answer", ["id": e["id"] ?? "", "lock": Self.keep(loginLock: e["lock"] as? String ?? "")])
        case "chat_lock_wanted": brain.send("answer", ["id": e["id"] ?? "", "lock": Self.chatLock(read: { "" })])
        case "found":
            guard e["query"] as? String == fileQuery, finding else { return }
            finding = false
            found = (e["items"] as? [[String: Any]] ?? []).compactMap { ($0["path"] as? String).map { URL(filePath: $0) } }
        case "notice":
            say(e["message"] as? String ?? "")
        case "card_removed":
            if let id = e["id"] as? String { remove(id) }
        case "reply_failed":
            if let id = e["id"] as? String, case .reply(var r) = cards[id]?.content {
                (r.writing, r.problem) = (nil, e["problem"] as? String ?? "")
                cards[id]?.content = .reply(r)
            }
        case "news_state":
            brain.send("answer", ["id": e["id"] as? String ?? "", "state": (voice != nil || announcing || dictating.on ? .busy : Quiet.now).rawValue])
        case "news": announce(e["line"] as? String ?? "", sound: (e["audio"] as? String).flatMap { Data(base64Encoded: $0) }, listen: e["listen"] as? Bool == true)
        case "instagram":
            instagram = .init(connected: e["connected"] as? Bool ?? false, name: e["name"] as? String ?? "", problem: e["problem"] as? String ?? "")
        case "whatsapp":
            whatsapp = .init(connected: e["connected"] as? Bool ?? false, linked: e["linked"] as? Bool ?? false, name: e["name"] as? String ?? "", code: e["qr"] as? String ?? "", problem: e["problem"] as? String ?? "")
        case "spotify":
            Keychain.write(.spotify, e["token"] as? String ?? "")
            spotifyConnected = e["connected"] as? Bool ?? false
            if spotifyConnected { musicProblem = nil; brain.send("music_find", ["query": ""]); brain.send("music", ["action": "refresh"]) }
        case "spending": spending = Spending(e)
        case "phones":
            if let saved = e["saved"] as? String { Keychain.write(.phones, saved == "[]" ? "" : saved); phoneCode = "" }
            let before = phones
            phones = Phones(e)
            if before.items.contains(where: \.logins) != phones.items.contains(where: \.logins) { sendSpot() }
            keepAwake()
            offerPhone()
            if let new = phones.items.first(where: { p in p.open && !before.items.contains { $0.id == p.id && $0.open } }) { say("\(new.name) opened a terminal on this Mac.") }
        case "phone_code": phoneCode = e["code"] as? String ?? ""
        case "memories":
            memories = (e["items"] as? [[String: Any]] ?? []).compactMap {
                guard let id = $0["id"] as? Int, let text = $0["text"] as? String else { return nil }
                return Memory(id: id, text: text, talk: $0["talk"] as? Int)
            }
        case "files":
            files = (e["items"] as? [[String: Any]] ?? []).compactMap {
                guard let name = $0["name"] as? String else { return nil }
                return KnownFile(name: name, problem: $0["problem"] as? String)
            }
        case "talks":
            let newest = (e["items"] as? [[String: Any]] ?? []).compactMap(Talk.read), more = e["more"] as? Bool ?? false
            let all = Talk.joined(talks, newest: newest, more: more)
            if all.count == newest.count { moreTalks = more }
            talks = all
            asksOlder = nil
            if !moments.isEmpty, let current = e["current"] as? Int { currentTalk = current }
            if case .past(let id) = place {
                if more || talks.contains(where: { $0.id == id }) { brain.send("talk", ["id": id]) } else { place = .chat }
            }
        case "talk_now":
            let id = e["id"] as? Int
            guard id != currentTalk || moments.isEmpty || e["same"] as? Bool != true else { return }
            guard let id else { if currentTalk != nil { clearChat(); page += 1 }; return }
            joining = (id, e["turns"] as? Int ?? 0, momentCount)
            brain.send("talk", ["id": id])
        case "talk":
            guard let id = e["id"] as? Int else { return }
            if let (here, turns, mark) = joining, here == id {
                joining = nil
                let since = moments.filter { $0.id > mark || { if case .card(let c) = $0.kind { cards[c]?.waits == true } else { false } }($0) }
                moments = past(e, turns) + since
                (currentTalk, page) = (id, page + 1)
            }
            guard place == .past(id) || resuming == id else { return }
            pastMoments = past(e)
            turnsOf = id
            if resuming == id { resuming = nil; carryOn(id) }
        case "mail":
            mailConnecting = false
            mailProblem = e["problem"] as? String
            mailAddress = e["address"] as? String ?? ""
            if let password = e["password"] as? String {
                Keychain.write(.gmail, password.isEmpty ? "" : mailAddress + "\n" + password)
            }
        case "job_done":
            if let id = e["talk"] as? Int, case .past(id) = place { brain.send("talk", ["id": id]) }
            if !NSApp.isActive { NSApp.requestUserAttention(.informationalRequest) }
        case "keys":
            keyStatus = ["speech", "thinking"].reduce(into: [:]) { $0[$1] = e[$1] as? String }
            if keyStatus?.values.contains("rejected") == true {
                if keyStatus?["speech"] == "rejected" { ring.refused(ring.speech) }
                if keyStatus?["thinking"] == "rejected" { ring.refused(Service(rawValue: thinksWith.company) ?? ring.mind) }
                endVoice()
                (setup, introducing) = (.needsKeys, true)
                onStep = firstStep
                openWindow()
            }
        case "error":
            let why = e["message"] as? String ?? "Something went wrong."
            if e["failed"] as? Bool == true, !overlaid { failed(why, credit: (e["credit"] as? String).flatMap(Service.init)) } else { report(why) }
        default: break
        }
    }

    @discardableResult private func add(_ kind: Moment.Kind) -> Int {
        momentCount += 1
        moments.append(Moment(id: momentCount, kind: kind))
        return momentCount
    }

    private static let once: Set<String> = ["files", "songs", "music"]

    private func past(_ e: [String: Any], _ most: Int = .max) -> [Moment] {
        let turns = (e["turns"] as? [[String: Any]] ?? []).prefix(most).enumerated().map { i, t in Turn(id: i, who: t["who"] as? String ?? "", text: t["text"] as? String ?? "") }
        var spots: [(id: String, after: Int)] = []
        for one in e["shown"] as? [[String: Any]] ?? [] {
            guard let name = one["id"] as? String, let kind = one["kind"] as? String, let after = one["after"] as? Int, after <= most else { continue }
            let id = Self.once.contains(name) ? "\(name)-\(e["id"] as? Int ?? 0)" : name
            guard let card = Card(id: id, kind: kind, data: one["data"] as? [String: Any] ?? [:]) else { continue }
            cards[id] = card
            spots.append((id, after))
        }
        return Turn.woven(turns, spots).map { momentCount += 1; return Moment(id: momentCount, kind: $0, old: true) }
    }

    private func remove(_ id: String) {
        cards[id] = nil
        pinned.remove(id)
        tucked.remove(id)
        floating.removeAll { $0 == id }
        if floating.isEmpty && voice == nil { held = false; clearFloating(after: 0) }
        moments.removeAll { $0.kind == .card(id) }
    }

    func newChat() {
        if voice != nil { audio.hush() }
        brain.send("new_talk")
        clearChat()
        place = .chat
    }

    private func clearChat() {
        used = nil
        let kept = cards.filter { $0.value.waits }
        cards = kept
        moments = moments.filter { if case .card(let id) = $0.kind { kept[id] != nil } else { false } }
        liveUser = nil
        liveEevee = nil
        currentTalk = nil
        correcting = nil
    }

    func say(_ text: String) {
        notice = text
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(3, Double(text.count) / 14)))
            if self?.notice == text { self?.notice = nil }
        }
    }

    func report(_ text: String) {
        problem = text
        if overlaid { caption = text }
        problemTimer?.cancel()
        problemTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(9))
            if !Task.isCancelled { self?.problem = nil }
        }
    }

    func dismiss(_ card: Card) {
        if case .job(let job) = card.content, job.status == .working {
            brain.send("cancel_job", ["id": card.id])
        }
        if case .approval(let a) = card.content, a.status == .waiting { brain.send("reject", ["id": card.id]) }
        if case .offerPhone(let id, _) = card.content { UserDefaults.own.set(true, forKey: "offered." + id) }
        remove(card.id)
    }

    private func offerPhone() {
        for case .offerPhone(let id, _)? in cards.values.map(\.content) where phones.items.first(where: { $0.id == id })?.keys != false { remove("offer-" + id) }
        guard setup == .ready, !UserDefaults.demo, ring.mind.travels(ring.own.address),
              let phone = phones.items.first(where: { $0.on && !$0.keys && !offered.contains($0.id) && !UserDefaults.own.bool(forKey: "offered." + $0.id) }) else { return }
        offered.insert(phone.id)
        present(Card(id: "offer-" + phone.id, content: .offerPhone(id: phone.id, name: phone.name)))
    }

    func answer(_ card: Card, in mood: String) {
        guard case .reply(var r) = card.content, r.writing == nil else { return }
        (r.writing, r.problem) = (mood, "")
        cards[card.id]?.content = .reply(r)
        brain.send("reply_mood", ["id": card.id, "mood": mood])
    }
    func edited(_ id: String, _ fields: [String: String]) {
        guard case .approval(var a)? = cards[id]?.content, a.status == .waiting, a.fields != fields else { return }
        a.fields = fields
        cards[id] = Card(id: id, content: .approval(a))
        brain.send("edited", ["id": id, "fields": fields])
    }

    func approve(_ id: String, _ fields: [String: String]) { brain.send("approve", ["id": id, "fields": fields]) }
    func open(_ letter: Letter) {
        if overlaid || !floating.isEmpty {
            lettersToFloat.insert(letter.id)
            brain.send("mail_open", ["id": letter.id])
            return
        }
        place = .mail
        if letters.isEmpty { loadMail() }
        read(letter)
    }

    func connectMail(address: String, password: String) {
        mailConnecting = true
        mailProblem = nil
        brain.send("mail_connect", ["address": address, "password": password])
    }
    func disconnectMail() { brain.send("mail_disconnect") }

    func delete(_ talk: Talk) {
        brain.send("delete_talk", ["id": talk.id])
        talks.removeAll { $0.id == talk.id }
        if talk.id == currentTalk { newChat() }
        if place == .past(talk.id) { place = .chat }
    }
    func rename(_ talk: Talk, _ title: String) {
        if let i = talks.firstIndex(where: { $0.id == talk.id }) { talks[i] = Talk(id: talk.id, title: title, started: talk.started, pinned: talk.pinned, last: talk.last) }
        brain.send("rename_talk", ["id": talk.id, "title": title])
    }
    func pin(_ talk: Talk) {
        if let i = talks.firstIndex(where: { $0.id == talk.id }) { talks[i].pinned.toggle() }
        brain.send("pin_talk", ["id": talk.id, "on": !talk.pinned])
    }

    func findTalks(_ query: String) {
        talkQuery = String(query.prefix(200))
        if query.isEmpty { foundTalks = [] } else { brain.send("find_talks", ["query": query]) }
    }

    func correct(_ text: String) {
        composing = text
        correcting = text
    }

    func learnWord(_ meant: String, heard: String) { brain.send("add_word", ["meant": meant, "heard": heard]) }
    func forgetWord(_ word: Word) { brain.send("forget_word", ["id": word.id]) }
    func deleteAllTalks() { brain.send("delete_talks"); (talks, moreTalks) = ([], false); newChat() }

    static let folder = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Eevee/Files")
    static let readable: Set<String> = ["pdf", "docx", "xlsx", "pptx", "md", "txt", "rtf", "csv"]

    func add(_ urls: [URL]) {
        let fm = FileManager.default
        var added = 0, refused: [String] = []
        try? fm.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        for url in urls {
            guard Self.readable.contains(url.pathExtension.lowercased()) else { refused.append(url.lastPathComponent); continue }
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let target = Self.folder.appending(path: url.lastPathComponent)
            do {
                if fm.fileExists(atPath: target.path) {
                    guard target.standardizedFileURL != url.standardizedFileURL else { continue }
                    try fm.trashItem(at: target, resultingItemURL: nil)
                }
                try fm.copyItem(at: url, to: target)
                added += 1
            } catch { refused.append(url.lastPathComponent) }
        }
        if added > 0 { brain.send("files_changed") }
        if !refused.isEmpty {
            report("Eevee can’t read \(refused.formatted()). It reads PDF, Word, Excel, PowerPoint, text, Markdown and CSV files.")
        } else if added > 0 {
            say(added == 1 ? "Added. Eevee can use this file now." : "Added \(added) files. Eevee can use them now.")
        }
    }

    func forget(_ memory: Memory) { brain.send("forget", ["id": memory.id]) }
    func forgetEverything() { brain.send("forget_everything") }
    func play(_ song: Song) {
        brain.send("play", ["uri": song.id])
        if !pinned.contains("songs") { close("songs") }
    }
    func connectInstagram() {
        instagram = .init(busy: true)
        signingIn = InstagramSignIn { [weak self] session in
            guard let self else { return }
            signingIn = nil
            if let session { brain.send("instagram_connect", ["session": session]) } else { instagram.busy = false }
        }
    }
    func disconnectInstagram() { brain.send("instagram_disconnect") }
    func connectWhatsApp() { whatsapp.asked = true; whatsapp.problem = ""; brain.send("whatsapp_connect") }
    func disconnectWhatsApp() { brain.send("whatsapp_disconnect") }
    func connectSpotify() { brain.send("spotify_connect") }
    func disconnectSpotify() { brain.send("spotify_disconnect") }
    func queue(_ song: Song) { brain.send("queue", ["uri": song.id]) }
    func music(_ action: String, _ value: Double = 0) {
        if action == "toggle", var t = track {
            t.position = t.elapsed(at: .now)
            t.asOf = .now
            t.playing.toggle()
            track = t
        } else if action == "seek" { track?.position = value; track?.asOf = .now }
        else if action == "volume" { track?.volume = value }
        else if action == "shuffle" { track?.shuffling.toggle() }
        else if action == "repeat" { track?.repeating.toggle() }
        brain.send("music", ["action": action, "value": value])
    }

    func findMusic(_ query: String, kind: String) {
        let query = String(query.prefix(200))
        if !query.isEmpty { (musicQuery, musicKind, musicLoading) = (query, kind, true) }
        brain.send("music_find", ["query": query, "kind": kind])
    }

    @ObservationIgnored private var heardSpotify = Date.distantPast
    @ObservationIgnored private var hearingSpotify: Task<Void, Never>?

    private func spotifySaid() {
        guard spotifyConnected, !UserDefaults.demo else { return }
        heardSpotify = .now
        hearingSpotify?.cancel()
        hearingSpotify = Task { try? await Task.sleep(for: .milliseconds(400)); if !Task.isCancelled { brain.send("music", ["action": "refresh"]) } }
    }

    @ObservationIgnored private var restedAt: Date?

    nonisolated static func musicWait(left: Double?, here: Bool, resting: Double, dark: Bool) -> Double? {
        if dark { return nil }
        if let left { return min(here ? 30 : 6, max(1, left)) }
        return min(300, max(here ? 60 : 12, resting / 5))
    }

    private func watchMusic() {
        musicPoll?.cancel()
        guard let track else { return }
        let left = track.duration - track.elapsed(at: .now) + 0.8
        if track.playing { restedAt = nil } else if restedAt == nil { restedAt = .now }
        guard let wait = Self.musicWait(left: track.playing ? left : nil, here: Date.now.timeIntervalSince(heardSpotify) < 600, resting: restedAt.map { Date.now.timeIntervalSince($0) } ?? 0, dark: dark) else { return }
        musicPoll = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            if !Task.isCancelled { self?.brain.send("music", ["action": "refresh"]) }
        }
    }

    func loadMail(_ query: String = "") {
        guard !mailAddress.isEmpty else { return }
        mailLoading = true
        listProblem = nil
        mailQuery = String(query.prefix(300))
        brain.send("mail_list", ["query": query])
    }

    func pointAt(_ l: Letter) {
        letter = l
        letterLoading = l.text.isEmpty
        letterProblem = nil
    }

    func read(_ l: Letter) {
        draft = nil
        letter = l
        letterLoading = l.text.isEmpty
        letterProblem = nil
        brain.send("mail_open", ["id": l.id])
    }

    func closeLetter() { letter = nil }

    func send(_ d: Draft) {
        draft?.sending = true
        draft?.problem = nil
        brain.send("mail_send", ["to": d.to, "subject": d.subject, "body": d.body, "reply_to": d.replyTo ?? "", "cc": d.cc, "bcc": d.bcc, "files": d.files.map { $0.path(percentEncoded: false) }])
    }

    func show(_ url: URL) {
        found = nil
        finding = false
        let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])).map { $0.isDirectory == true && $0.isPackage != true } ?? false
        folder = isFolder ? url : url.deletingLastPathComponent()
        chosen = isFolder ? nil : url
        if !isFolder {
            let all = ((try? FileItem.contents(of: folder)) ?? []).map { $0.url.path == url.path ? url : $0.url }
            QuickLookPanel.shared.open(url, among: all) { [weak self] in self?.chosen = $0 }
        }
        place = .files
    }

    func find(_ query: String) {
        fileQuery = String(query.prefix(200))
        finding = !query.isEmpty
        if query.isEmpty { found = nil } else if found == nil { found = [] }
        if !query.isEmpty { brain.send("find", ["query": query]) }
    }
}

final class Uplink: @unchecked Sendable {
    private static let second = 32_000, most = second * 10
    private let lock = NSLock()
    private var recent = Data()
    private var hinted: Int?
    private var socket: URLSessionWebSocketTask?

    func push(_ buffer: AVAudioPCMBuffer) {
        guard let samples = buffer.int16ChannelData?[0] else { return }
        let data = Data(bytes: samples, count: Int(buffer.frameLength) * 2)
        lock.lock()
        defer { lock.unlock() }
        if let socket {
            socket.send(.data(data)) { _ in }
        } else {
            recent.append(data)
            if recent.count > Self.most + Self.second {
                hinted = hinted.map { max(0, $0 - (recent.count - Self.most)) }
                recent = Data(recent.suffix(Self.most))
            }
        }
    }

    func hint(_ on: Bool) { lock.withLock { hinted = on ? hinted ?? recent.count : nil } }

    var sends: Int { lock.withLock { recent.count - from } }
    private var from: Int { max(0, (hinted ?? recent.count) - Self.second * 2) }

    func open(_ socket: URLSessionWebSocketTask, includingRecent: Bool) {
        lock.lock()
        defer { lock.unlock() }
        if includingRecent {
            for start in stride(from: from, to: recent.count, by: 3200) {
                socket.send(.data(recent.subdata(in: start..<min(start + 3200, recent.count)))) { _ in }
            }
        }
        (recent, hinted) = (Data(), nil)
        self.socket = socket
    }

    func close() {
        lock.withLock { socket = nil }
    }

    func forget() {
        lock.withLock { (recent, hinted) = (Data(), nil) }
    }
}
