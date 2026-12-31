import SwiftUI

struct OwnAI: Equatable {
    var address = "", model = ""
    var ready: Bool { Service.safeAddress(address) != nil && !model.isEmpty }

    static func read() -> OwnAI { OwnAI(address: UserDefaults.own.string(forKey: "ownAddress") ?? "", model: UserDefaults.own.string(forKey: "model.own") ?? "") }
    func keep() { UserDefaults.own.set(address, forKey: "ownAddress"); UserDefaults.own.set(model, forKey: "model.own") }

    static let needs = 32_000

    func room(loading: Bool, session: URLSession = .shared) async -> Int? {
        guard let url = Service.safeAddress(address), url.path.hasSuffix("/v1") || url.path.hasSuffix("/v1/") else { return nil }
        let root = url.deletingLastPathComponent()
        func ask(_ path: String, _ body: [String: Any]? = nil, _ secs: Double = 5) async -> [String: Any]? {
            var r = URLRequest(url: root.appending(path: path), timeoutInterval: secs)
            if let body { (r.httpMethod, r.httpBody) = ("POST", try? JSONSerialization.data(withJSONObject: body)); r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
            guard let (data, reply) = try? await session.data(for: r), (reply as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        }
        func running() async -> Int? {
            let all = await ask("api/ps")?["models"] as? [[String: Any]] ?? []
            return all.first { [model, model + ":latest"].contains($0["name"] as? String ?? "") }?["context_length"] as? Int
        }
        if let now = await running() { return now }
        guard loading, await ask("api/version")?["version"] is String, await ask("api/generate", ["model": model], 120) != nil else { return nil }
        return await running()
    }
}

extension Chosen {
    init(_ service: Service, _ model: String) { (company, self.model, auto) = (service.rawValue, model, model.isEmpty) }
}

extension Model {
    static func list(_ service: Service, key: String, address: String = "", session: URLSession = .shared) async throws -> [Model] {
        let base = service == .own ? address : service.address
        guard let url = URL(string: base.trimmingCharacters(in: ["/"]) + "/models" + (service == .claude ? "?limit=100" : "")) else { throw URLError(.badURL) }
        var r = URLRequest(url: url, timeoutInterval: 15)
        if service == .claude { r.setValue(key, forHTTPHeaderField: "x-api-key"); r.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version") } else if !key.isEmpty { r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        let (data, reply) = try await session.data(for: r)
        guard (reply as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let all = read(data, service)
        guard service == .gemini, let more = URL(string: "https://generativelanguage.googleapis.com/v1beta/models?pageSize=500") else { return all }
        r = URLRequest(url: more, timeoutInterval: 10)
        r.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        guard let (told, _) = try? await session.data(for: r), let found = (try? JSONSerialization.jsonObject(with: told)) as? [String: Any] else { return all }
        let rooms = Dictionary((found["models"] as? [[String: Any]] ?? []).compactMap { m in (m["name"] as? String).map { ($0.replacingOccurrences(of: "models/", with: ""), m["inputTokenLimit"] as? Int ?? 0) } }, uniquingKeysWith: { a, _ in a })
        return all.map { Model(id: $0.id, name: $0.name, about: $0.about, room: rooms[$0.id]) }
    }

    private static let notForTalking = ["embed", "whisper", "guard", "tts", "dall-e", "image", "sora", "realtime", "transcribe", "moderation", "audio", "davinci", "babbage", "imagen", "veo", "lyria"]

    static func read(_ data: Data, _ service: Service) -> [Model] {
        let given = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let all = given["data"] as? [[String: Any]] ?? given["models"] as? [[String: Any]] ?? []
        return all.compactMap { m in
            guard let raw = m["id"] as? String ?? m["slug"] as? String, m["visibility"] as? String ?? "list" == "list" else { return nil }
            let id = raw.hasPrefix("models/") ? String(raw.dropFirst(7)) : raw
            if raw.contains(":batch") || notForTalking.contains(where: { raw.lowercased().contains($0) }) { return nil }
            if let can = m["supported_parameters"] as? [String], !can.contains("tools") { return nil }
            let can = (m["capabilities"] as? [String: Any])?["effort"] as? [String: Any]
            let weighs = can?["supported"] as? Bool ?? (m["supported_parameters"] as? [String]).map { $0.contains("reasoning") && !Model.isOlder(id) }
            return Model(id: id, name: m["name"] as? String ?? m["display_name"] as? String ?? id, about: price(m["pricing"] as? [String: Any]) + perMillion(m["cost"] as? [String: Any]), room: ["max_input_tokens", "context_length", "context_window"].lazy.compactMap { m[$0] as? Int }.first ?? (m["limit"] as? [String: Any])?["context"] as? Int, weighs: weighs)
        }
    }

    private static func perMillion(_ cost: [String: Any]?) -> String {
        let text = cost?["text"] as? [String: Any]
        guard let new = ((text?["input"] as? [String: Any])?["price"] as? NSNumber)?.doubleValue, let written = ((text?["output"] as? [String: Any])?["price"] as? NSNumber)?.doubleValue else { return "" }
        return new == 0 && written == 0 ? "Free" : "$\(new.formatted(.number.precision(.fractionLength(0...2)))) in, $\(written.formatted(.number.precision(.fractionLength(0...2)))) out"
    }

    private static func price(_ p: [String: Any]?) -> String {
        guard let new = (p?["prompt"] as? String).flatMap(Double.init), let written = (p?["completion"] as? String).flatMap(Double.init), new >= 0 else { return "" }
        if new == 0, written == 0 { return "Free" }
        func dollars(_ d: Double) -> String { "$" + (d * 1e6).formatted(.number.precision(.fractionLength(0...2))) }
        return "\(dollars(new)) in, \(dollars(written)) out"
    }
}

struct Voices: Identifiable, Equatable {
    let id: String, name: String, about: String
    static let usual = "EXAVITQu4vr4xnSDxMaL"
    static let deepgram: [Voices] = [
        .init(id: "aura-2-thalia-en", name: "Thalia", about: "American, energetic"), .init(id: "aura-2-draco-en", name: "Draco", about: "British, warm, male"),
        .init(id: "aura-2-athena-en", name: "Athena", about: "American, calm"), .init(id: "aura-2-pandora-en", name: "Pandora", about: "British, calm"),
        .init(id: "aura-2-theia-en", name: "Theia", about: "Australian, expressive"), .init(id: "aura-2-orion-en", name: "Orion", about: "American, calm, male"),
    ]

    static func elevenLabs(_ key: String, session: URLSession = .shared) async throws -> [Voices] {
        var r = URLRequest(url: URL(string: "https://api.elevenlabs.io/v1/voices")!, timeoutInterval: 15)
        r.setValue(key, forHTTPHeaderField: "xi-api-key")
        let (data, reply) = try await session.data(for: r)
        guard (reply as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return read(data)
    }

    static func read(_ data: Data) -> [Voices] {
        ((try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["voices"] as? [[String: Any]] ?? []).compactMap { v in
            guard let id = v["voice_id"] as? String, let full = v["name"] as? String else { return nil }
            let halves = full.components(separatedBy: " - "), labels = v["labels"] as? [String: String] ?? [:]
            let about = halves.count > 1 ? halves[1] : [labels["accent"], labels["description"] ?? labels["descriptive"], labels["gender"]].compactMap { $0 }.joined(separator: ", ")
            return Voices(id: id, name: halves[0], about: about.prefix(1).uppercased() + about.dropFirst())
        }
    }
}

struct Choose: View {
    let title: String
    let all: [Service]
    let chosen: Service
    let choose: (Service) -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(title).fontWeight(.medium)
            Spacer(minLength: 8)
            Choice(title, .init(get: { chosen }, set: { choose($0) }), all.map { ($0, $0.name) }, breaks: [.chatgpt, .groq])
        }
        .padding(15)
    }
}

struct ModelRow: View {
    let ring: KeyRing
    let title: String
    let now: Chosen?
    var none: String?
    let pick: (String, String) -> Void
    @State private var open = false

    private var value: String {
        guard let now, let service = Service(rawValue: now.company) else { return none ?? "" }
        return now.model.isEmpty ? "Auto, with \(service.name)" : "\(Model.short(now.model)), with \(service.name)"
    }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(value).font(.ui(12.5)).foregroundStyle(.secondary).lineLimit(2).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if none != nil, now != nil { Button("Reset") { pick("", "") }.buttonStyle(QuietButton()) }
            Button("Choose") { open = true }.buttonStyle(QuietButton())
                .popover(isPresented: $open, arrowEdge: .bottom) {
                    ModelBook(companies: ring.companies, now: now ?? Chosen(), used: nil, pick: { pick($0, $1); open = false }).frame(width: 360, height: 420).task { await ring.stock() }
                }
        }
        .padding(.horizontal, 15).padding(.vertical, 11)
    }
}
