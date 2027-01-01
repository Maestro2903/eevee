import Foundation

struct OwnVoice {
    static let after = 2.5, tail = 1.1, settling = 3.0
    private static let always: Set<String> = ["stop", "stop it", "cancel", "never mind", "wait", "leave it", "forget it"]
    private static let quick: Set<String> = ["no", "nope", "wait", "stop", "hey", "what", "why", "louder", "quieter", "pause", "next", "skip"]
    private static let names: Set<String> = ["eevee", "evie", "evee", "evy"]
    private static let signs: [(String, String)] = [("%", " percent "), ("$", " dollars "), ("₹", " rupees "), ("€", " euros "), ("£", " pounds "), ("&", " and "), ("+", " plus ")]
    private static let numbers: [String: String] = {
        var all: [String: String] = ["hundred": "00", "thousand": "000", "million": "000000", "lakh": "00000", "crore": "0000000", "point": ""]
        for (n, word) in "zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen".split(separator: " ").enumerated() where word != "one" { all[String(word)] = String(n) }
        for (n, word) in "twenty thirty forty fifty sixty seventy eighty ninety".split(separator: " ").enumerated() { all[String(word)] = String((n + 2) * 10) }
        return all
    }()
    private static let answers: Set<String> = ["yes", "yeah", "yep", "sure", "please", "no", "nope", "dont", "not", "never", "okay"]
    private static let short = ["its": "it", "im": "i", "youre": "you", "youve": "you", "theres": "there", "thats": "that", "whats": "what", "ive": "i", "ill": "i", "gonna": "going", "ok": "okay", "am": "", "pm": ""]
    static func isStop(_ text: String) -> Bool {
        let words = Self.words(text).map(\.word).filter { !["please", "now", "eevee", "evie", "okay", "hey", "that"].contains($0) }
        return ["stop", "stop it", "never mind", "leave it", "wait", "enough", "be quiet", "quiet", "shut up", "stop talking"].contains(words.joined(separator: " "))
    }
    static func counts(_ text: String) -> Bool { words(text).first.map { quick.contains($0.word) || names.contains($0.word) } ?? false || always.contains(words(text).map(\.word).joined(separator: " ")) }

    private var said: [String] = []
    private var first: Date?

    static func words(_ text: String) -> [(word: String, at: String.Index)] {
        var out: [(String, String.Index)] = [], from: String.Index?
        func end(_ to: String.Index) {
            guard let start = from else { return }
            from = nil
            var word = text[start..<to].lowercased().filter { !"'’".contains($0) }
            let digits = word.prefix { $0.isNumber }
            if let n = numbers[word] { word = "#" + n } else if !digits.isEmpty, ["", "am", "pm", "k"].contains(word.dropFirst(digits.count)) { word = "#" + digits }
            word = short[word] ?? word
            if word.hasPrefix("#"), let last = out.last, last.0.hasPrefix("#") {
                let new = String(word.dropFirst()), before = last.0
                let few: Character = before.dropLast().last ?? "0"
                let tens = before.hasSuffix("0") && ("2"..."9").contains(few) && new.count == 1 && new != "0"
                var both = before
                if tens { both.removeLast(); both += new } else if !new.isEmpty { both += "." + new }
                out[out.count - 1].0 = both
            } else if !word.isEmpty { out.append((word, start)) }
        }
        for i in text.indices {
            if text[i].isLetter || text[i].isNumber || "'’".contains(text[i]) && from != nil { from = from ?? i } else { end(i) }
        }
        end(text.endIndex)
        return out
    }

    private static func plain(_ text: String) -> String { signs.reduce(text) { $0.replacingOccurrences(of: $1.0, with: $1.1) } }

    mutating func says(_ text: String) {
        said = (said + Self.words(Self.plain(text)).map(\.word)).suffix(110)
        if first == nil { first = .now }
    }

    static func alike(_ a: [Character], _ b: [Character]) -> Double {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        var row = [Int](repeating: 0, count: b.count + 1)
        for x in a {
            var corner = 0
            for j in 1...b.count { (corner, row[j]) = (row[j], x == b[j - 1] ? corner + 1 : max(row[j], row[j - 1])) }
        }
        return 2 * Double(row[b.count]) / Double(a.count + b.count)
    }

    static func same(_ a: String, _ b: String) -> Bool {
        a == b || a.hasPrefix("#") && b.hasPrefix("#") || min(a.count, b.count) > 3 && abs(a.count - b.count) <= 3 && alike(Array(a), Array(b)) >= 0.76
    }

    func theirs(_ text: String, speaking: Bool, since: TimeInterval) -> String {
        let rest = without(text, speaking: speaking, since: since)
        let words = Self.words(rest).map(\.word)
        guard speaking, let start = words.first, !Self.always.contains(words.joined(separator: " ")), !Self.quick.contains(start), !Self.names.contains(start) else { return rest }
        let settling = first.map { Date.now.timeIntervalSince($0) < Self.settling } ?? false
        return words.count < (settling ? 3 : 2) ? "" : rest
    }

    func without(_ text: String, speaking: Bool, since: TimeInterval) -> String {
        guard !said.isEmpty, speaking || since <= Self.after else { return text }
        let plain = Self.plain(text), found = Self.words(plain), heard = found.map(\.word)
        guard !heard.isEmpty, !Self.always.contains(heard.joined(separator: " ")), !(heard.count == 1 && Self.quick.contains(heard[0]) && !said.suffix(12).contains(heard[0])) else { return text }
        if answers(heard, speaking) { return text }
        let ended = since <= Self.tail
        let window = speaking || ended ? said : said.suffix(24)
        var own = speaking || ended || heard.count > 4 ? own(heard, window, speaking) : 0
        if own < heard.count, !Self.quick.contains(heard.last!), speaking || ended, soundsLike(Array(heard[own...]), window, speaking) { own = heard.count }
        if own == 0 { return text }
        if own == heard.count { return "" }
        let left = String(plain[found[own].at...])
        return heard.count - own == 1 && !Self.quick.contains(heard.last!) ? "" : left
    }

    private func answers(_ heard: [String], _ speaking: Bool) -> Bool { Self.answers.contains(heard[0]) && !said.suffix(40).contains(heard[0]) && (heard.count > 2 || !speaking) }

    private func own(_ heard: [String], _ said: [String], _ speaking: Bool) -> Int {
        var most = 0
        for start in said.indices where heard.prefix(3).contains(where: { Self.same($0, said[start]) }) {
            var at = start, matched = 0, missed = 0, last = start
            for (i, word) in heard.enumerated() {
                let k = i + 1
                if let near = (at..<min(at + 4, said.count)).first(where: { Self.same(word, said[$0]) && (speaking || heard.count > 4 || !word.hasPrefix("#") || word == said[$0]) }) { (at, last, matched, missed) = (near + 1, near, matched + 1, 0) } else {
                    missed += 1
                    if missed > 3 { break }
                }
                if k <= most || missed > 0 && !(k == heard.count && missed == 1 && k > 2 && !Self.quick.contains(word)) { continue }
                let needs = speaking ? k < 3 ? Double(k) : k < 5 ? Double(k - 1) : 0.6 * Double(k) : k < 5 ? Double(k) : 0.75 * Double(k)
                if Double(matched) >= needs, k == heard.count || k >= 3, speaking || k > 4 || last - start < k && last >= said.count - 2 { most = k }
            }
        }
        return most
    }

    private func soundsLike(_ heard: [String], _ said: [String], _ speaking: Bool) -> Bool {
        let words = heard.filter { !$0.hasPrefix("#") }, whole = Array(words.joined()), said = said.filter { !$0.hasPrefix("#") }
        guard heard.count > 1, whole.count > 8 else { return false }
        for size in max(1, words.count - 2)...(words.count + 2) {
            for start in speaking ? Array(0...max(0, said.count - size)) : [max(0, said.count - size)] {
                let part = Array(said[start..<min(start + size, said.count)].joined())
                if abs(Double(part.count - whole.count)) < 0.3 * Double(whole.count), Self.alike(whole, part) > 0.82 { return true }
            }
        }
        return false
    }
}
