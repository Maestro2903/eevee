import SwiftUI

enum LetterText {
    static func tidy(_ text: String) -> AttributedString {
        linked(unwrapped(text))
    }

    static func unwrapped(_ text: String) -> String {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        let limit = lines.filter { !$0.contains("://") && $0.count <= 80 }.map(\.count).max() ?? 0
        let wrapped = limit >= 55 && !lines.contains { $0.count > 80 && !$0.contains("://") }
        var out: [String] = [], before = ""
        for line in lines {
            if line.count > 3, Set(line).count == 1, "-=_*~".contains(line.first!) { before = ""; continue }
            if line.isEmpty && (out.last ?? "").isEmpty { before = ""; continue }
            let word = line.prefix { !$0.isWhitespace }.count
            if wrapped, !before.isEmpty, !line.isEmpty, !starts(line), !before.hasPrefix(">"), before.count + 1 + word > limit {
                out[out.count - 1] += " " + line
            } else { out.append(line) }
            before = line
        }
        return out.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func starts(_ line: String) -> Bool { line.firstMatch(of: #/^(?:[>•*\-–]|\d{1,2}[.)]\s)/#) != nil }

    static func linked(_ text: String) -> AttributedString {
        var out = AttributedString(), rest = text[...]
        while let found = rest.firstMatch(of: #/([(<\[]\s*)?(https?://[^\s<>\[\]"]+)(\s*[)>\]])?/#) {
            var address = String(found.2), after = found.3.map(String.init) ?? ""
            while let last = address.last, ".,;:!?'".contains(last) || last == ")" && !address.contains("(") {
                address.removeLast()
                after = String(last) + after
            }
            out += AttributedString(rest[..<found.range.lowerBound])
            if let url = URL(string: address), let name = label(url) {
                var link = AttributedString(name)
                link.link = url
                link.underlineStyle = .single
                out += AttributedString((found.1 ?? "").trimmingCharacters(in: .whitespaces)) + link + AttributedString(after.trimmingCharacters(in: .whitespaces))
            } else { out += AttributedString(rest[found.range]) }
            rest = rest[found.range.upperBound...]
        }
        return out + AttributedString(rest)
    }

    static func label(_ url: URL) -> String? {
        guard let host = url.host(), !host.isEmpty else { return nil }
        let site = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host, path = url.path()
        let more = path == "/" ? "" : path, cut = more.count > 28 || url.query() != nil
        return site + (cut ? String(more.prefix(24)) + "…" : more)
    }
}
