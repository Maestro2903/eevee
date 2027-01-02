import Foundation

@MainActor
struct OwnSpotify {
    struct Problem: LocalizedError, Equatable { let errorDescription: String? }
    static let asleep = "Spotify is asleep on this iPhone. Once it’s been opened, songs start from here. Ask whether to open it."

    let logins: CloudLogins
    var session = Straight.session()

    static func read(_ text: String) -> CloudLogins.Pass? {
        guard let d = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] else { return nil }
        return .init(access: d["access"] as? String, until: d["until"] as? Double ?? 0, refresh: d["refresh"] as? String, busyUntil: d["busy"] as? Double)
    }
    private static func write(_ d: [String: Any]) -> String? { (try? JSONSerialization.data(withJSONObject: d)).map { String(decoding: $0, as: UTF8.self) } }

    private func pass(refused: String? = nil) async throws -> String {
        let session = session, client = try await logins.all()["spotify"]?.spec["client"] as? String ?? "", again = "Spotify needs connecting again, in Eevee’s Settings on your Mac."
        guard !client.isEmpty else { throw Problem(errorDescription: "Spotify isn’t connected. That’s done in Eevee’s Settings on your Mac.") }
        return try await logins.pass("spotify", .init(slot: "tokens", read: Self.read, hold: { Self.read($0)?.refresh.flatMap { Self.write(["refresh": $0, "busy": Date.now.timeIntervalSince1970 + 40, "by": KeptChat.fresh(8)]) } },
            free: { Self.read($0)?.refresh.flatMap { Self.write(["refresh": $0]) } }, renew: { held in
                guard let refresh = Self.read(held)?.refresh else { throw Problem(errorDescription: again) }
                var r = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!, timeoutInterval: 20)
                r.httpMethod = "POST"
                r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
                r.httpBody = OwnServices.form(["client_id": client, "grant_type": "refresh_token", "refresh_token": refresh])
                let data: Data, reply: URLResponse
                do { (data, reply) = try await session.data(for: r) } catch { throw Problem(errorDescription: "Eevee can’t reach Spotify right now.") }
                let status = (reply as? HTTPURLResponse)?.statusCode ?? 0, d = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
                guard status == 200, let access = d["access_token"] as? String, let new = Self.write(["access": access, "until": Date.now.timeIntervalSince1970 + (d["expires_in"] as? Double ?? 3600), "refresh": d["refresh_token"] as? String ?? refresh]) else {
                    throw Problem(errorDescription: status == 400 ? again : "Spotify is having trouble. Try again in a moment.")
                }
                return new
            }, missing: again), refused: refused)
    }

    private func call(_ method: String, _ path: String, _ query: [String: String] = [:], _ body: [String: Any]? = nil) async throws -> [String: Any] {
        var access = try await pass()
        var refused = false, waits = method == "POST" ? [] : [300, 900]
        while true {
            var c = URLComponents(string: "https://api.spotify.com\(path)")!
            if !query.isEmpty { c.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
            var r = URLRequest(url: c.url!, timeoutInterval: 15)
            r.httpMethod = method
            r.setValue("Bearer \(access)", forHTTPHeaderField: "Authorization")
            if method != "GET" { r.httpBody = try JSONSerialization.data(withJSONObject: body ?? [:]); r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
            let data: Data, reply: URLResponse
            do { (data, reply) = try await session.data(for: r) } catch is CancellationError { throw CancellationError() } catch { throw Problem(errorDescription: "Eevee can’t reach Spotify right now.") }
            let status = (reply as? HTTPURLResponse)?.statusCode ?? 0
            let why = (401...403).contains(status) ? String(decoding: data, as: UTF8.self).lowercased() : "", lacks = why.contains("scope") || why.contains("permissions missing")
            if status == 401, !refused, !lacks { refused = true; access = try await pass(refused: access); continue }
            if status >= 500, !waits.isEmpty { try await Task.sleep(for: .milliseconds(waits.removeFirst())); continue }
            switch status {
            case 200..<300: return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            case 404 where path.hasSuffix("/player/play") && query["device_id"] != nil: throw Problem(errorDescription: Self.asleep)
            case 404 where path.contains("/player"): throw Problem(errorDescription: "Nothing is playing in Spotify.")
            case 401, 403:
                throw Problem(errorDescription: lacks ? "Connect Spotify again in Eevee’s Settings on your Mac." : why.contains("volume") ? "This device doesn’t let Spotify change its volume. Its own buttons do." : why.contains("premium") ? "Spotify refused. This needs Spotify Premium." : "Spotify refused that.")
            case 429: throw Problem(errorDescription: "Spotify is asking Eevee to slow down. Try again in a minute.")
            case 500...: throw Problem(errorDescription: "Spotify’s own service is having trouble. Try again in a moment.")
            default: throw Problem(errorDescription: "Spotify couldn’t do that.")
            }
        }
    }

    static func tidy(_ items: Any?) -> [[String: Any]] {
        (items as? [Any] ?? []).compactMap { one in
            guard let d = one as? [String: Any], let uri = d["uri"] as? String, uri.wholeMatch(of: #/spotify:(track|album|artist|playlist):[A-Za-z0-9]{1,64}/#) != nil else { return nil }
            let by = (d["artists"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }.joined(separator: ", ")
            return ["uri": uri, "title": d["name"] as? String ?? "", "by": by.isEmpty ? (d["owner"] as? [String: Any])?["display_name"] as? String ?? "" : by]
        }
    }

    private static func plain(_ text: String) -> String { text.lowercased().split { !$0.isLetter && !$0.isNumber }.filter { !["my", "the", "playlist"].contains($0) }.joined(separator: " ") }

    func find(_ what: String, _ kind: String) async throws -> [[String: Any]] {
        let kind = ["track", "album", "artist", "playlist"].contains(kind) ? kind : "track"
        if kind == "playlist" {
            let want = Self.plain(what), mine = Self.tidy(try await call("GET", "/v1/me/playlists", ["limit": "50"])["items"]).filter { !want.isEmpty && Self.plain($0["title"] as? String ?? "").contains(want) }
            if !mine.isEmpty { return Array(mine.sorted { ($0["title"] as? String ?? "").count < ($1["title"] as? String ?? "").count }.prefix(5)) }
        }
        return Self.tidy((try await call("GET", "/v1/search", ["q": what, "type": kind, "limit": "5"])[kind + "s"] as? [String: Any])?["items"])
    }

    func play(_ what: String, _ kind: String) async throws -> [String: Any] {
        guard let first = try await find(what, kind).first, let uri = first["uri"] as? String else { return ["problem": "Nothing by that name was found on Spotify."] }
        let there = (try await call("GET", "/v1/me/player/devices")["devices"] as? [[String: Any]] ?? []).first { $0["type"] as? String == "Smartphone" && $0["is_restricted"] as? Bool != true && $0["id"] is String }
        guard let device = there?["id"] as? String else { return ["problem": Self.asleep, "found": first] }
        _ = try await call("PUT", "/v1/me/player/play", ["device_id": device], uri.hasPrefix("spotify:track:") ? ["uris": [uri]] : ["context_uri": uri])
        return ["playing": first["title"] ?? "", "by": first["by"] ?? ""]
    }

    func now() async throws -> [String: Any]? {
        let d = try await call("GET", "/v1/me/player")
        guard let song = d["item"] as? [String: Any], let title = song["name"] as? String else { return nil }
        let album = song["album"] as? [String: Any], device = d["device"] as? [String: Any]
        let art = (album?["images"] as? [[String: Any]] ?? []).compactMap { $0["url"] as? String }.first { $0.hasPrefix("https://") }
        return ["playing": d["is_playing"] as? Bool ?? false, "title": title, "artist": (song["artists"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }.joined(separator: ", "), "album": album?["name"] as? String ?? "", "artwork": art ?? "",
                "position": (d["progress_ms"] as? Double ?? 0) / 1000, "duration": (song["duration_ms"] as? Double ?? 0) / 1000, "volume": device?["volume_percent"] as? Double ?? 50, "shuffling": d["shuffle_state"] as? Bool ?? false,
                "repeating": d["repeat_state"] as? String ?? "off" != "off", "where": device?["type"] as? String == "Smartphone" ? "iPhone" : device?["name"] as? String ?? "Spotify"]
    }

    func steer(_ action: String, _ value: Double = 0) async throws {
        switch action {
        case "toggle": try await steer(try await now()?["playing"] as? Bool == true ? "pause" : "play")
        case "play", "pause": _ = try await call("PUT", "/v1/me/player/\(action)")
        case "next", "previous": _ = try await call("POST", "/v1/me/player/\(action)")
        case "seek": _ = try await call("PUT", "/v1/me/player/seek", ["position_ms": "\(max(0, Int(value * 1000)))"])
        case "volume": _ = try await call("PUT", "/v1/me/player/volume", ["volume_percent": "\(min(100, max(0, Int(value))))"])
        case "shuffle": _ = try await call("PUT", "/v1/me/player/shuffle", ["state": try await now()?["shuffling"] as? Bool == true ? "false" : "true"])
        case "repeat": _ = try await call("PUT", "/v1/me/player/repeat", ["state": try await now()?["repeating"] as? Bool == true ? "off" : "context"])
        default: throw Problem(errorDescription: "Spotify can’t do that.")
        }
    }

    func queue(_ what: String) async throws -> [String: Any] {
        guard let first = try await find(what, "track").first, let uri = first["uri"] as? String else { return ["problem": "Nothing by that name was found on Spotify."] }
        _ = try await call("POST", "/v1/me/player/queue", ["uri": uri])
        return ["queued": first["title"] ?? "", "by": first["by"] ?? ""]
    }
}
