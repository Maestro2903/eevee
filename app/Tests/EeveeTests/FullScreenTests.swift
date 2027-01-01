import AppKit
import Testing
@testable import Eevee

@MainActor
struct FullScreenTests {
    @Test func theWindowSaysItCanHaveAScreenOfItsOwn() {
        let window = AppDelegate.plainWindow()
        #expect(window.collectionBehavior.contains(.fullScreenPrimary))
        #expect(!window.collectionBehavior.contains(.fullScreenAuxiliary) && !window.collectionBehavior.contains(.canJoinAllSpaces))
        #expect(window.styleMask.isSuperset(of: [.titled, .resizable, .closable]))
    }
}
