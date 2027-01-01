import AppKit
import Foundation
import Observation

struct Plug: Codable, Equatable, Identifiable {
    var id = UUID().uuidString.lowercased()
    var name: String
    var url: String?
    var token: String?
    var command: String?
    var args: [String] = []
    var env: [String: String] = [:]
    var headers: [String: String]?
    var on = true
    var allowed: [String] = []
    var secrets: [String: String] = [:]

    var runs: String? { command.map { ([$0] + args).joined(separator: " ") } }
    var sets: [String] {
        env.sorted { $0.key < $1.key }.map { name, value in
            let hides = name.range(of: #"KEY|TOKEN|SECRET|PASS|AUTH|CREDENTIAL|COOKIE"#, options: [.regularExpression, .caseInsensitive]) != nil && value.range(of: #"^(~|/(Users|usr|opt|etc|var|tmp|bin|Library|Applications|private))/|^https?://[^@?]*$"#, options: .regularExpression) == nil
            return "\(name)=\(hides ? "(hidden)" : value.replacing(#/:\/\/[^\/@\s]+@/#, with: "://(hidden)@"))"
        }
    }

    var sent: [String: Any] {
        var d: [String: Any] = ["id": id, "name": name, "on": on, "allowed": allowed, "secrets": secrets]
        if let url { d["url"] = url; d["token"] = token ?? ""; d["headers"] = headers ?? [:] } else { d["command"] = command ?? ""; d["args"] = args; d["env"] = env }
        return d
    }

    enum Unclear: Error, Equatable { case nothing, address, settings
        var words: String { switch self { case .nothing: "Paste its address, its command or its settings."; case .address: "The address has to begin with https, unless it’s in your own home network."; case .settings: "Those settings couldn’t be read. Copy all of them, from the first { to the last }." } }
    }

    static func read(_ given: String, name: String = "") throws(Unclear) -> [Plug] {
        let text = given.trimmingCharacters(in: .whitespacesAndNewlines), named = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw .nothing }
        if text.hasPrefix("{") || text.hasPrefix("\"") {
            let whole = text.hasPrefix("{") ? text : "{\(text)}"
            guard let d = try? JSONSerialization.jsonObject(with: Data(whole.utf8)) as? [String: Any] else { throw .settings }
            let single = d["command"] != nil || d["url"] != nil
            let all: [String: Any] = (d["mcpServers"] as? [String: Any]) ?? (d["servers"] as? [String: Any]) ?? (single ? ["": d] : d)
            var found: [Plug] = []
            for key in all.keys.sorted() {
                guard let s = all[key] as? [String: Any] else { continue }
                let called = named.isEmpty || all.count > 1 ? tidy(key) : named
                if let one = try from(s, called: called) { found.append(one) }
            }
            guard !found.isEmpty else { throw .settings }
            return found
        }
        if text.contains("://") {
            guard safe(text), !text.contains(where: \.isWhitespace) else { throw .address }
            return [Plug(name: named.isEmpty ? place(text) : named, url: text)]
        }
        var words = split(text), env: [String: String] = [:]
        while let first = words.first, let at = first.firstIndex(of: "="), first[..<at].allSatisfy({ $0.isUppercase || $0.isNumber || $0 == "_" }) { env[String(first[..<at])] = String(first[first.index(after: at)...]); words.removeFirst() }
        guard let command = words.first else { throw .nothing }
        let last = words.dropFirst().first { !$0.hasPrefix("-") && !tidy($0).isEmpty && $0 != "run" && $0.contains(where: \.isLetter) } ?? command
        return [Plug(name: named.isEmpty ? tidy(last) : named, command: command, args: Array(words.dropFirst()), env: env)]
    }

    private static func from(_ s: [String: Any], called: String) throws(Unclear) -> Plug? {
        if let url = (s["url"] ?? s["serverUrl"]) as? String, safe(url) {
            var token: String?, rest: [String: String] = [:]
            for (key, value) in try texts(s["headers"]) { if key.lowercased() == "authorization", value.lowercased().hasPrefix("bearer ") { token = String(value.dropFirst(7)) } else { rest[key] = value } }
            return Plug(name: called.isEmpty ? place(url) : called, url: url, token: token, headers: rest.isEmpty ? nil : rest)
        }
        guard let command = s["command"] as? String, !command.isEmpty else { return nil }
        return Plug(name: called.isEmpty ? tidy(command) : called, command: command, args: try list(s["args"]), env: try texts(s["env"]))
    }

    private static func text(_ value: Any) throws(Unclear) -> String {
        if let s = value as? String { return s }
        guard let n = value as? NSNumber else { throw .settings }
        return CFGetTypeID(n) == CFBooleanGetTypeID() ? n.boolValue ? "true" : "false" : n.stringValue
    }
    private static func list(_ value: Any?) throws(Unclear) -> [String] {
        guard let value, !(value is NSNull) else { return [] }
        guard let all = value as? [Any] else { throw .settings }
        var out: [String] = []
        for one in all { out.append(try text(one)) }
        return out
    }
    private static func texts(_ value: Any?) throws(Unclear) -> [String: String] {
        guard let value, !(value is NSNull) else { return [:] }
        guard let all = value as? [String: Any] else { throw .settings }
        var out: [String: String] = [:]
        for (key, one) in all { out[key] = try text(one) }
        return out
    }

    private static let marks = ["notion.com": "notion", "todoist.net": "todoist", "todoist.com": "todoist", "linear.app": "linear", "atlassian.com": "atlassian", "miro.com": "miro", "swiggy.com": "swiggy",
                                "github.com": "github", "githubcopilot.com": "github", "cloudflare.com": "cloudflare", "spotify.com": "spotify", "google.com": "google", "googleapis.com": "google", "browserbase.com": "browserbase"]

    var logo: String {
        if let command { return command == "uvx" && args == ["mcp-server-linkedin@latest"] ? "linkedin" : "" }
        guard let host = url.flatMap(URL.init(string:))?.host()?.lowercased() else { return "" }
        return Self.marks.first { host == $0.key || host.hasSuffix("." + $0.key) }?.value ?? ""
    }

    static func safe(_ url: String) -> Bool {
        guard let u = URL(string: url), let host = u.host(), !host.isEmpty, u.user() == nil else { return false }
        return u.scheme == "https" || Service.safeAddress("\(u.scheme ?? "")://\(host)") != nil
    }

    static func tidy(_ name: String) -> String {
        let bare = name.split(separator: "/").last.map(String.init) ?? name
        let words = bare.replacing(#/@[\w.]+$/#, with: "").split { "-_ .".contains($0) }.filter { !["mcp", "server", "py", "js"].contains($0.lowercased()) }
        return words.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    private static func place(_ url: String) -> String {
        let parts = (URL(string: url)?.host() ?? "").split(separator: ".").filter { !["mcp", "www", "api", "ai"].contains($0) }
        return tidy(String(parts.first ?? "Service"))
    }

    private static func split(_ line: String) -> [String] {
        var out: [String] = [], now = "", quote: Character?, started = false
        for c in line {
            if let q = quote { if c == q { quote = nil } else { now.append(c) } } else if c == "\"" || c == "'" { (quote, started) = (c, true) } else if c.isWhitespace { if started || !now.isEmpty { out.append(now); (now, started) = ("", false) } } else { now.append(c) }
        }
        if started || !now.isEmpty { out.append(now) }
        return out
    }

    static func home(_ address: String, token: String) throws(Unclear) -> Plug {
        let given = address.trimmingCharacters(in: .whitespacesAndNewlines), full = given.contains("://") ? given : "http://" + given
        guard safe(full), let url = URL(string: full), let scheme = url.scheme, let host = url.host() else { throw .address }
        let place = "\(scheme)://\(host)\(url.port.map { ":\($0)" } ?? "")"
        return Plug(name: "Home Assistant", url: place + "/api/mcp", token: token.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    struct Known: Identifiable { let plug: Plug; var note = ""; var id: String { plug.name } }
    static let known = [
        Known(plug: Plug(name: "LinkedIn", command: "uvx", args: ["mcp-server-linkedin@latest"]), note: "This is a free project by other people, not by LinkedIn. It uses your own LinkedIn sign-in in a browser on this Mac, and LinkedIn may restrict accounts that use tools like it."),
        Known(plug: Plug(name: "Notion", url: "https://mcp.notion.com/mcp")),
        Known(plug: Plug(name: "Todoist", url: "https://ai.todoist.net/mcp")),
        Known(plug: Plug(name: "Linear", url: "https://mcp.linear.app/mcp")),
        Known(plug: Plug(name: "Jira and Confluence", url: "https://mcp.atlassian.com/v1/mcp")),
        Known(plug: Plug(name: "Miro", url: "https://mcp.miro.com")),
        Known(plug: Plug(name: "Swiggy", url: "https://mcp.swiggy.com/food")),
    ]
}

@MainActor @Observable
final class Plugs {
    struct Tool: Identifiable, Equatable { let name, title, about: String, reads: Bool; var mark = ""; var id: String { name } }
    enum State: String { case starting, signing, sign_in, on, failed }

    private(set) var all: [Plug]
    private(set) var states: [String: State] = [:]
    private(set) var problems: [String: String] = [:]
    private(set) var tools: [String: [Tool]] = [:]
    @ObservationIgnored var send: (String, [String: Any]) -> Void = { _, _ in }
    @ObservationIgnored private let keep: (String) -> Void
    @ObservationIgnored var locked: () -> Bool = { false }

    init(kept: String, keep: @escaping (String) -> Void) {
        all = (try? JSONDecoder().decode([Plug].self, from: Data(kept.utf8))) ?? []
        self.keep = keep
    }

    func again(_ kept: String) { all = (try? JSONDecoder().decode([Plug].self, from: Data(kept.utf8))) ?? [] }

    func tell() { send("plugs", ["items": all.map(\.sent)]) }

    private func save() { keep((try? JSONEncoder().encode(all)).map { String(decoding: $0, as: UTF8.self) } ?? "") }

    func add(_ new: [Plug]) {
        guard !locked() else { return }
        for var one in new {
            var n = 2
            let base = one.name
            while all.contains(where: { $0.name.lowercased() == one.name.lowercased() }) { one.name = "\(base) \(n)"; n += 1 }
            all.append(one)
        }
        save(); tell()
        for one in new where one.url != nil && (one.token ?? "").isEmpty && !(one.headers ?? [:]).keys.contains(where: { $0.range(of: "auth|key|token", options: [.regularExpression, .caseInsensitive]) != nil }) { signIn(one) }
    }

    func remove(_ one: Plug) {
        guard !locked() else { return }
        all.removeAll { $0.id == one.id }
        (states[one.id], problems[one.id], tools[one.id]) = (nil, nil, nil)
        save(); tell()
    }

    func turn(_ one: Plug, _ on: Bool) { change(one) { $0.on = on } }
    func allow(_ one: Plug, _ tool: Tool, _ on: Bool) { change(one) { $0.allowed.removeAll { $0 == tool.mark }; if on, !tool.mark.isEmpty { $0.allowed.append(tool.mark) } } }
    func signIn(_ one: Plug) { send("plug_sign_in", ["id": one.id]) }

    private func change(_ one: Plug, _ how: (inout Plug) -> Void) {
        guard !locked(), let i = all.firstIndex(where: { $0.id == one.id }) else { return }
        how(&all[i])
        if !all[i].on { (states[one.id], problems[one.id]) = (nil, nil) }
        save(); tell()
    }

    func came(_ e: [String: Any]) {
        for one in e["items"] as? [[String: Any]] ?? [] {
            guard let id = one["id"] as? String, all.contains(where: { $0.id == id && $0.on }) else { continue }
            states[id] = (one["state"] as? String).flatMap(State.init)
            problems[id] = (one["problem"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let new = (one["tools"] as? [[String: Any]] ?? []).compactMap { t in (t["name"] as? String).map { Tool(name: $0, title: t["title"] as? String ?? $0, about: t["about"] as? String ?? "", reads: t["reads"] as? Bool ?? false, mark: t["mark"] as? String ?? "") } }
            if !new.isEmpty { tools[id] = new }
            if let i = all.firstIndex(where: { $0.id == id }), new.contains(where: { all[i].allowed.contains($0.name) && !$0.mark.isEmpty }) {
                all[i].allowed = all[i].allowed.compactMap { was in new.contains { $0.mark == was } ? was : new.first { $0.name == was }?.mark }
                save(); tell()
            }
        }
    }

    func secret(_ e: [String: Any]) {
        guard let id = e["id"] as? String, let key = e["key"] as? String, let value = e["value"] as? String, let i = all.firstIndex(where: { $0.id == id }) else { return }
        all[i].secrets[key] = value.isEmpty ? nil : value
        save()
    }

    func says(_ one: Plug) -> String {
        if !one.on { return "Off" }
        switch states[one.id] {
        case .on: let n = tools[one.id]?.count ?? 0; return n == 1 ? "Works, with 1 tool" : "Works, with \(n) tools"
        case .signing: return "Finish signing in, in your browser"
        case .sign_in: return problems[one.id] ?? "Needs you to sign in"
        case .failed: return problems[one.id] ?? "It couldn’t be reached"
        case .starting, nil: return one.command == nil ? "Connecting" : "Starting. The first time takes a minute"
        }
    }
}

struct Skill: Identifiable, Equatable {
    var id = "", name = "", about = "", how = "", on = true

    init() {}
    init(name: String, about: String, how: String) { (self.name, self.about, self.how) = (name, about, how) }
    init?(_ d: [String: Any]) {
        guard let name = d["name"] as? String else { return nil }
        (id, self.name, about, how, on) = (d["id"] as? String ?? "", name, d["about"] as? String ?? "", d["how"] as? String ?? "", d["on"] as? Bool ?? true)
    }

    var ready: Bool { ![name, how].contains { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }

    static let ideas = [
        Skill(name: "Weekly report", about: "When I ask for my weekly report.", how: "1. Look at this week’s calendar and at the emails I sent.\n2. Write what got done, what’s open and what comes next, in three short parts.\n3. Use plain words and no more than half a page.\n4. Save it as a document called “Week of” and the date."),
        Skill(name: "Reply like me", about: "When I ask you to answer an email.", how: "1. Read the whole conversation first.\n2. Keep it under five sentences. No “I hope this finds you well”.\n3. If they ask for a date, look at my calendar and offer two times.\n4. Put it on a card so I can change it."),
        Skill(name: "Study with me", about: "When I say I want to study or be quizzed.", how: "1. Ask which subject, once.\n2. Ask me one question at a time and wait.\n3. If I’m wrong, give a hint before the answer.\n4. After ten questions, tell me what to go over again."),
    ]
}
