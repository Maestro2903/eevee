import CoreGraphics
import Testing
@testable import EeveePhone

struct StripTests {
    @Test func theOneInFrontIsInTheMiddleAndNothingOverlaps() {
        for at in 0..<40 {
            for open in [0, 0.5, 1] as [CGFloat] {
                let all = Slices.places(CGFloat(at), of: 40, across: 390, open: open) { _ in 60 }
                #expect(abs(all.first { $0.index == at }!.middle) < 0.01)
                for (a, b) in zip(all, all.dropFirst()) { #expect(b.middle - b.wide / 2 - (a.middle + a.wide / 2) > 1.99) }
            }
        }
        #expect(Slices.places(0, of: 1, across: 390, open: 1) { _ in 40 }.count == 1 && Slices.places(0, of: 0, across: 390, open: 1) { _ in 40 }.isEmpty)
    }

    @Test func itMovesWithoutJumpsAndWithTheFinger() {
        func places(_ at: CGFloat, _ open: CGFloat) -> [Int: CGFloat] { Dictionary(uniqueKeysWithValues: Slices.places(at, of: 40, across: 390, open: open) { $0 % 2 == 0 ? 26 : 78 }.map { ($0.index, $0.middle) }) }
        var before = places(-1, 1)
        for n in 1...4200 {
            let now = places(-1 + CGFloat(n) / 100, 1)
            for (i, x) in now { if let was = before[i] { #expect(abs(x - was) < 1.5, "\(n) \(i)") } }
            before = now
        }
        #expect(abs(places(10, 0)[12]! - places(10.5, 0)[12]! - Slices.step / 2) < 0.01)
    }

    @Test func tallPicturesStayBetweenTheBarsAndOthersDoNotMove() {
        let all = CGSize(width: 400, height: 900), bars = Room(top: 120, bottom: 100)
        #expect(bars.place(CGSize(width: 1600, height: 1200), in: all) == CGRect(x: 0, y: 300, width: 400, height: 300))
        let tall = bars.place(CGSize(width: 1080, height: 1920), in: all)
        #expect(tall.minY >= 120 && tall.maxY <= 800.01 && tall.minX > 0 && abs(tall.width / tall.height - 0.5625) < 0.001)
        let some = bars.place(CGSize(width: 400, height: 660), in: all)
        #expect(some.width == 400 && some.minY == 120 && some.maxY == 780)
        #expect(Room().place(CGSize(width: 1080, height: 1920), in: all).width == 400)
        #expect(bars.place(.zero, in: all).size == all && bars.place(CGSize(width: 9, height: 9), in: CGSize(width: 50, height: 50)).size == CGSize(width: 50, height: 50))
    }
}
