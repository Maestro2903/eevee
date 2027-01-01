import SwiftUI

struct Logo: View {
    let name: String
    var size: CGFloat = 20

    var body: some View {
        if let image = Icon.load(name, in: "Logos") {
            Image(nsImage: image).resizable().interpolation(.high).scaledToFit().frame(width: size, height: size).accessibilityHidden(true)
        }
    }
}

struct Icon: View {
    let name: String
    var size: CGFloat = 20

    init(_ name: String, size: CGFloat = 20) {
        self.name = name
        self.size = size
    }

    var body: some View {
        if let image = Self.load(name) {
            Image(nsImage: image).resizable().interpolation(.high)
                .frame(width: size * 1.1, height: size * 1.1).frame(width: size, height: size)
                .accessibilityHidden(true)
        } else { Logo(name: name, size: size) }
    }

    @MainActor private static var cache: [String: NSImage] = [:]

    @MainActor static func load(_ name: String, in folder: String = "Icons") -> NSImage? {
        if let hit = cache[folder + name] { return hit }
        guard let url = Bundle.main.resourceURL?.appending(path: "\(folder)/\(name).svg"), let image = NSImage(contentsOf: url) else { return nil }
        image.isTemplate = true
        cache[folder + name] = image
        return image
    }
}

extension Font {
    static func ui(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .custom("Geist", fixedSize: size).weight(weight).monospacedDigit() }
}

extension Color {
    private static func of(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: .init(name: nil) { let c = $0.isDark ? dark : light; return .init(srgbRed: CGFloat(c >> 16 & 255) / 255, green: CGFloat(c >> 8 & 255) / 255, blue: CGFloat(c & 255) / 255, alpha: 1) })
    }
    static let page = of(0xFEFDFF, 0x121116)
    static let panel = of(0xF6F4F8, 0x1E1C21)
    static let chosen = Color(nsColor: .init(name: nil) { $0.isDark ? .init(white: 1, alpha: 0.13) : .init(white: 1, alpha: 0.95) })
    static let allowed = marker
    static let hairline = Color.primary.opacity(0.09)
    static let ink = of(0x211F26, 0xEEEEF0)
    static let quiet = of(0x65636D, 0xB5B2BC)
    static let marker = of(0x6E4FC6, 0xCDB4F2)
    static let onMarker = of(0xFFFFFF, 0x1A1326)
    static let soft = marker.opacity(0.15)
}

private extension NSAppearance {
    var isDark: Bool { bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
}

extension View {
    func glass(_ radius: CGFloat) -> some View { glassEffect(.regular, in: .rect(cornerRadius: radius, style: .continuous)) }
}

struct InkButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.ui(14, .medium)).foregroundStyle(enabled ? Color.onMarker : .ink.opacity(0.45))
            .padding(.horizontal, 18).frame(minHeight: 34)
            .background(enabled ? Color.marker : .ink.opacity(0.08), in: .capsule)
            .scaleEffect(configuration.isPressed ? 0.96 : 1).animation(.quick, value: configuration.isPressed)
            .contentShape(.rect)
    }
}

struct QuietButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.primary.opacity(enabled ? 1 : 0.4))
            .padding(.horizontal, 14).frame(minHeight: 34)
            .glassEffect(.regular.interactive(enabled), in: .capsule)
            .contentShape(.capsule)
    }
}

struct Choice<Value: Hashable>: View {
    let label: String
    @Binding var chosen: Value
    let all: [(Value, String)]
    var breaks: Set<Value> = []
    @State private var hovering = false

    init(_ label: String, _ chosen: Binding<Value>, _ all: [(Value, String)], breaks: Set<Value> = []) {
        (self.label, _chosen, self.all, self.breaks) = (label, chosen, all, breaks)
    }

    var body: some View {
        Menu {
            ForEach(all, id: \.0) { one in
                Toggle(one.1, isOn: .init(get: { one.0 == chosen }, set: { _ in chosen = one.0 }))
                if breaks.contains(one.0) { Divider() }
            }
        } label: {
            HStack(spacing: 6) {
                Text(all.first { $0.0 == chosen }?.1 ?? "").lineLimit(1)
                Icon("chevron_down", size: 12).foregroundStyle(.secondary)
            }
            .padding(.leading, 14).padding(.trailing, 11).frame(height: 34)
            .background(.primary.opacity(hovering ? 0.13 : 0.08), in: .capsule).contentShape(.capsule)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .onHover { hovering = $0 }.animation(.easeOut(duration: 0.16), value: hovering)
        .accessibilityLabel(label).accessibilityValue(all.first { $0.0 == chosen }?.1 ?? "")
    }
}

struct IconButton: View {
    let icon: String
    let label: String
    var size: CGFloat = 18
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled

    init(_ icon: String, _ label: String, size: CGFloat = 18, action: @escaping () -> Void) {
        (self.icon, self.label, self.size, self.action) = (icon, label, size, action)
    }

    var body: some View {
        Button(action: action) {
            SwapIcon(name: icon, size: size)
                .foregroundStyle(.primary.opacity(enabled ? (hovering ? 1 : 0.72) : 0.3))
                .frame(width: size + 16, height: size + 16)
                .background(.primary.opacity(hovering && enabled ? 0.08 : 0), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(Press())
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.16), value: hovering)
        .accessibilityLabel(label)
        .help(label)
    }
}

struct SearchBox: View {
    let prompt: String
    @Binding var text: String
    var submit: () -> Void = {}
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 9) {
            Icon("search", size: 16).foregroundStyle(.secondary)
            TextField(prompt, text: $text).textFieldStyle(.plain).focused($focused).onSubmit(submit)
            if !text.isEmpty {
                Button { text = ""; submit() } label: { Icon("dismiss", size: 14).foregroundStyle(.secondary).contentShape(.rect) }
                    .buttonStyle(.plain).accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, 12).frame(height: 34)
        .background(Color.panel, in: .capsule)
        .overlay { Capsule().strokeBorder(focused ? Color.marker : .hairline) }
        .contentShape(.rect)
        .onTapGesture { focused = true }
    }
}

extension View {
    func fadedEdges() -> some View {
        mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 14)
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 16)
            }
        }
    }
}

struct RowButton<Content: View>: View {
    var selected = false
    var radius: CGFloat = 10
    let action: () -> Void
    @ViewBuilder let content: Content
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            content
                .background {
                    RoundedRectangle(cornerRadius: radius, style: .continuous).fill(selected ? Color.soft : .primary.opacity(hovering ? 0.07 : 0))
                        .transaction(value: selected) { $0.animation = nil }
                }
                .contentShape(.rect)
        }
        .buttonStyle(Press())
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.16), value: hovering)
    }
}

struct Cover: View {
    let url: URL?
    var size: CGFloat
    var radius: CGFloat = 6

    var body: some View {
        Art(url: url).frame(width: size, height: size).clipShape(.rect(cornerRadius: radius, style: .continuous))
    }
}

struct Art: View {
    let url: URL?
    @State private var image: NSImage?

    var body: some View {
        Rectangle().fill(.primary.opacity(0.08))
            .overlay {
                if let image = image ?? Covers.seen(url) {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fill).id(url).transition(.opacity)
                } else {
                    GeometryReader { room in
                        Icon("music_note_2", size: min(room.size.width, room.size.height) * 0.32).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
            .clipped()
            .task(id: url) {
                let next = if let url { await Covers.load(url) } else { NSImage?.none }
                if !Task.isCancelled { withAnimation(.easeInOut(duration: 0.35)) { image = next } }
            }
    }
}

struct Initials: View {
    let name: String
    var size: CGFloat = 34

    var body: some View {
        let letters = name.split { !$0.isLetter && !$0.isNumber }.prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
        Text(letters.isEmpty ? "?" : letters).font(.ui(size * 0.37, .medium)).foregroundStyle(.primary.opacity(0.85))
            .frame(width: size, height: size).background(.primary.opacity(0.11), in: .circle).accessibilityHidden(true)
    }
}

struct Blank<Action: View>: View {
    let text: String
    @ViewBuilder let action: Action

    var body: some View {
        VStack(spacing: 14) {
            Text(text).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 360)
            action
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
    }
}

extension Blank where Action == EmptyView {
    init(text: String) { self.init(text: text) { EmptyView() } }
}
