import Foundation

enum CommandLength {
    static func says(_ command: String, most: Int, wide: Int) -> String? {
        let lines = command.split(separator: "\n", omittingEmptySubsequences: false)
        let rows = lines.reduce(0) { $0 + max(1, ($1.count + wide - 1) / wide) }
        return rows > most ? "This is longer than what shows (\(lines.count == 1 ? "\(command.count) characters" : "\(lines.count) lines")). Scroll to read all of it." : nil
    }
}
