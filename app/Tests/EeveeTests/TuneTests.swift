import Testing
@testable import Eevee

struct TuneTests {
    private func cover(_ colors: [(UInt8, UInt8, UInt8)]) -> [UInt8] { (0..<1600).flatMap { i in let c = colors[i % colors.count]; return [c.0, c.1, c.2, 255] } }

    @Test func aCoversColourCanBeReadInBothModes() throws {
        for color: (UInt8, UInt8, UInt8) in [(20, 60, 200), (250, 230, 40), (200, 20, 40), (30, 160, 90), (120, 60, 220), (240, 120, 180)] {
            let tune = try #require(Tune(pixels: cover([color, (12, 12, 14), (240, 240, 240)])))
            #expect(tune.onLight.contrast(.light) >= 4.5 && tune.onDark.contrast(.dark) >= 4.5, "\(color)")
        }
    }

    @Test func theColourIsTheCoversOwn() throws {
        let blue = try #require(Tune(pixels: cover([(20, 60, 200), (20, 60, 200), (190, 40, 40)])))
        #expect(blue.onLight.blue > blue.onLight.red && blue.onDark.blue > blue.onDark.red)
        let red = try #require(Tune(pixels: cover([(200, 20, 30)])))
        #expect(red.onLight.red > red.onLight.blue && red.onLight.red > red.onLight.green)
    }

    @Test func aGreyCoverKeepsEeveesColour() {
        #expect(Tune(pixels: cover([(20, 20, 20), (128, 128, 128), (230, 230, 230)])) == nil && Tune(pixels: []) == nil)
    }
}
