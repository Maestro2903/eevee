import AppKit
import Testing
@testable import Eevee

@MainActor struct ComposerTests {
    @Test func aCopiedPictureOrFileCanBePasted() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "eevee-paste-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let board = NSPasteboard(name: .init("eevee-test-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }

        board.clearContents()
        board.setString("just words", forType: .string)
        #expect(try EeveeModel.pasted(from: board, into: folder) == nil, "words are pasted as words")

        let picture = NSImage(size: .init(width: 20, height: 10), flipped: false) { NSColor.purple.setFill(); $0.fill(); return true }
        board.clearContents()
        board.setData(picture.tiffRepresentation!, forType: .tiff)
        let made = try #require(try EeveeModel.pasted(from: board, into: folder)?.first)
        #expect(EeveeModel.isPicture(made) && NSImage(contentsOf: made)?.isValid == true && made.deletingLastPathComponent().lastPathComponent == folder.lastPathComponent)

        board.clearContents()
        board.writeObjects([made as NSURL])
        #expect(try EeveeModel.pasted(from: board, into: folder)?.map(\.lastPathComponent) == [made.lastPathComponent])
    }

    @Test func whatIsLookedAtStaysAndSmallNewsGoes() throws {
        let shown = try #require(Exhibit(["title": "x", "blocks": [["type": "text", "text": "hello"]]]))
        #expect(Card(id: "a", content: .shown(shown)).isLookedAt && Card(id: "b", content: .browse(URL(filePath: "/tmp"))).isLookedAt)
        #expect(!Card(id: "c", content: .agenda([])).isLookedAt && !Card(id: "d", content: .songs(query: "", [])).isLookedAt)
    }

    @Test func anEmptyPageShowsTheModelOfNewChats() throws {
        let of: [String: Any] = ["service": "claude", "model": "claude-haiku-4-5", "auto": false, "talk": 7, "default": ["service": "openrouter", "model": "", "runs": "a/b"]]
        let now = try #require(Chosen(of))
        #expect(now.onNewPage.company == "openrouter" && now.onNewPage.model == "a/b" && now.onNewPage.auto && now.onNewPage.isFirst)
        let new = try #require(Chosen(of.merging(["talk": NSNull()]) { $1 }))
        #expect(new.onNewPage == new, "a model picked for the new chat is shown")
    }
}

@MainActor struct TubeTests {
    @Test func oneVideoPlaysAndClosingEndsIt() throws {
        let tube = Tube(), card = UUID(), chat = UUID()
        defer { tube.stop() }
        tube.play("not a code", in: "card", card)
        #expect(tube.code == nil && tube.web == nil)
        tube.play("aqz-KE-bpKQ", in: "card", card)
        let web = try #require(tube.web)
        #expect(tube.isMine("aqz-KE-bpKQ", "card", card) && !tube.isMine("aqz-KE-bpKQ", Tube.chat, chat))
        tube.move(to: Tube.chat)
        tube.stop(card)
        tube.stop(in: "card")
        #expect(tube.isFree("aqz-KE-bpKQ", Tube.chat) && tube.web === web, "the card that let go can't stop it any more")
        tube.play("aqz-KE-bpKQ", in: Tube.chat, chat)
        #expect(tube.web === web, "it goes on in the same player")
        tube.play("aaaaaaaaaaa", in: Tube.chat, UUID())
        #expect(tube.web !== web && web.superview == nil, "a second one ends the first")
        tube.stop(in: Tube.chat)
        #expect(tube.web == nil && tube.code == nil)
    }

    @Test func aLinkKeepsThePlace() {
        #expect(Tube.link("aqz-KE-bpKQ").absoluteString == "https://www.youtube.com/watch?v=aqz-KE-bpKQ")
        #expect(Tube.link("aqz-KE-bpKQ", at: 83).absoluteString.hasSuffix("&t=83s"))
        #expect(!Browsers.all("com.apple.Safari").contains { Bundle(url: $0)?.bundleIdentifier == "com.apple.Safari" })
    }
}
