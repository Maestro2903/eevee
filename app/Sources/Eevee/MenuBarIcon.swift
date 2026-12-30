import AppKit

enum MenuBarIcon {
    enum Look: Hashable { case resting, awake, off }

    @MainActor private static var cache: [Look: NSImage] = [:]

    @MainActor static func image(_ look: Look) -> NSImage {
        if let hit = cache[look] { return hit }
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            draw(look)
            return true
        }
        image.isTemplate = true
        cache[look] = image
        return image
    }

    private static func draw(_ look: Look) {
        let context = NSGraphicsContext.current!
        let ball = NSBezierPath()
        for i in 0...96 {
            let a = Double(i) / 96 * 2 * .pi, r = 7.15 + 0.55 * cos(8 * (a - .pi / 8)), p = NSPoint(x: 9 + r * cos(a), y: 9 + r * sin(a))
            if i == 0 { ball.move(to: p) } else { ball.line(to: p) }
        }
        ball.close()
        ball.lineJoinStyle = .round
        let eyes = NSBezierPath()
        for x in [5.9, 12.1] {
            for (off, reach) in [(-1.35, 1.0), (0.0, 1.75), (1.35, 1.0)] {
                let mid = NSPoint(x: x - off * 0.5, y: 9.2 + off * 0.86)
                eyes.move(to: NSPoint(x: mid.x - 0.86 * reach, y: mid.y - 0.5 * reach))
                eyes.line(to: NSPoint(x: mid.x + 0.86 * reach, y: mid.y + 0.5 * reach))
            }
        }
        eyes.lineCapStyle = .round
        eyes.lineWidth = 1.45
        NSColor.black.set()
        if look == .awake {
            ball.fill()
            context.compositingOperation = .destinationOut
            eyes.stroke()
        } else {
            ball.lineWidth = 1.5
            ball.stroke()
            eyes.stroke()
        }
        guard look == .off else { return }
        let slash = NSBezierPath()
        slash.move(to: NSPoint(x: 2.2, y: 15.8))
        slash.line(to: NSPoint(x: 15.8, y: 2.2))
        slash.lineCapStyle = .round
        context.compositingOperation = .destinationOut
        slash.lineWidth = 4
        slash.stroke()
        context.compositingOperation = .sourceOver
        slash.lineWidth = 1.5
        slash.stroke()
    }
}
