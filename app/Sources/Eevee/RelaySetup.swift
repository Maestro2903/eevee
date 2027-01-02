import Foundation

struct RelaySetup: Sendable {
    enum Step: Int, CaseIterable, Sendable {
        case account, upload, start
        var name: String { switch self { case .account: "Finding your account"; case .upload: "Putting Eevee’s part there"; case .start: "Waiting for it to answer" } }
    }
    struct Account: Equatable, Identifiable, Sendable { let id, name: String }
    enum Failure: LocalizedError, Equatable {
        case refused, cantSee, cantChange, silent, incomplete, left, taken
        case several([Account])
        case said(String)

        var errorDescription: String? {
            switch self {
            case .refused: "Cloudflare doesn’t know this token. Copy the whole of it, or make a new one."
            case .cantSee: "This token can’t see an account. Make it with the button, which fills in what’s needed."
            case .cantChange: "This token isn’t allowed to put anything on your account. Make it with the button, which fills in what’s needed."
            case .silent: "The relay is there, but doesn’t answer yet. A new address can take a few minutes. Try again soon."
            case .left: "It’s switched, but your Claude key may still be on Cloudflare. Turn cloud agents off and on again to take it away."
            case .taken: "Another Mac already uses Eevee on this Cloudflare account."
            case .incomplete: "This copy of Eevee came without the relay. Download it again."
            case .several: "This token can see more than one account. Choose where the relay goes."
            case .said(let text): "Cloudflare said: \(text)"
            }
        }
    }

    static let script = "eevee-link"
    private static let tags: [(tag: String, classes: [String])] = [("v1", ["Link"]), ("v2", ["Jobs"]), ("v3", ["Google"]), ("v4", ["Keys"]), ("v5", ["Chats"])]

    static let version = 10, anyMind = 9

    let token: String
    var session = URLSession.shared
    var kept = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support/Eevee/cloud.json")
    var code: @Sendable () -> Data? = { Bundle.main.url(forResource: "relay", withExtension: "js").flatMap { try? Data(contentsOf: $0) } }
    var pause = Duration.seconds(2)

    struct Relay: Codable, Equatable { var url, key, mac: String; var agents: Bool; var mind: String? = nil }
    struct Agent: Equatable, Sendable { let mind: Service, key: String; var lead = "" }

    static func read(_ file: URL) -> Relay? { (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Relay.self, from: $0) } }

    private func write(_ relay: Relay) throws {
        try FileManager.default.createDirectory(at: kept.deletingLastPathComponent(), withIntermediateDirectories: true)
        let part = kept.deletingLastPathComponent().appending(path: ".cloud.\(UUID().uuidString)")
        guard FileManager.default.createFile(atPath: part.path, contents: try JSONEncoder().encode(relay), attributes: [.posixPermissions: 0o600]) else { throw CocoaError(.fileWriteUnknown) }
        _ = try FileManager.default.replaceItemAt(kept, withItemAt: part)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: kept.path)
    }

    func run(on chosen: Account? = nil, take: Bool = false, progress: @escaping @Sendable (Step) async -> Void) async throws {
        guard let code = code() else { throw Failure.incomplete }
        await progress(.account)
        let place = try await account(chosen)
        let subdomain = try await address(place)
        await progress(.upload)
        let there = try await scripts(place), mine = Self.read(kept), url = "https://\(Self.script).\(subdomain).workers.dev"
        if !take, there[Self.script] != nil {
            let ours = await isMine(at: url)
            if mine?.url == url ? ours == false : ours != true { throw Failure.taken }
        }
        var relay = mine ?? Relay(url: "", key: "", mac: "", agents: false)
        if relay.key.count < 32 { relay.key = Self.fresh() }
        if relay.mac.count < 32 || relay.mac == relay.key { relay.mac = Self.fresh() }
        try await upload(code, to: place, tag: there[Self.script], relay)
        _ = try await call("POST", "accounts/\(place)/workers/scripts/\(Self.script)/subdomain", ["enabled": true, "previews_enabled": false])
        relay.url = url
        if there[Self.script] == nil { (relay.agents, relay.mind) = (false, nil) }
        try write(relay)
        await progress(.start)
        guard try await answers(relay) else { throw Failure.silent }
    }

    func isMine(at place: String? = nil) async -> Bool? {
        guard let relay = Self.read(kept), let url = URL(string: (place ?? relay.url) + "/link?role=mac") else { return nil }
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        r.setValue("Bearer \(relay.mac)", forHTTPHeaderField: "Authorization")
        switch ((try? await session.data(for: r))?.1 as? HTTPURLResponse)?.statusCode { case 426: return true; case 401: return false; default: return nil }
    }

    func isDead() async -> Bool {
        guard let url = URL(string: "https://api.cloudflare.com/client/v4/" + (token.hasPrefix("cfat_") ? "accounts" : "user/tokens/verify")) else { return false }
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        guard let (data, _) = try? await session.data(for: r), let made = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let good = made["success"] as? Bool else { return false }
        if good { return ["disabled", "expired"].contains((made["result"] as? [String: Any])?["status"] as? String ?? "") }
        return (made["errors"] as? [[String: Any]] ?? []).contains { [1000, 6003, 6111, 9109].contains($0["code"] as? Int ?? 0) }
    }

    func agents(_ agent: Agent?, on chosen: Account? = nil) async throws {
        guard Self.read(kept) != nil else { throw Failure.silent }
        if let agent, agent.mind != .claude {
            guard let there = await version() else { throw Failure.silent }
            if there < Self.anyMind { try await run(on: chosen) { _ in } }
        }
        guard var relay = Self.read(kept) else { throw Failure.silent }
        let place = try await account(chosen), path = "accounts/\(place)/workers/scripts/\(Self.script)/secrets"
        func put(_ name: String, _ text: String) async throws { _ = try await call("PUT", path, ["name": name, "text": text, "type": "secret_text"]) }
        func drop(_ name: String) async throws { do { _ = try await call("DELETE", path + "/" + name) } catch Failure.said(let why) where why.contains("10056") {} }
        switch agent {
        case nil:
            try await drop("ANTHROPIC_API_KEY")
            try await drop("AGENT")
            (relay.agents, relay.mind) = (false, nil)
        case let agent? where agent.mind == .claude:
            try await put("ANTHROPIC_API_KEY", agent.key)
            if !relay.agents || relay.mind == nil { (relay.agents, relay.mind) = (true, agent.mind.rawValue); try write(relay) }
            try await drop("AGENT")
            (relay.agents, relay.mind) = (true, agent.mind.rawValue)
        case let agent?:
            let text = try JSONSerialization.data(withJSONObject: ["mind": agent.mind.rawValue, "key": agent.key, "lead": agent.lead], options: .sortedKeys)
            try await put("AGENT", String(decoding: text, as: UTF8.self))
            (relay.agents, relay.mind) = (true, agent.mind.rawValue)
            try write(relay)
            do { try await drop("ANTHROPIC_API_KEY") } catch { throw Failure.left }
        }
        try write(relay)
    }

    private func version() async -> Int? {
        guard let relay = Self.read(kept), let url = URL(string: relay.url + "/health") else { return nil }
        let r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        guard let (data, _) = try? await session.data(for: r), let made = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], made["service"] as? String == "eevee-link" else { return nil }
        return made["version"] as? Int ?? 1
    }

    private func account(_ chosen: Account?) async throws -> String {
        let all = (try await call("GET", "accounts?per_page=50") as? [[String: Any]] ?? []).compactMap { a in (a["id"] as? String).map { Account(id: $0, name: a["name"] as? String ?? $0) } }
        if let chosen { guard all.contains(where: { $0.id == chosen.id }) else { throw Failure.cantSee }; return chosen.id }
        guard let first = all.first else { throw Failure.cantSee }
        if all.count == 1 { return first.id }
        var with: [String] = []
        for one in all { if let there = try? await scripts(one.id), there[Self.script] != nil { with.append(one.id) } }
        if with.count > 1, let url = Self.read(kept)?.url, !url.isEmpty {
            for one in with { if let name = try? await address(one), url == "https://\(Self.script).\(name).workers.dev" { return one } }
            throw Failure.several(all.filter { with.contains($0.id) })
        }
        guard let one = with.first else { throw Failure.several(all) }
        return one
    }

    private func scripts(_ account: String) async throws -> [String: String] {
        let all = try await call("GET", "accounts/\(account)/workers/scripts") as? [[String: Any]] ?? []
        return all.reduce(into: [:]) { if let id = $1["id"] as? String { $0[id] = $1["migration_tag"] as? String ?? "" } }
    }

    private func address(_ account: String) async throws -> String {
        let path = "accounts/\(account)/workers/subdomain"
        do { if let name = (try await call("GET", path) as? [String: Any])?["subdomain"] as? String, !name.isEmpty { return name } } catch Failure.said(let why) where why.contains("10007") {}
        guard let made = (try await call("PUT", path, ["subdomain": "eevee-" + Self.fresh().prefix(10)]) as? [String: Any])?["subdomain"] as? String, !made.isEmpty else { throw Failure.said("no address for Workers. Open Workers in its dashboard once, then try again.") }
        return made
    }

    private func upload(_ code: Data, to account: String, tag: String?, _ relay: Relay) async throws {
        let edge = "eevee-\(UUID().uuidString)"
        var form = Data()
        func part(_ name: String, _ type: String, _ data: Data, file: Bool = false) {
            form += Data("--\(edge)\r\nContent-Disposition: form-data; name=\"\(name)\"\(file ? "; filename=\"\(name)\"" : "")\r\nContent-Type: \(type)\r\n\r\n".utf8) + data + Data("\r\n".utf8)
        }
        part("metadata", "application/json", try JSONSerialization.data(withJSONObject: Self.metadata(tag: tag, relay), options: .sortedKeys))
        part("index.js", "application/javascript+module", code, file: true)
        form += Data("--\(edge)--\r\n".utf8)
        _ = try await send("PUT", "accounts/\(account)/workers/scripts/\(Self.script)", form, "multipart/form-data; boundary=\(edge)")
    }

    static func metadata(tag: String?, _ relay: Relay) -> [String: Any] {
        var m: [String: Any] = [
            "main_module": "index.js", "compatibility_date": "2026-12-01", "observability": ["enabled": false],
            "bindings": [["type": "durable_object_namespace", "name": "LINK", "class_name": "Link"], ["type": "durable_object_namespace", "name": "JOBS", "class_name": "Jobs"], ["type": "durable_object_namespace", "name": "GOOGLE", "class_name": "Google"], ["type": "durable_object_namespace", "name": "KEYS", "class_name": "Keys"], ["type": "durable_object_namespace", "name": "CHATS", "class_name": "Chats"],
                         ["type": "secret_text", "name": "LINK_KEY", "text": relay.key], ["type": "secret_text", "name": "MAC_KEY", "text": relay.mac]],
            "keep_bindings": ["secret_text"],
        ]
        let done = tags.firstIndex { $0.tag == tag }.map { $0 + 1 } ?? 0
        if done < tags.count {
            var steps: [String: Any] = ["new_tag": tags.last!.tag, "steps": tags[done...].map { ["new_sqlite_classes": $0.classes] }]
            if done > 0 { steps["old_tag"] = tag }
            m["migrations"] = steps
        }
        return m
    }

    private func answers(_ relay: Relay) async throws -> Bool {
        var r = URLRequest(url: URL(string: relay.url + "/link?role=mac")!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        r.setValue("Bearer \(relay.mac)", forHTTPHeaderField: "Authorization")
        for _ in 0..<60 {
            if ((try? await session.data(for: r))?.1 as? HTTPURLResponse)?.statusCode == 426 { return true }
            try await Task.sleep(for: pause)
        }
        return false
    }

    @discardableResult private func call(_ method: String, _ path: String, _ body: [String: Any]? = nil) async throws -> Any? {
        try await send(method, path, body.map { try JSONSerialization.data(withJSONObject: $0) }, "application/json")
    }

    private func send(_ method: String, _ path: String, _ body: Data?, _ type: String) async throws -> Any? {
        var r = URLRequest(url: URL(string: "https://api.cloudflare.com/client/v4/" + path)!)
        (r.httpMethod, r.httpBody, r.timeoutInterval) = (method, body, 60)
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if body != nil { r.setValue(type, forHTTPHeaderField: "Content-Type") }
        let data: Data, reply: URLResponse
        do { (data, reply) = try await session.data(for: r) } catch is CancellationError { throw CancellationError() } catch { throw Failure.said("nothing. Check your connection, then try again.") }
        let status = (reply as? HTTPURLResponse)?.statusCode ?? 0, made = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if made?["success"] as? Bool == true { return made?["result"] }
        guard made?["success"] is Bool else { throw Failure.said("error \(status). Try again in a moment.") }
        let errors = (made?["errors"] as? [[String: Any]] ?? []).map { ($0["code"] as? Int ?? 0, $0["message"] as? String ?? "") }
        let codes = errors.map(\.0)
        if status == 401 || codes.contains(where: [6003, 6111, 9109, 1000, 1001].contains) { throw Failure.refused }
        if status == 403 || codes.contains(10000) { throw Failure.cantChange }
        throw Failure.said(errors.first.map { "\($0.1) (\($0.0))" } ?? "error \(status)")
    }

    private static func fresh() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { fatalError("no randomness") }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }
}
