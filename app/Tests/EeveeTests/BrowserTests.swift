import Foundation
import Testing
@testable import Eevee

@Suite(.serialized) @MainActor struct BrowserTests {
    @Test func opensOnlyPublicPages() {
        for ok in ["https://example.com/a?b=1", "http://news.example.co.in", "https://8.8.8.8/"] { #expect(Browser.openable(URL(string: ok)!), "\(ok)") }
        for bad in ["file:///etc/passwd", "http://localhost:3000", "http://127.0.0.1", "http://192.168.1.1/admin", "http://10.0.0.2", "http://[::1]/", "http://172.20.1.1", "http://169.254.169.254/latest", "http://printer.local", "http://router", "javascript:alert(1)", "https://user@example.com",
                    "http://2130706433/", "http://0x7f.0.0.1/", "http://127.1/", "data:text/html,x"] { #expect(!Browser.openable(URL(string: bad)!), "\(bad)") }
        #expect(Browser.search("a & b").absoluteString == "https://duckduckgo.com/?q=a%20%26%20b")
    }

    @Test func asksBeforeAnythingIsSentOrBought() {
        func t(_ kind: String, _ label: String, type: String = "", method: String = "", form: Bool = false, search: Bool = false, secret: Bool = false) -> Browser.Thing { .init(kind: kind, label: label, type: type, method: method, form: form, search: search, secret: secret) }
        #expect(Browser.judge(click: t("link", "Prices")) == .go && Browser.judge(click: t("button", "Next page")) == .go && Browser.judge(click: t("button", "Search", type: "submit", method: "get", form: true, search: true)) == .go)
        #expect(Browser.judge(click: t("button", "Buy now")) == .ask("Buy now") && Browser.judge(click: t("link", "Delete account")) == .ask("Delete account"))
        #expect(Browser.judge(click: t("button", "Continue", type: "submit", method: "post", form: true)) == .ask("Continue") && Browser.judge(click: t("button", "")) == .ask("a button without a name"))
        if case .no = Browser.judge(click: t("button", "Log in", type: "submit", method: "post", form: true, secret: true)) {} else { Issue.record("a password form was sent") }
        #expect(Browser.judge(fill: t("box", "Search", form: true, search: true), enter: true) == .go && Browser.judge(fill: t("box", "Message"), enter: false) == .go)
        if case .ask = Browser.judge(fill: t("box", "Message"), enter: true) {} else { Issue.record("Return sent a message") }
        for bad in [t("box", "Password", secret: true), t("link", "x"), t("gone", "")] { if case .no = Browser.judge(fill: bad, enter: false) {} else { Issue.record("filled \(bad)") } }
    }

    @Test func readsAndUsesARealPage() async throws {
        let it = Browser()
        it.lay("""
        <h1>Trains</h1><p>Leaves at <b>9:40</b>.</p><div style="display:none">hidden words</div>
        <form method="get" action="/find" onsubmit="document.title='searched '+q.value;return false"><label>Search trains<input name="q"></label></form>
        <form method="post" action="/buy" onsubmit="document.title='sent';return false"><input name="who" placeholder="Your name"><select name="c"><option>First</option><option>Second</option></select>
        <label><input type="checkbox" name="w"> Window seat</label><button>Book it</button></form>
        <form method="post"><input type="password" name="p" value="made-up-secret"><button>Log in</button></form>
        <a href="https://example.com/b" target="_blank">Timetable</a><button onclick="document.title='more';alert('Three left')">Show more</button><button aria-label="Close"></button>
        """)
        func page(_ e: [String: Any]) async throws -> [String: Any] {
            let r = await it.act(e, checks: false)
            return try #require(r["page"] as? [String: Any], "\(r)")
        }
        var text = ""
        for _ in 0..<100 { text = (try? await page(["do": "read"]))?["text"] as? String ?? ""; if text.contains("Timetable") { break }; try await Task.sleep(for: .milliseconds(50)) }
        #expect(text.contains("# Trains") && text.contains("Leaves at 9:40.") && !text.contains("hidden words") && !text.contains("made-up-secret") && text.contains("secret box"))
        func n(_ what: String) throws -> Int { try #require(text.firstMatch(of: try Regex("\\[(\\d+) [a-z ]+: \(what)")).flatMap { Int($0.output[1].substring ?? "") }, "\(what) in \(text)") }
        #expect(try await page(["do": "fill", "n": n("Search trains"), "text": "Chennai", "enter": true])["title"] as? String == "searched Chennai")
        _ = try await page(["do": "choose", "n": n("c"), "text": "second"])
        text = try await page(["do": "click", "n": n("Window seat")])["text"] as? String ?? ""
        #expect(text.contains("\"Second\"") && text.contains("Window seat on"))
        #expect(await it.act(["do": "click", "n": try n("Book it")], checks: false)["confirm"] as? String == "Book it")
        #expect(try await page(["do": "click", "n": n("Book it"), "was": "Book it"])["title"] as? String == "sent")
        #expect(await it.act(["do": "click", "n": try n("Log in")], checks: false)["problem"] != nil)
        #expect(await it.act(["do": "fill", "n": try n("p"), "text": "x"], checks: false)["problem"] != nil)
        let more = try await page(["do": "click", "n": n("Show more")])
        #expect(more["title"] as? String == "more" && more["said"] as? String == "Three left")
        #expect(await it.act(["do": "click", "n": 999], checks: false)["problem"] != nil)
        #expect(await it.act(["do": "go", "url": "http://127.0.0.1/"], checks: false)["problem"] != nil)
    }
}
