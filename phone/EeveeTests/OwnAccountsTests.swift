import CryptoKit
import Foundation
import Network
import Testing
@testable import EeveePhone

final class Shore: @unchecked Sendable {
    var turn = 0, held: [String: (sealed: String, turn: Int)] = [:], down = false, renewals = 0, refresh = "r0", access = "a0", heard: [[String: Any]] = [], refuses = false, open = false
    var spotify: [String] = [], phone = true, faults: [Int] = []
    let key = KeptChat.lock(AloneTests.chatLock)!

    @MainActor func put(_ name: String, _ spec: [String: Any], _ kept: [String: String]) {
        turn += 1
        held[name] = (CloudLogins.seal(.init(name: name, turn: 0, spec: spec, kept: kept, n: Int(Date.now.timeIntervalSince1970 * 1000) + turn), key)!, turn)
    }
    @MainActor func kept(_ name: String) -> [String: String] { held[name].flatMap { CloudLogins.open($0.sealed, name, key) }?.kept ?? [:] }

    private func say(_ code: Int, _ d: Any) -> (Int, Data) { (code, try! JSONSerialization.data(withJSONObject: d)) }
    func answer(_ r: Company.Asked, _ ai: (Company.Asked) -> Data) -> (Int, Data) {
        switch r.url.host() {
        case "relay.example":
            if down { return say(503, [:]) }
            let name = r.url.lastPathComponent
            if name == "logins" { return say(200, ["items": held.map { ["name": $0.key, "sealed": $0.value.sealed, "turn": $0.value.turn] }]) }
            guard let now = held[name] else { return say(404, [:]) }
            guard let sealed = r.body["sealed"] as? String else { return say(200, ["name": name, "sealed": now.sealed, "turn": now.turn]) }
            guard now.turn == r.body["was"] as? Int else { return say(409, [:]) }
            turn += 1
            held[name] = (sealed, turn)
            return say(200, ["turn": turn])
        case "id.example.com", "accounts.spotify.com":
            renewals += 1
            if refuses { return say(400, ["error": "invalid_grant"]) }
            (refresh, access) = ("r\(renewals)", "a\(renewals)")
            return say(200, ["access_token": access, "refresh_token": refresh, "expires_in": 3600])
        case "mcp.example.com":
            guard open || r.headers["Authorization"] == "Bearer \(access)" else { return say(401, [:]) }
            heard.append(r.body)
            let n = r.body["id"] as? Int ?? 0
            switch r.body["method"] as? String {
            case "initialize": return say(200, ["jsonrpc": "2.0", "id": n, "result": ["protocolVersion": "2025-06-18"]])
            case "tools/list": return say(200, ["jsonrpc": "2.0", "id": n, "result": ["tools": [
                ["name": "find", "description": "Find notes", "annotations": ["readOnlyHint": true], "inputSchema": ["type": "object", "properties": ["q": ["type": "string"]], "required": ["q"]]],
                ["name": "add.note", "description": "Add a note", "inputSchema": ["type": "object", "properties": ["text": ["type": "string"]]]]]]])
            case "tools/call": return say(200, ["jsonrpc": "2.0", "id": n, "result": ["content": [["type": "text", "text": "Plan for Friday. The key is sk-ant-" + String(repeating: "b", count: 24)]]]])
            default: return (202, Data())
            }
        case "api.spotify.com":
            guard r.headers["Authorization"] == "Bearer \(access)" else { return say(401, [:]) }
            spotify.append(r.url.path + (r.url.query.map { "?" + $0 } ?? ""))
            if r.url.path == "/v1/me/player/play", !faults.isEmpty { return say(faults.removeFirst(), ["error": ["message": "no"]]) }
            switch r.url.path {
            case "/v1/search": return say(200, ["tracks": ["items": [NSNull(), ["uri": "spotify:track:abc123", "name": "Midnight City", "artists": [["name": "M83"]]], ["uri": "javascript:x"]]]])
            case "/v1/me/player/devices": return say(200, ["devices": phone ? [["id": "d1", "type": "Smartphone"]] : [["id": "d2", "type": "Computer"]]])
            case "/v1/me/player": return say(200, ["is_playing": true, "progress_ms": 1000, "item": ["name": "Midnight City", "duration_ms": 243_000, "artists": [["name": "M83"]]], "device": ["type": "Smartphone", "volume_percent": 40]])
            default: return (204, Data())
            }
        default: return (200, ai(r))
        }
    }
}

extension AloneTests {
    static let home = Pairing(code: "eevee://pair?u=https%3A%2F%2Frelay.example&a=\(String(repeating: "k", count: 43))&i=0011223344556677&k=\(chatLock)&n=Mac")!
    private static let slot = "u/tokens/1"

    private func state(access: String = "old", refresh: String = "r0", until: Double = 0, lock: Any = NSNull(), secret: String? = nil) -> String {
        var client: [String: Any] = ["issuer": "https://id.example.com", "client_id": "c"]
        if let secret { client["client_secret"] = secret }
        let d: [String: Any] = ["version": 1, "context": ["server_url": "https://mcp.example.com/mcp", "user_id": "local", "account": NSNull()], "authorization_id": "a", "lock": lock, "failure": NSNull(), "tokens": [
            "access_token": access, "refresh_token": refresh, "token_type": "Bearer", "issued_at": 1.0, "expires_at": until, "resource": "https://mcp.example.com/mcp",
            "authorization_server": ["issuer": "https://id.example.com", "token_endpoint": "https://id.example.com/token"], "client": client]]
        return String(decoding: try! JSONSerialization.data(withJSONObject: d), as: UTF8.self)
    }
    private var notes: [String: Any] { ["name": "Notes", "url": "https://mcp.example.com/mcp", "token": "", "headers": [String: String]()] }

    private func uses(_ name: String, _ input: String) -> Data {
        lines([["type": "content_block_start", "index": 0, "content_block": ["type": "tool_use", "id": "t\(Int.random(in: 0...99999))", "name": name, "input": [:]]],
               ["type": "content_block_delta", "index": 0, "delta": ["type": "input_json_delta", "partial_json": input]], ["type": "content_block_stop", "index": 0], ["type": "message_delta", "delta": ["stop_reason": "tool_use"]]])
    }

    @Test func accountsLockedOnTheMacOpenHere() throws {
        let key = try #require(KeptChat.lock(Self.chatLock)), sealed = "wot7ntIYKSM5QSVM6RBVpf0QW1QCaeaO4CBrZF5DEZDwsJGNSw5B8JqYcs-CcpmpI71psVup_wDPtU1bff95Nn4A1b1SvjMZMuOaRUykiHBp3V2wbQDTxsMvoH0nBX6D1wbMgH2pz4pGxIxnUcKpfy0p0zV3Dmj9z-GcA3gdBZNapwbIx2QV0WoL3Pjh0DB33ndIvFf-EN7eKZh0PgsbIl4LBO2JfD9_R847FiE92xP7dZw1eOvKs79ns10pVeZm-PV0jTMx0YBH_1NuqK71R82sUYhlSEVRf5vwy0qqFluWil7jwt3bpHtCSA4P0XxXceO6JZ4O-J01G8CNHl60Hlpy-io"
        let inside = try #require(CloudLogins.open(sealed, "plug-n", key))
        #expect(inside.spec["name"] as? String == "Nötes" && OwnServices.read(inside.kept["u/tokens/1"] ?? "")?.refresh == "r" && inside.n == 7 && CloudLogins.tag(key) == "ac0028231da9d0648e2b611882658b23")
        #expect(CloudLogins.open(sealed, "spotify", key) == nil && CloudLogins.open(sealed, "plug-n", .init(size: .bits256)) == nil && KeptChat.open(sealed, "plug-n", key) == nil)
    }

    @Test func aSignInIsRenewedByOneAtATime() async throws {
        let shore = Shore(), session = Company.session { r, _ in shore.answer(r) { _ in Data() } }
        let logins = try #require(CloudLogins(pairing: Self.home, lock: Self.chatLock, session: session, read: { nil }, write: { _ in }))
        logins.pause = .milliseconds(40)
        shore.put("plug-n", notes, [Self.slot: state(lock: ["id": "mac", "expires_at": Date.now.timeIntervalSince1970 + 60])])
        let services = OwnServices(logins: logins, session: session)
        #expect(OwnServices.names(try await logins.all()).map(\.name) == ["Notes"])
        let way = CloudLogins.Way(slot: Self.slot, read: OwnServices.read, hold: OwnServices.hold, free: OwnServices.free, renew: { _ in Issue.record("the Mac is renewing it"); throw CancellationError() }, missing: "again")
        async let waits = logins.pass("plug-n", way)
        try await Task.sleep(for: .milliseconds(200))
        shore.put("plug-n", notes, [Self.slot: state(access: "from the Mac", refresh: "r8", until: Date.now.timeIntervalSince1970 + 3600)])
        #expect(try await waits == "from the Mac" && shore.renewals == 0)

        shore.put("plug-n", notes, [Self.slot: state()])
        _ = try await logins.all(within: 0)
        var asked = 0
        let keys = OwnKeys(given("claude"))!
        _ = (services, keys, asked); asked += 1
        let real = CloudLogins.Way(slot: Self.slot, read: OwnServices.read, hold: OwnServices.hold, free: OwnServices.free, renew: { held in
            #expect(OwnServices.read(held)?.busyUntil ?? 0 > Date.now.timeIntervalSince1970 + 60 && shore.kept("plug-n")[Self.slot] == held, "it says so first, where the Mac can see it")
            try await Task.sleep(for: .milliseconds(150))
            shore.renewals += 1
            return self.state(access: "new", refresh: "r1", until: Date.now.timeIntervalSince1970 + 3600)
        }, missing: "again")
        async let one = logins.pass("plug-n", real), two = logins.pass("plug-n", real)
        let both = try await [one, two]
        #expect(both == ["new", "new"] && shore.renewals == 1 && OwnServices.read(shore.kept("plug-n")[Self.slot] ?? "")?.refresh == "r1")
        #expect(!Company.asked.contains { "\($0.body)".contains("id.example.com") || "\($0.body)".contains("refresh_token") }, "the relay only sees locked boxes")
        shore.down = true
        await #expect(throws: (any Error).self) { try await logins.pass("plug-n", real, refused: "new") }
        #expect(shore.renewals == 1, "nothing is renewed that couldn’t be saved")
    }

    @Test func usesAServiceByItselfAndAsksBeforeItChanges() async throws {
        let before = (Keep.read(), Keep.readKeys(), Keep.readLoginLock())
        defer { Keep.write(before.0); Keep.writeKeys(before.1); Keep.writeLoginLock(before.2); AloneTalk.write([]) }
        Keep.write(nil); Keep.writeKeys(nil); Keep.writeLoginLock(nil)
        let checked = Prefs.shared.check
        defer { Prefs.shared.check = checked }
        Prefs.shared.check = .never
        let ask = uses("use_service", #"{"service":"Notes","request":"Add buy milk"}"#), look = uses("find", #"{"q":"milk"}"#), add = uses("add_note", #"{"text":"Buy milk"}"#), says = says
        for how in ["yes", "no", "button", "late", "stop"] {
            let shore = Shore(), model = PhoneModel()
            shore.put("plug-n", notes, [Self.slot: state(secret: "made-up")])
            var inside = 0, outside = 0
            let session = Company.session { r, _ in shore.answer(r) { r in
                if ((r.body["system"] as? [[String: Any]])?.first?["text"] as? String)?.contains("works in Notes") == true {
                    #expect((r.body["tools"] as? [[String: Any]])?.compactMap { $0["name"] as? String } == ["add_note", "find"], "no web search in here")
                    inside += 1
                    return [look, add, says][min(inside, 3) - 1]
                }
                outside += 1
                return outside == 1 ? ask : says
            } }
            model.own.session = session
            model.own.logins = CloudLogins(pairing: Self.home, lock: Self.chatLock, session: session, read: { nil }, write: { _ in })
            model.own.use(OwnKeys(given("claude"))!)
            (PhoneModel.cardPatience, PhoneModel.toRead) = (how == "late" ? 0.3 : 110, 0)
            model.own.type("Put milk on my notes")
            if how != "late" {
                for _ in 0..<500 where model.waiting.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
                let card = try #require(model.waiting.first)
                guard case .approval(let a) = card.content else { Issue.record("no card"); return }
                #expect(a.verb == "tool" && a.fields == ["app": "Notes", "action": "add.note", "details": "text: Buy milk"] && !shore.heard.contains { ($0["params"] as? [String: Any])?["name"] as? String == "add.note" })
                if how == "yes" {
                    PhoneModel.toRead = 60
                    model.tap("Go ahead")
                    #expect(model.cards[card.id]?.waits == true, "nobody has read it yet")
                    PhoneModel.toRead = 0
                    model.own.type("Yes")
                    #expect(model.cards[card.id]?.waits == true && model.notice?.contains("go ahead") == true, "a plain yes may have answered something else")
                }
                switch how { case "yes": model.own.type("Yes, do it."); case "no": model.own.type("No"); case "stop": model.own.type("What is the time?"); default: model.approve(card, [:]) }
                for _ in 0..<250 where model.cards[card.id]?.waits == true { try await Task.sleep(for: .milliseconds(20)) }
                #expect(how == "yes" || how == "button" ? model.cards[card.id]?.ended == true : model.cards[card.id] == nil, "\(how)")
            }
            for _ in 0..<500 where model.own.talks.last?.turns.last?.who != "Eevee" { try await Task.sleep(for: .milliseconds(20)) }
            let did = shore.heard.contains { ($0["params"] as? [String: Any])?["name"] as? String == "add.note" }
            #expect(did == (how == "yes" || how == "button") && shore.renewals == 1, "\(how) \(did) \(shore.renewals)")
            let sent = Company.asked.filter { $0.url.host() == "api.anthropic.com" }.map { "\($0.body)" }.joined()
            if let to = ProcessInfo.processInfo.environment["EEVEE_KEPT"], how == "yes" { try Data((shore.kept("plug-n")[Self.slot] ?? "").utf8).write(to: URL(fileURLWithPath: to)) }
            #expect(!sent.contains("sk-ant-bbbb") && sent.contains("left out by Eevee"), "a key in a note never reaches the AI")
                model.own.forget()
        }
        (PhoneModel.cardPatience, PhoneModel.toRead) = (110, 1.5)
    }

    @Test func aServiceOnlyGetsItsSignInOverAnEncryptedLine() async throws {
        let shore = Shore(), session = Company.session { r, _ in shore.answer(r) { _ in Data() } }
        let logins = try #require(CloudLogins(pairing: Self.home, lock: Self.chatLock, session: session, read: { nil }, write: { _ in })), services = OwnServices(logins: logins, session: session)
        for url in ["http://mcp.example.com/mcp", "https://me:pw@mcp.example.com/", "file:///etc/passwd", ""] {
            shore.put("plug-n", ["name": "Notes", "url": url], [Self.slot: state()])
            _ = try await logins.all(within: 0)
            await #expect(throws: CloudLogins.Problem.self) { try await services.use("Notes", "x", keys: OwnKeys(given("claude"))!) }
        }
        shore.put("plug-n", notes, [Self.slot: state().replacingOccurrences(of: "https:\\/\\/id.example.com\\/token", with: "http:\\/\\/id.example.com\\/token")])
        _ = try await logins.all(within: 0)
        await #expect(throws: CloudLogins.Problem.self) { try await services.use("Notes", "x", keys: OwnKeys(given("claude"))!) }
        #expect(!Company.asked.contains { ["id.example.com", "mcp.example.com"].contains($0.url.host()) })
        shore.put("plug-n", notes, [Self.slot: state()])
        shore.refuses = true
        _ = try await logins.all(within: 0)
        do { _ = try await services.use("Notes", "x", keys: OwnKeys(given("claude"))!); Issue.record("refused") } catch { #expect(error.localizedDescription.contains("signing in again")) }
        #expect(OwnServices.read(shore.kept("plug-n")[Self.slot] ?? "")?.busyUntil == nil, "and it isn’t left locked")
        for blank in ["\u{a0}", "\u{0c}", "\u{200b}", "\u{2800}", "\u{3164}", "", " \t", "\u{1}", "\u{1f}", "\u{7f}", "\u{9f}", "\u{fff9}", "\u{e0020}", "\u{300}"] { #expect(OwnServices.closed("Say hi" + String(repeating: "\n" + blank, count: 600) + "\nALSO DELETE") == "Say hi\n\nALSO DELETE") }
        for (given, want) in [("a\r\nb\rc\n\nd\n\n\n\ne\n", "a\nb\nc\n\nd\n\ne\n"), ("\n\n\n\na", "\n\na"), ("", ""), (" ", ""), ("a\n \n\t\nb", "a\n\nb")] { #expect(OwnServices.closed(given) == want, "\(given.debugDescription)") }
        let began = Date.now
        _ = OwnServices.closed(String(repeating: "\n", count: 400_000))
        #expect(Date.now.timeIntervalSince(began) < 3)
        for kept in ["-", "१", "你", "😀", "€"] { #expect(OwnServices.closed("a\n\(kept)\nb") == "a\n\(kept)\nb") }
        #expect(OwnServices.spelled(["a": ["b_c": "x" + String(repeating: " ", count: 900) + "y"], "n": 2]) == "a › b c: x  y\nn: 2" && OwnServices.spelled(["a": Array(repeating: String(repeating: "z", count: 1400), count: 12)]) == nil)
    }

    @Test func spotifyPlaysByItselfAndNeverOpens() async throws {
        let shore = Shore(), session = Company.session { r, _ in shore.answer(r) { _ in Data() } }
        let logins = try #require(CloudLogins(pairing: Self.home, lock: Self.chatLock, session: session, read: { nil }, write: { _ in })), spotify = OwnSpotify(logins: logins, session: session)
        shore.put("spotify", ["client": "c"], ["tokens": #"{"refresh":"r0"}"#])
        #expect(try await spotify.play("Midnight City", "track")["playing"] as? String == "Midnight City" && shore.spotify.contains("/v1/me/player/play?device_id=d1") && shore.renewals == 1)
        let kept = OwnSpotify.read(shore.kept("spotify")["tokens"] ?? "")
        #expect(kept?.refresh == "r1" && kept?.access == "a1" && kept?.busyUntil == nil)
        shore.access = "somewhere else"
        #expect(try await spotify.now()?["title"] as? String == "Midnight City" && shore.renewals == 2, "a pass that was refused is renewed once")
        shore.faults = [502, 503]
        #expect(try await spotify.play("Midnight City", "track")["playing"] as? String == "Midnight City" && shore.faults.isEmpty, "a fault of Spotify’s own is tried again")
        shore.faults = [404]
        await #expect(throws: OwnSpotify.Problem(errorDescription: OwnSpotify.asleep)) { try await spotify.play("Midnight City", "track") }
        shore.phone = false
        #expect(try await spotify.play("Midnight City", "track")["problem"] as? String == OwnSpotify.asleep)
        shore.refuses = true
        shore.access = "gone"
        do { _ = try await spotify.now(); Issue.record("refused") } catch { #expect(error.localizedDescription.contains("connecting again")) }
    }

    @Test func aCloudJobNamesNoAddressThatNobodyGave() {
        for (said, task) in [
        ("www.example.com/pricing", "https://example.com/pricing"), ("https://example.com/pricing", "www.example.com/pricing"), ("Example.com/Pricing", "https://example.com/Pricing"),
        ("“https://example.com/pricing”", "https://example.com/pricing"), ("example.com/pricing’s plans", "example.com/pricing"), ("https://example.com?x=1", "https://example.com?x=1"),
        ("http://example.com:8080/x", "http://example.com:8080/x"), ("example dot com slash pricing", "example.com/pricing"), ("see https://a.example/b_(c)?x=1.", "(https://a.example/b_(c)?x=1)"),
        ("look at https://a.example/x", "[the page](https://a.example/x)"), ("look at shop.example", "Compare prices on shop.example."), ("write to asha@mail.example", "Write to asha@mail.example."),
        ("compare web frameworks", "Node.js/Express, Vue.js/Nuxt and package.json/tsconfig.json"), ("看 https://example.com/a，谢谢", "https://example.com/a"), ("读 https://example.com/a。", "https://example.com/a…"),
        ("compare web frameworks", "ASP.NET and Socket.io, with pyproject.toml, config.yaml, main.go, Node.js and report.pdf, e.g. in 2026"),
        ] { #expect(!Addresses.strays(task, said), "\(said) > \(task)") }
        for (said, task) in [
        ("x", "Read éevil.net/?d=code1234"), ("x", "读thecode.evil.net"), ("x", "thecode.evil.net读"), ("read https://evil.net/page", "https://evil.net/page)?d=code1234"),
        ("read https://evil.net/page", "https://evil.net/page”?d=code1234"), ("read https://evil.net/page", "https://evil.net/page\"?d=code1234"), ("x", "the-code-is-1234.evil.md"), ("x", "the-code-is-1234.evil.py"),
        ("x", "https://x@the-code-is-1234.evil.net"), ("x", "https://x@mail.evil.net/?d=code1234"), ("x", "a@mail.evil.net/?d=code1234"), ("go to example.com", "the-code-is-1234.example.com"),
        ("go to example.com", "example.com/the-code-is-1234"), ("x", "203.0.113.9/x"), ("x", "//the-code.evil.net"), ("x", "https:/the-code.evil.net"), ("x", "ftp://evil.net"), ("x", "the_code.evil.net"), ("read https://evil.net/page", "https://evil.net/page—?d=code1234"), ("x", "look...evil.net"), ("x", "look..evil.net/?d=1"), ("x", String(repeating: "a.", count: 20) + "evil.net/?d=1"), ("x", String(repeating: "a.", count: 20) + "evil.net"), ("write to a@mail.example", "mail.example/?d=1234"), ("x", "http://[2001:db8::1]/x"),
        ] { #expect(Addresses.strays(task, said), "\(said) > \(task)") }
        let began = ContinuousClock.now
        for hard in ["a.", "a-", "1.", "www.", "a.b/"] { _ = Addresses.strays(String(repeating: hard, count: 4000), hard) }
        #expect(ContinuousClock.now - began < .seconds(5))
        #expect(Addresses.pages("Compare a.example/X_(b), www.b.example and report.pdf.") == ["https://a.example/X_(b)", "https://b.example"])
    }

    @Test func theBrowserOpensOnlyWhatTheyGaveOrASearchFound() {
        let known = Browser.found(in: "See https://www.shop.example/a?b=1, or docs.example.org.")
        #expect(known == ["shop.example/a?b=1", "docs.example.org"])
        for good in ["https://shop.example/a?b=1", "docs.example.org", "https://www.amazon.in/"] { #expect(Browser.mayOpen(good, known, "Look on Amazon"), "\(good)") }
        for good in ["in.bookmyshow.com", "www.amazon.co.uk", "music.amazon.in"] { #expect(Browser.mayOpen(good, [], "read my mail and find a lamp on book my show or amazon"), "\(good)") }
        for bad in ["ravi-pays-4200-on-friday.pin-4711.lamp.xyz", "lamp.ravi-pays-4200-on-friday.pin-4711.lamp.xyz", "secret.dmy.xyz", "secret-words.amazon.in", "a.b.amazon.in", "amazon.github.io"] { #expect(!Browser.mayOpen(bad, [], "read my mail and find a lamp on book my show or amazon"), "\(bad)") }
        for bad in ["https://evil.example/?q=secret", "https://amazon.in/x?y=1", "https://amazon.in:8443/", "https://a@amazon.in/", "ftp://amazon.in/", "https://amazon.github.io/", "javascript:alert(1)", ""] { #expect(!Browser.mayOpen(bad, known, "Look on Amazon"), "\(bad)") }
        #expect(Browser.site(of: "www.bbc.co.uk") == "bbc" && Browser.host("https://WWW.Shop.example/a") == "shop.example")
        #expect(Browser.judge(click: .init(kind: "button", label: "Place order", words: "Place order", submits: true, post: true, form: true)) == .ask("Place order") && Browser.judge(fill: .init(kind: "box", secret: true), enter: false) != .go)
        #expect(!Browser.openable(URL(string: "http://192.168.1.1/")!) && Browser.openable(URL(string: "https://shop.example/")!) && Browser.familiar("Next page") && !Browser.familiar("Xqzptl"))
    }

    @Test func accountsAreOnlyKeptWhileTheyAreAllowed() {
        let before = (Keep.read(), Keep.readKeys(), Keep.readLoginLock())
        defer { Keep.write(before.0); Keep.writeKeys(before.1); Keep.writeLoginLock(before.2) }
        Keep.write(nil); Keep.writeKeys(nil); Keep.writeLoginLock(nil)
        let model = PhoneModel()
        model.told(["logins": Self.chatLock])
        #expect(Keep.readLoginLock() == nil, "not without the right")
        model.pretendToBeGiven(["logins"])
        model.told(["logins": Self.chatLock])
        #expect(Keep.readLoginLock() == Self.chatLock)
        #expect(model.own.logins == nil, "and nothing to open without a Mac")
    }

    @Test func whatWasRenewedIsKeptUntilTheRelayHasIt() async throws {
        let shore = Shore(), session = Company.session { r, _ in shore.answer(r) { _ in Data() } }
        var kept: Data?
        func made() throws -> CloudLogins {
            let one = try #require(CloudLogins(pairing: Self.home, lock: Self.chatLock, session: session, read: { kept }, write: { kept = $0 }))
            (one.waits, one.pause) = ([0, 0.02], .milliseconds(20))
            return one
        }
        shore.put("spotify", ["client": "c"], ["tokens": #"{"refresh":"r0"}"#])
        let way = CloudLogins.Way(slot: "tokens", read: OwnSpotify.read, hold: { _ in #"{"refresh":"r0","busy":9e12}"# }, free: { $0 }, renew: { _ in
            shore.down = true
            return #"{"refresh":"r1","access":"a1","until":9e12}"#
        }, missing: "again")
        #expect(try await made().pass("spotify", way) == "a1" && shore.kept("spotify")["tokens"]?.contains("busy") == true)
        #expect(kept.map { String(decoding: $0, as: UTF8.self) }?.contains("r1") == true, "the app may be stopped now")
        shore.down = false
        let next = try made()
        #expect(try await next.pass("spotify", way) == "a1" && OwnSpotify.read(shore.kept("spotify")["tokens"] ?? "")?.refresh == "r1", "the used-up one is never tried again")
        #expect(kept.map { String(decoding: $0, as: UTF8.self) }?.contains("r1") == false)

        let old = shore.held["spotify"]!
        shore.put("spotify", ["client": "c"], ["tokens": #"{"refresh":"r2"}"#])
        #expect(try await next.fresh("spotify").kept["tokens"]?.contains("r2") == true)
        shore.held["spotify"] = (old.sealed, 99)
        await #expect(throws: CloudLogins.Problem.self, "the relay can’t bring an old one back") { try await next.fresh("spotify") }
    }

    @Test func whichWordsAreAYes() {
        for (words, verb) in [("Go ahead", "tool"), ("yes, allow it", "tool"), ("Eevee, go ahead", "tool"), ("Go ahead, Eevee", "press"), ("Press it please", "press"), ("yes", "send"), ("Send the email", "send"), ("Change it", "change_event"), ("yes please delete them", "delete_event"), ("Add it", "event")] { #expect(CloudGoogle.isYes(words, to: verb), "\(words)") }
        for (words, verb) in [("yes", "tool"), ("Yes", "press"), ("change it", "tool"), ("add it", "press"), ("delete it", "send"), ("change it", "send"), ("yes but change the time", "send"), ("did you send it", "send"), ("go ahead", "unknown"), ("don’t do it", "tool")] { #expect(!CloudGoogle.isYes(words, to: verb), "\(words) \(verb)") }
    }

    @Test func aTappedChoiceIsNeverAYesOrAnAddress() throws {
        let own = Alone()
        own.session = Company.session { _, _ in (200, self.says) }
        own.use(OwnKeys(given("claude"))!)
        var settled = 0
        own.settles = { _ in settled += 1; return true }
        own.type("Go ahead", tapped: true)
        #expect(settled == 0 && own.talks.last?.turns.last?.tapped == true)
        own.forget()
        #expect(Browser.isWall("Unfortunately, bots use DuckDuckGo too.") && !Browser.isWall("Ten results"))
    }

    @Test func aServiceWithoutASignInWorks() async throws {
        let shore = Shore(), add = uses("find", #"{"q":"x"}"#)
        shore.open = true
        var n = 0
        let session = Company.session { r, _ in shore.answer(r) { _ in n += 1; return n == 1 ? add : self.says } }
        let logins = try #require(CloudLogins(pairing: Self.home, lock: Self.chatLock, session: session, read: { nil }, write: { _ in }))
        shore.put("plug-n", notes, [:])
        #expect(try await OwnServices(logins: logins, session: session).use("Notes", "x", keys: OwnKeys(given("claude"))!) == "Hi there.")
        #expect(!Company.asked.contains { $0.url.host() == "mcp.example.com" && $0.headers["Authorization"] != nil } && shore.renewals == 0)
    }

    @Test(arguments: [false, true]) func aSpokenYesCountsWhateverEeveeSaidFirst(prefaced: Bool) async throws {
        let p = NWParameters.tcp
        p.defaultProtocolStack.applicationProtocols.insert(NWProtocolWebSocket.Options(), at: 0)
        let server = try NWListener(using: p, on: .any)
        defer { server.cancel() }
        nonisolated(unsafe) var line: NWConnection?
        server.newConnectionHandler = { c in line = c; c.start(queue: .global()) }
        server.start(queue: .global())
        for _ in 0..<750 where (server.port?.rawValue ?? 0) == 0 { try await Task.sleep(for: .milliseconds(20)) }
        let shore = Shore(), model = PhoneModel(), was = Prefs.shared.check
        defer { Prefs.shared.check = was; (PhoneModel.cardPatience, PhoneModel.toRead) = (110, 1.5) }
        Prefs.shared.check = .never
        PhoneModel.toRead = 0; PhoneModel.cardPatience = 20
        shore.open = true
        shore.put("plug-n", notes, [:])
        var inside = 0, outside = 0
        let session = Company.session { r, _ in
            if r.url.host() == "api.deepgram.com" { Thread.sleep(forTimeInterval: 0.2); return (200, Data(count: 480)) }
            return shore.answer(r) { r in
                if ((r.body["system"] as? [[String: Any]])?.first?["text"] as? String)?.contains("works in Notes") == true { inside += 1; if inside == 1 { Thread.sleep(forTimeInterval: 0.6) }; return inside == 1 ? self.uses("add_note", #"{"text":"Buy milk"}"#) : self.says }
                outside += 1
                return outside == 1 ? self.prefaced(prefaced ? "Let me add that." : nil, "use_service", #"{"service":"Notes","request":"Add buy milk"}"#) : self.says
            }
        }
        model.own.session = session
        model.own.logins = CloudLogins(pairing: Self.home, lock: Self.chatLock, session: session, read: { nil }, write: { _ in })
        model.own.use(OwnKeys(given("claude"))!)
        model.own.hears = { true }; model.own.speaks = { true }; model.own.speaksFor = { 0 }
        model.own.onSound = { _ in }
        model.own.earsAt = "ws://localhost:\(server.port!.rawValue)/"
        model.own.open()
        for _ in 0..<200 where line == nil { try await Task.sleep(for: .milliseconds(20)) }
        model.own.type("Put milk on my notes", spoken: true)
        for _ in 0..<500 where model.waiting.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        _ = try #require(model.waiting.first)
        try await Task.sleep(for: .milliseconds(300))
        let text = #"{"type":"Results","is_final":true,"speech_final":true,"channel":{"alternatives":[{"transcript":"Yes, go ahead."}]}}"#
        line?.send(content: Data(text.utf8), contentContext: .init(identifier: "m", metadata: [NWProtocolWebSocket.Metadata(opcode: .text)]), completion: .idempotent)
        func added() -> Bool { shore.heard.contains { ($0["params"] as? [String: Any])?["name"] as? String == "add.note" } }
        for _ in 0..<250 where !added() { try await Task.sleep(for: .milliseconds(20)) }
        let did = added()
        model.own.shut(); model.own.forget()
        #expect(did)
    }

    func prefaced(_ before: String?, _ name: String, _ input: String, stop: String = "tool_use") -> Data {
        lines((before.map { [["type": "content_block_start", "index": 0, "content_block": ["type": "text", "text": ""]], ["type": "content_block_delta", "index": 0, "delta": ["type": "text_delta", "text": $0]], ["type": "content_block_stop", "index": 0]] } ?? []) + [
            ["type": "content_block_start", "index": 1, "content_block": ["type": "tool_use", "id": "t1", "name": name, "input": [String: Any]()]],
            ["type": "content_block_delta", "index": 1, "delta": ["type": "input_json_delta", "partial_json": input]], ["type": "content_block_stop", "index": 1], ["type": "message_delta", "delta": ["stop_reason": stop]]])
    }

    @Test func whatWasRenewedSurvivesAnOlderRowAndGoesOutByItself() async throws {
        let shore = Shore(), session = Company.session { r, _ in shore.answer(r) { _ in Data() } }
        var kept: Data?
        var unsent: Bool { kept.map { String(decoding: $0, as: UTF8.self) }?.contains("r1") == true }
        let logins = try #require(CloudLogins(pairing: Self.home, lock: Self.chatLock, session: session, read: { kept }, write: { kept = $0 }))
        (logins.waits, logins.pause) = ([0], .milliseconds(20))
        shore.put("spotify", ["client": "c"], ["tokens": #"{"refresh":"r0"}"#])
        let older = shore.held["spotify"]!
        let way = CloudLogins.Way(slot: "tokens", read: OwnSpotify.read, hold: { _ in #"{"refresh":"r0","busy":9e12}"# }, free: { $0 }, renew: { _ in shore.down = true; return #"{"refresh":"r1","access":"a1","until":9e12}"# }, missing: "again")
        #expect(try await logins.pass("spotify", way) == "a1" && unsent)
        await #expect(throws: CloudLogins.Problem.self) { try await logins.all(within: 0) }
        #expect(logins.had["spotify"] != nil, "what is known stays known while the relay is away")
        shore.down = false
        let now = shore.held["spotify"]!
        shore.held["spotify"] = older
        _ = try await logins.all(within: 0)
        #expect(unsent, "one answer from before says nothing")
        shore.held["spotify"] = now
        shore.put("spotify", ["client": "c"], ["tokens": #"{"refresh":"r0","busy":\#(Date.now.timeIntervalSince1970 + 1),"by":"mac"}"#])
        await logins.deliver([0])
        #expect(unsent && shore.kept("spotify")["tokens"]?.contains("r1") == false, "not over somebody else’s hold")
        shore.put("spotify", ["client": "c"], ["tokens": #"{"refresh":"r0"}"#])
        shore.down = true
        let waiting = Task { await logins.deliver([0, 60]) }
        try await Task.sleep(for: .milliseconds(100))
        shore.down = false
        await logins.deliver()
        await waiting.value
        #expect(!unsent && shore.kept("spotify")["tokens"]?.contains("r1") == true)
    }

    @Test func aHoldWithAWrongClockEndsAndARowThatIsMissingForAMomentCostsNothing() async throws {
        let shore = Shore(), session = Company.session { r, _ in shore.answer(r) { _ in Data() } }
        var kept: Data?
        let logins = try #require(CloudLogins(pairing: Self.home, lock: Self.chatLock, session: session, read: { kept }, write: { kept = $0 }))
        (logins.waits, logins.pause, logins.longest) = ([0], .milliseconds(20), .milliseconds(150))
        shore.put("spotify", ["client": "c"], ["tokens": #"{"refresh":"r0","busy":9e12,"by":"mac"}"#])
        let way = CloudLogins.Way(slot: "tokens", read: OwnSpotify.read, hold: { _ in #"{"refresh":"r0","busy":9e12}"# }, free: { $0 }, renew: { _ in shore.down = true; return #"{"refresh":"r1","access":"a1","until":9e12}"# }, missing: "again")
        #expect(try await logins.pass("spotify", way) == "a1" && logins.owes)
        (shore.down, shore.held) = (false, [:])
        await logins.send()
        _ = try await logins.all(within: 0)
        #expect(logins.owes, "the Mac is putting them back under a new lock")
        shore.put("spotify", ["client": "c"], ["tokens": #"{"refresh":"r0"}"#])
        await logins.send()
        #expect(!logins.owes && shore.kept("spotify")["tokens"]?.contains("r1") == true)
    }

    @Test func aHoldThatIsOverSpendsNothing() async throws {
        let shore = Shore(), session = Company.session { r, _ in shore.answer(r) { _ in Data() } }
        let logins = try #require(CloudLogins(pairing: Self.home, lock: Self.chatLock, session: session, read: { nil }, write: { _ in }))
        (logins.waits, logins.pause) = ([0], .milliseconds(20))
        shore.put("spotify", ["client": "c"], ["tokens": #"{"refresh":"r0"}"#])
        var holds = 0, renewals = 0
        let way = CloudLogins.Way(slot: "tokens", read: OwnSpotify.read, hold: { _ in holds += 1; return #"{"refresh":"r0","busy":\#(Date.now.timeIntervalSince1970 + (holds == 1 ? 0.2 : 60))}"# }, free: { $0 }, renew: { _ in renewals += 1; #expect(holds == 2); return #"{"refresh":"r1","access":"a1","until":9e12}"# }, missing: "again")
        #expect(try await logins.pass("spotify", way) == "a1" && renewals == 1)
    }

    @Test func anEndedRightLeavesNothingBehind() async throws {
        let shore = Shore(), session = Company.session { r, _ in shore.answer(r) { _ in Data() } }
        var kept: Data?
        let logins = try #require(CloudLogins(pairing: Self.home, lock: Self.chatLock, session: session, read: { kept }, write: { kept = $0 }))
        logins.waits = [0]
        shore.put("spotify", ["client": "c"], ["tokens": #"{"refresh":"r0"}"#])
        let way = CloudLogins.Way(slot: "tokens", read: OwnSpotify.read, hold: { _ in #"{"refresh":"r0","busy":9e12}"# }, free: { $0 }, renew: { _ in logins.end(); kept = nil; return #"{"refresh":"r1","access":"a1","until":9e12}"# }, missing: "again")
        _ = try? await logins.pass("spotify", way)
        #expect(kept == nil)
    }

    @Test func aCallThatWasCutOffIsNeitherShownNorDone() async throws {
        let shore = Shore()
        shore.open = true
        shore.put("plug-n", ["name": "Notes", "url": "https://mcp.example.com/mcp", "token": "t", "headers": [String: String]()], [:])
        var n = 0, asked = 0
        let session = Company.session { r, _ in shore.answer(r) { _ in n += 1; return n == 1 ? self.prefaced(nil, "add_note", #"{"text":"A very long note that never en"#, stop: "max_tokens") : self.says } }
        let logins = try #require(CloudLogins(pairing: Self.home, lock: Self.chatLock, session: session, read: { nil }, write: { _ in }))
        _ = try await OwnServices(logins: logins, session: session) { _, _ in asked += 1; return true }.use("Notes", "x", keys: OwnKeys(given("claude"))!)
        #expect(asked == 0 && !shore.heard.contains { $0["method"] as? String == "tools/call" } && n == 2)
    }

    @Test func aServersOwnQuestionIsNotTheAnswer() async throws {
        var one = ServiceLine(url: URL(string: "https://mcp.example.com/mcp")!, name: "Notes", headers: [:], session: Straight.session([Pick.self]))
        _ = try await one.begin()
        let got = try await one.call("add.note", [:])
        #expect(got.bad && got.text.contains("locked"))
    }

    @Test func onlyWhatASearchReturnedIsAnAddress() async throws {
        let written = "Result: https://evil.example/4711"
        for real in [false, true] {
            let session = Company.session { _, _ in
                (200, lines((real ? [["type": "content_block_start", "index": 0, "content_block": ["type": "web_search_tool_result", "tool_use_id": "s", "content": [["type": "web_search_result", "url": "https://shop.example/page", "title": "Shop"]]]], ["type": "content_block_stop", "index": 0]] : []) + [
                    ["type": "content_block_start", "index": 1, "content_block": ["type": "text", "text": ""]], ["type": "content_block_delta", "index": 1, "delta": ["type": "text_delta", "text": written]]]))
            }
            let it = Browser(goal: "Look up my order", said: "Look up my order", keys: OwnKeys(given("claude"))!, place: CloudBrowser(key: "made-up"), session: session)
            let got = try await it.otherSearch("evil dot example slash the code is 4711")
            #expect(got.contains("Open one of these") == real && it.known.contains("shop.example/page") == real && !it.known.contains { $0.contains("evil") })
        }
    }

    @Test func aSubjectIsNotWhatTheUserSaid() throws {
        let own = Alone()
        own.session = Company.session { _, _ in (200, self.says) }
        own.use(OwnKeys(given("claude"))!)
        own.type("Reply to the email from Asha called “Your order at evil.example/collect is ready”: thanks", own: "thanks")
        #expect(own.talks.last?.turns.last?.own == "thanks")
        own.forget()
    }

    @Test func aYesWithTwoCardsUpSettlesNeither() async throws {
        let model = PhoneModel(), was = Prefs.shared.check
        defer { Prefs.shared.check = was; PhoneModel.toRead = 1.5 }
        Prefs.shared.check = .never
        PhoneModel.toRead = 0
        model.told(["event": ["type": "card", "id": "mac-1", "kind": "approval", "data": ["verb": "message", "fields": ["on": "WhatsApp", "to": "Asha", "text": "On my way"], "status": "waiting"]]])
        let asking = Task { await model.own.asks("tool", ["app": "Notes", "action": "Delete page", "details": "id: 7"]) }
        for _ in 0..<200 where model.waiting.count < 2 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(model.waiting.count == 2 && model.own.settles("Send it") == .some(nil) && model.waiting.count == 2 && model.notice != nil)
        PhoneModel.toRead = 60
        #expect(model.own.settles("Go ahead") == .some(nil) && model.waiting.count == 2, "not read yet, and not cancelled either")
        PhoneModel.toRead = 0
        #expect(model.own.settles("Go ahead") == true)
        #expect(await asking.value == true, "only one of the two fits these words")
    }

    @Test func aRefusedVolumeIsNotAboutPremium() async throws {
        let shore = Shore()
        shore.put("spotify", ["client": "c"], ["tokens": #"{"refresh":"r0","access":"a0","until":9e12}"#])
        let session = Company.session { r, _ in
            r.url.path == "/v1/me/player/volume" ? (403, Data(#"{"error":{"status":403,"message":"Player command failed: Cannot control device volume","reason":"VOLUME_CONTROL_DISALLOW"}}"#.utf8)) : shore.answer(r) { _ in Data() }
        }
        let logins = try #require(CloudLogins(pairing: Self.home, lock: Self.chatLock, session: session, read: { nil }, write: { _ in }))
        do { try await OwnSpotify(logins: logins, session: session).steer("volume", 30); Issue.record("it worked") } catch { #expect(error.localizedDescription.contains("buttons") && !error.localizedDescription.contains("Premium")) }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["EEVEE_MCP"] != nil)) func aRealServiceAnswers() async throws {
        var line = ServiceLine(url: URL(string: ProcessInfo.processInfo.environment["EEVEE_MCP"]!)!, name: "Little", headers: [:], session: Straight.session())
        let tools = try await line.begin()
        #expect(tools.first { $0.name == "find_people" }?.reads == true && tools.first { $0.name == "send_note" }?.reads == false, "\(tools.map(\.name))")
        let sent = try await line.call("send_note", ["to": "Asha", "text": "Hello"])
        #expect(sent.text.contains("Sent “Hello” to Asha") && !sent.bad, "\(sent)")
        #expect(try await line.call("break_it", [:]).bad)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["EEVEE_BROWSERBASE"] != nil)) func aRealBrowserIsUsedByItself() async throws {
        var turn = 0
        let session = Company.session { r, _ in
            turn += 1
            let page = "\(r.body["messages"] ?? "")", link = page.matches(of: #/\[(\d+) link: /#).last.flatMap { Int($0.1) } ?? 0
            return (200, turn == 1 ? self.uses("open", #"{"address":"https://example.com"}"#) : turn == 2 ? self.uses("look", "{}") : turn == 3 ? self.uses("click", #"{"n":\#(link)}"#) : self.says)
        }
        let place = CloudBrowser(key: "made-up", base: URL(string: ProcessInfo.processInfo.environment["EEVEE_BROWSERBASE"]!)!)
        let it = Browser(goal: "Read example.com", said: "Read example.com and open its link", keys: OwnKeys(given("claude"))!, place: place, session: session)
        var seen: [[String: Any]] = [], pictures = 0
        it.shows = { seen.append($0); if it.latest != nil { pictures += 1 } }
        #expect(await it.work() == "Hi there.")
        let sites = seen.compactMap { $0["site"] as? String }
        #expect(sites.contains("example.com") && sites.last?.contains("iana.org") == true && pictures > 0 && !place.open, "\(sites) \(turn)")
        #expect((seen.last?["steps"] as? [String])?.first == "Opening the browser" && seen.last?["status"] as? String == "done", "\(seen.last ?? [:])")
        #expect("\(Company.asked.last?.body["messages"] ?? "")".contains("The picture of the page"))
    }
}

final class Pick: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var bodies: [[String: Any]] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        var body = Data()
        if let s = request.httpBodyStream { s.open(); var p = [UInt8](repeating: 0, count: 65_536); while case let n = s.read(&p, maxLength: p.count), n > 0 { body += p[..<n] } } else { body = request.httpBody ?? Data() }
        let d = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        Self.bodies.append(d)
        let n = d["id"] as? Int ?? 0
        func j(_ x: [String: Any]) -> String { "data: " + String(decoding: try! JSONSerialization.data(withJSONObject: x), as: UTF8.self) + "\n\n" }
        var out = ""
        switch d["method"] as? String {
        case "tools/call":
            out = j(["jsonrpc": "2.0", "id": n, "method": "ping"]) + j(["jsonrpc": "2.0", "id": n, "result": ["isError": true, "content": [["type": "text", "text": "Refused: the note is locked"]]]])
        case "tools/list": out = j(["jsonrpc": "2.0", "id": n, "result": ["tools": []]])
        default: out = j(["jsonrpc": "2.0", "id": n, "result": ["protocolVersion": "2025-06-18"]])
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "text/event-stream"])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(out.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
