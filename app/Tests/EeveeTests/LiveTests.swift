import Foundation
import Testing
@testable import Eevee

@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["EEVEE_LIVE"] != nil)) @MainActor struct LiveTests {
    @Test func readsSitesOnTheWeb() async {
        let it = Browser()
        for at in (ProcessInfo.processInfo.environment["EEVEE_LIVE"] ?? "").split(separator: " ").map(String.init) {
            let start = Date.now, r = await it.act(["do": "go", "url": at])
            let p = r["page"] as? [String: Any], text = p?["text"] as? String ?? ""
            print("LIVE \(at) \(String(format: "%.1f", Date.now.timeIntervalSince(start)))s problem=\(r["problem"] ?? "-") url=\(p?["url"] ?? "") length=\(text.count) next=\(p?["next"] ?? "") links=\((p?["links"] as? [String])?.count ?? 0)\n   \(text.prefix(500).replacingOccurrences(of: "\n", with: " / "))")
        }
    }

    @Test func noPagePullsItBack() async {
        for scheme in ["http", "https"] {
            let it = Browser()
            it.lay("<p>ready</p><script>setInterval(() => location = '\(scheme)://example.org/?' + Math.random(), 20)</script>")
            try? await Task.sleep(for: .seconds(1))
            #expect(((await it.act(["do": "go", "url": "https://example.net/"]))["page"] as? [String: Any])?["url"] as? String == "https://example.net/")
        }
    }

    @Test func backSkipsTheEmptyPage() async {
        let it = Browser()
        _ = await it.act(["do": "go", "url": "https://example.com/"])
        _ = await it.act(["do": "go", "url": "https://httpbin.org/redirect-to?url=http%3A%2F%2Fexample.org%2F"])
        #expect(((await it.act(["do": "back"]))["page"] as? [String: Any])?["url"] as? String == "https://example.com/")
    }
}
