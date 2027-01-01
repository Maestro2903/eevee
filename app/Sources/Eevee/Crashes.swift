import Foundation

enum Crashes {
    static let folder = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Logs/DiagnosticReports")

    static func newest(in folder: URL = folder, since: Date = .now.addingTimeInterval(-30 * 86_400)) -> URL? {
        let there = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return there.filter { $0.lastPathComponent.hasPrefix("Eevee-") && $0.pathExtension == "ips" }
            .compactMap { file in (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate).map { (file, $0) } }
            .filter { $0.1 > since }.max { $0.1 < $1.1 }?.0
    }
}
