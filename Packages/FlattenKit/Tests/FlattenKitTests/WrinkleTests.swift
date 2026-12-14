import XCTest
@testable import FlattenKit

/// The wrinkle report reads shading on blank paper, and then the print. These pages are drawn, not scanned:
/// plain paper with rows of print, then the same with a fold, with a room's uneven
/// light, and with the patchwork shading of crumpled paper.
final class WrinkleTests: XCTestCase {
    private let mmPerPixel = 25.4 / 150

    private struct Rand {
        var state: UInt64
        mutating func next() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 11) / Double(1 << 53)
        }
    }

    /// A page 120 × 160 mm at 150 DPI. `shade(xMM, yMM)` multiplies the paper's light;
    /// `bend(xMM, rowMM)` moves a row of print down by that many millimetres at x.
    private func page(print: Bool = true, seed: UInt64 = 7, paper: Double = 228,
                      bend: (Double, Double) -> Double = { _, _ in 0 },
                      shade: (Double, Double) -> Double = { _, _ in 1 }) -> RGB8Image {
        let w = Int(120 / mmPerPixel), h = Int(160 / mmPerPixel)
        var image = RGB8Image(width: w, height: h, fill: (0, 0, 0))
        var rand = Rand(state: seed)
        // Rows of print: dark strokes of uneven width, a row every 5 mm, 2 mm tall.
        var ink = [Bool](repeating: false, count: w * h)
        if print {
            var y = 12.0
            while y < 150 {
                var x = 12.0
                while x < 108 {
                    let width = 0.2 + 0.5 * rand.next(), gap = 0.3 + 0.6 * rand.next()
                    if rand.next() > 0.15 {
                        let top = y + bend(x, y)
                        for py in Int(top / mmPerPixel)..<Int((top + 2) / mmPerPixel) {
                            for px in Int(x / mmPerPixel)...Int((x + width) / mmPerPixel) { ink[py * w + px] = true }
                        }
                    }
                    x += width + gap
                }
                y += 5
            }
        }
        for py in 0..<h {
            for px in 0..<w {
                let light = ink[py * w + px] ? 40.0 : paper
                let v = light * shade(Double(px) * mmPerPixel, Double(py) * mmPerPixel) + 4 * (rand.next() - 0.5)
                let c = UInt8(max(0, min(paper > 250 ? 255 : 250, v.rounded())))
                image.setPixel(px, py, (c, c, c))
            }
        }
        return image
    }

    /// Shading like crumpled paper's: facets about `cell` mm across, each lit a little
    /// differently, `depth` either way.
    private func crumple(cell: Double = 7, depth: Double = 0.04, seed: UInt64 = 11) -> (Double, Double) -> Double {
        var rand = Rand(state: seed)
        let nx = Int(120 / cell) + 3, ny = Int(160 / cell) + 3
        var seeds: [(x: Double, y: Double, v: Double)] = []
        for j in 0..<ny {
            for i in 0..<nx {
                seeds.append(((Double(i) - 1 + rand.next()) * cell, (Double(j) - 1 + rand.next()) * cell, 2 * rand.next() - 1))
            }
        }
        return { x, y in
            let ci = Int(x / cell) + 1, cj = Int(y / cell) + 1
            var best = Double.infinity, value = 0.0
            for j in max(0, cj - 2)...min(ny - 1, cj + 2) {
                for i in max(0, ci - 2)...min(nx - 1, ci + 2) {
                    let s = seeds[j * nx + i]
                    let d = (s.x - x) * (s.x - x) + (s.y - y) * (s.y - y)
                    if d < best { best = d; value = s.v }
                }
            }
            return 1 + depth * value
        }
    }

    func testFlatPrintedPageIsNotWrinkled() throws {
        let report = try XCTUnwrap(wrinkleSignal(page(), mmPerPixel: mmPerPixel))
        XCTAssertLessThan(report.score, 0.05)
        XCTAssertFalse(report.likely)
        XCTAssertGreaterThan(report.blankShare, 0.2)
    }

    /// Rows of print waving 0.8 mm either way, each row out of step with the next.
    private let wavy: (Double, Double) -> Double = { x, row in 0.8 * sin(x / 9 + row) }

    func testCrumpledShadingWithBentPrintIsWrinkled() throws {
        let report = try XCTUnwrap(wrinkleSignal(page(bend: wavy, shade: crumple()), mmPerPixel: mmPerPixel))
        XCTAssertGreaterThan(report.score, 0.3)
        XCTAssertGreaterThan(report.strongPercent, report.typicalPercent)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(report.linesMeasured), 12)
        XCTAssertGreaterThan(try XCTUnwrap(report.printBendMM), 0.35)
        XCTAssertTrue(report.likely)
    }

    func testCrumpledShadingWithStraightPrintIsNotCalledWrinkled() throws {
        // Shaded like crumpled paper, but the print lies straight: nothing left to mend.
        let report = try XCTUnwrap(wrinkleSignal(page(shade: crumple()), mmPerPixel: mmPerPixel))
        XCTAssertGreaterThan(report.score, 0.3)
        XCTAssertLessThan(try XCTUnwrap(report.printBendMM), 0.2)
        XCTAssertFalse(report.likely)
    }

    func testBentPrintOnEvenPaperIsNotCalledWrinkled() throws {
        // The shading does not pass, so the print is not even measured.
        let report = try XCTUnwrap(wrinkleSignal(page(bend: wavy), mmPerPixel: mmPerPixel))
        XCTAssertLessThan(report.score, 0.1)
        XCTAssertNil(report.printBendMM)
        XCTAssertFalse(report.likely)
    }

    func testTheGateNeedsShadingAndBendBoth() {
        XCTAssertTrue(wrinklesLikely(shadedShare: 0.3, lines: 30, bendMM: 0.45, medianBendMM: 0.2))
        XCTAssertFalse(wrinklesLikely(shadedShare: 0.1, lines: 30, bendMM: 0.45, medianBendMM: 0.2))
        XCTAssertFalse(wrinklesLikely(shadedShare: 0.6, lines: 30, bendMM: 0.1, medianBendMM: 0.07))
        // One badly bent line on a straight page: the over-all bend is high, the median low.
        XCTAssertFalse(wrinklesLikely(shadedShare: 0.3, lines: 30, bendMM: 0.5, medianBendMM: 0.08))
        // Too few lines to trust.
        XCTAssertFalse(wrinklesLikely(shadedShare: 0.3, lines: 9, bendMM: 0.5, medianBendMM: 0.2))
    }

    func testBrightPaperWithPureWhiteSpecksIsStillRead() throws {
        // Paper so bright that many of its pixels are pure white, the colour of the fill.
        let dim = try XCTUnwrap(shadingRoughness(page(), mmPerPixel: mmPerPixel))
        let bright = try XCTUnwrap(shadingRoughness(page(paper: 254), mmPerPixel: mmPerPixel))
        XCTAssertGreaterThan(bright.blankShare, 0.6 * dim.blankShare)
        XCTAssertLessThan(bright.score, 0.05)
    }

    func testFaintCrumpleScoresBetweenFlatAndStrong() throws {
        let flat = try XCTUnwrap(wrinkleSignal(page(), mmPerPixel: mmPerPixel))
        let faint = try XCTUnwrap(wrinkleSignal(page(shade: crumple(depth: 0.012)), mmPerPixel: mmPerPixel))
        let strong = try XCTUnwrap(wrinkleSignal(page(shade: crumple(depth: 0.05)), mmPerPixel: mmPerPixel))
        XCTAssertLessThan(flat.score, faint.score)
        XCTAssertLessThan(faint.score, strong.score)
    }

    func testOneFoldIsNotWrinkled() throws {
        // A dark line 2 mm wide down the middle, and one half lit 1.5% less than the other.
        let folded = page { x, _ in (abs(x - 60) < 1 ? 0.93 : 1) * (x > 60 ? 0.985 : 1) }
        let report = try XCTUnwrap(wrinkleSignal(folded, mmPerPixel: mmPerPixel))
        XCTAssertFalse(report.likely)
        XCTAssertLessThan(report.score, 0.1)
    }

    func testUnevenRoomLightIsNotWrinkled() throws {
        // A fifth darker from one corner to the other.
        let lit = page { x, y in 1 - 0.2 * (x / 120 + y / 160) / 2 }
        let report = try XCTUnwrap(wrinkleSignal(lit, mmPerPixel: mmPerPixel))
        XCTAssertFalse(report.likely)
        XCTAssertLessThan(report.score, 0.05)
    }

    func testTurningThePictureChangesLittle() throws {
        let image = page(bend: wavy, shade: crumple())
        let a = try XCTUnwrap(wrinkleSignal(image, mmPerPixel: mmPerPixel))
        let b = try XCTUnwrap(wrinkleSignal(image.rotatedClockwise(), mmPerPixel: mmPerPixel))
        XCTAssertEqual(a.score, b.score, accuracy: 0.05)
        XCTAssertTrue(a.likely)
        XCTAssertEqual(a.likely, b.likely)
    }

    func testBackgroundAndWhiteSurroundAreNotRead() throws {
        // Nothing but fill: no answer.
        XCTAssertNil(wrinkleSignal(RGB8Image(width: 700, height: 900, fill: (255, 255, 255)), mmPerPixel: mmPerPixel))
        XCTAssertNil(wrinkleSignal(RGB8Image(width: 700, height: 900, fill: (112, 112, 112)), mmPerPixel: mmPerPixel,
                                   background: (112, 112, 112)))
        // A flat page with a white surround reads as the page alone does.
        let inner = page()
        var framed = RGB8Image(width: inner.width + 200, height: inner.height + 200, fill: (255, 255, 255))
        for y in 0..<inner.height { for x in 0..<inner.width { framed.setPixel(x + 100, y + 100, inner.pixel(x, y)) } }
        let report = try XCTUnwrap(wrinkleSignal(framed, mmPerPixel: mmPerPixel))
        XCTAssertFalse(report.likely)
        XCTAssertLessThan(report.score, 0.05)
    }

    func testTooSmallAPictureGivesNoAnswer() {
        XCTAssertNil(wrinkleSignal(RGB8Image(width: 20, height: 20, fill: (200, 200, 200)), mmPerPixel: mmPerPixel))
        XCTAssertNil(wrinkleSignal(page(), mmPerPixel: 0))
    }

    func testBoxSumMatchesADirectSum() {
        var rand = Rand(state: 3)
        let w = 9, h = 7
        let a = (0..<(w * h)).map { _ in rand.next() }
        let s = boxSum(a, w, h, 2)
        for y in 0..<h {
            for x in 0..<w {
                var direct = 0.0
                for yy in max(0, y - 2)...min(h - 1, y + 2) { for xx in max(0, x - 2)...min(w - 1, x + 2) { direct += a[yy * w + xx] } }
                XCTAssertEqual(s[y * w + x], direct, accuracy: 1e-9)
            }
        }
    }
}
