import CryptoKit
import Foundation

struct CloudJobs {
    struct Problem: LocalizedError { let errorDescription: String? }
    let pairing: Pairing

    func list() async throws -> (on: Bool, cards: [Card]) {
        let given = try await ask("GET")
        return (given["on"] as? Bool ?? false, (given["jobs"] as? [[String: Any]] ?? []).compactMap(Self.card))
    }

    static func card(_ job: [String: Any]) -> Card? {
        guard let id = job["id"] as? String else { return nil }
        return Card(id: "cloud-\(id)", kind: "task", data: job)
    }

    func start(_ task: String) async throws { _ = try await ask("POST", body: ["task": task]) }
    func stop(_ card: String) async throws { _ = try await ask("DELETE", path: "/" + card.replacingOccurrences(of: "cloud-", with: "")) }

    static func pass(_ key: Data) -> String {
        HMAC<SHA256>.authenticationCode(for: Data("eevee jobs 1".utf8), using: SymmetricKey(data: key)).map { String(format: "%02x", $0) }.joined()
    }

    private func ask(_ method: String, path: String = "", body: [String: Any]? = nil) async throws -> [String: Any] {
        guard let url = URL(string: pairing.url + "/jobs" + path) else { throw Problem(errorDescription: "The relay’s address is wrong.") }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = method
        request.setValue("Bearer \(pairing.access)", forHTTPHeaderField: "Authorization")
        request.setValue("\(pairing.id).\(Self.pass(pairing.key))", forHTTPHeaderField: "X-Eevee-Phone")
        if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body) }
        let (data, response) = try await URLSession.shared.data(for: request)
        let given = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) else {
            throw Problem(errorDescription: given["problem"] as? String ?? "Cloudflare couldn’t be reached.")
        }
        return given
    }
}
