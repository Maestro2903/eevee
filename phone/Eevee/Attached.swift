import PDFKit
import SwiftUI
import UniformTypeIdentifiers

struct Attached: Identifiable, Equatable {
    enum Kind: Equatable { case picture(UIImage), file(URL) }
    let id = UUID()
    let name: String
    let kind: Kind

    static let most = 8, longest = 60_000

    var picture: UIImage? { if case .picture(let p) = kind { p } else { nil } }

    init(_ picture: UIImage) { (name, kind) = ("Photo", .picture(Self.small(picture))) }

    init?(copying url: URL) {
        let open = url.startAccessingSecurityScopedResource()
        defer { if open { url.stopAccessingSecurityScopedResource() } }
        if UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true, let picture = UIImage(contentsOfFile: url.path) {
            (name, kind) = (url.lastPathComponent, .picture(Self.small(picture)))
            return
        }
        let folder = FileManager.default.temporaryDirectory.appending(path: "attached/\(UUID().uuidString)"), mine = folder.appending(path: url.lastPathComponent)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: url, to: mine)
        } catch { return nil }
        (name, kind) = (url.lastPathComponent, .file(mine))
    }

    static func small(_ picture: UIImage) -> UIImage {
        let long = max(picture.size.width, picture.size.height), scale = min(1, 1568 / max(long, 1)), size = CGSize(width: (picture.size.width * scale).rounded(), height: (picture.size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in picture.draw(in: CGRect(origin: .zero, size: size)) }
    }

    static func jpeg(_ picture: UIImage) -> Data? { [0.8, 0.6, 0.4, 0.2].lazy.compactMap { picture.jpegData(compressionQuality: $0) }.first { $0.count < 700_000 } }

    static func words(in url: URL) -> String? {
        let text: String? = if url.pathExtension.lowercased() == "pdf" { PDFDocument(url: url)?.string } else if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 5_000_000 { try? String(contentsOf: url, encoding: .utf8) } else { nil }
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text.count > longest ? text.prefix(longest) + "\n(The rest was left out.)" : text
    }

    static func tidy() { try? FileManager.default.removeItem(at: FileManager.default.temporaryDirectory.appending(path: "attached")) }
}

struct AttachedRow: View {
    @Binding var items: [Attached]

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                ForEach(items) { one in
                    Group {
                        if let picture = one.picture { Image(uiImage: picture).resizable().scaledToFill().frame(width: 64, height: 64) }
                        else {
                            HStack(spacing: 10) {
                                Icon("document", size: 20).foregroundStyle(.secondary)
                                Text(one.name).font(.ui(14, .medium)).lineLimit(2).multilineTextAlignment(.leading)
                            }
                            .padding(.leading, 14).padding(.trailing, 30).frame(maxWidth: 200, minHeight: 64, maxHeight: 64).background(Color.primary.opacity(0.07))
                        }
                    }
                    .clipShape(.rect(cornerRadius: 16, style: .continuous))
                    .overlay(alignment: .topTrailing) {
                        Button { withAnimation(.quick) { items.removeAll { $0.id == one.id } } } label: {
                            Icon("dismiss", size: 11).foregroundStyle(.white).frame(width: 22, height: 22).background(.black.opacity(0.65), in: .circle).padding(4).contentShape(.rect)
                        }
                        .buttonStyle(Press()).accessibilityLabel("Take off \(one.name)")
                    }
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
                }
            }
            .padding(.horizontal, 12)
        }
        .scrollIndicators(.hidden).padding(.top, 12)
    }
}
