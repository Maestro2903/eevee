import Charts
import ImageIO
import MapKit
import SwiftUI

#if os(macOS)
import AppKit
typealias WholePicture = NSImage
#else
import UIKit
typealias WholePicture = UIImage
#endif

struct Exhibit: Equatable {
    struct Picture: Equatable, Identifiable {
        let url: URL?, small: URL?, path: String?, title, site: String, link: URL?
        var id: String { path ?? url?.absoluteString ?? title }
    }
    struct Video: Equatable, Identifiable {
        let code: String?, path: String?, title, by: String, picture: URL?
        var id: String { path ?? code ?? title }
    }
    struct Chart: Equatable {
        enum Kind: String { case line, bar, area, pie }
        struct Series: Equatable { let name: String; let values: [Double?] }
        let kind: Kind, unit: String, labels: [String], series: [Series]
    }
    struct Fact: Equatable { let name, value, note: String }
    struct Step: Equatable { let title, text: String }
    struct Place: Equatable, Hashable { let title, address: String }
    struct Link: Equatable { let title: String, url: URL }
    enum Block: Equatable {
        case text(String), pictures([Picture]), videos([Video]), chart(Chart), table(columns: [String], rows: [[String]])
        case facts([Fact]), steps([Step]), places([Place]), choices(ask: String, [String]), code(String, language: String), links([Link])
    }
    let title: String
    let blocks: [Block]

    init(title: String, blocks: [Block]) { (self.title, self.blocks) = (title, blocks) }

    init?(_ data: [String: Any]) {
        title = data["title"] as? String ?? ""
        blocks = (data["blocks"] as? [[String: Any]] ?? []).compactMap(Self.block)
        if blocks.isEmpty { return nil }
    }

    static func web(_ value: Any?) -> URL? { (value as? String).flatMap(URL.init(string:)).flatMap { $0.scheme == "https" && $0.host() != nil ? $0 : nil } }

    private static func block(_ b: [String: Any]) -> Block? {
        let items = b["items"] as? [[String: Any]] ?? []
        func text(_ from: [String: Any], _ key: String) -> String { from[key] as? String ?? "" }
        switch b["type"] as? String {
        case "text": return text(b, "text").isEmpty ? nil : .text(text(b, "text"))
        case "code": return text(b, "text").isEmpty ? nil : .code(text(b, "text"), language: text(b, "language"))
        case "pictures":
            let all = items.compactMap { i -> Picture? in
                let url = web(i["url"]), path = i["path"] as? String
                return url == nil && path == nil ? nil : Picture(url: url, small: web(i["small"]), path: path, title: text(i, "title"), site: text(i, "site"), link: web(i["link"]))
            }
            return all.isEmpty ? nil : .pictures(all)
        case "video":
            let all = items.compactMap { i -> Video? in
                let code = (i["id"] as? String).flatMap { $0.wholeMatch(of: #/[\w-]{11}/#) == nil ? nil : $0 }, path = i["path"] as? String
                return code == nil && path == nil ? nil : Video(code: code, path: path, title: text(i, "title"), by: text(i, "by"), picture: web(i["picture"]))
            }
            return all.isEmpty ? nil : .videos(all)
        case "chart":
            let labels = b["labels"] as? [String] ?? []
            let series = (b["series"] as? [[String: Any]] ?? []).compactMap { s -> Chart.Series? in
                let values = (s["values"] as? [Any] ?? []).map { ($0 as? NSNumber)?.doubleValue }
                return values.count == labels.count ? Chart.Series(name: text(s, "name"), values: values) : nil
            }
            guard let kind = Chart.Kind(rawValue: text(b, "kind")), !labels.isEmpty, !series.isEmpty else { return nil }
            return .chart(Chart(kind: kind, unit: text(b, "unit"), labels: labels, series: series))
        case "table":
            let columns = b["columns"] as? [String] ?? [], rows = (b["rows"] as? [[String]] ?? []).filter { $0.count == columns.count }
            return columns.isEmpty || rows.isEmpty ? nil : .table(columns: columns, rows: rows)
        case "facts": return items.isEmpty ? nil : .facts(items.map { Fact(name: text($0, "name"), value: text($0, "value"), note: text($0, "note")) })
        case "steps": return items.isEmpty ? nil : .steps(items.map { Step(title: text($0, "title"), text: text($0, "text")) })
        case "places": return items.isEmpty ? nil : .places(items.map { Place(title: text($0, "title"), address: text($0, "address")) })
        case "choices": return items.isEmpty ? nil : .choices(ask: text(b, "text"), items.map { text($0, "title") })
        case "links":
            let all = items.compactMap { i in web(i["url"]).map { Link(title: text(i, "title"), url: $0) } }
            return all.isEmpty ? nil : .links(all)
        default: return nil
        }
    }

    static func unlinked(_ text: Any?) -> String {
        let text = text.map { "\($0)" } ?? "", end = text.lastIndex(of: ")").map(text.index(after:)) ?? text.startIndex
        return (String(text[..<end]).replacing(#/!?\[([^\[\]]*)\]\([^)]*\)/#) { String($0.1) } + String(text[end...])).replacing(#/<https?:\/\/([^\/<>\s]+)[^<>\s]*>/#) { String($0.1) }.replacing(#/(?m)^[ \t]*\[[^\]\n]+\]:\s*<?(?:[A-Za-z][A-Za-z0-9+.\-]{0,30}:\/\/|\/\/|www\.|mailto:).*$/#, with: "").replacing(#/[A-Za-z][A-Za-z0-9+.\-]{0,30}:\/\/([^\s\/<>()\[\]"'`]*)[^\s<>()\[\]"'`]*/#) { String($0.1) }
    }

    static func asked(_ input: [String: Any]) -> (data: [String: Any], wrong: [String]) {
        var good: [[String: Any]] = [], wrong: [String] = []
        for (n, block) in (input["blocks"] as? [[String: Any]] ?? []).prefix(14).enumerated() {
            var b = block
            let items = block["items"] as? [[String: Any]] ?? []
            switch block["type"] as? String {
            case "text": b["text"] = unlinked(block["text"])
            case "chart":
                let labels = (block["labels"] as? [Any] ?? []).map { "\($0)" }, series = block["series"] as? [[String: Any]] ?? []
                b["labels"] = labels
                b["series"] = Array(series.prefix(5))
                if b["kind"] == nil { b["kind"] = "bar" }
                if series.isEmpty || series.contains(where: { ($0["values"] as? [Any])?.count != labels.count }) { wrong.append("Block \(n + 1) was left out: every series needs a value for each label."); continue }
            case "table":
                let columns = (block["columns"] as? [Any] ?? []).map { "\($0)" }
                b["columns"] = columns
                b["rows"] = (block["rows"] as? [[Any]] ?? []).prefix(100).map { row in Array((row.map { unlinked($0) } + Array(repeating: "", count: columns.count)).prefix(columns.count)) }
            case "facts": b["items"] = items.map { ["name": $0["title"] ?? "", "value": $0["value"].map { "\($0)" } ?? "", "note": $0["text"] ?? ""] }
            case "places": b["items"] = items.map { ["title": $0["title"] ?? "", "address": $0["text"] ?? ""] }
            case "steps": b["items"] = items.map { ["title": unlinked($0["title"]), "text": unlinked($0["text"])] }
            case "choices": break
            case "code": b["language"] = block["unit"] ?? ""
            default: wrong.append("Block \(n + 1) was left out: that type isn’t possible here."); continue
            }
            if Exhibit(["title": "", "blocks": [b]]) == nil { wrong.append("Block \(n + 1) was left out: it was empty or not complete.") } else { good.append(b) }
        }
        return (["title": String((input["title"] as? String ?? "").prefix(80)), "blocks": good], wrong)
    }

    var plain: String {
        blocks.map { block in
            switch block {
            case .text(let t): t
            case .code(let t, _): t
            case .pictures(let all): all.map { [$0.title, $0.link?.absoluteString ?? $0.path ?? ""].filter { !$0.isEmpty }.joined(separator: "\n") }.joined(separator: "\n\n")
            case .videos(let all): all.map { v in v.title + "\n" + (v.code.map { "https://youtu.be/" + $0 } ?? v.path ?? "") }.joined(separator: "\n\n")
            case .chart(let c): ([(["\u{200B}"] + c.series.map(\.name)).joined(separator: "\t")] + c.labels.indices.map { i in ([c.labels[i]] + c.series.map { $0.values[i].map { $0.formatted(.number.grouping(.never)) } ?? "" }).joined(separator: "\t") }).joined(separator: "\n").replacingOccurrences(of: "\u{200B}", with: "")
            case .table(let columns, let rows): ([columns] + rows).map { $0.joined(separator: "\t") }.joined(separator: "\n")
            case .facts(let all): all.map { [$0.name + ": " + $0.value, $0.note].filter { !$0.isEmpty }.joined(separator: ", ") }.joined(separator: "\n")
            case .steps(let all): all.enumerated().map { "\($0 + 1). \($1.title)" + ($1.text.isEmpty ? "" : "\n\($1.text)") }.joined(separator: "\n")
            case .places(let all): all.map { $0.title + ($0.address.isEmpty ? "" : ", " + $0.address) }.joined(separator: "\n")
            case .choices(let ask, let all): ([ask] + all.map { "- " + $0 }).filter { !$0.isEmpty }.joined(separator: "\n")
            case .links(let all): all.map { $0.title + "\n" + $0.url.absoluteString }.joined(separator: "\n\n")
            }
        }.joined(separator: "\n\n")
    }
}

struct Showing {
    var say: (String) -> Void = { _ in }
    var compose: (String) -> Void = { _ in }
    var openFile: (String) -> Void = { _ in }
    var thumb: (String) -> AnyView = { _ in AnyView(EmptyView()) }
    var broke: (String, String) -> Void = { _, _ in }
}

extension EnvironmentValues {
    @Entry var showing = Showing()
    @Entry var place = Tube.chat
}

enum Size {
    #if os(macOS)
    @MainActor static var text: CGFloat { 15 * Reading.shared.scale }
    @MainActor static var small: CGFloat { 13 * Reading.shared.scale }
    static let side: CGFloat = 16, press: CGFloat = 38, segment: CGFloat = 28
    #else
    static let text: CGFloat = 16, small: CGFloat = 14, side: CGFloat = 16, press: CGFloat = 48, segment: CGFloat = 36
    #endif
}

struct ShownView: View {
    let shown: Exhibit

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(Array(shown.blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .text(let t): Words(text: t).padding(.horizontal, Size.side)
                case .pictures(let all): Pictures(all: all).padding(.horizontal, 8)
                case .videos(let all): VideoTiles(all: all).padding(.horizontal, 8)
                case .chart(let c): ChartBlock(chart: c).padding(.horizontal, Size.side)
                case .table(let columns, let rows): TableBlock(columns: columns, rows: rows)
                case .facts(let all): Facts(all: all).padding(.horizontal, 8)
                case .steps(let all): StepList(all: all).padding(.horizontal, Size.side)
                case .places(let all): Places(all: all).padding(.horizontal, 8)
                case .choices(let ask, let all): Choices(ask: ask, all: all).padding(.horizontal, Size.side)
                case .code(let t, let language): CodeBlock(text: t, language: language).padding(.horizontal, 8)
                case .links(let all): Links(all: all).padding(.horizontal, 8)
                }
            }
        }
        .font(.ui(Size.text)).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 10).padding(.bottom, 14).webLinksOnly()
    }
}

struct Words: View {
    enum Piece: Equatable {
        case head(String, Int), line(String), point(String, depth: Int), number(String, String), quote(String), code(String, String), rule, table([String], [[String]])
    }
    let text: String

    static func pieces(_ text: String) -> [Piece] {
        var out: [Piece] = [], lines = text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false).map(String.init)[...]
        var said: [String] = []
        func close() { if !said.isEmpty { out.append(.line(said.joined(separator: "\n"))); said = [] } }
        func cells(_ row: String) -> [String] { row.trimmingCharacters(in: .init(charactersIn: " |")).components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) } }
        while let raw = lines.popFirst() {
            let line = raw.trimmingCharacters(in: .whitespaces), depth = min(3, raw.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) } / 2)
            if line.isEmpty { close(); continue }
            if line.hasPrefix("```") {
                close()
                var code: [String] = []
                while let next = lines.popFirst(), !next.trimmingCharacters(in: .whitespaces).hasPrefix("```") { code.append(next) }
                out.append(.code(code.joined(separator: "\n"), String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)))
            } else if let m = line.wholeMatch(of: #/(#{1,6})\s+(.+)/#) { close(); out.append(.head(String(m.2), m.1.count)) }
            else if line.wholeMatch(of: #/([-*_])(\s*\1){2,}/#) != nil { close(); out.append(.rule) }
            else if let m = line.wholeMatch(of: #/[-*•+]\s+(.+)/#) { close(); out.append(.point(String(m.1), depth: depth)) }
            else if let m = line.wholeMatch(of: #/(\d{1,3})[.)]\s+(.+)/#) { close(); out.append(.number(String(m.1), String(m.2))) }
            else if line.hasPrefix(">") { close(); out.append(.quote(line.drop { $0 == ">" || $0 == " " }.description)) }
            else if line.contains("|"), let under = lines.first?.trimmingCharacters(in: .whitespaces), under.contains("-"), under.wholeMatch(of: #/[|\s:-]+/#) != nil, cells(line).count > 1 {
                close()
                lines.removeFirst()
                let columns = cells(line)
                var rows: [[String]] = []
                while let next = lines.first, next.contains("|") { rows.append(Array((cells(next) + Array(repeating: "", count: columns.count)).prefix(columns.count))); lines.removeFirst() }
                out.append(.table(columns, rows))
            } else { said.append(line) }
        }
        close()
        return out
    }

    static func isPlain(_ text: String) -> Bool { text.firstMatch(of: #/[*`_#|\[<>]|\n|^\s*([-•+]|\d{1,3}[.)])\s/#) == nil }

    static func inline(_ text: String) -> AttributedString {
        var out = (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
        for run in out.runs { if let link = run.link?.absoluteString, !text.contains("](\(link)"), !text.contains("](<\(link)"), !text.contains("<\(link)>") { out[run.range].link = nil } }
        for run in out.runs where run.inlinePresentationIntent?.contains(.code) == true { out[run.range].font = .system(size: Size.text - 1, design: .monospaced) }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(Self.pieces(text).enumerated()), id: \.offset) { i, piece in
                switch piece {
                case .head(let t, let level): Text(Self.inline(t)).font(.ui(level < 3 ? Size.text + 2 : Size.text, .semibold)).padding(.top, i == 0 ? 0 : 6)
                case .line(let t): Text(Self.inline(t))
                case .point(let t, let depth): row { Text("•").foregroundStyle(.secondary) } text: { Text(Self.inline(t)) }.padding(.leading, CGFloat(depth) * 16)
                case .number(let n, let t): row { Text(n + ".").foregroundStyle(.secondary).monospacedDigit() } text: { Text(Self.inline(t)) }
                case .quote(let t): Text(Self.inline(t)).foregroundStyle(.secondary).padding(.leading, 14).overlay(alignment: .leading) { Capsule().fill(Color.hairline).frame(width: 2) }
                case .code(let t, let language): CodeBlock(text: t, language: language)
                case .rule: Rectangle().fill(Color.hairline).frame(height: 1).padding(.vertical, 4)
                case .table(let columns, let rows): TableBlock(columns: columns, rows: rows, side: 0)
                }
            }
        }
        .lineSpacing(4).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        .webLinksOnly()
    }

    private func row(@ViewBuilder _ mark: () -> some View, @ViewBuilder text: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) { mark().frame(minWidth: 12, alignment: .trailing); text() }
    }
}

@MainActor @Observable final class WebPictures {
    static let shared = WebPictures()
    enum State { case loading, here(WholePicture), gone }
    private var kept: [String: State] = [:]
    @ObservationIgnored private var order: [String] = []
    @ObservationIgnored private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        (c.httpCookieAcceptPolicy, c.httpShouldSetCookies, c.timeoutIntervalForRequest) = (.never, false, 20)
        c.urlCache = URLCache(memoryCapacity: 0, diskCapacity: 0)
        c.httpMaximumConnectionsPerHost = 4
        c.timeoutIntervalForResource = 60
        return URLSession(configuration: c, delegate: SecureOnly(), delegateQueue: nil)
    }()

    private final class SecureOnly: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest: URLRequest) async -> URLRequest? { newRequest.url?.scheme == "https" ? newRequest : nil }
    }

    static func key(_ url: URL, _ size: Int) -> String { "\(size) \(url.absoluteString)" }
    func of(_ url: URL?, _ size: Int) -> State? { url.flatMap { kept[Self.key($0, size)] } }

    func want(_ url: URL, _ size: Int, or spare: URL? = nil) async {
        let key = Self.key(url, size)
        if case .gone? = kept[key] { kept[key] = nil }
        guard kept[key] == nil else { return }
        kept[key] = .loading
        order.append(key)
        var found = await fetch(url, size)
        if found == nil, let spare { found = await fetch(spare, size) }
        withAnimation(.easeOut(duration: 0.25)) { kept[key] = found.map { .here($0) } ?? .gone }
        while order.count > 80 { kept[order.removeFirst()] = nil }
    }

    nonisolated static let most = 25_000_000

    private func fetch(_ url: URL, _ size: Int) async -> WholePicture? {
        var ask = URLRequest(url: url)
        ask.setValue("image/*", forHTTPHeaderField: "Accept")
        ask.setValue("Eevee (https://github.com/Maestro2903/eevee)", forHTTPHeaderField: "User-Agent")
        guard let (file, reply) = try? await session.download(for: ask) else { return nil }
        defer { try? FileManager.default.removeItem(at: file) }
        guard (reply as? HTTPURLResponse).map({ 200..<300 ~= $0.statusCode }) ?? true, let bytes = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, bytes <= Self.most else { return nil }
        return await Task.detached(priority: .userInitiated) { Self.drawn(file, size) }.value
    }

    nonisolated static func drawn(_ file: URL, _ size: Int) -> WholePicture? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: size] as CFDictionary)
        else { return nil }
        #if os(macOS)
        return NSImage(cgImage: image, size: .init(width: image.width, height: image.height))
        #else
        return UIImage(cgImage: image)
        #endif
    }
}

struct WebPicture: View {
    let url: URL?
    var spare: URL?
    var size = 900
    var whole = false

    var body: some View {
        ZStack {
            switch WebPictures.shared.of(url, size) {
            case .here(let image):
                #if os(macOS)
                fitted(Image(nsImage: image))
                #else
                fitted(Image(uiImage: image))
                #endif
            case .gone: Icon("image", size: 24).foregroundStyle(.tertiary).frame(maxWidth: .infinity, maxHeight: .infinity)
            default: Color.primary.opacity(0.06)
            }
        }
        .task(id: url) { if let url { await WebPictures.shared.want(url, size, or: spare) } }
    }

    @ViewBuilder private func fitted(_ image: Image) -> some View {
        if whole { image.resizable().scaledToFit().transition(.opacity) } else { Color.clear.overlay { image.resizable().scaledToFill() }.clipped().transition(.opacity) }
    }
}

private struct Pictures: View {
    let all: [Exhibit.Picture]
    @State private var open: Int?
    @State private var width: CGFloat = 600

    var body: some View {
        let columns = all.count == 1 ? 1 : all.count == 2 || all.count == 4 || width < 420 ? 2 : 3
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: columns), spacing: 6) {
            ForEach(Array(all.enumerated()), id: \.offset) { i, one in
                Button { open = i } label: {
                    Color.primary.opacity(0.05).aspectRatio(columns == 1 ? 1.6 : 1.2, contentMode: .fit).overlay { Self.look(one, 900) }
                        .clipShape(.rect(cornerRadius: 12, style: .continuous)).contentShape(.rect)
                }
                .buttonStyle(Press()).accessibilityLabel(one.title.isEmpty ? "Picture \(i + 1)" : one.title)
                #if os(macOS)
                .help(one.title)
                #endif
            }
        }
        .frame(maxWidth: all.count == 1 ? 560 : .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        #if os(macOS)
        .sheet(item: .init { open.map(Spot.init) } set: { open = $0?.id }) { PictureViewer(all: all, at: $0.id).frame(minWidth: 720, idealWidth: 940, minHeight: 520, idealHeight: 680) }
        #else
        .fullScreenCover(item: .init { open.map(Spot.init) } set: { open = $0?.id }) { PictureViewer(all: all, at: $0.id) }
        #endif
    }

    private struct Spot: Identifiable { let id: Int }

    @ViewBuilder static func look(_ one: Exhibit.Picture, _ size: Int, whole: Bool = false) -> some View {
        if let path = one.path { FilePicture(path: path) } else { WebPicture(url: size <= 900 ? one.small ?? one.url : one.url, spare: size <= 900 ? one.url : one.small, size: size, whole: whole) }
    }
}

private struct FilePicture: View {
    let path: String
    @Environment(\.showing) private var showing
    var body: some View { showing.thumb(path) }
}

private struct PictureViewer: View {
    let all: [Exhibit.Picture]
    @State var at: Int
    @Environment(\.dismiss) private var dismiss
    @Environment(\.showing) private var showing

    private var one: Exhibit.Picture { all[at] }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(one.title).font(.ui(Size.text, .medium)).lineLimit(1)
                    if !one.site.isEmpty { Text(one.site).font(.ui(Size.small)).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer(minLength: 8)
                if let path = one.path { round("open", "Open") { dismiss(); showing.openFile(path) } }
                if let link = one.link { SwiftUI.Link(destination: link) { Icon("globe", size: 18).frame(width: 40, height: 40).background(Color.primary.opacity(0.08), in: .circle).contentShape(.circle) }.buttonStyle(Press()).accessibilityLabel("Open its page") }
                round("dismiss", "Close") { dismiss() }
                    #if os(macOS)
                    .keyboardShortcut(.cancelAction)
                    #endif
            }
            .padding(14)
            ZStack {
                #if os(macOS)
                Pictures.look(one, 2400, whole: true).id(at).transition(.opacity)
                #else
                TabView(selection: $at) { ForEach(all.indices, id: \.self) { i in Zoomed { Pictures.look(all[i], 2400, whole: true) }.tag(i) } }.tabViewStyle(.page(indexDisplayMode: .never))
                #endif
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity).animation(.easeOut(duration: 0.2), value: at)
            #if os(macOS)
            .overlay(alignment: .leading) { if at > 0 { round("chevron_left", "Previous") { at -= 1 }.keyboardShortcut(.leftArrow, modifiers: []).padding(14) } }
            .overlay(alignment: .trailing) { if at < all.count - 1 { round("chevron_right", "Next") { at += 1 }.keyboardShortcut(.rightArrow, modifiers: []).padding(14) } }
            #endif
        }
        .padding(.bottom, 12).background(Color.page)
    }

    private func round(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Icon(icon, size: 18).frame(width: 40, height: 40).background(Color.primary.opacity(0.08), in: .circle).contentShape(.circle) }
            .buttonStyle(Press()).accessibilityLabel(label)
    }
}

private struct Zoomed<Content: View>: View {
    @ViewBuilder let content: Content
    @State private var scale: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1

    var body: some View {
        content.scaleEffect(max(1, scale * pinch))
            .gesture(MagnifyGesture().updating($pinch) { now, was, _ in was = now.magnification }.onEnded { scale = min(5, max(1, scale * $0.magnification)) })
            .onTapGesture(count: 2) { withAnimation(.spring(duration: 0.35)) { scale = scale > 1 ? 1 : 2.4 } }
    }
}

private struct VideoTiles: View {
    let all: [Exhibit.Video]
    @State private var width: CGFloat = 0

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(maximum: 560), spacing: 10, alignment: .topLeading), count: all.count > 1 && width > 560 ? 2 : 1), alignment: .leading, spacing: 14) { ForEach(all) { VideoTile(video: $0) } }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}

private struct VideoTile: View {
    let video: Exhibit.Video
    @State private var id = UUID()
    @Environment(\.showing) private var showing
    @Environment(\.place) private var place
    private let tube = Tube.shared

    private var playing: Bool { tube.isMine(video.code, place, id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Color.black.aspectRatio(16 / 9, contentMode: .fit)
                .overlay {
                    if playing { TubePlayer() } else {
                        Button { if let code = video.code { tube.play(code, in: place, id) } else if let path = video.path { showing.openFile(path) } } label: {
                            ZStack {
                                if let path = video.path { showing.thumb(path) } else { WebPicture(url: video.picture) }
                                Icon("play_filled", size: 24).foregroundStyle(.white).offset(x: 1.5).frame(width: 56, height: 56).background(.black.opacity(0.55), in: .circle)
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(Press()).accessibilityLabel("Play \(video.title)")
                    }
                }
                .clipShape(.rect(cornerRadius: 12, style: .continuous))
                .onChange(of: tube.isFree(video.code, place), initial: true) { _, free in if free, let code = video.code { tube.play(code, in: place, id) } }
                .onDisappear { tube.stop(id) }
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(video.title).font(.ui(Size.text, .medium)).lineLimit(2)
                    if !video.by.isEmpty { Text(video.by).font(.ui(Size.small)).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer(minLength: 0)
                if let code = video.code { outside(code) }
            }
            .padding(.horizontal, 8)
        }
    }

    private func leave(_ code: String, _ open: @escaping (URL) -> Void) {
        Task {
            let at = playing ? await tube.seconds() : 0
            tube.stop(id)
            open(Tube.link(code, at: at))
        }
    }

    @ViewBuilder private func outside(_ code: String) -> some View {
        #if os(macOS)
        BrowserMenu { app in leave(code) { url in NSWorkspace.shared.open([url], withApplicationAt: app, configuration: .init()) } }
        #else
        Button { leave(code) { UIApplication.shared.open($0) } } label: { Icon("arrow_up_right", size: 16).foregroundStyle(.secondary).frame(width: 32, height: 32).contentShape(.rect) }
            .buttonStyle(Press()).accessibilityLabel("Open on YouTube")
        #endif
    }
}

#if os(macOS)
enum Browsers {
    static func all(_ own: String? = Bundle.main.bundleIdentifier) -> [URL] {
        let work = NSWorkspace.shared, page = URL(string: "https://www.youtube.com")!, usual = work.urlForApplication(toOpen: page)
        let pages = Set(work.urlsForApplications(toOpen: .html).map(\.standardizedFileURL))
        var seen: Set<String> = []
        return ([usual].compactMap { $0 } + work.urlsForApplications(toOpen: page).filter { pages.contains($0.standardizedFileURL) && opensPages($0) })
            .filter { app in Bundle(url: app)?.bundleIdentifier.map { $0 != own && seen.insert($0).inserted } ?? false }
    }

    private static func opensPages(_ app: URL) -> Bool {
        let all = Bundle(url: app)?.infoDictionary?["CFBundleURLTypes"] as? [[String: Any]] ?? []
        let schemes = Set(all.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] })
        return schemes.isSuperset(of: ["http", "https"]) && ["/Applications/", "/System/", FileManager.default.homeDirectoryForCurrentUser.path + "/Applications/"].contains { app.path.hasPrefix($0) }
    }

    static func name(_ app: URL) -> String { FileManager.default.displayName(atPath: app.path).replacing(#/\.app$/#, with: "") }
}

private struct BrowserMenu: View {
    let open: (URL) -> Void
    @State private var all: [URL] = []

    var body: some View {
        Group {
            if all.count == 1, let only = all.first { Button { open(only) } label: { icon }.buttonStyle(Press()) } else {
                Menu {
                    ForEach(all, id: \.self) { app in
                        Button { open(app) } label: { Label { Text(Browsers.name(app)) } icon: { Image(nsImage: Self.small(app)) } }
                    }
                } label: { icon }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().disabled(all.isEmpty)
            }
        }
        .help("Open in a browser").accessibilityLabel("Open in a browser").task { all = Browsers.all() }
    }

    private var icon: some View { Icon("globe", size: 16).foregroundStyle(.secondary).frame(width: 32, height: 32).contentShape(.rect) }

    private static func small(_ app: URL) -> NSImage {
        let image = NSWorkspace.shared.icon(forFile: app.path)
        image.size = NSSize(width: 16, height: 16)
        return image
    }
}
#endif

enum Ink {
    static let series: [Color] = [of(0x6E4FC6, 0x8B68E6), of(0x2A9BC9, 0x38A8DE), of(0xC2408F, 0xD9569B), of(0x4A6FD8, 0x4C78E8), of(0xB98A00, 0xB39128), .gray]
    static let hex: [(light: String, dark: String)] = [("#6E4FC6", "#8B68E6"), ("#2A9BC9", "#38A8DE"), ("#C2408F", "#D9569B"), ("#4A6FD8", "#4C78E8"), ("#B98A00", "#B39128"), ("#8E8C99", "#8E8C99")]

    private static func of(_ light: UInt32, _ dark: UInt32) -> Color {
        #if os(macOS)
        Color(nsColor: .init(name: nil) { let c = $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light; return .init(red: CGFloat(c >> 16 & 255) / 255, green: CGFloat(c >> 8 & 255) / 255, blue: CGFloat(c & 255) / 255, alpha: 1) })
        #else
        Color(uiColor: .init { let c = $0.userInterfaceStyle == .dark ? dark : light; return .init(red: CGFloat(c >> 16 & 255) / 255, green: CGFloat(c >> 8 & 255) / 255, blue: CGFloat(c & 255) / 255, alpha: 1) })
        #endif
    }
}

enum Amount {
    private static let before: Set<String> = ["$", "€", "£", "₹", "¥", "US$", "Rs", "Rs."]

    static func text(_ value: Double, _ unit: String, short: Bool = false) -> String {
        let big = abs(value) >= (short ? 10_000 : 10_000_000)
        let number = big ? value.formatted(.number.notation(.compactName).precision(.significantDigits(1...4))) : value.formatted(.number.precision(.fractionLength(0...(abs(value) < 10 ? 2 : abs(value) < 1000 ? 1 : 0))))
        if unit.isEmpty { return number }
        if before.contains(unit) { return value < 0 ? "−" + unit + number.dropFirst() : unit + number }
        return unit == "%" || unit.hasPrefix("°") ? number + unit : short ? number : number + " " + unit
    }
}

struct ChartBlock: View {
    let chart: Exhibit.Chart
    @State private var at: Int?
    @State private var name: String?

    private struct Dot: Identifiable { let id: Int; let place: Int; let label, series: String; let value: Double }

    private var dots: [Dot] {
        var out: [Dot] = []
        for (s, one) in chart.series.enumerated() { for (i, v) in one.values.enumerated() { if let v { out.append(Dot(id: s * 1000 + i, place: i, label: chart.labels[i], series: named(s), value: v)) } } }
        return out
    }
    private func named(_ i: Int) -> String { let n = chart.series[i].name; return n.isEmpty ? "Series \(i + 1)" : chart.series[..<i].contains { $0.name == n } ? n + " \(i + 1)" : n }
    private var names: [String] { chart.series.indices.map(named) }
    private var many: Bool { chart.series.count > 1 }
    private var lying: Bool { chart.kind == .bar && (chart.labels.contains { $0.count > 9 } || chart.labels.count > 8) }
    private var thick: CGFloat { min(28, max(6, 210 / CGFloat(chart.labels.count * chart.series.count))) }
    private var told: Bool { chart.kind == .bar && chart.labels.count * chart.series.count <= 10 }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if chart.kind == .pie { pie } else {
                HStack(spacing: 14) {
                    if many { ForEach(Array(names.enumerated()), id: \.offset) { i, n in HStack(spacing: 6) { Circle().fill(Ink.series[i]).frame(width: 9, height: 9); Text(n).lineLimit(1) } } }
                    else if !chart.unit.isEmpty, !Amount.text(1, chart.unit, short: true).contains(chart.unit) { Text(chart.unit) }
                    Spacer(minLength: 0)
                }
                .font(.ui(Size.small)).foregroundStyle(.secondary)
                plot
            }
        }
        .accessibilityElement(children: .contain).accessibilityLabel(spoken)
    }

    private var spoken: String {
        chart.series.indices.map { s in named(s) + ": " + zip(chart.labels, chart.series[s].values).prefix(12).compactMap { l, v in v.map { "\(l) \(Amount.text($0, chart.unit))" } }.joined(separator: ", ") }.joined(separator: ". ")
    }

    private var pie: some View {
        let one = chart.series[0], whole = max(one.values.compactMap(\.self).reduce(0, +), .leastNonzeroMagnitude)
        return HStack(spacing: 24) {
            Chart(Array(one.values.enumerated()), id: \.offset) { i, v in
                SectorMark(angle: .value(chart.labels[i], v ?? 0), innerRadius: .ratio(0.62), angularInset: 1.5).cornerRadius(4).foregroundStyle(Ink.series[min(i, 5)])
            }
            .chartLegend(.hidden).frame(width: 150, height: 150).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 10) {
                ForEach(chart.labels.indices, id: \.self) { i in
                    HStack(spacing: 8) {
                        Circle().fill(Ink.series[min(i, 5)]).frame(width: 9, height: 9)
                        Text(chart.labels[i]).lineLimit(2)
                        Spacer(minLength: 8)
                        Text(((one.values[i] ?? 0) / whole).formatted(.percent.precision(.fractionLength(0)))).fontWeight(.medium).monospacedDigit()
                    }
                }
            }
            .font(.ui(Size.small + 1)).frame(maxWidth: 300)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var step: Int { max(1, Int((Double(chart.labels.count) / 6).rounded(.up))) }

    private var plot: some View {
        Chart {
            ForEach(dots) { d in
                switch chart.kind {
                case .bar:
                    if lying {
                        BarMark(x: .value("Amount", d.value), y: .value("What", String(d.place)), height: .fixed(many ? 14 : 18))
                            .foregroundStyle(by: .value("Series", d.series)).position(by: .value("Series", d.series), span: .fixed(CGFloat(chart.series.count) * (many ? 16 : 18))).cornerRadius(4)
                            .annotation(position: d.value < 0 ? .leading : .trailing, spacing: 5) { if told { mark(d) } }
                    } else {
                        BarMark(x: .value("What", String(d.place)), y: .value("Amount", d.value), width: .fixed(thick))
                            .foregroundStyle(by: .value("Series", d.series)).position(by: .value("Series", d.series), span: .fixed(CGFloat(chart.series.count) * (thick + 2))).cornerRadius(4)
                            .annotation(position: d.value < 0 ? .bottom : .top, spacing: 4) { if told { mark(d) } }
                    }
                default:
                    if chart.kind == .area {
                        AreaMark(x: .value("When", d.place), y: .value("Amount", d.value), series: .value("Series", d.series), stacking: .unstacked)
                            .foregroundStyle(by: .value("Series", d.series)).opacity(0.16)
                    }
                    LineMark(x: .value("When", d.place), y: .value("Amount", d.value), series: .value("Series", d.series))
                        .foregroundStyle(by: .value("Series", d.series)).lineStyle(.init(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    if chart.labels.count == 1 || at == d.place {
                        PointMark(x: .value("When", d.place), y: .value("Amount", d.value)).foregroundStyle(by: .value("Series", d.series)).symbolSize(60)
                    }
                }
            }
            if let at, chart.kind != .bar { RuleMark(x: .value("When", at)).foregroundStyle(Color.primary.opacity(0.2)).lineStyle(.init(lineWidth: 1)).annotation(position: .top, spacing: 4, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) { tip(at) } }
        }
        .chartForegroundStyleScale(domain: names, range: Array(Ink.series.prefix(names.count)))
        .chartLegend(.hidden)
        .modifier(Axes(chart: chart, lying: lying, told: told, step: step))
        .chartXSelection(value: chart.kind == .bar ? .constant(nil) : .init { at } set: { at = $0.map { min(max($0, 0), chart.labels.count - 1) } })
        .overlay(alignment: .top) { if let name, let i = Int(name), chart.kind == .bar, !told { tip(i).offset(y: -4).allowsHitTesting(false) } }
        .modifier(Pointed(name: $name, on: chart.kind == .bar && !told, lying: lying))
        .frame(height: lying ? CGFloat(chart.labels.count) * (many ? 16 * CGFloat(chart.series.count) + 14 : 30) + 26 : 220)
        .frame(maxWidth: chart.kind == .bar ? 600 : .infinity, alignment: .leading)
    }

    private func mark(_ d: Dot) -> some View { Text(Amount.text(d.value, chart.unit, short: true)).font(.ui(12, .medium)).foregroundStyle(.secondary).monospacedDigit() }

    private func tip(_ i: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(chart.labels[i]).foregroundStyle(.secondary)
            ForEach(chart.series.indices, id: \.self) { s in
                if let v = chart.series[s].values[i] {
                    HStack(spacing: 6) {
                        if many { Circle().fill(Ink.series[s]).frame(width: 8, height: 8); Text(named(s)) }
                        Text(Amount.text(v, chart.unit)).fontWeight(.semibold).monospacedDigit()
                    }
                }
            }
        }
        .font(.ui(Size.small)).padding(.horizontal, 11).padding(.vertical, 8).background(Color.page, in: .rect(cornerRadius: 10, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.hairline) }.fixedSize()
    }

    private struct Axes: ViewModifier {
        let chart: Exhibit.Chart, lying: Bool, told: Bool, step: Int

        private func name(_ value: AxisValue) -> String {
            guard let i = value.as(Int.self) ?? value.as(String.self).flatMap(Int.init), chart.labels.indices.contains(i) else { return "" }
            return chart.labels[i]
        }

        func body(content: Content) -> some View {
            if lying {
                content.chartXAxis { if !told { amounts } }.chartYScale(domain: chart.labels.indices.map(String.init))
                    .chartYAxis { AxisMarks(position: .leading, values: chart.labels.indices.map(String.init)) { v in AxisValueLabel { Text(name(v)).font(.ui(13)).foregroundStyle(Color.ink).lineLimit(1).frame(maxWidth: 150, alignment: .trailing) } } }
            } else if chart.kind == .bar {
                content.chartYAxis { if !told { amounts } }.chartXScale(domain: chart.labels.indices.map(String.init))
                    .chartXAxis { AxisMarks(values: chart.labels.indices.map(String.init)) { v in AxisValueLabel { Text(name(v)).font(.ui(12)).foregroundStyle(Color.ink.opacity(0.66)) } } }
            } else {
                content.chartYAxis { amounts }.chartXScale(domain: 0...max(1, chart.labels.count - 1), range: .plotDimension(padding: 20))
                    .chartXAxis { AxisMarks(values: spots) { v in AxisValueLabel(anchor: .top) { Text(name(v)).font(.ui(12)).foregroundStyle(Color.ink.opacity(0.66)).fixedSize() } } }
            }
        }

        private var spots: [Int] {
            let last = chart.labels.count - 1, all = Array(stride(from: 0, through: last, by: step))
            return all.last == last || last < 1 ? all : (last - (all.last ?? 0) < step / 2 + 1 && all.count > 2 ? Array(all.dropLast()) : all) + [last]
        }

        @AxisContentBuilder private var amounts: some AxisContent {
            AxisMarks(values: .automatic(desiredCount: 4)) { v in
                AxisGridLine(stroke: .init(lineWidth: 0.75)).foregroundStyle(Color.primary.opacity(0.1))
                AxisValueLabel { if let n = v.as(Double.self) { Text(Amount.text(n, chart.unit, short: true)).font(.ui(12)).foregroundStyle(Color.ink.opacity(0.66)).monospacedDigit() } }
            }
        }
    }

    private struct Pointed: ViewModifier {
        @Binding var name: String?
        let on: Bool, lying: Bool

        func body(content: Content) -> some View {
            if !on { content } else if lying { content.chartYSelection(value: $name) } else { content.chartXSelection(value: $name) }
        }
    }
}

struct TableBlock: View {
    let columns: [String], rows: [[String]]
    var side = Size.side
    @State private var copied = false

    private static func isNumber(_ text: String) -> Bool { text.isEmpty || text.wholeMatch(of: #/[-−+~]?\s*[$€£₹¥]?\s*[\d.,]+\s*(%|[A-Za-z°\/]{0,8})?/#) != nil }

    var body: some View {
        let right = columns.indices.map { c in c > 0 && rows.contains { !$0[c].isEmpty } && rows.allSatisfy { Self.isNumber($0[c]) } }
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .topLeading, horizontalSpacing: 22, verticalSpacing: 0) {
                GridRow {
                    ForEach(columns.indices, id: \.self) { c in
                        Text(columns[c]).font(.ui(Size.small, .medium)).foregroundStyle(.secondary).gridColumnAlignment(right[c] ? .trailing : .leading)
                    }
                }
                .padding(.bottom, 8)
                ForEach(rows.indices, id: \.self) { r in
                    Rectangle().fill(Color.hairline).frame(height: 1).gridCellUnsizedAxes(.horizontal)
                    GridRow {
                        ForEach(columns.indices, id: \.self) { c in
                            Text(Words.inline(rows[r][c])).fontWeight(c == 0 ? .medium : .regular).monospacedDigit().lineSpacing(2)
                                .frame(maxWidth: 260, alignment: right[c] ? .topTrailing : .topLeading).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.vertical, 9)
                }
            }
            .font(.ui(Size.text - 0.5)).textSelection(.enabled).padding(.horizontal, side)
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal).webLinksOnly()
    }
}

extension View {
    func webLinksOnly() -> some View { environment(\.openURL, OpenURLAction { ["http", "https"].contains($0.scheme?.lowercased()) ? .systemAction : .discarded }) }
}

private struct Facts: View {
    let all: [Exhibit.Fact]

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 130, maximum: 320), spacing: 6)], spacing: 6) {
            ForEach(all.indices, id: \.self) { i in
                VStack(alignment: .leading, spacing: 3) {
                    Text(all[i].name).font(.ui(Size.small)).foregroundStyle(.secondary).lineLimit(2)
                    Text(all[i].value).font(.ui(22, .semibold)).tracking(-0.3).lineLimit(1).minimumScaleFactor(0.6)
                    if !all[i].note.isEmpty { Text(all[i].note).font(.ui(Size.small)).foregroundStyle(.secondary).lineLimit(2) }
                }
                .padding(13).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Color.primary.opacity(0.05), in: .rect(cornerRadius: 12, style: .continuous)).accessibilityElement(children: .combine)
            }
        }
    }
}

private struct StepList: View {
    let all: [Exhibit.Step]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(all.indices, id: \.self) { i in
                HStack(alignment: .top, spacing: 13) {
                    Text(String(i + 1)).font(.ui(Size.small, .semibold)).foregroundStyle(Color.marker).monospacedDigit().frame(width: 26, height: 26).background(Color.soft, in: .circle)
                    VStack(alignment: .leading, spacing: 4) {
                        if !all[i].title.isEmpty { Text(Words.inline(all[i].title)).fontWeight(.medium).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
                        if !all[i].text.isEmpty { Words(text: all[i].text).foregroundStyle(all[i].title.isEmpty ? .primary : .secondary) }
                    }
                    .padding(.top, 3)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

private struct Places: View {
    let all: [Exhibit.Place]
    @State private var found: [Exhibit.Place: MKMapItem] = [:]
    @State private var view = MapCameraPosition.automatic

    var body: some View {
        VStack(spacing: 6) {
            if !found.isEmpty {
                Map(position: $view) { ForEach(all.filter { found[$0] != nil }, id: \.self) { place in Marker(place.title, coordinate: Self.spot(found[place]!)).tint(Color.marker) } }
                    .mapStyle(.standard(pointsOfInterest: .excludingAll)).frame(height: 230).clipShape(.rect(cornerRadius: 12, style: .continuous)).transition(.opacity)
            }
            ForEach(Array(all.enumerated()), id: \.offset) { _, place in
                Button { open(place) } label: {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(place.title).fontWeight(.medium).lineLimit(1)
                            if !place.address.isEmpty { Text(place.address).font(.ui(Size.small)).foregroundStyle(.secondary).lineLimit(2) }
                        }
                        Spacer(minLength: 0)
                        Icon("arrow_up_right", size: 16).foregroundStyle(.secondary)
                    }
                    .multilineTextAlignment(.leading).padding(.horizontal, 10).padding(.vertical, 7).contentShape(.rect)
                }
                .buttonStyle(Press()).accessibilityHint("Opens Maps")
            }
        }
        .task(id: all) {
            for place in all where found[place] == nil {
                let ask = MKLocalSearch.Request()
                ask.naturalLanguageQuery = [place.title, place.address].filter { !$0.isEmpty }.joined(separator: ", ")
                let item = try? await MKLocalSearch(request: ask).start().mapItems.first
                if Task.isCancelled { return }
                if let item { withAnimation(.easeOut(duration: 0.3)) { found[place] = item } }
            }
            withAnimation(.easeInOut(duration: 0.5)) { view = .automatic }
        }
    }

    private static func spot(_ item: MKMapItem) -> CLLocationCoordinate2D {
        if #available(macOS 26, iOS 26, *) { item.location.coordinate } else { item.placemark.coordinate }
    }

    private func open(_ place: Exhibit.Place) {
        if let item = found[place] { item.openInMaps(); return }
        var link = URLComponents(string: "https://maps.apple.com/")!
        link.queryItems = [.init(name: "q", value: [place.title, place.address].filter { !$0.isEmpty }.joined(separator: ", "))]
        guard let url = link.url else { return }
        #if os(macOS)
        NSWorkspace.shared.open(url)
        #else
        UIApplication.shared.open(url)
        #endif
    }
}

private struct Choices: View {
    let ask: String, all: [String]
    @State private var chosen: Int?
    @Environment(\.showing) private var showing

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !ask.isEmpty { Text(ask).fixedSize(horizontal: false, vertical: true) }
            Flow(spacing: 8) {
                ForEach(all.indices, id: \.self) { i in
                    Button { chosen = i; showing.say(all[i]) } label: {
                        Text(all[i]).font(.ui(Size.text - 0.5, .medium)).foregroundStyle(chosen == i ? Color.onMarker : .marker).lineLimit(2).multilineTextAlignment(.leading)
                            .padding(.horizontal, 15).padding(.vertical, 9).background(chosen == i ? Color.marker : .soft, in: .rect(cornerRadius: 18, style: .continuous)).contentShape(.rect(cornerRadius: 18))
                    }
                    .buttonStyle(Press())
                }
            }
        }
    }
}

struct Flow: Layout {
    var spacing: CGFloat = 8

    private func rows(_ width: CGFloat, _ all: Subviews) -> [(at: CGPoint, size: CGSize)] {
        var x: CGFloat = 0, y: CGFloat = 0, tall: CGFloat = 0
        return all.map { one in
            let size = one.sizeThatFits(.init(width: width, height: nil))
            if x > 0, x + size.width > width { (x, y, tall) = (0, y + tall + spacing, 0) }
            defer { x += size.width + spacing; tall = max(tall, size.height) }
            return (CGPoint(x: x, y: y), size)
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let all = rows(proposal.width ?? .infinity, subviews)
        return CGSize(width: all.map { $0.at.x + $0.size.width }.max() ?? 0, height: all.map { $0.at.y + $0.size.height }.max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (one, spot) in zip(subviews, rows(bounds.width, subviews)) { one.place(at: CGPoint(x: bounds.minX + spot.at.x, y: bounds.minY + spot.at.y), proposal: .init(spot.size)) }
    }
}

struct CodeBlock: View {
    let text: String, language: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack { Text(language.isEmpty ? "Code" : language).font(.ui(Size.small)).foregroundStyle(.secondary); Spacer(); CopyMark(text: text) }.padding(.leading, 13).padding(.trailing, 5).frame(height: 38)
            ScrollView(.horizontal, showsIndicators: false) {
                Text(text).font(.system(size: Size.text - 2, design: .monospaced)).lineSpacing(4).textSelection(.enabled).fixedSize().padding(.horizontal, 13).padding(.bottom, 13)
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        }
        .background(Color.primary.opacity(0.05), in: .rect(cornerRadius: 12, style: .continuous))
    }
}

struct CopyMark: View {
    let text: String
    @State private var copied = false

    var body: some View {
        Button {
            #if os(macOS)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            #else
            UIPasteboard.general.string = text
            #endif
            copied = true
        } label: { Icon(copied ? "checkmark" : "copy", size: 16).foregroundStyle(.secondary).frame(width: 32, height: 32).contentShape(.rect) }
        .buttonStyle(Press()).accessibilityLabel(copied ? "Copied" : "Copy")
        .task(id: copied) { if copied { try? await Task.sleep(for: .seconds(1.5)); copied = false } }
    }
}

private struct Links: View {
    let all: [Exhibit.Link]

    var body: some View {
        VStack(spacing: 2) {
            ForEach(all.indices, id: \.self) { i in
                SwiftUI.Link(destination: all[i].url) {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(all[i].title).fontWeight(.medium).lineLimit(1)
                            Text((all[i].url.host() ?? "").replacing(#/^www\./#, with: "")).font(.ui(Size.small)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Icon("arrow_up_right", size: 16).foregroundStyle(.secondary)
                    }
                    .foregroundStyle(Color.ink).padding(.horizontal, 10).padding(.vertical, 7).contentShape(.rect)
                }
                .buttonStyle(Press())
            }
        }
    }
}

enum Named {
    private static let filler: Set<String> = ["the", "a", "an", "my", "that", "this", "it", "one", "of", "on", "in", "for", "you", "i", "opened", "close", "please", "mac", "iphone", "phone", "named", "called"]

    private static func plain(_ text: some StringProtocol) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }

    static func pick(_ said: String, from open: [(name: String, words: [String])]) -> Int? {
        let kinds = Set(open.flatMap(\.words)), all = said.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "." }.map(String.init).filter { !filler.contains($0) }
        let core = plain(all.filter { !kinds.contains($0) }.joined()), whole = plain(all.joined())
        func fits(_ name: String, _ said: String) -> Bool { let name = plain(name); return said.count > 1 && name.count > 1 && (name.contains(said) || said.contains(name)) }
        if let i = open.firstIndex(where: { fits($0.name, core) || fits($0.name, whole) }) { return i }
        return core.isEmpty ? open.firstIndex { !Set($0.words).isDisjoint(with: all) } : nil
    }
}
