import Foundation
import Testing
@testable import Eevee

struct TalksTests {
    private func talk(_ id: Int) -> Talk { Talk(id: id, title: "\(id)", started: .now) }

    @Test func olderChatsStayWhenTheNewestComeAgain() {
        let had = [9, 8, 7, 6, 5].map(talk)
        #expect(Talk.joined(had, newest: [10, 9, 8].map(talk), more: true).map(\.id) == [10, 9, 8, 7, 6, 5])
        #expect(Talk.joined(had, newest: [6, 9, 8].map(talk), more: true).map(\.id) == [6, 9, 8, 7, 5])
        #expect(Talk.joined(had, newest: [9, 8].map(talk), more: false).map(\.id) == [9, 8])
        #expect(Talk.joined(had, newest: [20, 19].map(talk), more: true).map(\.id) == [20, 19])
        #expect(Talk.joined(had, newest: [], more: false).isEmpty)
        #expect(Talk.joined([3, 9, 8, 7].map(talk), newest: [9, 8].map(talk), more: true).map(\.id) == [9, 8])
    }

    @Test func anAndroidPhoneIsToldApart() {
        let p = Phones(["ready": true, "items": [["id": "a", "name": "Pixel", "kind": "android", "on": true], ["id": "b", "name": "iPhone", "kind": "iphone"], ["id": "c", "name": "Older brain"]]])
        #expect(p.items.map(\.android) == [true, false, false])
        #expect(SettingsPart.phone.name == "Phone" && SettingsPart(rawValue: "iPhone") == .phone)
    }

    @Test func aRemovedPhoneThatCanStillGetInIsNamed() {
        let p = Phones(["ready": true, "leaving": [["id": "a", "name": "Old iPhone", "what": ["keys", "google"]]]])
        #expect(p.items.isEmpty && p.leaving.count == 1)
        #expect(p.leaving[0].hasPrefix("Old iPhone can still use your keys and Google"))
    }
}
