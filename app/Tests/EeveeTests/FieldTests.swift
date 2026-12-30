import AppKit
import SwiftUI
import Testing
@testable import Eevee

private final class Key: NSWindow { override var isKeyWindow: Bool { true }; override var canBecomeKey: Bool { true } }

@MainActor private final class Bench {
    let window: NSWindow
    final class Kept { var text = "", other = "", sent = 0 }
    let kept = Kept()

    init(_ make: (Kept) -> AnyView) {
        _ = NSApplication.shared
        window = Key(contentRect: NSRect(x: -4000, y: 100, width: 400, height: 120), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: make(kept).frame(width: 400, height: 120))
        window.orderBack(nil)
        window.makeKey()
    }

    func settle() async { for _ in 0..<12 { window.contentView?.layoutSubtreeIfNeeded(); try? await Task.sleep(for: .milliseconds(20)) } }

    func click(_ x: CGFloat, _ fromTop: CGFloat) async {
        let at = NSPoint(x: x, y: 120 - fromTop)
        func event(_ kind: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: kind, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        NSApp.postEvent(event(.leftMouseUp), atStart: false)
        window.sendEvent(event(.leftMouseDown))
        if let up = NSApp.nextEvent(matching: .leftMouseUp, until: .distantPast, inMode: .default, dequeue: true) { window.sendEvent(up) }
        await settle()
    }

    var editor: NSText? { window.firstResponder as? NSText }
    func type(_ text: String) async { (editor as? NSTextView)?.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0)); await settle() }
}

@Suite(.serialized) @MainActor struct FieldTests {
    private func box(secret: Bool = false, code: Bool = false, paste: Bool = false) -> Bench {
        Bench { kept in
            AnyView(InputBox(label: "Client ID", prompt: "Here", text: .init(get: { kept.text }, set: { kept.text = $0 }), secret: secret, showsLabel: false, code: code,
                             onPaste: paste ? { let found = GoogleAccess.codes(in: $0); guard let c = found.client else { return false }; (kept.text, kept.other) = (c, found.secret ?? ""); return true } : nil) { kept.sent += 1 }.padding(20))
        }
    }

    @Test func clickingAnywhereInTheBoxLetsYouType() async {
        for (x, y) in [(60.0, 60.0), (60, 45), (60, 75), (26, 60), (250, 47)] {
            let bench = box()
            await bench.settle()
            await bench.click(x, y)
            #expect(bench.editor != nil, "clicked at \(x), \(y)")
            await bench.type("hello there")
            #expect(bench.kept.text == "hello there")
            bench.window.close()
        }
    }

    @Test func aPastedCodeLosesItsSpacesAndLineEnds() async {
        for secret in [true, false] {
            let bench = box(secret: secret, code: !secret)
            await bench.settle()
            await bench.click(60, 60)
            await bench.type("  GOCSPX-abc\n def \n")
            #expect(bench.kept.text == "GOCSPX-abcdef")
            bench.window.close()
        }
    }

    @Test func eitherBoxTakesBothCodes() async {
        let bench = box(code: true, paste: true)
        await bench.settle()
        await bench.click(60, 60)
        await bench.type("Client ID\n123-abc.apps.googleusercontent.com\nClient secret\nGOCSPX-0123456789abcdefghij\n")
        #expect(bench.kept.text == "123-abc.apps.googleusercontent.com" && bench.kept.other == "GOCSPX-0123456789abcdefghij")
        bench.window.close()
    }

    @Test func aLongCodeDoesNotWidenTheBox() async {
        func wide(_ text: String) -> CGFloat {
            NSHostingController(rootView: InputBox(label: "Client ID", text: .constant(text), code: true)).sizeThatFits(in: CGSize(width: 300, height: 200)).width
        }
        #expect(wide(String(repeating: "a", count: 200)) == wide("a") && wide("a") <= 300)
    }

    @Test func findsTheCodesHoweverTheyCome() {
        let file = #"{"installed":{"client_id":"123-abc.apps.googleusercontent.com","project_id":"p","client_secret":"GOCSPX-0123456789abcdefghij","redirect_uris":["http://localhost"]}}"#
        #expect(GoogleAccess.codes(in: file) == ("123-abc.apps.googleusercontent.com", "GOCSPX-0123456789abcdefghij"))
        #expect(GoogleAccess.codes(in: "ID: 123-abc.apps.googleusercontent.com") == ("123-abc.apps.googleusercontent.com", nil))
        #expect(GoogleAccess.codes(in: "hello") == (nil, nil))
        #expect(GoogleAccess.wrong(client: "GOCSPX-abc")?.contains("other box") == true && GoogleAccess.wrong(secret: "1.apps.googleusercontent.com")?.contains("other box") == true && GoogleAccess.wrong(client: "") == nil)
    }

    @Test func looksAtTheRelayBeforeGoogle() async throws {
        let relay = RelaySetup.Relay(url: "https://relay.example", key: "k", mac: "m", agents: false)
        for (version, state) in [(1, GoogleLink.State.old), (2, .idle)] {
            let link = GoogleLink(session: Pretend.session { r in r.path == "relay.example/health" ? (200, ["ok": true, "version": version]) : (404, [:]) }) { relay }
            link.look()
            #expect(link.state == .looking)
            for _ in 0..<250 where link.state == .looking { try await Task.sleep(for: .milliseconds(20)) }
            #expect(link.state == state)
        }
        nonisolated(unsafe) var asked = 0
        let slow = GoogleLink(session: Pretend.session { _ in asked += 1; return (200, ["version": asked < 2 ? 1 : 2]) }) { relay }
        slow.updated()
        for _ in 0..<500 where slow.state == .looking { try await Task.sleep(for: .milliseconds(20)) }
        #expect(slow.state == .idle && asked == 2)
    }

    @Test func joinsGooglesCalendarWithTheMacs() async throws {
        let relay = RelaySetup.Relay(url: "https://relay.example", key: "k", mac: "m", agents: false), lock = String(repeating: "L", count: 43)
        nonisolated(unsafe) var asked: [[String: Any]] = []
        let session = Pretend.session { r in
            let what = (try? JSONSerialization.jsonObject(with: r.body)) as? [String: Any] ?? [:]
            asked.append(what)
            switch what["do"] as? String {
            case "events": return (200, ["items": [["id": "a", "title": "Dentist", "start": "2026-12-31T04:30:00Z", "end": "2026-12-31T05:00:00Z", "all_day": false, "where": "Clinic", "guests": []],
                                                   ["id": "b", "title": "Holiday", "start": "2026-12-31", "end": "2027-01-01", "all_day": true, "where": "", "guests": []], ["title": "no id"]]])
            case "event_add": return (200, ["event": ["id": "c", "title": what["title"]!, "start": what["start"]!, "end": what["end"]!, "all_day": false, "where": what["where"]!, "guests": what["guests"]!]])
            case "event_delete": return (200, ["deleted": true])
            default: return (404, [:])
            }
        }
        let link = GoogleLink(session: session, access: GoogleAccess(client: "c", secret: "s", refresh: "r", lock: lock, address: "")) { relay }
        let day = Planner.date("2026-12-31")!
        let found = try await link.plans(from: day, to: day.addingTimeInterval(86_400))
        #expect(found.map(\.title) == ["Dentist", "Holiday"] && found.allSatisfy(\.google) && found[0].start == ISO8601DateFormatter().date(from: "2026-12-31T04:30:00Z") && found[1].start == day && found[1].allDay)
        #expect((asked[0]["from"] as? String)?.wholeMatch(of: #/\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(Z|[+-]\d\d:\d\d)/#) != nil)
        let mac = [Plan(id: "x", kind: .event, title: "Dentist", start: found[0].start), Plan(id: "y", kind: .event, title: "Gym", start: day.addingTimeInterval(3_600))]
        #expect(Planner.joined(mac, found).map(\.id) == ["a", "y", "b"])
        let holidays = (0..<3).map { Plan(id: "h\($0)", kind: .event, title: "New Year’s Day", start: day, allDay: true, calendar: "Holidays", canChange: false) }
        #expect(Planner.joined(holidays, []).map(\.id) == ["h0"] && holidays[0].spoken["id"] == nil && holidays[0].spoken["cannot_be_changed"] == "true")
        let twins = [Plan(id: "t1", kind: .event, title: "Gym", start: day), Plan(id: "t2", kind: .event, title: "Gym", start: day)]
        #expect(Planner.joined(twins, []).count == 2 && found[0].spoken["id"] == "google:a")
        let start = Planner.date("2026-12-31T17:30")!
        let made = try await link.add("Tea", start: start, minutes: 45, place: "Home", guests: ["asha@example.com"])
        #expect(made.start == start && made.end == start.addingTimeInterval(2_700) && made.guests == ["asha@example.com"] && made.google)
        try await link.remove(made)
        #expect(asked.last?["do"] as? String == "event_delete" && asked.last?["id"] as? String == "c")
        nonisolated(unsafe) var changed: [[String: Any]] = []
        for (version, works) in [(2, false), (3, true)] {
            let newer = GoogleLink(session: Pretend.session { r in
                if r.path.hasSuffix("/health") { return (200, ["version": version]) }
                changed.append((try? JSONSerialization.jsonObject(with: r.body)) as? [String: Any] ?? [:])
                return (200, ["event": [:]])
            }, access: GoogleAccess(client: "c", secret: "s", refresh: "r", lock: lock, address: "")) { relay }
            var fields = made.fields
            #expect(fields == ["title": "Tea", "start": "2026-12-31 17:30", "minutes": "45", "where": "Home", "guests": "asha@example.com"])
            fields["start"] = "2026-12-31T18:00"
            let edit = try PlanEdit(made, fields: fields)
            #expect(edit.start == start.addingTimeInterval(1_800) && edit.end == edit.start.addingTimeInterval(2_700) && !edit.allDay)
            let went = (try? await newer.change(made, edit)) != nil
            #expect(went == works && newer.outdated == !works && changed.count == (works ? 1 : 0))
        }
        #expect(Set(changed[0].keys) == ["do", "id", "start", "end", "zone"] && changed[0]["do"] as? String == "event_edit")
        let whole = try PlanEdit(found[1], fields: found[1].fields.merging(["start": "2027-01-04"]) { $1 })
        #expect(whole.allDay && whole.start == Planner.date("2027-01-04") && whole.end == Planner.date("2027-01-05"))
        #expect(throws: (any Error).self) { try PlanEdit(made, fields: ["title": " ", "start": "2026-12-31 10:00"]) }
        #expect(throws: (any Error).self) { try PlanEdit(made, fields: ["start": "tomorrow"]) }
        let none = GoogleLink(session: session) { relay }
        #expect(try await none.plans(from: day, to: day).isEmpty)
        await #expect(throws: (any Error).self) { try await none.add("Tea", start: start, minutes: 5, place: "", guests: []) }
    }

    @Test func theBrowsersPageSaysWhatReallyHappened() async throws {
        for (query, words) in [("code=abc&state=s", "Signed in to Google"), ("error=access_denied&state=s", "You’re not signed in")] {
            let door = Doorbell(path: "/google", to: "Google"), port = try await door.open()
            async let rung = door.ring(within: 10)
            let (data, reply) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/google?\(query)")!)
            let page = String(decoding: data, as: UTF8.self), http = try #require(reply as? HTTPURLResponse)
            #expect(page.contains("<h1>\(words)</h1>") && !page.contains("abc") && !page.contains("<script") && http.value(forHTTPHeaderField: "Content-Security-Policy")?.contains("default-src 'none'") == true)
            _ = try await rung
            door.close()
        }
        for (name, worked) in [("signed-in", true), ("not-signed-in", false)] {
            if let folder = ProcessInfo.processInfo.environment["EEVEE_PAGES"] { try Doorbell.page("Google", worked: worked).write(toFile: "\(folder)/\(name).html", atomically: true, encoding: .utf8) }
        }
    }
}
