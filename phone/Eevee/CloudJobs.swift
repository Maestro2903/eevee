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

    func start(_ task: String) async throws { _ = try await ask("POST", body: ["task": task, "pages": Addresses.pages(task)]) }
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

enum Addresses {
    private static let address = try! NSRegularExpression(pattern: #"(?<![\d.])\d{1,3}(?:\.\d{1,3}){3}(?::\d+)?[/?#][^\s<>]*|(?:https?://|www\.)[^\s<>]+|(?<![a-z0-9-])(?:[a-z0-9-]{1,63}\.){1,12}[a-z]{2,24}(?::\d{1,5})?[/?#][^\s<>]+"#, options: .caseInsensitive)
    private static let host = try! NSRegularExpression(pattern: #"(?<![a-z0-9_@-])(?<![a-z0-9_]/)(?<![a-z0-9_]\.)(?:[a-z0-9_-]{1,63}\.)+[a-z]{2,24}(?![a-z0-9_@-])"#, options: .caseInsensitive)
    private static let files: Set<String> = ["js", "ts", "tsx", "jsx", "pdf", "txt", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "csv", "json", "html", "css", "swift", "png", "jpg", "jpeg", "gif", "svg", "kt", "cpp", "yml", "yaml", "toml", "exe", "dmg", "db"]
    private static let scripts: Set<String> = ["py", "md", "rs", "sh", "pl", "java", "go", "rb", "php", "cs", "ipynb", "tf"]
    private static let words: Set<String> = ["asp.net", "ado.net", "ml.net", "vb.net", "socket.io", "draw.io"]
    private static let quotes: Set<Character> = ["\"", "'", "“", "”", "‘", "’", "`", ")", "]", "}", "…", "。", "，", "、", "；", "：", "！", "？", "）", "」", "』", "»", "—"]

    private static func all(_ made: NSRegularExpression, _ text: String) -> [String] {
        made.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range, in: text).map { String(text[$0]) } }
    }

    private static func tidy(_ given: String) -> String {
        var a = given.replacing(#/^https?:\/\/(www\.)?|^www\./#.ignoresCase(), with: "")
        while a.count < 2000, let last = a.last, ".,;:!?/*`\"'“”‘’]}…。，、；：！？）」』»—".contains(last) || last == ")" && a.count(where: { $0 == ")" }) > a.count(where: { $0 == "(" }) { a.removeLast() }
        let end = a.firstIndex { "/?#".contains($0) } ?? a.endIndex
        return a[..<end].lowercased() + a[end...]
    }

    static func addresses(_ text: String) -> Set<String> {
        let found = all(address, text.replacing(#/\]\((https?:\/\/)/#.ignoresCase()) { " \($0.output.1)" })
        return Set(found.filter { $0.contains("://") || !files.contains(place(tidy($0)).split(separator: ".").last.map(String.init) ?? "") }.map(tidy)).subtracting([""])
    }

    static func hosts(_ text: String) -> Set<String> {
        Set(all(host, text).map { $0.lowercased() }.map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 }.filter { name in
            let parts = name.split(separator: "."), end = String(parts.last ?? "")
            return !(words.contains(name) || files.contains(end) || scripts.contains(end) && parts.count == 2)
        })
    }

    private static func place(_ address: String) -> String { address.prefix { !"/?#:".contains($0) }.lowercased() }

    static func pages(_ text: String) -> [String] {
        let found = addresses(text)
        return Array(found.union(hosts(text).subtracting(found.map(place))).map { "https://" + $0 }.sorted().prefix(20))
    }

    @MainActor static func strays(_ task: String, _ said: String) -> Bool {
        let said = said.replacing(#/\s+dot\s+(?=\w)/#.ignoresCase(), with: ".").replacing(#/\s+slash\s+(?=\w)/#.ignoresCase(), with: "/")
        let given = addresses(said), cut = given.map { tidy(String($0.prefix { !quotes.contains($0) })) }
        let known = given.union(cut).union(hosts(said)).union(hosts(task).filter { Browser.names($0, said) })
        let places = Set(known.map(place))
        return !addresses(task).isSubset(of: known) || !hosts(task).isSubset(of: places)
    }
}
