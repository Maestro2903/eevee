import SwiftUI

extension Color {
    private static func of(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(uiColor: .init { let c = $0.userInterfaceStyle == .dark ? dark : light; return .init(red: CGFloat(c >> 16 & 255) / 255, green: CGFloat(c >> 8 & 255) / 255, blue: CGFloat(c & 255) / 255, alpha: 1) })
    }
    static let page = of(0xFEFDFF, 0x121116)
    static let panel = of(0xF6F4F8, 0x1E1C21)
    static let ink = of(0x211F26, 0xEEEEF0)
    static let quiet = of(0x65636D, 0xB5B2BC)
    static let marker = of(0x6E4FC6, 0xCDB4F2)
    static let onMarker = of(0xFFFFFF, 0x1A1326)
    static let soft = marker.opacity(0.15)
    static let allowed = marker
    static let hairline = Color.primary.opacity(0.09)
}

extension Font {
    static func ui(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .custom("Geist", size: size, relativeTo: size > 22 ? .title : .body).weight(weight).monospacedDigit() }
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

enum Logo {
    private static let all = [("claude", "claude"), ("anthropic", "claude"), ("chatgpt", "openai"), ("openai", "openai"), ("gpt", "openai"), ("gemini", "gemini"), ("openrouter", "openrouter"), ("nvidia", "nvidia"), ("groq", "groq"),
                              ("deepgram", "deepgram"), ("eleven", "elevenlabs"), ("ollama", "ollama"), ("your own", "ollama"), ("whatsapp", "whatsapp"), ("instagram", "instagram"), ("spotify", "spotify"), ("gmail", "gmail"), ("google", "google"),
                              ("github", "github"), ("cloudflare", "cloudflare")]
    static func of(_ name: String) -> String? { let name = name.lowercased(); return all.first { name.contains($0.0) }?.1 }
}

struct Press: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.95 : 1).opacity(configuration.isPressed ? 0.8 : 1).animation(.quick, value: configuration.isPressed)
    }
}

struct InkButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.ui(16, .semibold)).foregroundStyle(enabled ? Color.onMarker : .ink.opacity(0.45)).padding(.horizontal, 22).frame(minHeight: 50)
            .background(enabled ? Color.marker : .ink.opacity(0.08), in: .capsule).contentShape(.capsule)
            .scaleEffect(configuration.isPressed ? 0.96 : 1).animation(.quick, value: configuration.isPressed)
    }
}

struct SendDot: View {
    var busy = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        ZStack { if busy { ProgressView() } else { Icon("arrow_up", size: 20) } }
            .foregroundStyle(enabled ? Color.onMarker : .ink.opacity(0.45)).frame(width: 40, height: 40).background(enabled ? Color.marker : .ink.opacity(0.08), in: .circle).contentShape(.circle)
    }
}

struct InkSwitch: ToggleStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        Button { withAnimation(.snappy(duration: 0.24)) { configuration.isOn.toggle() } } label: {
            HStack(spacing: 12) {
                configuration.label
                Spacer(minLength: 0)
                ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                    Capsule().fill(configuration.isOn ? AnyShapeStyle(Color.marker) : AnyShapeStyle(.primary.opacity(0.16)))
                    Circle().fill(configuration.isOn ? Color.onMarker : .white).shadow(color: .black.opacity(0.18), radius: 2, y: 1).padding(3)
                }
                .frame(width: 52, height: 32)
            }
            .contentShape(.rect).opacity(enabled ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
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
        Icon(icon, size: 19).foregroundStyle(on ? Color.onMarker : .marker).frame(width: 34, height: 34)
            .background(on ? Color.marker : .soft, in: .rect(cornerRadius: 10, style: .continuous))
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

extension View {
    func plainPage() -> some View { scrollContentBackground(.hidden).background(Color.page).listRowSpacing(0) }
}

struct RoundButton: View {
    let icon: String, label: String
    let melting: (id: String, space: Namespace.ID)?
    let action: () -> Void
    init(_ icon: String, _ label: String, melting: (id: String, space: Namespace.ID)? = nil, action: @escaping () -> Void) { (self.icon, self.label, self.melting, self.action) = (icon, label, melting, action) }
    var body: some View {
        Button(action: action) {
            Group {
                if let melting { Icon(icon).frame(width: 44, height: 44).floating(.circle).melts(melting.id, melting.space) } else { Icon(icon).frame(width: 44, height: 44).floating(.circle) }
            }
            .contentShape(.circle)
        }
            .buttonStyle(Press()).foregroundStyle(Color.ink).accessibilityLabel(label)
    }
}

struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 12
    @ViewBuilder let content: Content
    var body: some View { if #available(iOS 26, *) { GlassEffectContainer(spacing: spacing) { content } } else { content } }
}

extension View {
    @ViewBuilder
    func melts(_ id: String, _ space: Namespace.ID) -> some View {
        if #available(iOS 26, *) { glassEffectID(id, in: space).glassEffectTransition(.matchedGeometry) } else { self }
    }

    @ViewBuilder
    func floating(_ shape: some Shape) -> some View {
        if #available(iOS 26, *) { glassEffect(.regular.interactive(), in: shape) } else { background(.regularMaterial, in: shape).overlay { shape.stroke(Color.hairline) } }
    }
}
