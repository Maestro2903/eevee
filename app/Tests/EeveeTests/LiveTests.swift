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
}
