import AppKit
import Testing
@testable import Eevee

@Suite(.serialized) @MainActor struct SelectedTests {
    @Test func staysOutOfPrivateApps() {
        #expect(Selected.refuses("com.apple.TextEdit", trusted: true) == nil && Selected.refuses("com.eevee.app", trusted: true) == nil)
        for app in ["com.1password.1password", "com.apple.Passwords", "com.apple.Terminal", "com.apple.systempreferences"] { #expect(Selected.refuses(app, trusted: true) != nil, "\(app)") }
        #expect(Selected.refuses("com.apple.TextEdit", trusted: false)?.contains("Accessibility") == true)
    }

    @Test func givesBackWhatWasCopied() async {
        let board = NSPasteboard(name: .init("com.eevee.tests.\(UUID().uuidString)"))
        board.clearContents()
        let item = NSPasteboardItem()
        item.setString("before", forType: .string)
        item.setData(Data([1, 2, 3]), forType: .init("com.example.shape"))
        board.writeObjects([item])
        await Selected.lending(board) { b in b.setString("new", forType: .string); #expect(b.string(forType: .string) == "new"); return b.changeCount }
        #expect(board.string(forType: .string) == "before" && board.data(forType: .init("com.example.shape")) == Data([1, 2, 3]))
        board.clearContents()
        await Selected.lending(board) { $0.setString("new", forType: .string); return $0.changeCount }
        #expect(board.string(forType: .string) == nil)
        board.releaseGlobally()
    }

    @Test func staysOnTheScreen() {
        let room = CGRect(x: 0, y: 0, width: 1400, height: 900), size = CGSize(width: 420, height: 160)
        for mouse in [CGPoint(x: 0, y: 0), CGPoint(x: 1400, y: 900), CGPoint(x: 700, y: 450), CGPoint(x: 1390, y: 5)] {
            let p = Selected.place(size, near: mouse, in: room)
            #expect(p.x >= 0 && p.x + size.width <= 1400 && p.y <= 900 && p.y - 430 >= 0, "\(mouse) \(p)")
        }
    }

    @Test func onlyTheNewestAnswerCounts() throws {
        let it = Selected()
        var sent: [[String: Any]] = []
        it.send = { sent.append($0) }
        it.open(with: "Some long text")
        defer { it.close() }
        it.want(nil)
        #expect(sent.isEmpty && it.state == .choosing)
        it.want(.shorter)
        it.ask = "a haiku"
        it.want(nil)
        #expect(sent.count == 2 && sent[1]["ask"] as? String == "a haiku" && sent[0]["way"] as? String == "shorter")
        it.came(["id": sent[0]["id"]!, "text": "old"])
        #expect(it.state == .working("a haiku"))
        it.came(["id": sent[1]["id"]!, "text": "new"])
        #expect(it.state == .done("new", replaces: true))
        it.want(.explain)
        it.came(["id": sent[2]["id"]!, "text": "It means"])
        #expect(it.state == .done("It means", replaces: false))
        it.again()
        it.came(["id": sent[3]["id"]!, "problem": "No"])
        #expect(it.state == .failed("No"))
    }
}
