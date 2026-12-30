import SwiftUI

struct OwnAI: Equatable {
    var address = "", model = ""
    var ready: Bool { Service.safeAddress(address) != nil && !model.isEmpty }

    static func read() -> OwnAI { OwnAI(address: UserDefaults.own.string(forKey: "ownAddress") ?? "", model: UserDefaults.own.string(forKey: "model.own") ?? "") }
    func keep() { UserDefaults.own.set(address, forKey: "ownAddress"); UserDefaults.own.set(model, forKey: "model.own") }
}

struct Model: Identifiable, Equatable {
    let id: String, name: String, about: String

    static func list(_ service: Service, key: String, address: String = "", session: URLSession = .shared) async throws -> [Model] {
        let base = service == .own ? address : service.address
        guard let url = URL(string: base.trimmingCharacters(in: ["/"]) + "/models" + (service == .claude ? "?limit=100" : "")) else { throw URLError(.badURL) }
        var r = URLRequest(url: url, timeoutInterval: 15)
        if service == .claude { r.setValue(key, forHTTPHeaderField: "x-api-key"); r.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version") } else if !key.isEmpty { r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        let (data, reply) = try await session.data(for: r)
        guard (reply as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return read(data, service)
    }

    static func read(_ data: Data, _ service: Service) -> [Model] {
        let given = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let all = given["data"] as? [[String: Any]] ?? given["models"] as? [[String: Any]] ?? []
        return all.compactMap { m in
            guard let raw = m["id"] as? String ?? m["slug"] as? String, m["visibility"] as? String ?? "list" == "list" else { return nil }
            let id = raw.hasPrefix("models/") ? String(raw.dropFirst(7)) : raw
            if raw.contains(":batch") || raw.contains("embed") || raw.contains("whisper") || raw.contains("guard") || raw.contains("tts") { return nil }
            if let can = m["supported_parameters"] as? [String], !can.contains("tools") { return nil }
            return Model(id: id, name: m["name"] as? String ?? m["display_name"] as? String ?? id, about: price(m["pricing"] as? [String: Any]))
        }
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
    let title: String, about: String
    let all: [Service]
    let chosen: Service
    let choose: (Service) -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.medium)
                Text(about).font(.ui(12.5)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Menu {
                ForEach(all) { one in
                    Button { choose(one) } label: { if one == chosen { Label(one.name, systemImage: "checkmark") } else { Text(one.name) } }
                    if one == .chatgpt || one == .groq { Divider() }
                }
            } label: { Text(chosen.name) }
            .menuStyle(.button).buttonStyle(.bordered).fixedSize().accessibilityLabel(title)
        }
        .padding(15)
    }
}

struct ModelRow: View {
    let ring: KeyRing
    let service: Service
    @State private var open = false

    private var picked: String { ring.model(service) }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Model")
                Text(picked.isEmpty ? "Chosen for you: a quick one to talk, a stronger one for longer work" : picked).font(.ui(12.5)).foregroundStyle(.secondary).lineLimit(2).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Button("Choose") { open = true }.buttonStyle(QuietButton())
                .popover(isPresented: $open, arrowEdge: .bottom) { ModelList(ring: ring, service: service) { open = false } }
        }
        .padding(.leading, 62).padding(.trailing, 15).padding(.vertical, 11)
    }
}

private struct ModelList: View {
    let ring: KeyRing
    let service: Service
    let close: () -> Void
    @State private var all: [Model]?
    @State private var failed = false
    @State private var query = ""

    private var found: [Model] {
        let words = query.lowercased().split(separator: " ")
        return (all ?? []).filter { m in words.allSatisfy { (m.id + " " + m.name + " " + m.about).lowercased().contains($0) } }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) { Icon("search", size: 16).foregroundStyle(.secondary); TextField("Find a model", text: $query).textFieldStyle(.plain) }.padding(.horizontal, 14).frame(height: 42)
            Color.hairline.frame(height: 1)
            ScrollView {
                LazyVStack(spacing: 0) {
                    if query.isEmpty, service != .own { row("Chosen for you", "A quick one to talk, a stronger one for longer work", on: ring.model(service).isEmpty) { ring.use("", for: service) } }
                    ForEach(found) { m in row(m.name, m.about.isEmpty ? (m.name == m.id ? "" : m.id) : m.about, on: ring.model(service) == m.id) { ring.use(m.id, for: service) } }
                    if all == nil, !failed { ProgressView().controlSize(.small).padding(24) }
                    if failed { Text("The list couldn’t be read. Check the key and your connection.").foregroundStyle(.secondary).multilineTextAlignment(.center).padding(24) }
                    if all != nil, found.isEmpty { Text("No model like that.").foregroundStyle(.secondary).padding(24) }
                }
                .padding(6)
            }
        }
        .font(.ui(14)).frame(width: 340, height: 360)
        .task { do { all = try await ring.models(service) } catch { failed = true } }
    }

    private func row(_ name: String, _ about: String, on: Bool, _ pick: @escaping () -> Void) -> some View {
        PillRow { pick(); close() } content: {
            VStack(alignment: .leading, spacing: 1) {
                Text(name).lineLimit(1)
                if !about.isEmpty { Text(about).font(.ui(12)).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 6)
            if on { Icon("checkmark", size: 15) }
        }
    }
}
