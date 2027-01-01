import MetalKit
import SwiftUI

enum Phase: String {
    case asleep, listening, thinking, working, speaking
}

enum BodyShape: Int, CaseIterable {
    case round, cloud, diamond, flower
    var name: String { ["Round", "Cloud", "Diamond", "Flower"][rawValue] }
}

enum BodyColor: Int, CaseIterable {
    case black, lavender, butter, mint, sky, cream
    var name: String { ["Black", "Lavender", "Butter", "Mint", "Sky", "Cream"][rawValue] }
    var hex: UInt32 { [0x0F0F11, 0xCFB2F0, 0xF6BC46, 0x4CC38F, 0x59A8F7, 0xF3EEE4][rawValue] }
    var color: Color { Color(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255) }
}

struct Orb: View {
    let phase: Phase
    let audio: AudioIO
    var shape = BodyShape.flower
    var tint = BodyColor.lavender
    var feeling: Feeling?
    var sample = false
    var resting = false
    var saving = false
    var paused = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View { Drawn(orb: self, calm: reduceMotion) }

    private func make(_ c: Renderer) -> MTKView {
        let view = PassiveView(frame: .zero, device: c.device)
        view.delegate = c
        view.colorPixelFormat = .bgra8Unorm
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        return view
    }

    private func update(_ view: MTKView, _ c: Renderer, calm: Bool) {
        (c.phase, c.shape, c.tint, c.feeling, c.sample, c.resting, c.saving, c.calm) = (phase, shape, tint, feeling, sample, resting, saving, calm)
        view.preferredFramesPerSecond = resting ? 30 : 60
        #if os(macOS)
        if let view = view as? PassiveView {
            view.rests = { [weak c] in c?.saving == true && c?.drawn == true }
            view.wantsPause = paused
            view.look()
        }
        #else
        if view.isPaused != paused { (view.enableSetNeedsDisplay, view.isPaused) = (paused, paused) }
        #endif
        guard paused else { return }
        #if os(macOS)
        view.needsDisplay = true
        #else
        view.setNeedsDisplay()
        #endif
    }

    #if os(macOS)
    private struct Drawn: NSViewRepresentable {
        let orb: Orb, calm: Bool
        func makeCoordinator() -> Renderer { Renderer(audio: orb.audio) }
        func makeNSView(context: Context) -> MTKView {
            let view = orb.make(context.coordinator)
            view.layer?.isOpaque = false
            return view
        }
        func updateNSView(_ view: MTKView, context: Context) { orb.update(view, context.coordinator, calm: calm) }
    }

    private final class PassiveView: MTKView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        var rests: () -> Bool = { false }
        var wantsPause = false
        private var seen: NSObjectProtocol?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let seen { NotificationCenter.default.removeObserver(seen) }
            seen = window.map { NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: $0, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.look() } } }
            look()
        }

        func look() {
            let covered = rests() && window?.occlusionState.contains(.visible) != true, pauses = wantsPause || covered
            guard isPaused != pauses else { return }
            (enableSetNeedsDisplay, isPaused) = (pauses, pauses)
            if covered { releaseDrawables() }
        }
    }
    #else
    private struct Drawn: UIViewRepresentable {
        let orb: Orb, calm: Bool
        func makeCoordinator() -> Renderer { Renderer(audio: orb.audio) }
        func makeUIView(context: Context) -> MTKView {
            let view = orb.make(context.coordinator)
            view.isOpaque = false
            view.backgroundColor = .clear
            return view
        }
        func updateUIView(_ view: MTKView, context: Context) { orb.update(view, context.coordinator, calm: calm) }
    }

    private final class PassiveView: MTKView {
        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { nil }
    }
    #endif

    struct Uniforms {
        var color = SIMD4<Float>.one
        var look = SIMD2<Float>.zero
        var left = SIMD2<Float>.one
        var right = SIMD2<Float>.one
        var shut: Float = 0
        var curve: Float = 0
        var squash: Float = 0
        var tilt: Float = 0
        var shape: Float = 0
        var time: Float = 0
        var brow: Float = 0
        var heart: Float = 0
    }

    private struct Spring {
        var at: Float, speed: Float = 0
        mutating func go(_ to: Float, _ dt: Float, stiff: Float = 210, damp: Float = 19) {
            for _ in 0..<4 {
                speed += ((to - at) * stiff - speed * damp) * dt / 4
                at += speed * dt / 4
            }
        }
    }

    final class Renderer: NSObject, MTKViewDelegate {
        let device = MTLCreateSystemDefaultDevice()
        var phase = Phase.asleep
        var shape = BodyShape.flower
        var tint = BodyColor.lavender
        var feeling: Feeling?
        var sample = false
        var calm = false
        var resting = false
        var saving = false
        private(set) var drawn = false
        private let audio: AudioIO
        private var queue: MTLCommandQueue?
        private var pipeline: MTLRenderPipelineState?
        private var last = CACurrentMediaTime()
        private var u = Uniforms()

        private var x = Spring(at: 0), y = Spring(at: 0), squash = Spring(at: 0), tilt = Spring(at: 0)
        private var wide = Spring(at: 1), tallLeft = Spring(at: 1), tallRight = Spring(at: 1), shut = Spring(at: 0), curve = Spring(at: -1), brow = Spring(at: 0), heart = Spring(at: 0)
        private var felt: Feeling?, feltAt: Float = 0
        private var level: Float = 0
        private var clock: Float = 0
        private var blinkAt: Float = 1.6, blinkTwice = false
        private var glance = SIMD2<Float>.zero, glanceAt: Float = 0.8
        private var was = Phase.asleep, pleasedUntil: Float = 0

        init(audio: AudioIO) {
            self.audio = audio
            super.init()
            guard let device else { return }
            queue = device.makeCommandQueue()
            pipeline = Self.drawing(on: device)
        }

        private static var shared: MTLRenderPipelineState?
        private static func drawing(on device: MTLDevice) -> MTLRenderPipelineState? {
            if let shared { return shared }
            do {
                let library = try device.makeLibrary(source: OrbShader.source, options: nil)
                let d = MTLRenderPipelineDescriptor()
                d.vertexFunction = library.makeFunction(name: "orb_vertex")
                d.fragmentFunction = library.makeFunction(name: "orb_fragment")
                d.colorAttachments[0].pixelFormat = .bgra8Unorm
                shared = try device.makeRenderPipelineState(descriptor: d)
            } catch { NSLog("Eevee character shader failed: \(error)") }
            return shared
        }

        func step(_ dt: Float, pointer: SIMD2<Float>? = nil) {
            clock += dt
            let now: Phase = resting && phase == .asleep ? .listening : phase
            if now != was {
                if was == .asleep || was == .working { pleasedUntil = clock + 0.9 }
                blinkAt = min(blinkAt, clock + 0.12)
                glanceAt = clock
                was = now
            }
            let made = 0.42 + 0.30 * sin(clock * 9.1) * sin(clock * 2.3) + 0.18 * sin(clock * 14.7)
            let sound: Float = resting ? 0 : now == .listening ? (sample ? made * max(0, sin(clock * 1.4)) : audio.micLevel) : now == .speaking ? (sample ? made : audio.outLevel) : 0
            level += (min(1, sound) - level) * (1 - exp(-(sound > level ? 26 : 10) * dt))

            if clock >= glanceAt {
                switch now {
                case .thinking: (glance, glanceAt) = ([glance.x > 0 ? -0.15 : 0.15, .random(in: 0.13...0.19)], clock + .random(in: 0.7...1.2))
                case .working: (glance, glanceAt) = ([glance.x >= 0.13 ? -0.15 : glance.x + 0.075, -0.07], clock + 0.17)
                case .speaking: (glance, glanceAt) = ([.random(in: -0.06...0.06), .random(in: -0.02...0.05)], clock + .random(in: 0.9...1.8))
                default: (glance, glanceAt) = (Bool.random() ? .zero : [.random(in: -0.16...0.16), .random(in: -0.06...0.09)], clock + .random(in: 1.1...2.8))
                }
            }
            var look = now == .asleep ? SIMD2<Float>(0, -0.07) : glance
            if let pointer, now == .listening { look = pointer * 0.17 }

            if clock >= blinkAt + 0.13 {
                blinkTwice = !blinkTwice && Float.random(in: 0...1) < 0.22
                blinkAt = clock + (blinkTwice ? 0.10 : .random(in: 2.2...5.2))
            }
            let pleased = clock < pleasedUntil && now != .asleep
            let blinking = clock >= blinkAt && now != .asleep && !pleased && feeling == nil
            var (w, l, r, turn, press): (Float, Float, Float, Float, Float) = switch now {
            case .asleep: (1, 1, 1, 0, 0.035 * sin(clock * 1.5))
            case .listening: (1 + 0.10 * level, 1.06 + 0.34 * level, 1.06 + 0.34 * level, 0.05 * sin(clock * 0.9), -0.05 * level)
            case .thinking: (0.96, 0.84, 0.84, look.x > 0 ? -0.10 : 0.10, 0.018 * sin(clock * 3.2))
            case .working: (1.04, 0.58, 0.58, 0, 0.022 * sin(clock * 11))
            case .speaking: (1, 1.0 - 0.38 * level, 1.0 - 0.38 * level, 0.06 * sin(clock * 2.6) * (0.4 + level), 0.02 - 0.15 * level)
            }
            if feeling != felt { (felt, feltAt) = (feeling, clock) }
            let since = clock - feltAt
            var (lid, love, smiling): (Float, Float, Bool) = (0, 0, pleased)
            if let felt, now != .asleep {
                switch felt {
                case .happy: (smiling, press) = (true, 0.05 * sin(clock * 9) * exp(-since * 1.2))
                case .laugh: (smiling, press, turn) = (true, 0.09 * sin(clock * 21), 0.05 * sin(clock * 10))
                case .love: (love, press) = (1, 0.06 * sin(clock * 7.5))
                case .music: (smiling, turn, press) = (true, 0.17 * sin(clock * 6.5), 0.06 * sin(clock * 13))
                case .sad: (lid, w, l, r, press) = (-1, 1, 0.92, 0.92, 0.06); look = [0, -0.10]
                case .angry: (lid, w, l, r, turn) = (1, 1.05, 0.95, 0.95, 0.03 * sin(clock * 40) * exp(-since * 2)); look = [0, -0.02]
                case .surprised: (w, l, r, press) = (1.10, 1.38, 1.38, -0.11 * exp(-since * 2.5)); look = [0, 0.04]
                case .sleepy: (w, l, r, turn) = (1.08, 0.34, 0.34, 0.08 * sin(clock * 1.3)); look = [0, -0.06]
                case .yes: look = [0, 0.13 * sin(since * 11) * exp(-since * 1.5)]
                case .no: look = [0.17 * sin(since * 13) * exp(-since * 1.3), 0]
                case .curious: (w, l, r, turn) = (1.10, 1.18, 1.18, 0.15)
                }
            }
            if calm { (turn, press) = (0, 0) }
            if blinking { (w, l, r) = (w * 1.12, 0.10, 0.10) }

            x.go(look.x, dt)
            y.go(look.y, dt)
            tilt.go(turn, dt, stiff: 120, damp: 14)
            squash.go(press, dt, stiff: 320, damp: 20)
            wide.go(w, dt, stiff: 420, damp: 32)
            tallLeft.go(l, dt, stiff: blinking ? 2200 : 520, damp: blinking ? 90 : 34)
            tallRight.go(r, dt, stiff: blinking ? 2200 : 520, damp: blinking ? 90 : 34)
            brow.go(lid, dt, stiff: 380, damp: 34)
            heart.go(love, dt, stiff: 380, damp: 38)
            shut.go(now == .asleep || smiling ? 1 : 0, dt, stiff: 380, damp: 38)
            curve.go(smiling ? 1 : -1, dt, stiff: 420, damp: 40)

            let c = tint.hex
            u.color = SIMD4(Float(c >> 16 & 255), Float(c >> 8 & 255), Float(c & 255), 255) / 255
            u.look = [x.at, y.at]
            u.left = [wide.at, max(0.08, tallLeft.at)]
            u.right = [wide.at, max(0.08, tallRight.at)]
            (u.shut, u.curve, u.squash, u.tilt, u.shape, u.time) = (min(1, max(0, shut.at)), curve.at, squash.at, tilt.at, Float(shape.rawValue), calm ? 0 : clock)
            (u.brow, u.heart) = (brow.at, min(1, max(0, heart.at)))
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        func draw(in view: MTKView) {
            let now = CACurrentMediaTime()
            let dt = Float(min(0.05, now - last))
            last = now
            #if os(macOS)
            if saving, drawn, view.window?.occlusionState.contains(.visible) != true { return }
            #endif
            if saving && !drawn || view.isPaused { for _ in 0..<80 { step(1 / 60) } }
            step(dt, pointer: sample ? nil : Self.pointer(from: view))
            drawn = true
            guard let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
                  let buffer = queue?.makeCommandBuffer() else { return }
            encode(into: buffer, pass: pass)
            buffer.present(drawable)
            buffer.commit()
        }

        #if !os(macOS)
        private static func pointer(from view: UIView) -> SIMD2<Float>? { nil }
        #else
        private static func pointer(from view: NSView) -> SIMD2<Float>? {
            guard let window = view.window else { return nil }
            let mid = window.convertPoint(toScreen: view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)), p = NSEvent.mouseLocation
            let way = SIMD2(Float(p.x - mid.x), Float(p.y - mid.y)), far = (way * way).sum().squareRoot()
            guard far < 520 else { return nil }
            return far < 1 ? .zero : way / far * min(1, far / 160)
        }
        #endif

        private func encode(into buffer: MTLCommandBuffer, pass: MTLRenderPassDescriptor) {
            guard let pipeline, let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
        }

        func snapshot(_ size: Int) -> CGImage? {
            guard let device, let buffer = queue?.makeCommandBuffer() else { return nil }
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: size, height: size, mipmapped: false)
            d.usage = [.renderTarget, .shaderRead]
            guard let texture = device.makeTexture(descriptor: d) else { return nil }
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = texture
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].storeAction = .store
            encode(into: buffer, pass: pass)
            buffer.commit()
            buffer.waitUntilCompleted()
            var bytes = [UInt8](repeating: 0, count: size * size * 4)
            texture.getBytes(&bytes, bytesPerRow: size * 4, from: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0)
            let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue).union(.byteOrder32Little)
            return CGDataProvider(data: Data(bytes) as CFData).flatMap {
                CGImage(width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: size * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info, provider: $0,
                        decode: nil, shouldInterpolate: true, intent: .defaultIntent)
            }
        }
    }
}
