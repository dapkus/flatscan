import XCTest
@testable import FlattenKit

/// The shadow of a hand or a phone across an open book (CastShadow.swift), on drawn spreads: 4 pixels to
/// the millimetre, 300 by 200 mm, the gutter down the middle.
final class CastShadowTests: XCTestCase {
    private let mmPerPixel = 0.25
    private let width = 1200, height = 800

    private func spread(axis: String = "x", split: Bool = true) -> SpreadReport {
        SpreadReport(split: split, axis: axis, extent: width, gutter: [600, 600], score: 6, source: "line",
                     evidence: SpreadEvidence(), why: "")
    }

    /// A drawn spread: paper with grain, the book's own shade (a dip at the gutter, a fall at the outer sides), lines of
    /// print, and `light` on top, which takes a place in mm and gives a factor.
    private func book(print: Bool = true, light: (Double, Double) -> Double = { _, _ in 1 }) -> RGB8Image {
        var image = RGB8Image(width: width, height: height)
        for y in 0..<height {
            for x in 0..<width {
                let mx = Double(x) * mmPerPixel, my = Double(y) * mmPerPixel
                let fromGutter = abs(mx - 150)
                var level = 232.0 * (1 - 0.35 * max(0, 1 - fromGutter / 25))
                level *= 1 - 0.15 * max(0, (fromGutter - 120) / 30)
                level *= light(mx, my)
                level += Double((x * 7 + y * 13) % 5) - 2
                let inLines = my > 20 && my < 180 && fromGutter > 20 && fromGutter < 130
                if print, inLines, y % 20 < 7, (x / 5) % 3 != 0 { level = 50 }
                let v = UInt8(max(0, min(255, level)))
                image.setPixel(x, y, (v, v, v))
            }
        }
        return image
    }

    /// A round-ended shadow of the given depth on the second page, with an edge `soft` mm wide.
    private func hand(depth: Double, soft: Double = 8) -> (Double, Double) -> Double {
        { x, y in
            let dx = (x - 225) / 40, dy = (y - 110) / 50
            let out = ((dx * dx + dy * dy).squareRoot() - 1) * 45 / soft
            return 1 - depth * max(0, min(1, 0.5 - out))
        }
    }

    func testABooksOwnShadeIsNotAShadowAcrossIt() throws {
        let r = try XCTUnwrap(castShadow(book(), mmPerPixel: mmPerPixel, spread: spread()))
        XCTAssertEqual(r.pages.count, 2)
        for p in r.pages { XCTAssertLessThan(try XCTUnwrap(p), 0.01) }
    }

    func testAShadowAcrossOnePageIsFoundOnThatPage() throws {
        let r = try XCTUnwrap(castShadow(book(light: hand(depth: 0.2)), mmPerPixel: mmPerPixel, spread: spread()))
        XCTAssertLessThan(try XCTUnwrap(r.pages[0]), 0.01)
        XCTAssertGreaterThan(try XCTUnwrap(r.pages[1]), EvidenceLimits.castShadowShare)
        XCTAssertEqual(r.share, r.pages[1])
    }

    func testAFaintShadowAndASlowFallOfLightDoNotMark() throws {
        let faint = try XCTUnwrap(castShadow(book(light: hand(depth: 0.02)), mmPerPixel: mmPerPixel, spread: spread()))
        XCTAssertLessThan(try XCTUnwrap(faint.share), 0.02)
        // A quarter of the light lost from head to foot: no edge anywhere.
        let slow = try XCTUnwrap(castShadow(book(light: { _, y in 1 - 0.25 * y / 200 }), mmPerPixel: mmPerPixel, spread: spread()))
        XCTAssertLessThan(try XCTUnwrap(slow.share), 0.02)
    }

    func testAPrintedBoxIsNotAShadow() throws {
        // A tinted box with sharp edges, 60 by 50 mm.
        let box: (Double, Double) -> Double = { x, y in x > 190 && x < 250 && y > 70 && y < 120 ? 0.85 : 1 }
        let r = try XCTUnwrap(castShadow(book(print: false, light: box), mmPerPixel: mmPerPixel, spread: spread()))
        XCTAssertLessThan(try XCTUnwrap(r.share), 0.01)
    }

    func testOfAPageThatIsAPictureNothingIsSaid() throws {
        let photo: (Double, Double) -> Double = { x, y in x > 170 && x < 292 && y > 8 && y < 185 ? 0.3 + 0.3 * abs(Maths.sin(y / 9)) : 1 }
        let r = try XCTUnwrap(castShadow(book(light: photo), mmPerPixel: mmPerPixel, spread: spread()))
        XCTAssertNotNil(r.pages[0])
        XCTAssertNil(r.pages[1])
    }

    func testWithoutAGutterNothingIsSaid() {
        XCTAssertNil(castShadow(book(light: hand(depth: 0.2)), mmPerPixel: mmPerPixel, spread: spread(split: false)))
    }

    func testATurnedSpreadReadsTheSame() throws {
        let image = book(light: hand(depth: 0.2)), upright = spread()
        let before = try XCTUnwrap(castShadow(image, mmPerPixel: mmPerPixel, spread: upright))
        let turned = upright.turnedClockwise(height: height)
        XCTAssertEqual(turned.axis, "y")
        let after = try XCTUnwrap(castShadow(image.rotatedClockwise(), mmPerPixel: mmPerPixel, spread: turned))
        for (a, b) in zip(before.pages, after.pages) { XCTAssertEqual(try XCTUnwrap(a), try XCTUnwrap(b), accuracy: 0.01) }
    }

    // MARK: the term

    private func summary() -> FlattenSummary {
        var s = FlattenSummary(stillIndex: 0, stillFile: "a.jpg", dpi: 300, widthPixels: width, heightPixels: height,
                               widthMM: 300, heightMM: 200, panelCount: 1, creases: [], residualRmsMM: 0.5,
                               poseMode: .tracked, stillPoseTracked: true, framesUsed: 31, frameCount: 31,
                               timings: FlattenTimings(), warnings: [], notes: [])
        s.pageFound = true; s.pageConfidence = 1; s.medianPageDistanceM = 0.33
        return s
    }

    func testTheTermMarksThePageAndSaysShadow() throws {
        var s = summary()
        s.castShadow = CastShadowReport(pages: [nil, EvidenceLimits.castShadowShare - 0.001])
        XCTAssertEqual(s.verdict.grade, .good)
        s.castShadow = CastShadowReport(pages: [0.01, 0.12])
        XCTAssertEqual(s.evidence.map(\.name), ["cast-shadow"])
        XCTAssertEqual(s.verdict.grade, .check)
        XCTAssertEqual(s.pageMark.reason, PageMarkReason.shadow)
        XCTAssertFalse(s.doubts.joined().contains("flat"))
        // Moving the phone would not take the shadow away: no slow sweep is asked for this.
        XCTAssertTrue(PageMarkReason.photoFaults.contains(PageMarkReason.shadow))
        // A file from before the measure decodes and has no such term.
        s.castShadow = nil
        XCTAssertEqual(try JSONDecoder().decode(FlattenSummary.self, from: JSONEncoder().encode(s)).verdict.grade, .good)
    }

    func testEachPageOfASpreadHasItsOwnShadowThroughTurns() {
        var s = summary()
        s.spread = spread()
        s.castShadow = CastShadowReport(pages: [0.01, 0.12])
        let page = RGB8Image(width: 600, height: 800, fill: (200, 201, 202))
        XCTAssertEqual(s.pageOfSpread(0, image: page).verdict.grade, .good)
        XCTAssertEqual(s.pageOfSpread(1, image: page).verdict.grade, .check)
        // One quarter turn keeps the pages' order; the second changes it.
        let once = s.turnedClockwise(), twice = once.turnedClockwise()
        XCTAssertEqual(once.castShadow?.pages, [0.01, 0.12])
        XCTAssertEqual(twice.castShadow?.pages, [0.12, 0.01])
    }
}
