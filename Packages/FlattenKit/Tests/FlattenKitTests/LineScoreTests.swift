import XCTest
@testable import FlattenKit
@testable import FlattenEval

final class LineScoreTests: XCTestCase {
    private let dpi = 150.0
    private var mm: Double { 25.4 / dpi }

    /// Ink of a letter-like page: 24 rows of print 6 mm apart, a framed box with a
    /// bar chart in it, and a solid logo.
    private func letterInk(_ p: Vec2) -> Double {
        if p.x >= 20, p.x <= 196, p.y >= 28, p.y <= 172 {
            let row = ((p.y - 30) / 6).rounded()
            if row >= 0, row <= 23 {
                // Rows of several lengths, as paragraphs have.
                let length = [176.0, 176, 150, 176, 90, 176, 176, 60][Int(row) % 8]
                let v = TargetGeometry.text(x: p.x - 20, y: p.y - (30 + row * 6), length: length, row: Int(row))
                if v > 0 { return v }
            }
        }
        // A box 70 by 45 mm, its frame 0.4 mm thick, three bars inside.
        let bx = p.x - 30, by = p.y - 190
        if bx >= 0, bx <= 70, by >= 0, by <= 45 {
            if bx < 0.4 || bx > 69.6 || by < 0.4 || by > 44.6 { return 1 }
            for (k, top) in [12.0, 25, 18].enumerated() where bx > 10 + Double(k) * 18 && bx < 22 + Double(k) * 18 && by > top && by < 40 { return 0.8 }
        }
        // A logo.
        if p.x > 150, p.x < 185, p.y > 195, p.y < 215 { return 0.9 }
        return 0
    }

    private func page(source: (Vec2) -> Vec2 = { $0 }) -> RGB8Image {
        let ppm = dpi / 25.4
        let w = Int((215.9 * ppm).rounded()), h = Int((279.4 * ppm).rounded())
        var img = RGB8Image(width: w, height: h, fill: (240, 240, 240))
        for y in 0..<h {
            for x in 0..<w {
                var a = 0.0
                for (sx, sy) in [(0.25, 0.25), (0.75, 0.25), (0.25, 0.75), (0.75, 0.75)] {
                    a += letterInk(source(Vec2((Double(x) + sx) / ppm, (Double(y) + sy) / ppm)))
                }
                let v = UInt8((240 - 205 * a / 4).rounded())
                img.setPixel(x, y, (v, v, v))
            }
        }
        return img
    }

    func testStraightLinesScoreNearZero() {
        let s = scoreLines(page(), mmPerPixel: mm)
        print("SCORE lines straight: \(s.plainWords)")
        XCTAssertTrue(s.linesRunAlongX)
        XCTAssertTrue(s.enough)
        // 24 rows of print and the box's top and bottom.
        XCTAssertGreaterThanOrEqual(s.linesMeasured, 24)
        XCTAssertLessThanOrEqual(s.linesMeasured, 28)
        XCTAssertLessThan(s.rms, 0.08)
        XCTAssertLessThan(s.max, 0.25)
        XCTAssertLessThan(s.angleSpreadDeg, 0.05)
        // All 24 rows begin at the left margin.
        XCTAssertGreaterThanOrEqual(s.marginLines, 22)
        XCTAssertLessThan(s.marginRms, 0.15)
        XCTAssertEqual(s.linesForDirection, s.linesMeasured - 3, accuracy: 3)
    }

    func testAnEndThatIsKeptIsNotPulledAsideByABoxsUpright() throws {
        // The top of a printed box, 20 to 90 mm: at its right end hangs the box's side, a wider line in the same strip. The
        // line of print under it has no such thing.
        let w = 1200, h = 400, ppm = 10.0
        var ink = [Bool](repeating: false, count: w * h)
        for x in 200..<900 { for y in 50..<55 { ink[y * w + x] = true } }
        for x in 892..<900 { for y in 50..<90 { ink[y * w + x] = true } }
        let lines = traceLines(ink: ink, w: w, h: h, mmPerPixel: 1 / ppm, options: LineScoreOptions(), keepsEnds: true)
        let l = try XCTUnwrap(lines.first)
        XCTAssertLessThan(l.along.first!, 24.1); XCTAssertGreaterThan(l.along.last!, 83.9)
        for (a, c) in zip(l.along, l.across) { XCTAssertEqual(c, 5.25, accuracy: 0.15, "at \(a) mm") }
        let without = try XCTUnwrap(traceLines(ink: ink, w: w, h: h, mmPerPixel: 1 / ppm, options: LineScoreOptions()).first)
        XCTAssertEqual(without.along.count, l.along.count - 2)
    }

    func testABentMarginShowsThoughTheLinesStayStraight() {
        // The page slides sideways by a sine of 1 mm down its length: what a crease that
        // runs with the print does when the page is seen from one side.
        let s = scoreLines(page { Vec2($0.x + sin($0.y * 2 * Double.pi / 140), $0.y) }, mmPerPixel: mm)
        print("SCORE lines margin: \(s.plainWords)")
        XCTAssertLessThan(s.rms, 0.08)
        XCTAssertGreaterThanOrEqual(s.marginLines, 20)
        XCTAssertEqual(s.marginRms, 0.7, accuracy: 0.15)
        XCTAssertEqual(s.marginMax, 1.0, accuracy: 0.3)
    }

    func testLinesDownThePictureAreFoundToo() {
        let s = scoreLines(page().rotatedClockwise(), mmPerPixel: mm)
        XCTAssertFalse(s.linesRunAlongX)
        XCTAssertGreaterThanOrEqual(s.linesMeasured, 24)
        XCTAssertLessThan(s.rms, 0.08)
    }

    func testAWaveOfOneMillimetreIsReportedAtItsSize() {
        // Each line rides a sine of 1 mm amplitude, 120 mm long.
        let s = scoreLines(page { Vec2($0.x, $0.y + sin($0.x * 2 * Double.pi / 120)) }, mmPerPixel: mm)
        print("SCORE lines wave: \(s.plainWords)")
        XCTAssertGreaterThanOrEqual(s.linesMeasured, 24)
        // A sine's RMS is its amplitude over √2; the straight fit takes a little away.
        XCTAssertEqual(s.medianLineRms, 0.71, accuracy: 0.12)
        XCTAssertEqual(s.max, 1.0, accuracy: 0.35)
    }

    func testAKinkIsReportedAtItsSizeAndPlace() {
        // The page creased down x = 108 mm: each line a V, 2 mm from tip to ends.
        let s = scoreLines(page { Vec2($0.x, $0.y - 2 * abs($0.x - 108) / 88) }, mmPerPixel: mm)
        print("SCORE lines kink: \(s.plainWords)")
        // Full lines: a V of height 2 lies 2/√12 = 0.58 RMS from its best line, and 1 at most.
        XCTAssertEqual(s.medianLineRms, 0.58, accuracy: 0.1)
        XCTAssertEqual(s.max, 1.0, accuracy: 0.3)
        // The bend is worst at the tip and at the two ends; the bin at the tip shows it.
        let tip = s.deviationAlong[Int(108 / s.binMM)]
        XCTAssertGreaterThan(tip, 0.6)
        XCTAssertLessThan(s.deviationAlong[Int(64 / s.binMM)], 0.4)
        XCTAssertLessThan(s.angleSpreadDeg, 0.6)
    }

    func testLinesThatFanOutAreReportedAsNotParallel() {
        // Lines turn from -0.5° at the top of the print to +0.5° at its foot.
        let s = scoreLines(page { p in
            let a = (p.y - 100) / 70 * 0.5 * Double.pi / 180
            return Vec2(p.x, p.y - (p.x - 108) * tan(a))
        }, mmPerPixel: mm)
        print("SCORE lines fan: \(s.plainWords)")
        XCTAssertLessThan(s.medianLineRms, 0.1)
        XCTAssertEqual(s.angleRangeDeg, 0.95, accuracy: 0.3)
        XCTAssertGreaterThan(s.angleSpreadDeg, 0.2)
        let known = s.angleAcross.filter { $0 > -90 }
        XCTAssertGreaterThan(try XCTUnwrap(known.last) - (known.first ?? 0), 0.5)
    }

    func testABlankPageSaysSo() {
        let s = scoreLines(RGB8Image(width: 600, height: 800, fill: (235, 235, 235)), mmPerPixel: mm)
        XCTAssertEqual(s.linesMeasured, 0)
        XCTAssertFalse(s.enough)
        XCTAssertEqual(s.plainWords, "no lines of print found")
    }
}
