import SwiftUI

extension Color {
    private static func of(_ light: CGFloat, _ dark: CGFloat) -> Color { Color(uiColor: .init { .init(white: $0.userInterfaceStyle == .dark ? dark : light, alpha: 1) }) }
    static let page = of(1, 0.045)
    static let panel = of(0.955, 0.115)
    static let ink = of(0.09, 0.95)
    static let marker = ink
    static let onMarker = of(1, 0.05)
    static let hairline = Color.primary.opacity(0.09)
    static let allowed = Color(uiColor: .init { $0.userInterfaceStyle == .dark ? .init(red: 0.31, green: 0.82, blue: 0.55, alpha: 1) : .init(red: 0.09, green: 0.58, blue: 0.33, alpha: 1) })
}

extension Font {
    static func ui(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .custom("Geist", size: size, relativeTo: size > 22 ? .title : .body).weight(weight) }
}

extension Animation {
    static let fluid = Animation.spring(duration: 0.42, bounce: 0)
    static let quick = Animation.spring(duration: 0.3, bounce: 0.14)
}

struct Icon: View {
    let name: String
    var size: CGFloat = 22
    init(_ name: String, size: CGFloat = 22) { (self.name, self.size) = (name, size) }
    var body: some View { Image(name).resizable().renderingMode(.template).scaledToFit().frame(width: size, height: size).accessibilityHidden(true) }
}

struct Press: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.95 : 1).opacity(configuration.isPressed ? 0.8 : 1).animation(.quick, value: configuration.isPressed)
    }
}

struct InkButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.ui(16, .semibold)).foregroundStyle(Color.onMarker).padding(.horizontal, 22).frame(minHeight: 50)
            .background { Shading(width: 8, seed: 3) }.contentShape(.rect)
            .scaleEffect(configuration.isPressed ? 0.96 : 1).opacity(enabled ? 1 : 0.4).animation(.quick, value: configuration.isPressed)
    }
}

struct QuietButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.ui(16, .medium)).foregroundStyle(Color.ink).padding(.horizontal, 20).frame(minHeight: 46)
            .background(Color.primary.opacity(0.08), in: .capsule).contentShape(.capsule)
            .scaleEffect(configuration.isPressed ? 0.96 : 1).animation(.quick, value: configuration.isPressed)
    }
}

enum Space {
    static let page: CGFloat = 20, card: CGFloat = 24, field: CGFloat = 26, touch: CGFloat = 44
}

struct RowPress: ButtonStyle {
    var radius: CGFloat = 14
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.background(Color.primary.opacity(configuration.isPressed ? 0.08 : 0), in: .rect(cornerRadius: radius, style: .continuous))
            .animation(.easeOut(duration: configuration.isPressed ? 0.05 : 0.25), value: configuration.isPressed)
    }
}

struct Badge: View {
    let icon: String
    var on = false
    init(_ icon: String, on: Bool = false) { (self.icon, self.on) = (icon, on) }
    var body: some View {
        Icon(icon, size: 19).foregroundStyle(on ? Color.allowed : .ink).frame(width: 34, height: 34)
            .background((on ? Color.allowed : .primary).opacity(on ? 0.14 : 0.08), in: .rect(cornerRadius: 10, style: .continuous))
    }
}

struct Blank<Action: View>: View {
    let icon: String, title: String, text: String
    @ViewBuilder var action: Action
    var body: some View {
        VStack(spacing: 10) {
            Icon(icon, size: 30).foregroundStyle(.secondary).padding(.bottom, 4)
            Text(title).font(.ui(19, .semibold))
            Text(text).foregroundStyle(.secondary).lineSpacing(2)
            action.padding(.top, 8)
        }
        .multilineTextAlignment(.center).padding(36).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
extension Blank where Action == EmptyView {
    init(icon: String, title: String, text: String) { self.init(icon: icon, title: title, text: text) { EmptyView() } }
}

struct Page<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            content.navigationTitle(title).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() }.fontWeight(.semibold) } }
        }
        .font(.ui(16)).tint(Color.ink).presentationBackground(Color.page).presentationDragIndicator(.visible).presentationCornerRadius(34)
    }
}

extension View {
    func plainPage() -> some View { scrollContentBackground(.hidden).background(Color.page).listRowSpacing(0) }
}

struct RoundButton: View {
    let icon: String, label: String
    let action: () -> Void
    init(_ icon: String, _ label: String, action: @escaping () -> Void) { (self.icon, self.label, self.action) = (icon, label, action) }
    var body: some View {
        Button(action: action) { Icon(icon).frame(width: 44, height: 44).floating(.circle).contentShape(.circle) }
            .buttonStyle(Press()).foregroundStyle(Color.ink).accessibilityLabel(label)
    }
}

extension View {
    @ViewBuilder
    func floating(_ shape: some Shape) -> some View {
        if #available(iOS 26, *) { glassEffect(.regular.interactive(), in: shape) } else { background(.regularMaterial, in: shape).overlay { shape.stroke(Color.hairline) } }
    }
}
