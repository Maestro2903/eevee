import Foundation
import Testing
@testable import EeveePhone

extension AloneTests {
    private static let every: [String: Any] = ["kind": "days", "days": Array(0...6), "at": "08:00"]
    private static func at(_ text: String) -> Double {
        let f = DateFormatter()
        (f.locale, f.dateFormat) = (Locale(identifier: "en_US_POSIX"), "yyyy-MM-dd HH:mm")
        return f.date(from: text)!.timeIntervalSince1970
    }

    @Test func routinesComeAtTheSameTimesAsOnTheMac() {
        func next(_ when: [String: Any], _ now: String) -> Double? { Times.next(when, after: Self.at(now)) }
        #expect(next(Self.every, "2026-12-31 07:59") == Self.at("2026-12-31 08:00") && next(Self.every, "2026-12-31 08:00") == Self.at("2027-01-01 08:00"))
        #expect(next(["kind": "days", "days": [4], "at": "17:00"], "2027-01-01 17:00") == Self.at("2027-01-08 17:00"))
        let hours: [String: Any] = ["kind": "hours", "every": 3, "at": "09:30"]
        #expect(["06:00", "09:30", "21:29", "21:30"].map { next(hours, "2026-12-31 " + $0) } == ["2026-12-31 09:30", "2026-12-31 12:30", "2026-12-31 21:30", "2027-01-01 09:30"].map(Self.at))
        let once: [String: Any] = ["kind": "once", "date": "2027-01-02", "at": "10:00"]
        #expect(next(once, "2027-01-02 09:59") == Self.at("2027-01-02 10:00") && next(once, "2027-01-02 10:00") == nil)
        #expect(["2027-01-30", "2027-01-31", "2027-02-28"].map { next(["kind": "month", "day": 31, "at": "09:00"], $0 + " 09:00") } == ["2027-01-31 09:00", "2027-02-28 09:00", "2027-03-31 09:00"].map(Self.at))
        #expect(Times.grace(Self.every) == 21_600 && Times.grace(hours) == 5400)
        for (when, words) in [(Self.every, "Every day at 8:00 AM"), (["kind": "days", "days": [0, 1, 2, 3, 4], "at": "08:00"], "Weekdays at 8:00 AM"), (["kind": "days", "days": [0, 2, 4], "at": "08:00"], "Mondays, Wednesdays and Fridays at 8:00 AM"),
                              (["kind": "days", "days": [6], "at": "18:05"], "Sundays at 6:05 PM"), (["kind": "hours", "every": 1, "at": "00:00"], "Every hour from 12:00 AM"), (["kind": "month", "day": 22, "at": "09:00"], "Every month on the 22nd at 9:00 AM"),
                              (["kind": "month", "day": 11, "at": "09:00"], "Every month on the 11th at 9:00 AM"), (["kind": "once", "date": "2027-01-02", "at": "10:00"], "Once, on Saturday 2 January at 10:00 AM")] as [([String: Any], String)] {
            #expect(Times.said(when) == words)
        }
    }

    private func both(_ shore: Shore, ends: @escaping () throws -> OwnRoutines.End = { .told("Two meetings.", "All of it") }) throws -> (OwnRoutines, CloudLogins) {
        let session = Company.session { r, _ in shore.answer(r) { _ in Data() } }
        let logins = try #require(CloudLogins(pairing: Self.home, lock: Self.chatLock, session: session, read: { nil }, write: { _ in })), one = OwnRoutines(read: { nil }, write: { _ in })
        (one.logins, one.away) = ({ logins }, { true })
        one.does = { _, _, _ in try ends() }
        return (one, logins)
    }

    private func doc(_ shore: Shore) -> [[String: Any]] { shore.held["routines"].flatMap { CloudLogins.open($0.sealed, "routines", shore.key) }?.spec["routines"] as? [[String: Any]] ?? [] }
    private func mac(_ shore: Shore, _ routines: [[String: Any]], gone: [String: Double] = [:]) { shore.put("routines", ["v": 1, "routines": routines, "gone": gone], [:]) }
    private func made(_ more: [String: Any] = [:]) -> [String: Any] { ["id": "abababababab", "name": "Morning", "what": "Tell me my calendar.", "when": Self.every, "on": true, "aloud": true, "changed": 100.0, "ran": 0.0, "runs": [Any]()].merging(more) { $1 } }

    @Test func routinesAreMadeChangedAndRemovedWithoutTheMac() async throws {
        let shore = Shore(), (one, _) = try both(shore)
        await #expect(throws: OwnRoutines.Problem.self, "the Mac hasn’t put the list there yet") { try await one.sync() }
        mac(shore, [])
        try one.put(["id": "", "name": "", "what": "Tell me the news about space.", "when": Self.every, "on": true])
        try await one.sync()
        #expect(doc(shore).count == 1 && doc(shore)[0]["name"] as? String == "Tell me the news about" && one.shown[0]["said"] as? String == "Every day at 8:00 AM" && one.shown[0]["next"] is Double)
        let id = one.all[0]["id"] as! String, turn = shore.held["routines"]!.turn
        try await one.sync()
        #expect(shore.held["routines"]!.turn == turn, "nothing new is nothing sent")
        try one.turn(id, false)
        try await one.sync()
        #expect(doc(shore)[0]["on"] as? Bool == false && one.shown[0]["next"] as? Double == nil)
        one.remove(id)
        try await one.sync()
        #expect(doc(shore).isEmpty && one.all.isEmpty)
        mac(shore, [made(["id": id, "changed": 5.0])], gone: [id: Date.now.timeIntervalSince1970])
        try await one.sync()
        #expect(one.all.isEmpty)
        #expect(throws: OwnRoutines.Problem.self) { try one.put(["what": "x", "when": ["kind": "once", "date": "2020-01-01", "at": "08:00"], "on": true]) }
        #expect(throws: OwnRoutines.Problem.self) { try one.put(["what": " ", "when": Self.every]) }
    }

    @Test func aRoutineThatIsDueRunsOnceAndOnlyOnOneDevice() async throws {
        let shore = Shore()
        var ran = 0, (one, _) = try both(shore) { ran += 1; return .told("Two meetings.", "All of it") }
        let due = Self.at("2027-01-05 08:00")
        mac(shore, [made(["changed": due - 3600])])
        one.now = { due + 10 }
        try await one.sync()
        await one.look()
        #expect(ran == 0, "the Mac goes first")
        one.now = { due + 40 }
        mac(shore, [made(["changed": due - 3600, "claim": ["due": due, "by": "other", "until": due + 300, "tries": 1]])])
        await one.look()
        #expect(ran == 0, "another iPhone has it")
        mac(shore, [made(["changed": due - 3600, "ran": due, "runs": [["at": due + 20, "how": "done", "line": "From the Mac.", "body": "", "cost": 0.0, "seen": true]]])])
        try await one.sync()
        await one.look()
        #expect(ran == 0 && (one.all[0]["runs"] as? [[String: Any]])?.first?["line"] as? String == "From the Mac.")

        let later = due + 86_400
        one.now = { later + 40 }
        await one.look()
        #expect(ran == 1 && doc(shore)[0]["ran"] as? Double == later && doc(shore)[0]["claim"] == nil && ((doc(shore)[0]["runs"] as? [[String: Any]])?.first?["line"] as? String) == "Two meetings.")
        await one.look()
        #expect(ran == 1)
        one.now = { later + 3 * 86_400 - 3600 }
        await one.look()
        #expect(ran == 1 && (one.all[0]["runs"] as? [[String: Any]])?.first?["how"] as? String == "missed")
        one.away = { false }
        one.now = { later + 3 * 86_400 + 40 }
        await one.look()
        #expect(ran == 1, "with the Mac there it’s the Mac’s")
    }

    @Test func whatOnlyTheMacCanDoIsLeftToIt() async throws {
        let shore = Shore(), (one, _) = try both(shore) { .needsMac }, due = Self.at("2027-01-05 08:00")
        mac(shore, [made(["changed": due - 3600])])
        one.now = { due + 40 }
        try await one.sync()
        await one.look()
        #expect(doc(shore)[0]["ran"] as? Double == 0 && doc(shore)[0]["claim"] == nil && doc(shore)[0]["mac"] as? Double == due - 3600, "still due, for the Mac")
        #expect((one.shown[0]["why"] as? String)?.contains("your Mac") == true && one.shown[0]["next"] as? Double == nil)
        #expect(Reminders.plan(one.all.filter { $0["mac"] == nil }).isEmpty)
        #expect(Alone.ended("NEEDS THE MAC") == .needsMac && Alone.ended("Nothing new.") == .nothing && Alone.ended("**Two** meetings.\n\n- One\n- Two") == .told("Two meetings.", "- One\n- Two") && Alone.ended("  ") == nil)
    }

    @Test func aBadConnectionIsTriedAgainLaterAndARelayThatIsAwayStartsNothing() async throws {
        let shore = Shore(), due = Self.at("2027-01-05 08:00")
        var ran = 0, clock = due + 40, (one, _) = try both(shore) { ran += 1; throw Thinker.Problem(status: ran == 2 ? 529 : 0, who: "Claude") }
        mac(shore, [made(["changed": due - 3600])])
        one.now = { clock }
        try await one.sync()
        shore.down = true
        await one.look()
        #expect(ran == 0)
        shore.down = false
        one.prepare = { false }
        await one.look()
        #expect(ran == 0 && doc(shore)[0]["claim"] == nil, "no keys yet, so nothing is begun")
        one.prepare = { true }
        await one.look()
        #expect(ran == 0, "it rests a little when the keys can’t be had")
        clock += 301
        await one.look()
        #expect(ran == 1 && doc(shore)[0]["claim"] == nil && doc(shore)[0]["ran"] as? Double == 0)
        await one.look()
        #expect(ran == 1, "not again at once")
        try one.put(made(["aloud": false]))
        clock = due + 86_400 + 40
        for _ in 0..<12 { clock += 1000; await one.look() }
        #expect(ran == 6 && (one.all[0]["runs"] as? [[String: Any]])?.first?["how"] as? String == "failed" && doc(shore)[0]["ran"] as? Double == due + 86_400, "\(ran)")
    }

    @Test func aClaimLeftBehindDoesntBlockIt() async throws {
        let shore = Shore(), due = Self.at("2027-01-05 08:00")
        var ran = 0, clock = due + 40, (one, _) = try both(shore) { ran += 1; return .nothing }
        mac(shore, [made(["changed": due - 3600, "claim": ["due": due, "by": "closed", "until": due + 300, "tries": 1]])])
        one.now = { clock }
        try await one.sync()
        await one.look()
        #expect(ran == 0)
        clock = due + 301
        await one.look()
        #expect(ran == 1 && doc(shore)[0]["claim"] == nil && doc(shore)[0]["ran"] as? Double == due)
    }

    @Test func leavingInTheMiddleIsNoTryAndItGoesOnAfterwards() async throws {
        let shore = Shore(), due = Self.at("2027-01-05 08:00")
        var file: Data?, ran = 0, over: (@MainActor () -> Void)?, (first, logins) = try both(shore)
        func make() -> OwnRoutines {
            let one = OwnRoutines(read: { file }, write: { file = $0 })
            (one.logins, one.away, one.now) = ({ logins }, { true }, { due + 40 })
            one.stays = { over = $0; return {} }
            one.does = { _, _, _ in ran += 1; if ran < 3 { try await Task.sleep(for: .seconds(30)) }; return .told("Done.", "") }
            return one
        }
        first = make()
        mac(shore, [made(["changed": due - 3600])])
        try await first.sync()
        let watch = Task { await first.look() }
        while ran == 0 { try await Task.sleep(for: .milliseconds(5)) }
        watch.cancel()
        try await Task.sleep(for: .milliseconds(50))
        #expect(!first.running.isEmpty, "looking at something else for a moment doesn’t stop it")
        over?()
        await watch.value
        #expect(ran == 1 && first.running.isEmpty && doc(shore)[0]["claim"] != nil && (first.all[0]["runs"] as? [Any])?.isEmpty == true)
        let again = make()
        let second = Task { await again.look() }
        while ran == 1 { try await Task.sleep(for: .milliseconds(5)) }
        again.stop()
        await second.value
        await again.look()
        #expect(ran == 3 && (again.all[0]["runs"] as? [[String: Any]])?.first?["line"] as? String == "Done." && doc(shore)[0]["claim"] == nil)
    }

    @Test func afterDaysAwayTheNewestTimeCounts() async throws {
        let shore = Shore(), due = Self.at("2027-01-05 08:00")
        var ran = 0, clock = due + 5 * 86_400 + 600, (one, _) = try both(shore) { ran += 1; return .told("Hi.", "") }
        mac(shore, [made(["changed": due - 3600]), made(["id": "cdcdcdcdcdcd", "changed": due - 3600, "when": ["kind": "hours", "every": 1, "at": "00:00"]])])
        one.now = { clock }
        try await one.sync()
        await one.look()
        #expect(ran == 2 && one.all.allSatisfy { ($0["runs"] as? [Any])?.count == 1 }, "\(ran)")
        clock = due + 9 * 86_400 - 7200
        await one.look()
        #expect((one.all[0]["runs"] as? [[String: Any]])?.map { $0["how"] as? String } == ["missed", "done"])
    }

    @Test func aFinishedOneComesBackWithANewDay() throws {
        let one = OwnRoutines(read: { nil }, write: { _ in }), early = Self.at("2027-01-05 08:00")
        one.now = { early }
        one.take(["routines": [made(["on": false, "changed": 1.0, "when": ["kind": "once", "date": "2027-01-04", "at": "08:00"], "runs": [["at": 5.0, "how": "done", "line": "x", "body": "", "cost": 0.0, "seen": true]]])]])
        try one.put(made(["on": false, "when": ["kind": "once", "date": "2027-01-09", "at": "08:00"]]))
        #expect(one.all[0]["on"] as? Bool == true && one.shown[0]["next"] is Double)
        #expect(throws: OwnRoutines.Problem.self) { try one.put(made(["when": ["kind": "once", "date": "2027-02-30", "at": "08:00"]])) }
        try one.put(made(["id": "efefefefefef"]))
        #expect(one.all.last?["id"] as? String == "efefefefefef")
    }

    @Test func whatNeededTheMacIsTriedAgainOnceThePhoneCanDoMore() async throws {
        let shore = Shore(), due = Self.at("2027-01-05 08:00")
        var can = "", ran = 0, (one, _) = try both(shore) { ran += 1; return can == "google" ? .nothing : .needsMac }
        one.could = { can }
        mac(shore, [made(["changed": due - 3600])])
        one.now = { due + 40 }
        try await one.sync()
        can = "none"
        await one.look()
        await one.look()
        #expect(ran == 1)
        can = "google"
        await one.look()
        #expect(ran == 2 && doc(shore)[0]["ran"] as? Double == due)
        #expect(Alone.ended("Nothing needs the Mac today.") == .told("Nothing needs the Mac today.", "") && Alone.ended("**NEEDS THE MAC**") == .needsMac)
    }

    @Test func takenAwayMeansNothingIsKept() async throws {
        let shore = Shore()
        var file: Data?, (one, logins) = try both(shore)
        var here: CloudLogins? = logins
        one = OwnRoutines(read: { file }, write: { file = $0 })
        one.logins = { here }
        mac(shore, [made()])
        try await one.sync()
        #expect(file != nil)
        let late = Task { try await one.sync() }
        await Task.yield()
        here = nil
        one.forget()
        _ = await late.result
        #expect(file == nil && one.all.isEmpty)
    }

    @Test func remindersAreForWhatHasATime() {
        let days = made(["when": ["kind": "days", "days": [0, 6], "at": "07:30"]])
        let plan = Reminders.plan([days, made(["id": "b"]), made(["id": "c", "when": ["kind": "hours", "every": 2, "at": "09:00"]]), made(["id": "d", "on": false]), made(["id": "e", "when": ["kind": "once", "date": "2027-01-06", "at": "10:00"]])], now: Self.at("2027-01-05 08:00"))
        #expect(plan.map(\.id) == ["abababababab", "abababababab", "b", "e"] && plan[0].at.weekday == 2 && plan[1].at.weekday == 1 && plan[2].at.weekday == nil && plan[2].again && !plan[3].again && plan[3].at.day == 6)
    }

    @Test func aRoutineIsCarriedOutWithReadingToolsOnly() async throws {
        let shore = Shore(), own = Alone()
        var tools: [[String]] = []
        let session = Company.session { r, _ in shore.answer(r) { r in tools.append((r.body["tools"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }); return tools.count == 1 ? self.prefaced("Let me look.", "find_email", #"{"query":"x"}"#) : tools.count == 2 ? self.prefaced(nil, "send_email", #"{"to":"a@example.com","body":"x"}"#) : self.says } }
        own.session = session
        own.google = { what, _ in #expect(what == "mail_find"); return ["items": [Any]()] }
        own.use(OwnKeys(given("claude"))!)
        var asked = 0
        own.propose = { _, _, _ in asked += 1 }
        #expect(try await own.carryOut("Mail", "Who wrote?", "") == .told("Hi there.", ""))
        #expect(asked == 0 && tools.allSatisfy { !$0.contains("send_email") && !$0.contains("add_event") && !$0.contains("browse") && $0.contains("find_email") }, "\(tools)")
        own.forget()
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["EEVEE_CROSS"] != nil)) func bothDevicesWriteTheSame() throws {
        let at = URL(filePath: ProcessInfo.processInfo.environment["EEVEE_CROSS"]!)
        let given = try JSONSerialization.jsonObject(with: Data(contentsOf: at.appending(path: "in.json"))) as! [String: Any], one = OwnRoutines(read: { nil }, write: { _ in })
        one.now = { given["now"] as! Double }
        var out: [Any] = []
        for doc in given["docs"] as! [[String: Any]] { out.append(one.take(doc)) }
        try JSONSerialization.data(withJSONObject: out).write(to: at.appending(path: "swift.json"))
    }

    @Test func wordsBecomeARoutine() async throws {
        let own = Alone()
        own.session = Company.session { _, _ in (200, self.prefaced(nil, "fill_in", #"{"name":"Week summary","what":"Sum up my week.","repeats":"days","at":"17:00","weekdays":[4]}"#)) }
        own.use(OwnKeys(given("claude"))!)
        let made = try #require(Routine(try await own.draftRoutine("every Friday at 5, sum up my week")))
        #expect(made.name == "Week summary" && made.days == [4] && made.kind == .chosen && made.what == "Sum up my week.")
        own.session = Company.session { _, _ in (200, self.says) }
        await #expect(throws: OwnRoutines.Problem.self) { try await own.draftRoutine("hm") }
        own.forget()
    }
}
