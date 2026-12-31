import Foundation
import Testing
@testable import Eevee

@Suite struct RoutineTests {
    @Test func comesBackAsItWasSent() throws {
        for kind in Routine.Kind.allCases {
            var one = Routine(name: " Tea ", what: "Tell me. ", kind: kind, days: [1, 3], at: 17, 5)
            (one.id, one.every, one.aloud) = ("a", 4, false)
            let sent = one.sent, when = try #require(sent["when"] as? [String: Any])
            #expect(when["at"] as? String == "17:05" && sent["name"] as? String == "Tea" && sent["what"] as? String == "Tell me.")
            let back = try #require(Routine(sent))
            #expect(back.kind == kind && back.sent["when"].map { "\($0)" }?.count == "\(when)".count && !back.aloud, "\(kind)")
        }
        #expect(!Routine().ready && !Routine(what: "x", kind: .chosen, days: []).ready && Routine.examples.allSatisfy(\.routine.ready))
        #expect(Routine(["id": "a"]) == nil)
    }

    @Test func saysWhenItsNext() throws {
        let now = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 7))!
        var one = Routine(name: "x", what: "y")
        #expect(one.coming(from: now) == "Paused")
        one.next = now + 3600
        #expect(one.coming(from: now).hasPrefix("Next today at"))
        one.next = now + 26 * 3600
        #expect(one.coming(from: now).hasPrefix("Next tomorrow at"))
        one.next = now + 5 * 86_400
        #expect(one.coming(from: now).contains("Tuesday"))
        one.on = false
        #expect(one.coming(from: now) == "Paused")
    }

    @Test func tellsAChangedOneFromTheSameOne() {
        let one = Routine(name: "A", what: "Tell me", at: 8), later = Routine(name: "A", what: "Tell me", at: 9)
        #expect(one.same(as: Routine(name: "B", what: " Tell me\n", at: 8)) && !one.same(as: later))
    }
}
