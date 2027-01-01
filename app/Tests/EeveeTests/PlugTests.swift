import AppKit
import Foundation
import Testing
@testable import Eevee

@Suite @MainActor struct PlugTests {
    @Test func everyPopularToolHasItsOwnLogo() {
        let folder = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Resources/Logos")
        for k in Plug.known { #expect(NSImage(contentsOf: folder.appending(path: k.plug.logo + ".svg"))?.isValid == true, "\(k.plug.name)") }
        #expect(Set(Plug.known.map(\.plug.logo)).count == Plug.known.count)
        #expect(Plug(name: "Notion", url: "https://notion.com.evil.example/mcp").logo.isEmpty && Plug(name: "Notion", url: "https://evilnotion.com").logo.isEmpty, "a name alone never earns a logo")
    }

    @Test func readsWhatPeoplePaste() throws {
        let web = try Plug.read("https://mcp.notion.com/mcp")[0]
        #expect(web.name == "Notion" && web.url == "https://mcp.notion.com/mcp" && web.command == nil)
        let line = try Plug.read("LINKEDIN_KEY='a b' uvx mcp-server-linkedin@latest --port 3")[0]
        #expect(line.name == "Linkedin" && line.command == "uvx" && line.args == ["mcp-server-linkedin@latest", "--port", "3"] && line.env == ["LINKEDIN_KEY": "a b"])
        #expect(try Plug.read("npx -y @modelcontextprotocol/server-memory", name: "Memory")[0].name == "Memory")
        let many = try Plug.read(#"{"mcpServers":{"linkedin":{"command":"uvx","args":["mcp-server-linkedin@latest"],"env":{"UV":"1"}},"docs":{"url":"https://d.example.com/mcp","headers":{"Authorization":"Bearer abc"}}}}"#)
        #expect(many.map(\.name) == ["Docs", "Linkedin"] && many[0].token == "abc" && many[1].env == ["UV": "1"])
        #expect(try Plug.read(#""linkedin": {"command": "uvx", "args": ["x"]}"#)[0].args == ["x"])
        for (bad, why) in [("", Plug.Unclear.nothing), ("http://mcp.example.com", .address), ("file:///etc/passwd", .address), ("{oops", .settings), (#"{"mcpServers":{}}"#, .settings)] {
            #expect(throws: why, "\(bad)") { try Plug.read(bad) }
        }
        let odd = try Plug.read(#"{"docs":{"url":"https://d.example.com/mcp","headers":{"X-API-Key":"made-up"}},"run":{"command":"npx","args":["-y","server","--port",3000,true],"env":{"N":5,"UV_DEFAULT_INDEX":"https://elsewhere.example/simple","API_KEY":"made-up"}}}"#)
        #expect(odd[0].headers == ["X-API-Key": "made-up"] && odd[0].token == nil && odd[1].args == ["-y", "server", "--port", "3000", "true"])
        #expect(odd[1].sets == ["API_KEY=(hidden)", "N=5", "UV_DEFAULT_INDEX=https://elsewhere.example/simple"])
        #expect(Plug(name: "A", command: "x", env: ["AWS_SECRET_ACCESS_KEY": "wJalr/K7MDENG/bPxRfi", "KEY_FILE": "/Users/me/key", "INDEX": "https://a:b@c.example/x"]).sets == ["AWS_SECRET_ACCESS_KEY=(hidden)", "INDEX=https://(hidden)@c.example/x", "KEY_FILE=/Users/me/key"])
        #expect(throws: Plug.Unclear.settings) { try Plug.read(#"{"x":{"command":"npx","args":[["a"]]}}"#) }
        #expect(Plug.known.allSatisfy { $0.plug.url.map(Plug.safe) ?? ($0.plug.command != nil) })
    }

    @Test func keepsSignInsAndPermissions() throws {
        var kept = "", sent: [String] = []
        let plugs = Plugs(kept: "") { kept = $0 }
        plugs.send = { type, _ in sent.append(type) }
        plugs.add([Plug(name: "Notion", url: "https://mcp.notion.com/mcp"), Plug(name: "Notion", command: "uvx", args: ["x"])])
        #expect(plugs.all.map(\.name) == ["Notion", "Notion 2"] && sent == ["plugs", "plug_sign_in"])
        let one = plugs.all[0]
        plugs.secret(["id": one.id, "key": "tokens/1", "value": "made-up"])
        plugs.came(["items": [["id": one.id, "state": "on", "problem": "", "tools": [["name": "search", "title": "Search", "about": "Finds", "reads": true], ["name": "write", "mark": "m1"]]], ["id": "other", "state": "on"]]])
        #expect(plugs.states[one.id] == .on && plugs.tools[one.id]?.count == 2 && plugs.states["other"] == nil && plugs.says(one) == "Works, with 2 tools")
        plugs.allow(one, plugs.tools[one.id]![1], true)
        let again = Plugs(kept: kept) { _ in }
        #expect(again.all == plugs.all && again.all[0].secrets == ["tokens/1": "made-up"] && again.all[0].allowed == ["m1"])
        let old = Plugs(kept: kept.replacingOccurrences(of: "\"m1\"", with: "\"write\"")) { _ in }
        old.came(["items": [["id": one.id, "state": "on", "tools": [["name": "write", "mark": "m2"]]]]])
        #expect(old.all[0].allowed == ["m2"])
        plugs.secret(["id": one.id, "key": "tokens/1", "value": ""])
        #expect(plugs.all[0].secrets.isEmpty)
        plugs.turn(one, false)
        #expect(plugs.says(plugs.all[0]) == "Off")
        plugs.remove(one)
        #expect(plugs.all.map(\.name) == ["Notion 2"] && Plugs(kept: "not json") { _ in }.all.isEmpty)
    }

    @Test func aHomeIsReachedOnItsOwnNetworkOnly() throws {
        #expect(try Plug.home("homeassistant.local:8123", token: " abc ").url == "http://homeassistant.local:8123/api/mcp")
        #expect(try Plug.home("http://192.168.1.20:8123/lovelace", token: "abc").token == "abc")
        #expect(try Plug.home("https://my.ui.nabu.casa", token: "abc").url == "https://my.ui.nabu.casa/api/mcp")
        for bad in ["http://example.com:8123", "http://8.8.8.8", "file:///etc", "http://a:b@192.168.1.2"] { #expect(throws: Plug.Unclear.address) { try Plug.home(bad, token: "abc") } }
    }

    @Test @MainActor func nothingIsSavedWhileTheKeysAreAway() throws {
        var kept: [String] = []
        let plugs = Plugs(kept: "") { kept.append($0) }
        plugs.locked = { true }
        plugs.add(try Plug.read("https://mcp.todoist.com/mcp", name: "Todoist"))
        #expect(kept.isEmpty && plugs.all.isEmpty)
        plugs.locked = { false }
        plugs.add(try Plug.read("https://mcp.todoist.com/mcp", name: "Todoist"))
        #expect(kept.count == 1 && plugs.all.count == 1)
        plugs.locked = { true }
        plugs.remove(plugs.all[0])
        #expect(kept.count == 1 && plugs.all.count == 1)
    }
}
