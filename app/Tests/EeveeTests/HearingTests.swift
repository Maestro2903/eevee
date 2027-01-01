import Foundation
import SwiftUI
import Testing
@testable import Eevee

@MainActor
struct HearingTests {
    @Test func itSaysToCallItOnlyWhenItHears() {
        #expect(Hearing(ready: true).calls)
        #expect(Hearing(ready: true).short == "Say “Eevee”")
        for deaf in [Hearing(), Hearing(away: true, ready: true), Hearing(denied: true, ready: true), Hearing(other: "Zoom", ready: true), Hearing(wanted: false, ready: true), Hearing(broken: true)] {
            #expect(!deaf.calls)
            #expect(!deaf.short.contains("Say") && !deaf.whole.contains("Say"))
        }
        #expect(Hearing(other: "Zoom", ready: true).short == "Zoom has the microphone")
        #expect(Hearing(broken: true).short == "Press \(HotKey.label)")
        #expect(Hearing().short == "Getting ready")
    }

    @Test func itTriesAgainWithLongerPausesAndNeverGivesUp() {
        let pauses = (0..<12).map(Hearing.pause)
        #expect(pauses.first == 3)
        #expect(pauses == pauses.sorted())
        #expect(pauses.last == 300)
        #expect(pauses.prefix(4).reduce(0, +) < 60)
    }

    @Test func pausedMusicIsAskedAboutLessAndLess() {
        #expect(EeveeModel.musicWait(left: 100, here: false, resting: 0, dark: false) == 6)
        #expect(EeveeModel.musicWait(left: 100, here: true, resting: 0, dark: false) == 30)
        #expect(EeveeModel.musicWait(left: 2, here: true, resting: 0, dark: false) == 2)
        #expect(EeveeModel.musicWait(left: nil, here: false, resting: 0, dark: false) == 12)
        #expect(EeveeModel.musicWait(left: nil, here: false, resting: 600, dark: false) == 120)
        #expect(EeveeModel.musicWait(left: nil, here: false, resting: 90_000, dark: false) == 300)
        #expect(EeveeModel.musicWait(left: 100, here: true, resting: 0, dark: true) == nil)
        var asked = 0, t = 0.0
        while t < 86_400, let wait = EeveeModel.musicWait(left: nil, here: false, resting: t, dark: false) { asked += 1; t += wait }
        #expect(asked < 320)
    }

    @Test func textInTheChatGrowsAndIsRemembered() throws {
        let name = "reading-" + UUID().uuidString, store = try #require(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        let reading = Reading(store: store)
        #expect(reading.scale == 1)
        for _ in 0..<20 { reading.grow() }
        #expect(reading.scale == 1.75 && !reading.canGrow)
        #expect(Reading(store: store).scale == 1.75)
        for _ in 0..<20 { reading.shrink() }
        #expect(reading.scale == 0.85 && !reading.canShrink)
        store.set(99, forKey: "textSize")
        #expect(Reading(store: store).scale == 1.75)
    }

    @Test func aBetterConnectionEndsTheWaitAndALostOneDoesNot() async {
        let up = Signal.Once()
        #expect(!up.first(true))
        #expect(!up.first(false))
        #expect(up.first(true))
        #expect(!up.first(true))
        let began = Date.now
        await Signal.change(within: 0.3)
        #expect(Date.now.timeIntervalSince(began) < 5)
    }

    @Test func everyPageHasAKeyThatWorksWithoutTheSidebar() {
        #expect(Sidebar.places.map(\.2) == ["Home", "Mail", "Music", "Files", "Routines"])
    }

    @Test func hintsInFieldsCanBeRead() throws {
        func light(_ c: NSColor) -> Double {
            let c = c.usingColorSpace(.sRGB)!
            func part(_ v: CGFloat) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * part(c.redComponent) + 0.7152 * part(c.greenComponent) + 0.0722 * part(c.blueComponent)
        }
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            try #require(NSAppearance(named: name)).performAsCurrentDrawingAppearance {
                let a = light(NSColor(Color.quiet)), b = light(NSColor(Color.panel))
                #expect((max(a, b) + 0.05) / (min(a, b) + 0.05) >= 4.5)
            }
        }
    }
}
