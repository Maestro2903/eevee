import AppKit
import Foundation
import Carbon.HIToolbox
import Testing
@testable import Eevee

@Test func wakeWordMatchesWholeNamesOnly() {
    for yes in ["Eevee", "Hey Eevee, what's up", "eevee play music", "EEVEE.", "Hey Evie"] { #expect(WakeWord.hears(yes) == .yes) }
    for no in ["TV and dinner", "a heavy box", "every evening", "Stevie sings", ""] { #expect(WakeWord.hears(no) == .no) }
}

@Test func nearNamesAreOnlyAMaybe() {
    for maybe in ["Hey Ivy", "okay TV, play music", "Hi, Eve"] { #expect(WakeWord.hears(maybe) == .maybe) }
    for no in ["Ivy grows here", "turn off the TV", "hey there", "New Year's eve"] { #expect(WakeWord.hears(no) == .no) }
    #expect(WakeWord.hears("ee vee") == .yes)
    #expect(WakeWord.judge(["Hey Eevee", "heavy"]) == .yes)
    #expect(WakeWord.judge(["heavy", "Eevee"]) == .maybe)
    #expect(WakeWord.judge(["heavy rain", "every rain"]) == .no && WakeWord.judge([]) == .no)
}

@Test func aClippedNameCountsWithACommandAfterIt() {
    for maybe in ["EV play some music", "A V, close the tab", "I've what is the weather", "Hey, PV stop"] { #expect(WakeWord.hears(maybe) == .maybe, "\(maybe)") }
    for no in ["EV charging stations", "I've played it", "the AV club", "I have to go", "if we play it", "so I've stopped"] { #expect(WakeWord.hears(no) == .no, "\(no)") }
    #expect(WakeWord.expected.allSatisfy { WakeWord.hears($0) == .yes })
}

@Test @MainActor func aPanelMissingFromASpaceIsReplaced() {
    func make() -> NSPanel {
        let p = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 2, height: 2), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        (p.isReleasedWhenClosed, p.alphaValue, p.collectionBehavior) = (false, 0, Everywhere.behavior)
        return p
    }
    var panel = make(), lost = false
    let first = panel, view = NSView(frame: CGRect(x: 0, y: 0, width: 2, height: 2))
    first.contentView = view
    first.level = .statusBar
    let everywhere = Everywhere({ panel }, replace: { panel = $0 }, make: make, lost: { _ in lost })
    everywhere.mend()
    #expect(panel === first)
    lost = true
    everywhere.mend()
    #expect(panel !== first && panel.contentView === view && first.contentView !== view && panel.level == .statusBar && !first.isVisible)
    #expect(Everywhere.behavior.isSuperset(of: [.canJoinAllSpaces, .fullScreenAuxiliary]))
    panel.orderOut(nil)
}

@Test func spendingAddsUpByDayModelAndWork() throws {
    let days = Spending.days(30), today = try #require(days.last), old = days[2]
    #expect(days.count == 30 && days == days.sorted() && Spending.date(today).map(Spending.key) == today)
    let s = Spending(["models": [["id": "claude-haiku-5-5", "name": "Claude Haiku 5.5", "price": "p"], ["id": "hearing", "name": "Hearing you", "price": "p"]], "work": ["Talking", "Helpers"], "rows": [
        ["day": today, "work": "Talking", "model": "claude-haiku-5-5", "used": 12_400.0, "cost": 0.02], ["day": today, "work": "Helpers", "model": "claude-haiku-5-5", "used": 100.0, "cost": 0.03],
        ["day": old, "work": "Talking", "model": "hearing", "used": 150.0, "cost": 0.5]]])
    #expect(abs(s.cost(on: Set(days)) - 0.55) < 1e-9 && abs(s.cost(on: [today]) - 0.05) < 1e-9)
    #expect(s.byModel([today]).map(\.used) == [12_500, 0] && s.byWork([today]).map(\.name) == ["Helpers", "Talking"])
    #expect(Spending.used(s.byModel([old])[1]) == "3 minutes" && Spending.used(s.byModel([today])[1]) == "Not used")
    #expect(Spending.dollars(0) == "$0.00" && Spending.dollars(0.004) == "under 1¢" && Spending.dollars(1.234) == "$1.23")
}

@Test func itLooksUpBeforeItIsSure() {
    for early in ["Hey", "Heavy", "Hey E", "Hey Ivy", "Evie", "TV"] { #expect(WakeWord.hints(early), "\(early)") }
    for no in ["", "Okay", "the TV", "Hey there", "Hey what's up", "every evening", "heavy rain today"] { #expect(!WakeWord.hints(no), "\(no)") }
}

@Test func oneBreathCountsOnlyAlone() {
    for yes in ["Heavy", "Haley.", "Amy", "AV", "A V", "EV", "I've", "Eve"] { #expect(WakeWord.fused(yes), "\(yes)") }
    for no in ["heavy rain", "Amy called", "the AV club", "Baby", ""] { #expect(!WakeWord.fused(no), "\(no)") }
}

@Test @MainActor func theSignInWindowStaysOnInstagram() {
    for yes in ["https://www.instagram.com/accounts/login/", "https://instagram.com/", "https://m.facebook.com/login", "about:blank"] { #expect(InstagramSignIn.belongs(URL(string: yes)), "\(yes)") }
    for no in ["http://www.instagram.com/", "https://instagram.com.evil.example/", "https://notinstagram.com/", "https://evil.example/?instagram.com", "file:///etc/hosts"] { #expect(!InstagramSignIn.belongs(URL(string: no)), "\(no)") }
}

@Test @MainActor func someAppsAreNeverUsed() {
    for id in ["com.apple.Terminal", "com.apple.systempreferences", "com.apple.Passwords", "com.1password.1password", "com.bitwarden.desktop", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.mitchellh.ghostty", "com.eevee.app"] {
        #expect(Hands.blocked(id), "\(id)")
    }
    for id in ["me.proton.pass.electron", "com.nordpass.macos.NordPass", "com.markmcguill.strongbox.mac", "com.callpod.keepermac.lite", "com.outercorner.Secrets"] { #expect(Hands.blocked(id), "\(id)") }
    #expect(Hands.vault("Proton Pass") && Hands.vault("NordPass") && !Hands.vault("Notes") && !Hands.vault("Passport photos"))
    #expect(Brain.surroundings(["HOME": "/h", "PATH": "/p", "PYTHONPATH": "/evil", "DYLD_INSERT_LIBRARIES": "/evil", "EEVEE_BRAIN": "/evil", "LC_ALL": "C"]) == ["HOME": "/h", "PATH": "/p", "LC_ALL": "C", "PYTHONDONTWRITEBYTECODE": "1", "PYTHONNOUSERSITE": "1", "MallocSpaceEfficient": "1", "EEVEE_FILMS": Bundle.main.executablePath ?? ""])
    for id in ["com.apple.Notes", "com.google.Chrome", "com.figma.Desktop", "net.whatsapp.WhatsApp"] { #expect(!Hands.blocked(id), "\(id)") }
}

@Test @MainActor func seriousClicksAsk() {
    func click(_ label: String, role: String = "AXButton", kind: String = "", id: String = "") -> Hands.Verdict { Hands.judge(click: .init(role: role, kind: kind, label: label, id: id)) }
    for label in ["Send", "Send Message", "Place Order", "Buy Now", "Pay ₹499", "Delete", "Move to Trash", "Submit", "Confirm", "Log out", "Don’t Save", "Post", "Accept all", "sendButton"] {
        guard case .ask = click(label) else { Issue.record("\(label) went through"); continue }
    }
    for label in ["Bold", "Next", "Cancel", "Search", "Sender", "Sendai weather", "Postcode", "File", "42"] { #expect(click(label) == .go, "\(label)") }
    #expect(click("") == .unsure && click("发送") == .unsure && click("▶︎") == .unsure)
    #expect(click("", id: "_NS:42") == .unsure)
    #expect(click("", id: "sendButton") == .ask("“sendButton”"))
    #expect(click("Password", role: "AXTextField", kind: "AXSecureTextField") == .no("That's a password field. Eevee never uses one."))
    #expect(click("Send a message", role: "AXTextArea") == .go)
}

@Test @MainActor func returnAsksWhereItMightSend() {
    func key(_ text: String, _ thing: Hands.Thing = .init(role: "AXTextArea"), in app: String = "net.whatsapp.WhatsApp") -> Hands.Verdict {
        guard let (code, flags) = Hands.key(text) else { return .no("no such key") }
        return Hands.judge(key: code, flags, on: thing, in: app)
    }
    let ask = Hands.Verdict.ask("Return, which may send or submit it")
    #expect(key("Return") == ask && key("cmd+Return", in: "com.apple.TextEdit") == ask)
    #expect(key("Return", in: "com.apple.TextEdit") == .go)
    #expect(key("Return", .init(role: "AXTextField", label: "Search or enter address")) == .go)
    #expect(key("Return", .init(role: "AXTextField", label: "Card holder")) == ask && key("Return", .init()) == ask)
    #expect(key("space", .init(role: "AXButton", label: "Pay")) == .ask("“Pay”"))
    let chrome = "com.google.Chrome"
    #expect(key("Return", .init(role: "AXTextField", label: "Address bar"), in: chrome) == .go)
    for label in ["Email address", "Delivery address line 1"] { #expect(key("Return", .init(role: "AXTextField", label: label, page: true), in: chrome) == ask && key("Return", .init(role: "AXTextField", label: label), in: "com.apple.mail") == ask, "\(label)") }
    for blind in [Hands.Thing(), .init(role: "AXButton"), .init(role: "AXButton", label: "发送")] { #expect(key("space", blind) == .ask("Space, where Eevee can’t see what it presses")) }
    #expect(key("space", .init(role: "AXCheckBox", label: "Dark mode")) == .go && key("space", .init(role: "AXWebArea"), in: chrome) == .go && key("space") == .go)
    #expect(key("cmd+BackSpace") == .ask("Delete") && key("BackSpace") == .go && key("cmd+q") == .ask("Quit"))
    for out in ["cmd+Tab", "cmd+space", "ctrl+Up", "cmd+alt+Escape", "ctrl+cmd+q"] { #expect(key(out) == .no("That leaves the app."), "\(out)") }
    for sends in ["cmd+shift+d", "cmd+d", "cmd+p", "ctrl+Return", "cmd+alt+s", "ctrl+d"] { guard case .ask = key(sends, in: "com.apple.mail") else { Issue.record("\(sends) went through"); continue } }
    for fine in ["cmd+c", "cmd+v", "cmd+z", "cmd+shift+z", "cmd+a", "cmd+f", "cmd+s", "ctrl+a", "Up", "shift+Right", "cmd+Left", "a"] { #expect(key(fine) == .go, "\(fine)") }
    let secret = Hands.Thing(role: "AXTextField", kind: "AXSecureTextField")
    #expect(key("a", secret) == .no("That's a password field. Eevee never types in one.") && key("Tab", secret) == .go)
    #expect(Hands.key("cmd+S")?.0 == kVK_ANSI_S && Hands.key("nonsense") == nil && Hands.key("hyper+a") == nil && Hands.key("") == nil)
}

@Test func eyesFollowWhatIsSaid() {
    let said: [(String, Feeling?)] = [
        ("I love you Eevee", .love), ("I'm not happy today", .sad), ("I got the internship!", .happy), ("Play some music", .music), ("haha that's funny", .laugh),
        ("Wow, no way", .surprised), ("This is so annoying", .angry), ("Good night", .sleepy), ("Yeah, send it", .yes), ("Nope", .no), ("Where is my resume", .curious),
        ("I got rejected again", .sad), ("Eevee", nil), ("Chennai", nil),
    ]
    for (text, feeling) in said { #expect(Feeling(hearing: text) == feeling, "\(text)") }
}

@Test func searchCardKeepsOnlyWebLinks() throws {
    let card = try #require(Card(id: "1", kind: "search", data: [
        "query": "q", "status": "done", "answer": "a",
        "sources": [["title": "ok", "site": "x.com", "url": "https://x.com"], ["title": "bad", "url": "file:///etc/passwd"]]]))
    guard case .search(_, .done(_, let sources)) = card.content else { Issue.record("wrong card"); return }
    #expect(sources.map(\.title) == ["ok"])
}

@Test func songsCardNeedsSongs() throws {
    #expect(Card(id: "1", kind: "songs", data: ["query": "q", "items": []]) == nil)
    let card = try #require(Card(id: "1", kind: "songs", data: ["query": "q", "items": [["uri": "spotify:track:a", "title": "A"], ["title": "no uri"]]]))
    guard case .songs(_, let songs) = card.content else { Issue.record("wrong card"); return }
    #expect(songs.map(\.id) == ["spotify:track:a"])
}

@Test func jobCardReadsItsState() throws {
    let card = try #require(Card(id: "job-1", kind: "task", data: [
        "title": "Letter", "status": "done", "summary": "Ready.", "documents": ["/tmp/Letter.docx"]]))
    guard case .job(let job) = card.content else { Issue.record("wrong card"); return }
    #expect(job.status == .done && job.documents.first?.lastPathComponent == "Letter.docx")
}

@Test func approvalCardShowsExactlyWhatWasProposed() throws {
    let card = try #require(Card(id: "1", kind: "approval", data: [
        "verb": "send", "status": "waiting", "fields": ["to": "a@b.com", "subject": "S", "body": "B"]]))
    guard case .approval(let a) = card.content else { Issue.record("wrong card"); return }
    #expect(a.status == .waiting && a.fields["to"] == "a@b.com")
}

@Test func lettersReadTheirDates() throws {
    let letter = try #require(Letter(["id": "i5", "from": "Meera", "date": "2026-12-29T10:00:00+05:30", "unread": true]))
    #expect(letter.date == Date(timeIntervalSince1970: 1_798_518_600) && letter.unread)
}

@Test func repliesGoWhereTheSenderAsked() throws {
    let shop = try #require(Letter(["id": "i1", "address": "noreply@example.com", "reply_to": "help@example.com", "subject": "Order"]))
    #expect(Draft(answering: shop).to == "help@example.com")
    let meera = try #require(Letter(["id": "i2", "address": "meera@example.com", "reply_to": ""]))
    #expect(Draft(answering: meera).to == "meera@example.com")
}

@Test func filesOfOneNameStayApart() throws {
    let card = try #require(Card(id: "1", kind: "files", data: ["query": "readme", "items": [
        ["name": "README.md", "path": "/tmp/a/README.md"], ["name": "README.md", "path": "/tmp/b/README.md"]]]))
    guard case .files(_, let hits) = card.content else { Issue.record("wrong card"); return }
    #expect(Set(hits.map(\.id)).count == 2)
}

@Test func settingsKeptUnderTheOldNameComeAlong() {
    let moved = Moving.settings(from: ["evieShape": 3, "name": "Asha", "sidebar": true], over: ["name": "Boss"])
    #expect(moved["eeveeShape"] as? Int == 3 && moved["evieShape"] == nil)
    #expect(moved["name"] == nil && moved["sidebar"] as? Bool == true)
}

@Test func picturesAreRecognised() {
    for yes in ["a.PSD", "b.heic", "c.jpg"] { #expect(Photos.isPhoto(URL(filePath: "/tmp/\(yes)"))) }
    #expect(!Photos.isPhoto(URL(filePath: "/tmp/a.pdf")) && Photos.opensInPreview(URL(filePath: "/tmp/a.pdf")))
    #expect(!Photos.opensInPreview(URL(filePath: "/tmp/a.docx")))
}

@Test func unknownCardsAreIgnored() {
    #expect(Card(id: "1", kind: "mystery", data: [:]) == nil)
    #expect(Card(id: "1", kind: "music", data: [:]) == nil)
}

@Test func trackTimeStopsAtTheEndAndWhenPaused() {
    let start = Date()
    var t = Track(title: "", artist: "", album: "", playing: true, position: 10, duration: 20, asOf: start)
    #expect(t.elapsed(at: start + 5) == 15)
    #expect(t.elapsed(at: start + 60) == 20)
    t.playing = false
    #expect(t.elapsed(at: start + 5) == 10)
}

@Test func loudnessIsBounded() {
    #expect(AudioIO.loudness(rms: 0) == 0)
    #expect(AudioIO.loudness(rms: 0.001) == 0)
    #expect(AudioIO.loudness(rms: 1) == 1)
}

@Test func plansReadLocalTimes() throws {
    let d = try #require(Planner.date("2026-12-31T17:30"))
    let c = Calendar.current.dateComponents([.day, .hour, .minute], from: d)
    #expect(c.day == 31 && c.hour == 17 && c.minute == 30)
    #expect(Planner.date("2026-12-31") != nil && Planner.date("2026-12-31T17:30:00") == d)
    #expect(Planner.date("tomorrow") == nil && Planner.date("2026-13-40") == nil)
}

@Test @MainActor func theNotchIsWhatTheMenuBarLeavesFree() {
    #expect(Notch.size(width: 1920, left: 856, right: 856, top: 37.5) == CGSize(width: 208, height: 37.5))
    #expect(Notch.size(width: 2560, left: nil, right: nil, top: 0) == nil)
    #expect(Notch.size(width: 1920, left: 960, right: 960, top: 37.5) == nil)
}

@Test func theNotchShapeKeepsToItsPlace() {
    let r = CGRect(x: 0, y: 0, width: 320, height: 38), p = NotchShape(flare: 6, round: 12).path(in: r)
    #expect(r.insetBy(dx: -0.5, dy: -0.5).contains(p.boundingRect))
    #expect(p.contains(CGPoint(x: 160, y: 19)) && !p.contains(CGPoint(x: 1, y: 30)) && !p.contains(CGPoint(x: 7, y: 37)))
}

@Test func picturesAreASizeClaudeReadsAsItIs() {
    for (w, h) in [(3840.0, 2410.0), (5120, 2880), (3024, 1964), (1470, 956), (800, 6000), (300, 200)] {
        let size = Screen.fit(w, h), across = (size.width + 27) / 28, down = (size.height + 27) / 28
        #expect(across * 28 <= 2576 && down * 28 <= 2576 && across * down <= 4784)
        #expect(abs(Double(size.width) / Double(size.height) - w / h) < 0.02 * w / h)
        #expect(Double(size.width) <= w)
    }
    #expect(Screen.fit(300, 200) == (300, 200))
}

@Test @MainActor func placesInAPictureAreFoundOnTheScreen() throws {
    let screen = try #require(NSScreen.screens.first)
    let part = Shot(id: 1, image: "", width: 1000, height: 500, screen: screen, area: CGRect(x: 100, y: 40, width: 500, height: 250), circled: true)
    let place = try #require(part.place([200, 100, 400, 300]))
    #expect(place.from == CGPoint(x: 200, y: 90) && place.to == CGPoint(x: 300, y: 190))
    #expect(part.place([1, 2]) == nil)
}

@Test func onlyAControlOfAboutThatSizeIsExact() {
    let seen = CGRect(x: 100, y: 100, width: 80, height: 24)
    #expect(Exactly.alike(CGRect(x: 96, y: 98, width: 90, height: 28), seen))
    #expect(!Exactly.alike(CGRect(x: 0, y: 0, width: 1400, height: 900), seen))
    #expect(!Exactly.alike(CGRect(x: 300, y: 98, width: 90, height: 28), seen))
}

@Test @MainActor func whatWasCircled() {
    let room = CGSize(width: 1000, height: 800)
    let ring = (0..<40).map { CGPoint(x: 500 + 100 * cos(Double($0) / 6), y: 400 + 50 * sin(Double($0) / 6)) }
    let area = Board.area(of: ring, in: room)!
    #expect(area.contains(CGRect(x: 401, y: 351, width: 198, height: 98)) && area.width < 260 && area.height < 160)
    let tap = Board.area(of: [CGPoint(x: 5, y: 5)], in: room)!
    #expect(tap.minX == 0 && tap.minY == 0 && tap.width > 100)
    #expect(Board.area(of: [], in: room) == nil)
}

@Test func thePointerArrivesExactly() {
    let trip = Trip.between(CGPoint(x: 1800, y: 80), CGPoint(x: 300, y: 600))
    #expect(trip.at(trip.began).point == trip.from)
    let end = trip.at(trip.began + trip.lasts)
    #expect(end.point == trip.to && end.lean == 0 && end.done && trip.lasts < 1)
    #expect(Trip.between(.zero, CGPoint(x: 900, y: 9), still: true).lasts == 0)
}

@Test func lettersAreSetForReading() {
    let text = """
    ---------------
    Where I've been
    ---------------

    It's been a while since my last email here, back in May, when we
    shipped version four.



    Three things:
    - one
    - two

    Thanks,
    Asha
    """
    #expect(LetterText.unwrapped(text) == """
    Where I've been

    It's been a while since my last email here, back in May, when we shipped version four.

    Three things:
    - one
    - two

    Thanks,
    Asha
    """)
}

@Test func linksShowWhereTheyGo() {
    func shown(_ s: String) -> String { String(LetterText.linked(s).characters) }
    func goes(_ s: String) -> [String] { LetterText.linked(s).runs.compactMap { $0.link?.absoluteString } }
    #expect(shown("See https://luma.com/crafter.") == "See luma.com/crafter.")
    #expect(goes("See https://luma.com/crafter.") == ["https://luma.com/crafter"])
    let long = "https://shop.example.com/purchases/eyJ2IjoiMSIsImQiOiJoeXkvWVpSL2h5/unsubscribe"
    #expect(shown("Unsubscribe ( \(long) ) now") == "Unsubscribe (shop.example.com/purchases/eyJ2IjoiMSIsI…) now")
    #expect(goes("Unsubscribe ( \(long) )") == [long])
    #expect(shown("https://bank.example@evil.example/login") == "evil.example/login")
    #expect(goes("mailto:a@b.example javascript:alert(1)") == [])
}

@Test func arrowsMoveThroughAGrid() {
    func go(_ from: Int?, _ key: Steps.Key, columns: Int = 4) -> Int? { Steps.from(from, key, count: 10, columns: columns) }
    #expect(go(nil, .right) == 0)
    #expect(go(3, .right) == 4 && go(4, .left) == 3)
    #expect(go(0, .left) == nil && go(9, .right) == nil)
    #expect(go(1, .down) == 5 && go(5, .up) == 1)
    #expect(go(7, .down) == 9 && go(8, .down) == nil && go(2, .up) == nil)
    #expect(go(2, .down, columns: 0) == nil && go(2, .right, columns: 0) == 3)
    #expect(Steps.from(nil, .down, count: 0, columns: 4) == nil)
}

@Test func aPausedSentenceIsOneBubble() {
    let said = [("User", "close the"), ("User", "folder."), ("Eevee", "Closed."), ("Eevee", "Anything else?"), ("User", "No.")]
    let turns = said.enumerated().map { Turn(id: $0, who: $1.0, text: $1.1) }
    #expect(Turn.woven(turns, []) == [.user("close the folder."), .eevee("Closed."), .eevee("Anything else?"), .user("No.")])
    #expect(Turn.woven(turns, [("late", 9), ("a", 0), ("b", 2), ("c", 3)]) == [.card("a"), .user("close the folder."), .card("b"), .eevee("Closed."), .card("c"), .eevee("Anything else?"), .user("No."), .card("late")])
}

@Test func todayHoldsOnlyToday() {
    let day = Calendar.current.startOfDay(for: .now), next = day + 86_400
    func plan(_ title: String, _ kind: Plan.Kind, _ start: Date?, _ end: Date? = nil, allDay: Bool = false) -> Plan {
        Plan(id: title, kind: kind, title: title, start: start, end: end, allDay: allDay)
    }
    let kept = Planner.only([
        plan("old reminder", .reminder, day - 90 * 86_400), plan("no date", .reminder, nil), plan("tomorrow", .event, next, next + 60),
        plan("ended at midnight", .event, day - 3600, day), plan("holiday", .event, day, next - 1, allDay: true),
        plan("lunch", .event, day + 46_800, day + 50_400), plan("overnight", .event, day - 3600, day + 3600),
        plan("call mum", .reminder, day + 36_000), plan("midnight reminder", .reminder, day),
    ], from: day, to: next)
    #expect(kept.map(\.title) == ["overnight", "midnight reminder", "call mum", "lunch", "holiday"])
}

@Test func onlyUnfinishedThingsKeepTheirPanel() {
    let running = Countdown(label: "Pasta", end: .now + 60)
    #expect(!Card(id: "t", content: .timer(running)).waits)
    #expect(Card(id: "t", content: .timer(Countdown(label: "", end: .now, ringing: true))).waits)
}

@Test func learnsHowLoudSilenceIs() {
    func hears(_ hush: inout WakeWord.Hush, _ peaks: [Int]) -> Int { peaks.reduce(0) { $0 + (hush.heard($1, for: 0.0107) ? 1 : 0) } }
    let room = (0..<3000).map { [242, 300, 332, 380, 446][$0 % 5] }
    var hush = WakeWord.Hush()
    _ = hears(&hush, room)
    let more = hears(&hush, room), across = hears(&hush, [900, 900, 900]), click = hears(&hush, [300, 9000, 9000, 300])
    #expect(more == 0 && across == 1 && click == 0)
    var loud = WakeWord.Hush()
    _ = hears(&loud, Array(repeating: 5000, count: 30_000))
    let voice = hears(&loud, [1500, 1500, 1500])
    #expect(voice > 0)
    _ = hears(&loud, Array(repeating: 300, count: 60))
    let still = hears(&loud, [420]), said = hears(&loud, [1000, 1000, 1000])
    #expect(still == 0 && said == 1)
}

@Test func staysAwakeOnlyForAPairedPhone() {
    for mode in StayAwake.allCases { #expect(!mode.holds(paired: false, connected: false, plugged: true)) }
    #expect(StayAwake.plugged.holds(paired: true, connected: false, plugged: true) && !StayAwake.plugged.holds(paired: true, connected: false, plugged: false))
    #expect(StayAwake.plugged.holds(paired: true, connected: true, plugged: false))
    #expect(StayAwake.always.holds(paired: true, connected: false, plugged: false) && !StayAwake.off.holds(paired: true, connected: true, plugged: true))
}


@Test func stopsHoldingTheLidWhenTheBatteryIsLowOrTheMacIsHot() {
    let desk = Power(plugged: true, percent: 5), bag = Power(plugged: false, percent: 60)
    #expect(LidPause.of(desk, heat: .nominal, closed: true, before: nil) == nil && LidPause.of(bag, heat: .fair, closed: true, before: nil) == nil)
    #expect(LidPause.of(Power(plugged: false, percent: 20), heat: .nominal, closed: true, before: nil) == .battery)
    #expect(LidPause.of(Power(plugged: false, percent: 23), heat: .nominal, closed: true, before: nil) == nil)
    #expect(LidPause.of(Power(plugged: false, percent: 23), heat: .nominal, closed: true, before: .battery) == .battery)
    #expect(LidPause.of(Power(plugged: true, percent: 10), heat: .nominal, closed: true, before: .battery) == nil)
    #expect(LidPause.of(bag, heat: .serious, closed: true, before: nil) == .heat && LidPause.of(bag, heat: .serious, closed: false, before: nil) == nil)
    #expect(LidPause.of(desk, heat: .serious, closed: true, before: nil) == nil && LidPause.of(desk, heat: .critical, closed: false, before: nil) == .heat)
    #expect(LidPause.of(desk, heat: .serious, closed: false, before: .heat) == .heat && LidPause.of(desk, heat: .fair, closed: true, before: .heat) == nil)
    #expect(LidPause.of(Power(plugged: true, percent: nil), heat: .nominal, closed: false, before: nil) == nil)
}

@Test func namesTheAppThatHasTheMicrophone() {
    let running = ["com.google.Chrome": "Chrome", "com.apple.Safari": "Safari", "net.whatsapp.WhatsApp": "WhatsApp"]
    #expect(MicShare.owner(of: "com.google.Chrome.helper.renderer", among: running) == "Chrome")
    #expect(MicShare.owner(of: "com.apple.WebKit.GPU", among: running) == "Safari")
    #expect(MicShare.owner(of: "net.whatsapp.WhatsApp", among: running) == "WhatsApp" && MicShare.owner(of: "com.other.thing", among: running) == nil)
}
