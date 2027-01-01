import Foundation
import Testing
@testable import EeveePhone

@MainActor @Suite struct AlikeTests {
    private static func kept(_ name: String, _ here: String = #filePath) throws -> Any {
        let root = URL(filePath: here).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try JSONSerialization.jsonObject(with: Data(contentsOf: root.appending(path: "brain/tests/alike/\(name).json")))
    }

    @Test func addressesAreJudgedAsOnTheMac() throws {
        let all = try #require(try Self.kept("addresses") as? [String: [[String: Any]]])
        for one in all["names"]! { #expect(Browser.names(one["host"] as! String, one["said"] as! String) == one["out"] as! Bool, "\(one)") }
        for one in all["opens"]! { #expect(Browser.mayOpen(one["address"] as! String, Set(one["known"] as! [String]), one["said"] as! String) == one["out"] as! Bool, "\(one)") }
    }

    @Test func itsOwnVoiceIsLetGoAsOnTheMac() async throws {
        let all = try #require(try Self.kept("echo") as? [[String: Any]])
        var voices: [String: OwnVoice] = [:]
        for said in Set(all.map { $0["said"] as! String }) { var one = OwnVoice(); one.says(said); voices[said] = one }
        try await Task.sleep(for: .seconds(OwnVoice.settling + 0.1))
        for one in all {
            let left = voices[one["said"] as! String]!.theirs(one["heard"] as! String, speaking: one["speaking"] as! Bool, since: one["since"] as! Double)
            #expect(left.trimmingCharacters(in: .whitespaces) == one["out"] as! String, "\(one)")
        }
    }

    @Test func routinesAreJoinedAsOnTheMac() throws {
        let all = try #require(try Self.kept("routines") as? [String: Any]), mine = OwnRoutines(read: { nil }, write: { _ in })
        mine.now = { all["now"] as! Double }
        for (n, (doc, out)) in zip(all["docs"] as! [[String: Any]], all["out"] as! [[String: Any]]).enumerated() {
            let made = try JSONSerialization.jsonObject(with: JSONSerialization.data(withJSONObject: mine.take(doc))) as! NSDictionary
            #expect(made == out as NSDictionary, "\(n)")
            if made != out as NSDictionary {
                let a = made["routines"] as! [NSDictionary], b = out["routines"] as! [NSDictionary]
                print("DIFF", n, a.count, b.count, (made["gone"] as! NSDictionary) == (out["gone"] as! NSDictionary))
                for (x, y) in zip(a, b) where x != y { for k in Set(x.allKeys.map { $0 as! String } + y.allKeys.map { $0 as! String }) where (x[k] as? NSObject) != (y[k] as? NSObject) { print("  ", k, "| phone:", String(describing: x[k]).prefix(700), "| mac:", String(describing: y[k]).prefix(700)) } }
                return
            }
        }
    }

    @Test func aChatIsLockedAsOnTheMac() throws {
        let all = try #require(try Self.kept("chat") as? [String: Any]), key = try #require(KeptChat.lock(all["lock"] as! String)), doc = all["doc"] as! [String: Any]
        let chat = try #require(KeptChat.open(all["sealed"], all["id"] as! String, key))
        #expect(KeptChat.tag(key) == all["tag"] as? String && chat.title == doc["title"] as? String && chat.turns.map(\.text) == (doc["turns"] as! [[String: Any]]).map { $0["text"] as! String })
    }
}
