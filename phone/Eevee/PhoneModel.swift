import AVFoundation
import os
import SwiftUI
import UIKit

struct Moment: Identifiable, Equatable {
    var old = false
    enum Kind: Equatable { case user(String), eevee(String), card(String), photo(UIImage) }
    let id = UUID()
    var kind: Kind
    var mine: Bool { switch kind { case .user, .photo: true; default: false } }
}

struct Talk: Identifiable, Equatable {
    let id: Int, title, last: String, started: Date, pinned: Bool

    init?(_ d: [String: Any]) {
        guard let id = d["id"] as? Int, let title = d["title"] as? String else { return nil }
        (self.id, self.title, last) = (id, title, d["last"] as? String ?? "")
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
    let title, artist, album: String, artwork: URL?
    var playing, shuffling, repeating: Bool
    var position, duration, volume: Double
    var asOf = Date.now

    init?(_ d: [String: Any]) {
        guard let title = d["title"] as? String, !title.isEmpty else { return nil }
        (self.title, artist, album) = (title, d["artist"] as? String ?? "", d["album"] as? String ?? "")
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
        case approval(Approval), job(Job), music(Track), letters([Letter]), letter(Letter)
        case list(icon: String, title: String, text: String, busy: Bool, [Row])
        case place(MacFile)
        case handover(UUID)
        case note(icon: String, String)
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
        case "music":
            guard let track = Track(data) else { return nil }
            content = .music(track)
        case "inbox": content = .letters(items().compactMap(Letter.init))
        case "letter":
            guard let letter = Letter(data) else { return nil }
            content = .letter(letter)
        case "search":
            let failed = text("status") == "failed"
            content = .list(icon: "globe", title: text("query"), text: failed ? "The search didn’t work. Ask again in a moment." : text("answer"), busy: text("status") == "loading" || text("status").isEmpty,
                            items("sources").map { Row(title: $0["title"] as? String ?? "", detail: $0["site"] as? String ?? "", link: web($0["url"])) })
        case "github":
            content = .list(icon: "code", title: text("title"), text: text("answer"), busy: false,
                            items("sources").map { Row(title: $0["title"] as? String ?? "", detail: $0["about"] as? String ?? "", link: web($0["url"])) })
        case "songs":
            content = .list(icon: "music_note_2", title: text("query"), text: "", busy: false,
                            items().map { Row(title: $0["title"] as? String ?? "", detail: $0["by"] as? String ?? $0["artist"] as? String ?? "", picture: web($0["artwork"]), play: $0["uri"] as? String) })
        case "files":
            content = .list(icon: "folder", title: text("query"), text: "", busy: false, items().map { Row(title: $0["name"] as? String ?? "", detail: $0["text"] as? String ?? "", file: $0["path"] as? String) })
        case "place":
            guard let file = (data["file"] as? [String: Any]).flatMap(MacFile.init) else { return nil }
            content = .place(file)
        case "reply": content = .note(icon: "chat", "\(text("name")) wrote on \(text("app")): \(text("text"))")
        case "app": content = .note(icon: "desktop", "\(text("name")) is open on your Mac.")
        case "connect_mail", "connect_spotify": content = .note(icon: "plug_connected", "Connect \(kind == "connect_mail" ? "your email" : "Spotify") in Eevee’s Settings on your Mac first.")
        default: return nil
        }
    }

    var unfinished: Bool {
        switch content { case .approval(let a): ["waiting", "acting"].contains(a.status); case .job(let j): j.status == "working"; default: false }
    }
    var ended: Bool? {
        switch content {
        case .approval(let a): a.status == "done" ? true : a.status == "failed" ? false : nil
        case .job(let j): j.status == "done" ? true : j.status == "failed" ? false : nil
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
    private(set) var here: Int?
    private(set) var track: Track? { didSet { follow() } }
    private(set) var songs: [Song] = []
    private(set) var playlists: [Song] = []
    private(set) var letters: [Letter] = []
    private(set) var opened: [String: Letter] = [:]
    private(set) var cloudOn: Bool?
    private(set) var home = 0
    private(set) var spending: Spending?
    private(set) var problems: [Page: String] = [:]
    private(set) var loading: Set<Page> = []
    enum Page { case music, mail, spending }
    private(set) var feeling: Feeling?
    private(set) var talking = false
    private(set) var muted = false
    var live: String? {
        guard talking, case .user(let text)? = moments.last(where: { $0.id == liveUser })?.kind else { return nil }
        return text
    }
    private(set) var inCloud = false
    var notice: String?
    var letter: Letter?

    let audio = AudioIO()
    @ObservationIgnored private let log = Logger(subsystem: "com.eevee.phone", category: "voice")
    @ObservationIgnored private let line = Link()
    @ObservationIgnored let own = Alone()
    private(set) var ownKeys = Keep.readKeys()
    private(set) var whyNoKeys: String?
    @ObservationIgnored private var byItself = false
    @ObservationIgnored private var session = Session.none
    @ObservationIgnored private var eager = false
    @ObservationIgnored private var liveUser: UUID?
    @ObservationIgnored private var liveEevee: UUID?
    @ObservationIgnored private var watching: [NSObjectProtocol] = []
    @ObservationIgnored private var felt: Task<Void, Never>?
    @ObservationIgnored private var clouded: Task<Void, Never>?
    @ObservationIgnored private var cleared: Set<String> = []
    private(set) var given: Set<String> = []
    @ObservationIgnored private(set) lazy var files = MacFiles(line: line)
    @ObservationIgnored private(set) lazy var shell = ShellLine(line: line)
    @ObservationIgnored private(set) lazy var handover = Handover(files: files, line: line)
    var showing: MacFile?
    private(set) var waitingForName = false
    private(set) var earReady = false
    private(set) var earProblem: String?
    @ObservationIgnored private var ear: AnyObject?
    @ObservationIgnored private var away = false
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
    @ObservationIgnored private var recent: [Data] = []
    @ObservationIgnored private var stale: Set<String> = []
    @ObservationIgnored private var restarts = 0
    @ObservationIgnored let island = Island()
    private enum Session { case none, opening, open }

    var ready: Bool { link == .on }
    var alone: Bool { ownKeys != nil && !ready && link == .waitingForMac }
    var canTalk: Bool { ready || alone }
    var canType: Bool { canTalk || inCloud }
    var waiting: [Card] { moments.compactMap { if case .card(let id) = $0.kind { cards[id] } else { nil } }.filter(\.waits) }

    init() {
        line.onStatus = { [weak self] in self?.changed($0) }
        line.onWords = { [weak self] in self?.told($0) }
        line.onShell = { [weak self] in self?.shell.came($0) }
        line.onFile = { [weak self] in self?.files.came($0) }
        line.onGiven = { [weak self] in self?.given = $0; if !$0.contains("keys") { self?.takeKeys(nil) } }
        own.use(ownKeys)
        own.onWords = { [weak self] in self?.told($0) }
        own.onSound = { [weak self] in self?.clear(); self?.audio.play($0) }
        own.hears = { [weak self] in self?.talking ?? false }
        own.speaks = { [weak self] in self.map { $0.talking || Prefs.shared.readsAloud } ?? false }
        own.allows = { [weak self] in await self?.allow($0) ?? false }
        own.speaksFor = { [weak self] in self?.audio.speaksFor ?? 0 }
        line.onSound = { [weak self] in if let self, self.talking || Prefs.shared.readsAloud { self.clear(); self.audio.play($0) } }
        line.onPairing = { [weak self] in self?.pairing = $0; Keep.write($0) }
        audio.onMic = { [weak self] sound in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.heard(sound) } }
        }
        let center = NotificationCenter.default
        watching = [
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
                guard note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue else { return }
                MainActor.assumeIsolated { self?.lent = true; self?.stop(); self?.rest() }
            },
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
                guard note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.ended.rawValue else { return }
                MainActor.assumeIsolated { self?.takeBack(after: 1) }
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
        if let code = env["EEVEE_PAIR"] { unpair(); _ = pair(code) }
        if let keys = env["EEVEE_KEYS"], let d = try? JSONSerialization.jsonObject(with: Data(keys.utf8)) as? [String: Any] { takeKeys(OwnKeys(d)) }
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

    func pretendToTalk(_ now: Phase) { talking = true; open(); phase = now }
    var isOpen: Bool { session == .open }
    #endif

    func pair(_ code: String) -> Bool {
        guard let new = Pairing(code: code) else { return false }
        pairing = new
        Keep.write(new)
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
        own.forget()
        (pairing, moments, cards, talks, here, given) = (nil, [], [:], [], nil, [])
        (track, songs, playlists, letters, opened, spending, problems, loading, cloudOn) = (nil, [], [], [], [:], nil, [:], [], nil)
    }

    func appeared() {
        (away, lent) = (false, false)
        lingering?.cancel()
        if ownKeys == nil, let kept = Keep.readKeys() { ownKeys = kept; own.use(kept) }
        if leaving {
            leaving = false
            if talking { muted = mutedBefore; do { try audio.start(beside: audio.beside) } catch { stop() } }
        }
        if let pairing, link == .off { line.open(pairing) }
        if pairing != nil, Prefs.shared.wake != .off, AVAudioApplication.shared.recordPermission == .undetermined {
            AVAudioApplication.requestRecordPermission { [weak self] _ in Task { @MainActor in self?.listenForName() } }
        }
        listenForName()
    }

    func left() {
        away = true
        eager = false
        trying?.cancel()
        if talking, !Prefs.shared.staysTalking {
            guard [.thinking, .working, .speaking].contains(phase) else { goQuiet(); return }
            (leaving, mutedBefore, muted) = (true, muted, true)
            do { try audio.stopHearing() } catch { goQuiet() }
            return
        }
        if Prefs.shared.wake == .always, waitingForName { return }
        rest()
        if !talking { linger() }
    }

    private var expects: Bool { session != .none && !talking && (moments.last?.mine == true || [.thinking, .working, .speaking].contains(phase)) || handover.busy }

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
        if now == .refused { takeKeys(nil) }
        if now == .on {
            giveBack()
            tidy()
            music("refresh")
            listenForName()
            if eager { eager = false; talk() }
        } else { loading = []; sentBack = []; tidying?.cancel(); files.lost() }
        if byItself, session != .none { return }
        if now != .on { closing = 0 }
        if now != .on, now != .connecting || session != .none { finished() }
        if alone { listenForName(); if eager { eager = false; talk() } }
        if now == .waitingForMac, !alone, eager { eager = false; notice = Self.howAlone }
    }

    private func tidy() {
        stale = Set(cards.filter { $0.value.unfinished && !$0.key.hasPrefix("cloud-") }.keys)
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
        return canTalk && !talking && Prefs.shared.wake != .off && (!away || Prefs.shared.wake == .always) && !lent && AVAudioApplication.shared.recordPermission == .granted
    }

    func listenForName() {
        guard #available(iOS 26, *), waitsForName, session == .none, !waitingForName else { return }
        if !audio.hearing { recent = []; do { try audio.start(beside: true, plain: true) } catch { ear(failed: error, "microphone"); takeBack(after: 5); return } }
        (waitingForName, earReady) = (true, false)
        let wake = WakeWord { [weak self] call in Task { @MainActor in self?.wasCalled(call == .yes ? "yes" : "maybe") } } onFail: { [weak self] in Task { @MainActor in self?.lostName() } }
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

    private func clear() {
        guard talking, !leaving, audio.plain, audio.hearing else { return }
        do { try audio.start(beside: true) } catch { log.error("the clean microphone didn't start: \(error)"); stop() }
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

    func rest() {
        guard waitingForName else { return }
        hush()
        if !talking { audio.stop() }
        island.show(self)
    }

    func quiet(_ on: Bool) {
        guard on else { listenForName(); return }
        rest()
        if !talking { try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback); try? AVAudioSession.sharedInstance().setActive(true) }
    }

    private func heard(_ sound: Data) {
        if session == .open, talking { if !muted { hear(sound) }; return }
        recent.append(sound)
        if recent.count > 62 { recent.removeFirst() }
    }

    private func mend() {
        guard audio.broken else { return }
        if talking { do { if leaving { try audio.stopHearing() } else { try audio.start(beside: audio.beside) } } catch { stop() } } else if waitingForName { hush(); audio.stop(); listenForName() }
    }

    private func pressed(_ button: Buttons) {
        switch button {
        case .talk: talk()
        case .mute: if talking { mute() }
        case .end: if talking { stop() } else { rest() }
        }
    }

    func talk() {
        guard !talking else { return }
        guard canTalk else {
            if link == .waitingForMac { notice = Self.howAlone } else { eager = true; appeared() }
            return
        }
        AVAudioApplication.requestRecordPermission { [weak self] yes in
            Task { @MainActor in
                guard let self else { return }
                guard yes else { self.notice = "Eevee can’t hear you. Allow the microphone in the iPhone’s Settings, under Apps, then Eevee."; return }
                self.listen()
            }
        }
    }

    private func listen() {
        guard canTalk, !talking else { return }
        if !audio.hearing { recent = []; do { try audio.start() } catch { notice = "The microphone couldn’t be started. Close other apps that use it, then try again."; return } }
        hush()
        (talking, muted) = (true, false)
        UIApplication.shared.isIdleTimerDisabled = Prefs.shared.staysOn
        Haptic.began.play()
        if session == .none { open(); return }
        if byItself { own.listen() }
        if session == .open { for sound in recent { hear(sound) }; recent = [] }
        island.show(self)
    }

    private func open() {
        session = .opening
        phase = .listening
        byItself = !ready && alone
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
        if byItself { own.open() } else { line.say(called.isEmpty ? ["voice": "open"] : ["voice": "open", "called": called]) }
        island.show(self)
    }

    func stop() {
        eager = false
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

    func interrupt() { audio.hush(); if byItself { own.interrupt() } else { line.ask("interrupt") } }

    private func giveBack() {
        guard ready, !byItself else { return }
        for talk in own.handBack() where sentBack.insert(talk.id).inserted { line.ask("alone", ["id": talk.id, "turns": talk.turns.map { ["who": $0.who, "text": $0.text] }]) }
    }

    private func takeKeys(_ keys: OwnKeys?) {
        if keys == nil { whyNoKeys = nil }
        guard keys != ownKeys else { return }
        let first = keys != nil && ownKeys == nil
        guard Keep.writeKeys(keys) || keys == nil else { whyNoKeys = "Set a passcode on this iPhone first. Without one, its keychain won’t keep them."; return }
        ownKeys = keys
        own.use(keys)
        if first, ready { notice = "Eevee works on this iPhone now, even while your Mac sleeps." }
    }

    static let howAlone = "Your Mac is asleep. To talk to Eevee without it, turn on Works without this Mac in Eevee’s Settings on the Mac, under iPhone."

    private func finished() {
        (talking, muted, session, phase, liveUser, liveEevee, called, recent) = (false, false, .none, .asleep, nil, nil, "", [])
        (leaving, byItself) = (false, false)
        if waitingForName, !waitsForName { hush() }
        if !(waitsForName && audio.hearing && audio.plain) { audio.stop() }
        UIApplication.shared.isIdleTimerDisabled = false
        giveBack()
        listenForName()
        island.show(self)
    }

    func type(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, canType else { return }
        guard canTalk else { sendToCloud(text); return }
        audio.hush()
        Haptic.sent.play()
        if byItself || alone { own.type(text) } else { line.ask("text", ["text": text]) }
        if session == .none {
            if Prefs.shared.readsAloud { hush(); try? audio.start(listening: false) }
            open()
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

    func newTalk() {
        stop()
        cleared.formUnion(cards.filter { $0.key.hasPrefix("cloud-") && !$0.value.unfinished }.keys)
        moments = standing
        here = nil
        own.newTalk()
        line.ask("new_talk")
    }

    private var standing: [Moment] {
        moments.filter {
            guard case .card(let id) = $0.kind, let card = cards[id] else { return false }
            if case .handover(let group) = card.content { return handover.goes(group) }
            return card.unfinished
        }
    }

    func open(_ talk: Talk) {
        guard ready else { notice = "Your Mac has to be awake to open that."; return }
        stop()
        (moments, here) = (standing, talk.id)
        line.ask("talk", ["id": talk.id])
        line.ask("continue_talk", ["id": talk.id])
    }

    func delete(_ talk: Talk) {
        if here == talk.id { newTalk() }
        line.ask("delete_talk", ["id": talk.id])
    }
    func pin(_ talk: Talk) { Haptic.picked.play(); line.ask("pin_talk", ["id": talk.id, "on": !talk.pinned]) }
    func rename(_ talk: Talk, _ title: String) { line.ask("rename_talk", ["id": talk.id, "title": title]) }

    func approve(_ card: Card, _ fields: [String: String]) {
        guard ready, case .approval(let a) = card.content else { return }
        Task {
            if Prefs.shared.check.covers(a.verb) {
                guard await Owner.confirm("Approve this on your Mac"), ready, cards[card.id]?.waits == true else { return }
            }
            Haptic.sent.play()
            line.ask("approve", ["id": card.id, "fields": fields])
        }
    }

    func give(_ picture: UIImage) {
        guard ready else { notice = "Your Mac has to be awake to look at a picture."; return }
        let long = max(picture.size.width, picture.size.height), scale = min(1, 1568 / max(long, 1)), size = CGSize(width: picture.size.width * scale, height: picture.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let small = UIGraphicsImageRenderer(size: size, format: format).image { _ in picture.draw(in: CGRect(origin: .zero, size: size)) }
        guard let data = [0.8, 0.6, 0.4, 0.2].lazy.compactMap({ small.jpegData(compressionQuality: $0) }).first(where: { $0.count < 700_000 }) else { notice = "That picture is too large."; return }
        line.ask("photo", ["data": data.base64EncodedString()])
        add(.photo(small))
        Haptic.sent.play()
    }

    func reject(_ card: Card) { line.ask("reject", ["id": card.id]) }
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
    func play(_ uri: String) {
        Haptic.picked.play()
        guard Prefs.shared.playsHere else { line.ask("play", ["uri": uri]); return }
        Task { if let problem = await PhoneApps.does(["action": "music", "what": uri])["problem"] as? String { notice = problem } }
    }
    func queue(_ uri: String) { Haptic.picked.play(); line.ask("queue", ["uri": uri]) }
    func findMusic(_ query: String, kind: String = "track") { fetch(.music, "music_find", ["query": query, "kind": query.isEmpty ? "playlist" : kind]) }
    func findMail(_ query: String = "") { askedMail = query; fetch(.mail, "mail_list", ["query": query]) }
    func askSpending() { fetch(.spending, "spending") }

    private func fetch(_ page: Page, _ type: String, _ more: [String: Any] = [:]) {
        guard ready else { return }
        loading.insert(page)
        line.ask(type, more)
    }

    func answer(_ letter: Letter, _ words: String) {
        self.letter = nil
        type("Reply to the email from \(letter.from) called “\(letter.subject)”: \(words)")
    }
    func read(_ letter: Letter) { self.letter = letter }
    func fetchLetter(_ letter: Letter) {
        guard ready, opened[letter.id] == nil else { return }
        unread[letter.id] = nil
        line.ask("mail_open", ["id": letter.id])
    }
    func leavePages() { home += 1 }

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
                guard session == .opening, closing == 0 else { return }
                session = .open
                starting?.cancel()
                if talking, !muted { for sound in recent { hear(sound) } }
                recent = []
            case "flush": audio.hush()
            case "busy":
                if closing > 0 { closing -= 1; return }
                let unsure = called == "maybe"
                finished()
                if !unsure { notice = "Eevee is busy on your Mac. Try again in a moment." }
            case "closed":
                if closing > 0 { closing -= 1; return }
                finished()
            default: break
            }
        }
        if let keys = words["keys"] as? [String: Any] {
            if let why = keys["why"] as? String { takeKeys(nil); whyNoKeys = why } else if given.contains("keys"), let mine = OwnKeys(keys) { whyNoKeys = nil; takeKeys(mine) }
            return
        }
        guard let e = words["event"] as? [String: Any] else { return }
        switch e["type"] as? String {
        case "alone_kept": if let id = e["id"] as? String { own.given(id) }
        case "state":
            guard let next = Phase(rawValue: e["state"] as? String ?? ""), session != .none, next != .asleep else { return }
            phase = next
            island.show(self)
            if next == .listening { leaveNow() }
            if next == .thinking { liveEevee = nil; clear() }
        case "user_text":
            liveEevee = nil
            let text = e["text"] as? String ?? ""
            if let i = moments.lastIndex(where: { $0.id == liveUser }) { moments[i].kind = .user(text) } else { liveUser = add(.user(text)) }
            if e["final"] as? Bool == true { liveUser = nil }
            if let feeling = Feeling(hearing: text) { feel(feeling) }
        case "false_wake": island.show(self); if case .user = moments.last?.kind { moments.removeLast() }; liveUser = nil
        case "eevee_text":
            let piece = (e["text"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            guard !piece.isEmpty else { return }
            if let i = moments.lastIndex(where: { $0.id == liveEevee }), case .eevee(let said) = moments[i].kind { moments[i].kind = .eevee(said + " " + piece) } else { liveEevee = add(.eevee(piece)) }
        case "card":
            guard let id = e["id"] as? String, let card = Card(id: id, kind: e["kind"] as? String ?? "", data: e["data"] as? [String: Any] ?? [:]) else { return }
            let before = cards[id]
            if case .music(let t) = card.content { track = t }
            show(card)
            if before == nil, card.waits { Haptic.asks.play() }
            if let before, before.ended == nil, let well = card.ended { (well ? Haptic.done : .failed).play() }
        case "card_removed": if let id = e["id"] as? String { remove(id) }
        case "talks":
            talks = (e["items"] as? [[String: Any]] ?? []).compactMap(Talk.init)
            if session != .none { here = e["current"] as? Int ?? here }
        case "now_playing": track = (e["track"] as? [String: Any]).flatMap(Track.init)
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
        case "spending":
            loading.remove(.spending)
            spending = Spending(e)
        case "show_file":
            guard let id = e["id"] as? String, let file = (e["file"] as? [String: Any]).flatMap(MacFile.init) else { return }
            let here = UIApplication.shared.applicationState == .active
            if here { showing = file }
            reply(id, here ? ["ok": true] : ["ok": false, "problem": "It’s on a card on the iPhone. Eevee isn’t in front there, so it isn’t open yet."])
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
        case "talk":
            moments = (e["turns"] as? [[String: Any]] ?? []).compactMap {
                guard let text = $0["text"] as? String else { return nil }
                return Moment(old: true, kind: $0["who"] as? String == "User" ? .user(text) : .eevee(text))
            } + standing
        case "mail_letter":
            guard let full = (e["letter"] as? [String: Any]).flatMap(Letter.init) else {
                if let id = e["id"] as? String { unread[id] = e["problem"] as? String ?? "That email couldn’t be opened." }
                return
            }
            unread[full.id] = nil
            opened[full.id] = full
            if full.id == letter?.id { letter = full }
        case "notice", "error":
            notice = e["message"] as? String ?? e["text"] as? String
            if e["type"] as? String == "error", Date.now.timeIntervalSince(touched) < 12 { touched = .distantPast; music("refresh") }
        default: break
        }
    }

    private func reply(_ id: String, _ more: [String: Any]) { line.ask("phone_reply", more.merging(["id": id]) { $1 }) }

    func look(at path: String) {
        guard given.contains("files") else { notice = "Turn on Files for this iPhone on your Mac first: Eevee, Settings, iPhone."; return }
        Task {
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
        if cards[card.id] != card { cards[card.id] = card }
        if !moments.contains(where: { $0.kind == .card(card.id) }) { add(.card(card.id)) }
    }

    private func remove(_ id: String) {
        moments.removeAll { $0.kind == .card(id) }
        cards[id] = nil
    }

    private func sendToCloud(_ text: String) {
        guard let pairing else { return }
        let mine = add(.user(text))
        Task {
            do { try await CloudJobs(pairing: pairing).start(text); watchCloud(again: true) } catch {
                moments.removeAll { $0.id == mine }
                notice = error.localizedDescription
            }
        }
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
