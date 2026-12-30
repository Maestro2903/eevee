import ImageIO
import SwiftUI

struct Tint: Equatable, Sendable {
    var red, green, blue: Double

    static let light = Tint(red: 0.965, green: 0.957, blue: 0.973), dark = Tint(red: 0.118, green: 0.110, blue: 0.129)

    var color: Color { Color(.sRGB, red: red, green: green, blue: blue) }

    var brightness: Double {
        func line(_ c: Double) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * line(red) + 0.7152 * line(green) + 0.0722 * line(blue)
    }

    func contrast(_ other: Tint) -> Double { (max(brightness, other.brightness) + 0.05) / (min(brightness, other.brightness) + 0.05) }

    init(red: Double, green: Double, blue: Double) { (self.red, self.green, self.blue) = (red, green, blue) }

    init(hue: Double, saturation s: Double, lightness l: Double) {
        let c = (1 - abs(2 * l - 1)) * s, h = hue * 6, x = c * (1 - abs(h.truncatingRemainder(dividingBy: 2) - 1)), m = l - c / 2
        let (r, g, b): (Double, Double, Double) = switch Int(h) % 6 { case 0: (c, x, 0); case 1: (x, c, 0); case 2: (0, c, x); case 3: (0, x, c); case 4: (x, 0, c); default: (c, 0, x) }
        self.init(red: r + m, green: g + m, blue: b + m)
    }
}

struct Tune: Equatable, Sendable {
    let onLight, onDark: Tint

    init?(pixels: [UInt8]) {
        var weights = [Double](repeating: 0, count: 24), sums = [(x: Double, y: Double, s: Double)](repeating: (0, 0, 0), count: 24), seen = 0.0
        for i in stride(from: 0, to: pixels.count - 3, by: 4) {
            let r = Double(pixels[i]) / 255, g = Double(pixels[i + 1]) / 255, b = Double(pixels[i + 2]) / 255
            let high = max(r, g, b), low = min(r, g, b), spread = high - low
            seen += 1
            guard high > 0.12, spread > 0.08 else { continue }
            var hue = high == r ? (g - b) / spread : high == g ? 2 + (b - r) / spread : 4 + (r - g) / spread
            hue = (hue / 6 + 1).truncatingRemainder(dividingBy: 1)
            let s = spread / high, w = s * s * high, bin = min(23, Int(hue * 24))
            weights[bin] += w
            sums[bin].x += cos(hue * 2 * .pi) * w; sums[bin].y += sin(hue * 2 * .pi) * w; sums[bin].s += s * w
        }
        let best = (0..<24).max { a, b in Self.around(weights, a) < Self.around(weights, b) } ?? 0
        guard seen > 0, Self.around(weights, best) / seen > 0.02 else { return nil }
        let near = [(best + 23) % 24, best, (best + 1) % 24], whole = near.reduce(0) { $0 + weights[$1] }
        let hue = (atan2(near.reduce(0) { $0 + sums[$1].y }, near.reduce(0) { $0 + sums[$1].x }) / (2 * .pi) + 1).truncatingRemainder(dividingBy: 1)
        let s = min(0.78, max(0.42, near.reduce(0) { $0 + sums[$1].s } / whole))
        onLight = stride(from: 0.56, through: 0.1, by: -0.02).lazy.map { Tint(hue: hue, saturation: s, lightness: $0) }.first { $0.contrast(.light) >= 4.5 } ?? Tint(hue: hue, saturation: s, lightness: 0.1)
        onDark = stride(from: 0.58, through: 0.94, by: 0.02).lazy.map { Tint(hue: hue, saturation: s, lightness: $0) }.first { $0.contrast(.dark) >= 6 } ?? Tint(hue: hue, saturation: s, lightness: 0.94)
    }

    private static func around(_ w: [Double], _ i: Int) -> Double { w[i] + 0.6 * (w[(i + 1) % 24] + w[(i + 23) % 24]) }

    static func read(_ data: Data) -> Tune? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let small = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 40, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) else { return nil }
        var pixels = [UInt8](repeating: 0, count: 40 * 40 * 4)
        let drawn = pixels.withUnsafeMutableBytes { room -> Bool in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(data: room.baseAddress, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 160, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(small, in: CGRect(x: 0, y: 0, width: 40, height: 40))
            return true
        }
        return drawn ? Tune(pixels: pixels) : nil
    }
}

@MainActor @Observable final class Tunes {
    static let shared = Tunes()
    private var known: [URL: Tune] = [:]
    @ObservationIgnored private var asked: Set<URL> = []

    func of(_ url: URL?) -> Tune? { url.flatMap { known[$0] } }

    func want(_ url: URL?) {
        guard let url, url.isFileURL || url.scheme == "https", asked.insert(url).inserted else { return }
        Task {
            let found = await Task.detached(priority: .utility) { () -> (read: Bool, tune: Tune?) in
                for wait in [0, 2, 8] {
                    try? await Task.sleep(for: .seconds(wait))
                    if let data = url.isFileURL ? try? Data(contentsOf: url) : try? await URLSession.shared.data(from: url).0 { return (true, Tune.read(data)) }
                }
                return (false, nil)
            }.value
            if !found.read { asked.remove(url) }
            if known.count > 200 { (known, asked) = ([:], [url]) }
            if let tune = found.tune { withAnimation(.easeInOut(duration: 0.5)) { known[url] = tune } }
        }
    }
}

extension EnvironmentValues {
    @Entry var tune: Color = .marker
    @Entry var onTune: Color = .onMarker
}

private struct Tuned: ViewModifier {
    let url: URL?
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let tune = Tunes.shared.of(url)
        let tint = scheme == .dark ? tune?.onDark : tune?.onLight
        content.environment(\.tune, tint?.color ?? .marker)
            .environment(\.onTune, tint == nil ? .onMarker : scheme == .dark ? Color(.sRGB, red: 0.07, green: 0.06, blue: 0.09) : .white)
            .onChange(of: url, initial: true) { Tunes.shared.want(url) }
    }
}

extension View {
    func tuned(_ url: URL?) -> some View { modifier(Tuned(url: url)) }
}

struct CoverGlow: View {
    let url: URL?
    var strength = 0.27
    @Environment(\.accessibilityReduceTransparency) private var plain

    var body: some View {
        Color.panel.overlay {
            if !plain, url != nil { Art(url: url).scaleEffect(1.5).blur(radius: 38, opaque: true).saturation(1.35).opacity(strength).id(url).transition(.opacity) }
        }
        .clipped().allowsHitTesting(false).accessibilityHidden(true).animation(.easeInOut(duration: 0.5), value: url)
    }
}

struct SongTitle: View {
    let title: String
    let artist: String
    var size: CGFloat = 16
    var spacing: CGFloat = 2

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            Text(title).font(.ui(size, .semibold)).lineLimit(1)
            Text(artist).font(.ui(max(12.5, size * 0.84))).foregroundStyle(.secondary).lineLimit(1)
        }
        .id(title + artist).transition(.blurReplace)
        .frame(maxWidth: .infinity, alignment: .leading).animation(.smooth(duration: 0.35), value: title + artist)
        .accessibilityElement(children: .combine)
    }
}

final class BarsLayer: CALayer {
    private var bars: [CALayer] = []
    private var moving = false

    func fit(_ size: CGSize, count: Int) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if bars.count != count {
            bars.forEach { $0.removeFromSuperlayer() }
            bars = (0..<count).map { _ in CALayer() }
            bars.forEach(addSublayer)
        }
        let step = size.width / (CGFloat(count) * 1.8 - 0.8)
        for (i, bar) in bars.enumerated() {
            bar.bounds = CGRect(x: 0, y: 0, width: step, height: size.height)
            bar.position = CGPoint(x: step * (0.5 + 1.8 * CGFloat(i)), y: size.height / 2)
            bar.cornerRadius = step / 2
            if !moving { bar.transform = CATransform3DMakeScale(1, Self.rest(size.height, step), 1) }
        }
        CATransaction.commit()
    }

    private static func rest(_ height: CGFloat, _ width: CGFloat) -> CGFloat { min(1, max(0.16, width / max(1, height))) }

    func paint(_ color: CGColor) { bars.forEach { $0.backgroundColor = color } }

    func play(_ on: Bool, again: Bool = false) {
        guard on != moving || again else { return }
        moving = on
        for (i, bar) in bars.enumerated() {
            let now = bar.presentation()?.value(forKeyPath: "transform.scale.y") ?? bar.value(forKeyPath: "transform.scale.y") ?? 0.2
            bar.removeAllAnimations()
            let low = Self.rest(bar.bounds.height, bar.bounds.width)
            bar.transform = CATransform3DMakeScale(1, low, 1)
            if on {
                let beat = CAKeyframeAnimation(keyPath: "transform.scale.y")
                beat.values = Self.shapes[i % Self.shapes.count]
                beat.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: 6)
                beat.duration = [1.52, 1.18, 1.74, 1.34, 1.61][i % 5]
                beat.repeatCount = .infinity
                bar.add(beat, forKey: "beat")
            } else {
                let settle = CASpringAnimation(keyPath: "transform.scale.y")
                (settle.fromValue, settle.toValue, settle.damping, settle.stiffness) = (now, low, 16, 170)
                settle.duration = settle.settlingDuration
                bar.add(settle, forKey: "settle")
            }
        }
    }

    private static let shapes: [[Double]] = [
        [0.32, 0.72, 0.44, 0.86, 0.38, 0.62, 0.32], [0.66, 0.38, 0.95, 0.52, 1, 0.45, 0.66], [0.48, 1, 0.58, 0.82, 0.36, 0.9, 0.48],
        [0.84, 0.46, 0.74, 0.34, 0.92, 0.6, 0.84], [0.36, 0.64, 0.3, 0.78, 0.5, 0.7, 0.36],
    ]
}

#if os(macOS)
private typealias PlainView = NSView
private typealias PlainRepresentable = NSViewRepresentable
#else
private typealias PlainView = UIView
private typealias PlainRepresentable = UIViewRepresentable
#endif

private final class BarsView: PlainView {
    let bars = BarsLayer()
    var count = 5
    var playing = false
    var color = CGColor(gray: 1, alpha: 1)

    #if os(macOS)
    override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true; layer?.addSublayer(bars); setAccessibilityElement(false) }
    override func layout() { super.layout(); refresh() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); refresh(again: window != nil) }
    #else
    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.addSublayer(bars)
        isUserInteractionEnabled = false
        NotificationCenter.default.addObserver(self, selector: #selector(back), name: UIApplication.willEnterForegroundNotification, object: nil)
    }
    override func layoutSubviews() { super.layoutSubviews(); refresh() }
    override func didMoveToWindow() { super.didMoveToWindow(); refresh(again: window != nil) }
    @objc private func back() { refresh(again: true) }
    #endif

    required init?(coder: NSCoder) { nil }

    func refresh(again: Bool = false) {
        guard bounds.width > 0 else { return }
        bars.frame = bounds
        bars.fit(bounds.size, count: count)
        bars.paint(color)
        bars.play(playing && window != nil, again: again)
    }
}

private struct BarsHost: PlainRepresentable {
    let playing: Bool, count: Int, color: Color
    @Environment(\.self) private var environment

    private func set(_ v: BarsView) {
        (v.playing, v.count, v.color) = (playing, count, color.resolve(in: environment).cgColor)
        v.refresh()
    }

    #if os(macOS)
    func makeNSView(context: Context) -> BarsView { BarsView() }
    func updateNSView(_ v: BarsView, context: Context) { set(v) }
    #else
    func makeUIView(context: Context) -> BarsView { BarsView() }
    func updateUIView(_ v: BarsView, context: Context) { set(v) }
    #endif
}

struct SoundBars: View {
    let playing: Bool
    var count = 5
    var width: CGFloat = 22
    var height: CGFloat = 18
    var color: Color?
    @Environment(\.tune) private var tune
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        BarsHost(playing: playing && !still, count: count, color: color ?? tune).frame(width: width, height: height).opacity(playing ? 1 : 0.55)
            .animation(.easeOut(duration: 0.3), value: playing).accessibilityHidden(true)
    }
}
