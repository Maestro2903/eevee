import Foundation

struct OwnVoice {
    static let after = 2.5
    private static let always: Set<String> = ["stop", "stop it", "cancel", "never mind", "wait", "leave it", "forget it"]
    private var said: [String] = []

    static func words(_ text: String) -> [String] {
        text.lowercased().filter { !"'’".contains($0) }.split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    mutating func says(_ text: String) { said = (said + Self.words(text)).suffix(70) }

    static func same(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        guard min(a.count, b.count) > 3, abs(a.count - b.count) <= 2 else { return false }
        let a = Array(a), b = Array(b)
        var row = Array(0...b.count)
        for i in 1...a.count {
            var corner = row[0]
            row[0] = i
            for j in 1...b.count { (corner, row[j]) = (row[j], min(row[j] + 1, row[j - 1] + 1, corner + (a[i - 1] == b[j - 1] ? 0 : 1))) }
        }
        return Double(row[b.count]) <= 0.25 * Double(max(a.count, b.count))
    }

    func without(_ text: String, speaking: Bool, since: TimeInterval) -> String {
        let heard = Self.words(text)
        guard !said.isEmpty, !heard.isEmpty, speaking || since <= Self.after, !Self.always.contains(heard.joined(separator: " ")) else { return text }
        let own = own(heard, speaking)
        if own == 0 { return text }
        if own == heard.count { return "" }
        let left = text.split(whereSeparator: \.isWhitespace).suffix(heard.count - own).joined(separator: " ")
        return heard.count - own == 1 && !Self.always.contains(heard.last!) ? "" : left
    }

    private func own(_ heard: [String], _ speaking: Bool) -> Int {
        var most = 0
        for start in said.indices where heard.prefix(3).contains(where: { Self.same($0, said[start]) }) {
            var at = start, matched = 0, last = start
            for (i, word) in heard.enumerated() {
                guard let near = (at..<min(at + 3, said.count)).first(where: { Self.same(word, said[$0]) }) else { continue }
                (at, last, matched) = (near + 1, near, matched + 1)
                let k = i + 1
                if k > most, k < 4 ? matched == k : Double(matched) >= 0.7 * Double(k), speaking || last >= said.count - 2, k == heard.count || k >= 4 { most = k }
            }
        }
        return most
    }
}
