import XCTest
@testable import FlattenKit

/// Straightening by the print's own lines: it takes out a known wobble and puts the
/// print nearer where it belongs, and it leaves alone a page that is already straight,
/// a blank page, and print that is curved on purpose.
final class LinePolishTests: XCTestCase {
    private let ppm = 150 / 25.4            // pixels per mm
    private let widthMM = 200.0, heightMM = 150.0
    /// Rows of print: centres every 7 mm.
    private let rows = stride(from: 18.0, through: 132.0, by: 7.0).map { $0 }

    /// Ink of a page of straight print at a place, mm: rows of "words" and two rules.
    private func straightPrint(_ x: Double, _ y: Double) -> Bool {
        guard x > 14, x < 186 else { return false }
        for (i, r) in rows.enumerated() where abs(y - r) < 0.8 {
            let phase = (x + Double(i) * 3.7).truncatingRemainder(dividingBy: 11)
            return phase < 9
        }
        return abs(y - 50.5) < 0.2 || abs(y - 99.5) < 0.2
    }

    /// A picture of print moved by `shift` (mm, across the rows): what is printed at
    /// (x, y) shows at (x, y + shift(x, y)).
    private func picture(shift: (Double, Double) -> Double = { _, _ in 0 },
                         print ink: ((Double, Double) -> Bool)? = nil) -> RGB8Image {
        let ink = ink ?? straightPrint
        let w = Int(widthMM * ppm), h = Int(heightMM * ppm)
        var im = RGB8Image(width: w, height: h, fill: (240, 240, 238))
        for py in 0..<h {
            for px in 0..<w {
                var dark = 0
                for sub in 0..<4 {
                    let x = (Double(px) + 0.25 + 0.5 * Double(sub % 2)) / ppm, y = (Double(py) + 0.25 + 0.5 * Double(sub / 2)) / ppm
                    if ink(x, y - shift(x, y)) { dark += 1 }
                }
                if dark > 0 {
                    let v = UInt8(240 - 50 * dark)
                    im.setPixel(px, py, (v, v, v))
                }
            }
        }
        return im
    }

    /// How far the traced rows lie from where they were printed, mm RMS and worst.
    private func offTruth(_ im: RGB8Image) -> (rms: Double, max: Double, points: Int) {
        let lines = tracePrint(im, mmPerPixel: 1 / ppm, alongX: true, options: LineScoreOptions())
        var sq = 0.0, worst = 0.0, n = 0
        for l in lines {
            let mean = l.across.reduce(0, +) / Double(l.across.count)
            guard let row = rows.min(by: { abs($0 - mean) < abs($1 - mean) }), abs(row - mean) < 1.5 else { continue }
            for a in l.across { sq += (a - row) * (a - row); worst = max(worst, abs(a - row)); n += 1 }
        }
        return ((sq / Double(max(1, n))).squareRoot(), worst, n)
    }

    /// A bump of 1.8 mm beside a crease at x = 110 mm.
    private func bump(_ x: Double, _ y: Double) -> Double {
        1.8 * exp(-0.5 * ((x - 120) / 12) * ((x - 120) / 12)) * exp(-0.5 * ((y - 75) / 25) * ((y - 75) / 25))
    }
    private var crease: [(Vec2, Vec2)] { [(Vec2(110 * ppm, 0), Vec2(110 * ppm, heightMM * ppm))] }

    func testAKnownWobbleBesideACreaseIsTakenOut() {
        var im = picture(shift: bump)
        let before = offTruth(im)
        XCTAssertGreaterThan(before.max, 1.4, "the test page should start with a wobble")
        let bendBefore = scoreLines(im, mmPerPixel: 1 / ppm)
        let report = polishLines(&im, mmPerPixel: 1 / ppm, creases: crease)
        XCTAssertTrue(report.applied)
        XCTAssertLessThanOrEqual(report.peakShiftMM, LinePolishOptions().maxShiftMM)
        let after = offTruth(im), bendAfter = scoreLines(im, mmPerPixel: 1 / ppm)
        // Straighter …
        XCTAssertLessThan(bendAfter.rms, 0.5 * bendBefore.rms, "bend \(bendBefore.rms) → \(bendAfter.rms)")
        XCTAssertLessThan(bendAfter.max, 0.5 * bendBefore.max, "max \(bendBefore.max) → \(bendAfter.max)")
        // … and nearer the truth, not just straight somewhere else.
        XCTAssertGreaterThan(after.points, before.points * 9 / 10)
        XCTAssertLessThan(after.rms, 0.5 * before.rms, "off truth \(before.rms) → \(after.rms)")
        XCTAssertLessThan(after.max, 0.5 * before.max, "worst off truth \(before.max) → \(after.max)")
    }

    func testTheSameWobbleFarFromAnyCreaseIsStillReduced() {
        // No crease known: the shifts are doubted more, yet many lines agree.
        var im = picture(shift: bump)
        let before = offTruth(im)
        let report = polishLines(&im, mmPerPixel: 1 / ppm)
        XCTAssertTrue(report.applied)
        let after = offTruth(im)
        XCTAssertLessThan(after.rms, 0.75 * before.rms, "off truth \(before.rms) → \(after.rms)")
        XCTAssertLessThan(after.max, before.max)
    }

    func testAStraightPageIsLeftExactlyAsItWas() {
        let original = picture()
        var im = original
        let report = polishLines(&im, mmPerPixel: 1 / ppm, creases: crease)
        XCTAssertFalse(report.applied)
        XCTAssertEqual(im, original)
    }

    func testABlankPageIsLeftExactlyAsItWas() {
        let original = picture(print: { _, _ in false })
        var im = original
        let report = polishLines(&im, mmPerPixel: 1 / ppm, creases: crease)
        XCTAssertFalse(report.applied)
        XCTAssertEqual(im, original)
    }

    func testASlightlyTurnedStraightPageIsLeftAlone() {
        // Every line slopes by 1 in 100: straight all the same.
        let original = picture(shift: { x, _ in 0.01 * (x - 100) })
        var im = original
        let report = polishLines(&im, mmPerPixel: 1 / ppm, creases: crease)
        XCTAssertFalse(report.applied)
        XCTAssertEqual(im, original)
    }

    func testPrintCurvedOnPurposeIsNotStraightened() {
        // Among the straight rows: one row replaced by a gentle arc (3 mm of rise over
        // its length), a ring of print like a seal, and a wavy scrawl like a signature.
        func ink(_ x: Double, _ y: Double) -> Bool {
            let arc = 74.0 + 3 * (1 - ((x - 100) / 86) * ((x - 100) / 86))
            if abs(y - 74) < 4.5 { return x > 14 && x < 186 && abs(y - arc) < 0.5 }
            let r = ((x - 50) * (x - 50) + (y - 110) * (y - 110)).squareRoot()
            if r < 16 { return abs(r - 12) < 0.8 }
            if abs(y - 110) < 6, x > 110, x < 180 { return abs(y - 110 - 2.5 * sin(x / 4)) < 0.35 }
            if abs(y - 110) < 17, x > 30, x < 70 { return false }
            return straightPrint(x, y)
        }
        let original = picture(print: ink)
        var im = original
        let report = polishLines(&im, mmPerPixel: 1 / ppm, creases: crease)
        // Either nothing is done, or the arc keeps its rise.
        if report.applied {
            func rise(_ p: RGB8Image) -> Double {
                let lines = tracePrint(p, mmPerPixel: 1 / ppm, alongX: true, options: LineScoreOptions())
                let arcs = lines.filter { l in abs(l.across.reduce(0, +) / Double(l.across.count) - 76) < 2 }
                return arcs.map { $0.across.max()! - $0.across.min()! }.max() ?? 0
            }
            XCTAssertGreaterThan(rise(im), 0.9 * rise(original))
            XCTAssertLessThan(report.peakShiftMM, 0.5)
        } else {
            XCTAssertEqual(im, original)
        }
    }

    func testNoPixelMovesFurtherThanTheLimit() {
        // A wobble of 6 mm is not print gone astray by a little: it is left alone, or
        // moved by no more than the limit.
        var im = picture(shift: { x, y in 6 * exp(-0.5 * ((x - 120) / 12) * ((x - 120) / 12)) })
        let report = polishLines(&im, mmPerPixel: 1 / ppm, creases: crease)
        XCTAssertLessThanOrEqual(report.peakShiftMM, LinePolishOptions().maxShiftMM)
    }

    func testAFieldOfShiftsMovesThePictureByThatMuch() {
        // A uniform field of 1 mm moves every row by 1 mm.
        var field = ShiftField(alongX: true)
        field.nAlong = Int(widthMM / field.cell) + 2; field.nAcross = Int(heightMM / field.cell) + 2
        field.values = [Double](repeating: 1, count: field.nAlong * field.nAcross)
        let im = picture()
        let moved = shifted(im, by: field, mmPerPixel: 1 / ppm)
        let a = offTruth(im), b = offTruth(moved)
        XCTAssertLessThan(a.rms, 0.15)
        XCTAssertEqual(b.rms, 1, accuracy: 0.15)
        XCTAssertGreaterThan(b.points, a.points * 9 / 10)
    }

    func testTheInkKeptIsThatOfThePictureAsLeftAndScoresTheSame() {
        // Found once and handed on (to the wrinkle check): it must be the very map the
        // picture as the polish left it gives, and the lines read from it the same.
        for shift in [bump, { (_: Double, _: Double) in 0.0 }] {
            var im = picture(shift: shift)
            let (report, kept) = polishLinesKeepingInk(&im, mmPerPixel: 1 / ppm, creases: crease)
            guard let ink = kept else { return XCTFail("no ink kept") }
            XCTAssertEqual(ink.ink, inkMap(im, mmPerPixel: 1 / ppm, darkShare: LineScoreOptions().darkShare),
                           "applied: \(report.applied)")
            XCTAssertTrue(ink.fits(width: im.width, height: im.height, mmPerPixel: 1 / ppm, darkShare: LineScoreOptions().darkShare))
            XCTAssertFalse(ink.fits(width: im.width, height: im.height, mmPerPixel: 0.5 / ppm, darkShare: LineScoreOptions().darkShare))
            XCTAssertEqual(scoreLines(ink: ink.ink, w: im.width, h: im.height, mmPerPixel: 1 / ppm),
                           scoreLines(im, mmPerPixel: 1 / ppm))
        }
    }
}
