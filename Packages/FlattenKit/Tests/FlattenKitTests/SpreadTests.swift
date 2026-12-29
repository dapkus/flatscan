import XCTest
@testable import FlattenKit

/// The spread model (Spread.swift) on made-up pictures: an open book is cut at its gutter, and a
/// sheet that only looks like one is left whole.
final class SpreadTests: XCTestCase {
    /// 4 pixels a millimetre: the scale the model reads at.
    private let mmPerPixel = 0.25
    private let widthMM = 340.0, heightMM = 225.0

    private enum Print { case towardsGutter, acrossGutter, alongGutter, none }

    /// A picture 340 by 225 mm. `gutterMM(y)` is where the gutter is at height y (mm); nil for no
    /// line in the picture. Print in rows 6 mm apart, as `print` says.
    private func picture(print: Print, line gutterMM: ((Double) -> Double)?, rule: Bool = false) -> RGB8Image {
        let w = Int(widthMM / mmPerPixel), h = Int(heightMM / mmPerPixel)
        var image = RGB8Image(width: w, height: h, fill: (238, 238, 238))
        for y in 0..<h {
            let ym = (Double(y) + 0.5) * mmPerPixel
            let g = gutterMM?(ym)
            for x in 0..<w {
                let xm = (Double(x) + 0.5) * mmPerPixel
                var v = 238.0
                // The gutter: the right page turns down into it and is in shadow there, darkest at
                // the line; the left page is lit to its edge.
                if let g, !rule, xm >= g { v -= 110 * Maths.exp(-(xm - g) / 3) }
                // A printed rule between two columns: a hair line, and no shadow.
                if let g, rule, abs(xm - g) < 0.2 { v = 40 }
                var ink = false
                let inRows = ym > 20 && ym < heightMM - 20
                let across = ym.truncatingRemainder(dividingBy: 6) < 2      // a row of print 2 mm high
                let word = xm.truncatingRemainder(dividingBy: 10) < 8       // words 8 mm long, 2 mm apart
                let middle = g ?? widthMM / 2
                switch print {
                case .towardsGutter:
                    ink = inRows && across && word && ((xm > 15 && xm < middle - 18) || (xm > middle + 18 && xm < widthMM - 15))
                case .acrossGutter:
                    ink = inRows && across && word && xm > 15 && xm < widthMM - 15
                case .alongGutter:
                    // Rows of print that run down the picture, on both sides of the line.
                    let down = xm.truncatingRemainder(dividingBy: 6) < 2
                    let wordDown = ym.truncatingRemainder(dividingBy: 10) < 8
                    ink = inRows && down && wordDown && xm > 15 && xm < widthMM - 15 && abs(xm - middle) > 12
                case .none:
                    ink = false
                }
                if ink { v = 35 }
                let c = UInt8(max(0, min(255, v)).rounded())
                image.setPixel(x, y, (c, c, c))
            }
        }
        return image
    }

    /// The paper's height: a valley `deepMM` deep along the gutter, level elsewhere.
    private func heights(deepMM: Double, gutterMM: @escaping (Double) -> Double) -> HeightGrid {
        let cell = 16.0
        let columns = Int(widthMM / mmPerPixel / cell) + 1, rows = Int(heightMM / mmPerPixel / cell) + 1
        var values: [Double?] = []
        for j in 0..<rows {
            for i in 0..<columns {
                let xm = Double(i) * cell * mmPerPixel, ym = Double(j) * cell * mmPerPixel
                let d = (xm - gutterMM(ym)) / 14
                values.append(-deepMM * Maths.exp(-d * d))
            }
        }
        return HeightGrid(cell: cell, columns: columns, rows: rows, heightsMM: values)
    }

    // MARK: is it a spread

    func testAnOpenBookIsCutAtItsGutter() throws {
        // The gutter is off the middle and leans: 176 mm at the head, 180 mm at the tail.
        let gutter: (Double) -> Double = { 176 + 4 * $0 / 225 }
        let image = picture(print: .towardsGutter, line: gutter)
        let r = try XCTUnwrap(findSpread(image, mmPerPixel: mmPerPixel, heights: heights(deepMM: 12, gutterMM: gutter)))
        print("SPREAD book: \(r.why) \(r.evidence)")
        XCTAssertTrue(r.split)
        XCTAssertEqual(r.axis, "x")
        XCTAssertEqual(r.extent, image.width)
        XCTAssertEqual(r.gutter[0] * mmPerPixel, 176, accuracy: 1.0)
        XCTAssertEqual(r.gutter[1] * mmPerPixel, 180, accuracy: 1.0)
        XCTAssertGreaterThanOrEqual(r.score, SpreadLimits.splitScore)
    }

    func testABookLyingFlatIsStillCutByItsPrintAndItsLine() throws {
        // No valley that depth can see: the line in the picture and the two pages' print carry it.
        let gutter: (Double) -> Double = { _ in 168 }
        let image = picture(print: .towardsGutter, line: gutter)
        let r = try XCTUnwrap(findSpread(image, mmPerPixel: mmPerPixel, heights: heights(deepMM: 0, gutterMM: gutter)))
        print("SPREAD flat book: \(r.why) \(r.evidence)")
        XCTAssertTrue(r.split)
        XCTAssertEqual(r.gutter[0] * mmPerPixel, 168, accuracy: 1.0)
    }

    /// The colour of `image` at a place, over a square of `n` pixels: the photo's light, given to the model.
    private func light(of image: RGB8Image) -> (Double, Double, Int) -> (Double, Double, Double) {
        { x, y, n in
            var sum = (0.0, 0.0, 0.0)
            let x0 = Int((x - Double(n - 1) / 2).rounded()), y0 = Int((y - Double(n - 1) / 2).rounded())
            for v in y0..<(y0 + n) { for u in x0..<(x0 + n) {
                let p = image.pixel(max(0, min(image.width - 1, u)), max(0, min(image.height - 1, v)))
                sum = (sum.0 + Double(p.0), sum.1 + Double(p.1), sum.2 + Double(p.2))
            } }
            let count = Double(n * n)
            return (sum.0 / count, sum.1 / count, sum.2 / count)
        }
    }

    func testAGutterWhoseShadeWasEvenedAwayIsReadFromThePhoto() throws {
        // The light on the page was evened, and the step at the gutter with it: the photo still has it.
        let gutter: (Double) -> Double = { _ in 168 }
        let evened = picture(print: .towardsGutter, line: nil), photo = picture(print: .towardsGutter, line: gutter)
        let blind = findSpread(evened, mmPerPixel: mmPerPixel, heights: nil)
        XCTAssertFalse(blind?.split ?? false)
        let r = try XCTUnwrap(findSpread(evened, mmPerPixel: mmPerPixel, heights: nil, photoLight: light(of: photo)))
        XCTAssertTrue(r.split)
        XCTAssertEqual(r.gutter[0] * mmPerPixel, 168, accuracy: 1.0)
        // The same book on its side.
        let tall = try XCTUnwrap(findSpread(evened.rotatedClockwise(), mmPerPixel: mmPerPixel, heights: nil, photoLight: light(of: photo.rotatedClockwise())))
        XCTAssertTrue(tall.split)
        XCTAssertEqual(tall.gutter[0] * mmPerPixel, 168, accuracy: 1.0)
    }

    func testPaintAtTheHeadIsNotAMissingLine() throws {
        // The page stops 25 mm short of the picture's head: the gutter runs to the page's own end.
        let gutter: (Double) -> Double = { _ in 170 }
        let whole = picture(print: .towardsGutter, line: gutter)
        var short = whole
        for y in 0..<short.height { for x in 0..<short.width where y < 100 || y == short.height - 1 || x == 0 || x == short.width - 1 {
            short.setPixel(x, y, (201, 202, 203))
        } }
        let a = try XCTUnwrap(findSpread(whole, mmPerPixel: mmPerPixel, heights: nil))
        let b = try XCTUnwrap(findSpread(short, mmPerPixel: mmPerPixel, heights: nil))
        XCTAssertTrue(b.split)
        XCTAssertEqual(b.evidence.lineEnds, a.evidence.lineEnds, accuracy: 0.1)
        XCTAssertEqual(b.gutter[0] * mmPerPixel, 170, accuracy: 1.0)
    }

    func testThePagesEdgeIsTheGutterAndNotTheEndOfItsShade() throws {
        // The left page curls over the gutter: a sharp step at its edge (166 mm), a band of shade on the
        // right page, and a wider and stronger step, spread over 4 mm, where the shade ends (175 mm).
        var image = picture(print: .none, line: nil)
        for y in 0..<image.height { for x in 0..<image.width {
            let xm = (Double(x) + 0.5) * mmPerPixel, ym = (Double(y) + 0.5) * mmPerPixel
            var v = 238.0
            if xm >= 60, xm < 166 { v = 215 }
            if xm >= 166 { v = xm < 173 ? 130 : min(238, 130 + (xm - 173) / 4 * 108) }
            let row = ym > 20 && ym < heightMM - 20 && ym.truncatingRemainder(dividingBy: 6) < 2 && xm.truncatingRemainder(dividingBy: 10) < 8
            if row, (xm > 15 && xm < 148) || (xm > 190 && xm < widthMM - 15) { v = 35 }
            let c = UInt8(v.rounded())
            image.setPixel(x, y, (c, c, c))
        } }
        let r = try XCTUnwrap(findSpread(image, mmPerPixel: mmPerPixel, heights: nil))
        let at = try XCTUnwrap(r.candidates).filter { $0.score >= SpreadLimits.splitScore }
        XCTAssertGreaterThanOrEqual(at.count, 2, "both lines say that a gutter is there")
        XCTAssertTrue(r.split)
        XCTAssertEqual(r.gutter[0] * mmPerPixel, 166, accuracy: 1.0)
        // An edge of paper is narrow, the end of a shade is not.
        let shadeEnd = try XCTUnwrap(at.first { abs($0.start * mmPerPixel - 175) < 1.5 }?.place), edge = try XCTUnwrap(at.first?.place)
        XCTAssertGreaterThan(edge.narrow, 1.5 * shadeEnd.narrow)
    }

    /// A book whose left page curls over the gutter and ends at `edge` mm (it bends a little from head to foot); the shade it casts on the
    /// right page ends 9 mm further on, over 1.5 mm. The page is no lighter than the shade: a little darker at the head and a little
    /// lighter at the foot. `photo`: a picture is printed on it to 3 mm from its edge, on the upper half.
    private func curledBook(edge: Double, photo: Bool) -> RGB8Image {
        var image = picture(print: .none, line: nil)
        for y in 0..<image.height { for x in 0..<image.width {
            let xm = (Double(x) + 0.5) * mmPerPixel, ym = (Double(y) + 0.5) * mmPerPixel, down = ym / heightMM
            let ends = edge + 0.8 * sin(3 * down)
            var c = (238.0, 236.0, 232.0)
            if xm < ends {
                // The page turns from the light towards its edge.
                let v = 226 - 70 * max(0, 1 - (ends - xm) / 45)
                c = (v, v, v - 4)
                if photo, xm > 60, xm < ends - 3, ym > 30, ym < heightMM / 2 { c = (60, 58, 55) }
            } else if xm < ends + 10.5 {
                let v = 168 - 24 * down, out = max(0, (xm - ends - 9) / 1.5)
                c = (v + (238 - v) * out, v + (236 - v) * out, v + 6 + (232 - v - 6) * out)
            }
            let row = ym > 20 && ym < heightMM - 20 && ym.truncatingRemainder(dividingBy: 6) < 2 && xm.truncatingRemainder(dividingBy: 10) < 8
            if row, (xm > 15 && xm < edge - 6) || (xm > edge + 24 && xm < widthMM - 15) { c = (35, 35, 35) }
            image.setPixel(x, y, (UInt8(c.0.rounded()), UInt8(c.1.rounded()), UInt8(c.2.rounded())))
        } }
        return image
    }

    func testAPagesFaintEdgeIsFoundOnTheFarSideOfItsShade() throws {
        for photo in [false, true] { for edge in [160.0, 168, 173] {
            let image = curledBook(edge: edge, photo: photo)
            for turned in [false, true] {
                let r = try XCTUnwrap(findSpread(turned ? image.rotatedClockwise() : image, mmPerPixel: mmPerPixel, heights: nil))
                XCTAssertTrue(r.split, r.why)
                for share in [0.1, 0.5, 0.9] {
                    XCTAssertEqual(r.gutter(at: share) * mmPerPixel, edge + 0.8 * sin(3 * share), accuracy: 1.2,
                                   "edge \(edge), photo \(photo), turned \(turned), at \(share): \(r.source)")
                }
            }
        } }
    }

    func testTheFarSideOfAShadeIsNoGutterOfItsOwn() throws {
        // A sheet with the same faint step on it and no line that says there is a gutter is left whole, and nothing is looked for beside it.
        var image = picture(print: .none, line: nil)
        for y in 0..<image.height { for x in 0..<image.width where (Double(x) + 0.5) * mmPerPixel < 166 { image.setPixel(x, y, (230, 230, 228)) } }
        let r = findSpread(image, mmPerPixel: mmPerPixel, heights: nil)
        XCTAssertFalse(r?.split ?? false)
        XCTAssertTrue(r?.candidates?.allSatisfy { $0.source == "line" && $0.place == nil } ?? true)
    }

    func testACutHarmsThePrintItSlicesOrShaves() {
        // Eight lines of the left page that end at 150 mm, eight of the right that start at 172.
        let spans = (0..<8).flatMap { i -> [(x0: Double, x1: Double, y: Double)] in
            let y = 40 + 8 * Double(i)
            return [(x0: 20, x1: 150, y: y), (x0: 172, x1: 300, y: y)]
        }
        XCTAssertEqual(printCut(spans) { _ in 160 }, 0, "a margin on both sides")
        XCTAssertEqual(printCut(spans) { _ in 200 }, 8, "through the right page's lines")
        XCTAssertEqual(printCut(spans) { _ in 172.6 }, 8, "along the right page's first letters: nothing runs far past it, and it shaves them all")
        XCTAssertEqual(printCut(spans) { _ in 149.5 }, 8, "along the left page's last letters")
        // One stray mark at the page's edge is no line of its print.
        XCTAssertEqual(printCut(spans + [(x0: 157, x1: 159.5, y: 70)]) { _ in 160 }, 0)
        // The cut is asked for at each line's own height.
        XCTAssertEqual(printCut(spans) { y in y < 60 ? 172.5 : 160 }, 3)
    }

    func testACutThroughPrintCountsAgainstALine() {
        var clear = GutterPlace(), through = GutterPlace()
        clear.narrow = 0.4; clear.shade = 0.8
        through.narrow = 0.9; through.shade = 0.9; through.slices = 1
        XCTAssertGreaterThan(clear.score, through.score)
    }

    func testATallPictureIsCutAcross() throws {
        // The same book, the picture on its side: the gutter runs across it.
        let gutter: (Double) -> Double = { _ in 172 }
        let image = picture(print: .towardsGutter, line: gutter)
        let wide = try XCTUnwrap(findSpread(image, mmPerPixel: mmPerPixel, heights: nil))
        let tall = try XCTUnwrap(findSpread(image.rotatedClockwise(), mmPerPixel: mmPerPixel, heights: nil))
        XCTAssertEqual(tall.axis, "y")
        XCTAssertEqual(tall.split, wide.split)
        XCTAssertEqual(tall.gutter[0] * mmPerPixel, 172, accuracy: 1.0)
    }

    func testASheetFoldedInTwoWithPrintAcrossTheFoldIsLeftWhole() throws {
        let fold: (Double) -> Double = { _ in 170 }
        let image = picture(print: .acrossGutter, line: fold)
        let r = try XCTUnwrap(findSpread(image, mmPerPixel: mmPerPixel, heights: heights(deepMM: 12, gutterMM: fold)))
        print("SPREAD print across: \(r.why) \(r.evidence)")
        XCTAssertFalse(r.split)
        XCTAssertGreaterThan(r.evidence.printCrosses, 0.9)
    }

    func testASheetThatWasFoldedInTwoWithPrintAlongTheFoldIsLeftWhole() throws {
        // A mailer opened out and lying flat: the fold shows as a line, the print runs along it.
        let fold: (Double) -> Double = { _ in 170 }
        let image = picture(print: .alongGutter, line: fold)
        let r = try XCTUnwrap(findSpread(image, mmPerPixel: mmPerPixel, heights: heights(deepMM: 0, gutterMM: fold)))
        print("SPREAD print along: \(r.why) \(r.evidence)")
        XCTAssertFalse(r.split)
        XCTAssertGreaterThan(r.evidence.printAlong, 0.9)
    }

    func testAFlatPageInTwoColumnsIsLeftWhole() {
        // Two columns with a clear gap between them, no line there and no valley.
        let image = picture(print: .towardsGutter, line: nil)
        let flat = heights(deepMM: 0) { _ in 170 }
        // No line to weigh: nothing is said of it.
        XCTAssertNil(findSpread(image, mmPerPixel: mmPerPixel, heights: flat))
    }

    func testABlankSheetWithALineDownItsMiddleIsLeftWhole() throws {
        let fold: (Double) -> Double = { _ in 170 }
        let image = picture(print: .none, line: fold)
        let r = try XCTUnwrap(findSpread(image, mmPerPixel: mmPerPixel, heights: heights(deepMM: 0, gutterMM: fold)))
        print("SPREAD blank fold: \(r.why) \(r.evidence)")
        XCTAssertFalse(r.split)
    }

    func testPrintAcrossTheFoldOutweighsAllTheRest() {
        var e = SpreadEvidence()
        e.valley = 1; e.line = 1; e.lineEnds = 1; e.printBoth = 1; e.printCrosses = 1
        XCTAssertLessThan(e.score, SpreadLimits.splitScore)
        e.printCrosses = 0
        XCTAssertGreaterThan(e.score, SpreadLimits.splitScore)
    }

    func testAPhotoPrintedBesideTheGutterDoesNotTakeTheCut() throws {
        // The gutter is a faint line from head to tail; 14 mm beside it a dark photo ends in a far stronger
        // edge, which stops short of the page's tail.
        var image = RGB8Image(width: Int(widthMM / mmPerPixel), height: Int(heightMM / mmPerPixel), fill: (238, 238, 238))
        let gutter = 168.0
        for y in 0..<image.height {
            let ym = (Double(y) + 0.5) * mmPerPixel
            for x in 0..<image.width {
                let xm = (Double(x) + 0.5) * mmPerPixel
                var v = 238.0
                if xm >= gutter { v -= 60 * Maths.exp(-(xm - gutter) / 2) }
                if xm > gutter + 14, xm < widthMM - 20, ym < heightMM - 35 { v = 60 }
                let c = UInt8(v.rounded())
                image.setPixel(x, y, (c, c, c))
            }
        }
        let r = try XCTUnwrap(findSpread(image, mmPerPixel: mmPerPixel, heights: heights(deepMM: 12, gutterMM: { _ in gutter })))
        print("SPREAD photo: \(r.why) \(r.evidence)")
        XCTAssertEqual(r.gutter[0] * mmPerPixel, gutter, accuracy: 1.0)
        XCTAssertEqual(r.gutter[1] * mmPerPixel, gutter, accuracy: 1.0)
        let photo = try XCTUnwrap(r.candidates?.first { abs($0.start * mmPerPixel - gutter - 14) < 1.5 })
        XCTAssertGreaterThan(photo.evidence.line, r.evidence.line)
        XCTAssertLessThan(photo.evidence.lineEnds, r.evidence.lineEnds)
    }

    func testAWavyGutterIsCutAlongItsMiddleWay() throws {
        // A page that curls: the line strays 3 mm either way from straight, and the cut goes through it.
        let gutter: (Double) -> Double = { 172 + 3 * Maths.sin(2 * .pi * $0 / 225) }
        let image = picture(print: .towardsGutter, line: gutter)
        let r = try XCTUnwrap(findSpread(image, mmPerPixel: mmPerPixel, heights: heights(deepMM: 12, gutterMM: gutter)))
        XCTAssertTrue(r.split)
        XCTAssertEqual((r.gutter[0] + r.gutter[1]) / 2 * mmPerPixel, 172, accuracy: 1.0)
        XCTAssertGreaterThan(r.evidence.line, 0.9)
        // The cut follows it: within a millimetre all the way, where a straight one is off by up to 3.
        for y in stride(from: 10.0, through: 215, by: 5) { XCTAssertEqual(r.gutter(at: y / 225) * mmPerPixel, gutter(y), accuracy: 1.0, "at \(y) mm") }
    }

    func testAStraightGutterIsCutStraight() throws {
        let image = picture(print: .towardsGutter, line: { _ in 172 })
        let r = try XCTUnwrap(findSpread(image, mmPerPixel: mmPerPixel, heights: heights(deepMM: 12, gutterMM: { _ in 172 })))
        for y in stride(from: 0.0, through: 1, by: 0.05) { XCTAssertEqual(r.gutter(at: y) * mmPerPixel, 172, accuracy: 0.3) }
    }

    func testABendIsTakenForWhatItIsLikely() {
        func most(_ v: [Double]) -> Double { v.map { abs($0) }.max() ?? 0 }
        func bow(_ mm: Double) -> [Double?] { (0..<40).map { mm * Maths.sin(.pi * (Double($0) + 0.5) / 40) } }
        // As large as a reading wanders: half of it. Much larger: nearly all.
        XCTAssertEqual(most(gutterBend(bow(1), wanderSigma: 1)), 0.5, accuracy: 0.05)
        XCTAssertEqual(most(gutterBend(bow(4), wanderSigma: 1)), 4 * 16 / 17, accuracy: 0.1)
        XCTAssertLessThan(most(gutterBend(bow(0.2), wanderSigma: 1)), 0.02)
        // Two bands that took print for the crease, and some that were not seen, change little.
        var rough = bow(4)
        rough[12] = 9; rough[30] = -6; rough[20] = nil; rough[21] = nil; rough[0] = nil
        for (a, b) in zip(gutterBend(rough, wanderSigma: 1), gutterBend(bow(4), wanderSigma: 1)) { XCTAssertEqual(a, b, accuracy: 0.5) }
        // Too little seen to say: straight.
        XCTAssertEqual(gutterBend((0..<40).map { $0 < 15 ? 3 : nil }, wanderSigma: 1), [0, 0])
    }

    func testAGutterSeenAsAThinSlitIsCutAtTheSlit() throws {
        // Both pages lit to the crease and a dark slit 0.5 mm wide between them: the cut lies on it, not beside it.
        var image = picture(print: .towardsGutter, line: nil)
        for y in 0..<image.height { for x in 0..<2 { image.setPixel(Int(171 / mmPerPixel) + x, y, (60, 60, 60)) } }
        let r = try XCTUnwrap(findSpread(image, mmPerPixel: mmPerPixel, heights: heights(deepMM: 12, gutterMM: { _ in 171 })))
        XCTAssertTrue(r.split)
        XCTAssertEqual(r.gutter[0] * mmPerPixel, 171.25, accuracy: 0.5)
        XCTAssertEqual(r.gutter[1] * mmPerPixel, 171.25, accuracy: 0.5)
    }

    func testALineIsFollowedWhereItMovesAndTheNextOneIsAnother() {
        // Two lines over 20 bands: a strong one that drifts a column a band, and a weaker straight one.
        var step = [[Double]](repeating: [Double](repeating: 0, count: 60), count: 20)
        for b in 0..<20 { step[b][10 + b] = 30; step[b][50] = 10 }
        let ways = strongestWays(step, columns: 0..<60, count: 5, wander: 2, wanderCost: 0.15, apart: 3)
        XCTAssertEqual(ways.count, 2)
        XCTAssertEqual(ways[0], (0..<20).map { 10 + $0 })
        XCTAssertEqual(ways[1], [Int](repeating: 50, count: 20))
        XCTAssertEqual(strongestWays(step, columns: 45..<60, count: 1, wander: 2, wanderCost: 0.15, apart: 3), [[Int](repeating: 50, count: 20)])
    }

    func testAScanSavedBeforeTheseTermsIsStillReadAndCutWhereItWas() throws {
        let old = """
        {"split": true, "axis": "x", "extent": 300, "gutter": [140, 160], "score": 6.2, "source": "valley+line", "why": "",
         "evidence": {"valley": 1, "valleyMM": 12, "valleyDepth": 0.8, "line": 1, "lineHeld": 1, "margin": 0.5,
                      "sideStep": 0.5, "printBoth": 1, "printCrosses": 0, "printAlong": 0.1, "offMiddle": 0}}
        """
        let r = try JSONDecoder().decode(SpreadReport.self, from: Data(old.utf8))
        XCTAssertEqual(r.evidence.margin, 0.5)
        XCTAssertEqual(r.evidence.lineEnds, 0)
        XCTAssertNil(r.bend)
        XCTAssertEqual(cutSpreadPages(numbered(width: 300, height: 200), r).map(\.width), [160, 160])
        XCTAssertEqual(try JSONDecoder().decode(SpreadReport.self, from: JSONEncoder().encode(r)), r)
    }

    func testAPictureTooSmallSaysNothing() {
        XCTAssertNil(findSpread(RGB8Image(width: 60, height: 40, fill: (240, 240, 240)), mmPerPixel: 1, heights: nil))
    }

    // MARK: the cut

    private func report(gutter: [Double], axis: String = "x", extent: Int) -> SpreadReport {
        SpreadReport(split: true, axis: axis, extent: extent, gutter: gutter, score: 6, source: "line",
                     evidence: SpreadEvidence(), why: "", candidates: nil)
    }

    /// A picture in which every pixel has its own colour, and none is white.
    private func numbered(width: Int, height: Int) -> RGB8Image {
        var image = RGB8Image(width: width, height: height)
        for y in 0..<height { for x in 0..<width { image.setPixel(x, y, (UInt8(x % 200), UInt8(y % 200), UInt8((x / 200) * 16 + y / 200))) } }
        return image
    }

    func testEveryPixelOfASpreadIsInOnePageAndOnlyOne() {
        let image = numbered(width: 300, height: 200)
        // A leaning gutter: column 140 at the head, 160 at the tail.
        let pages = cutSpreadPages(image, report(gutter: [140, 160], extent: 300))
        XCTAssertEqual(pages.count, 2)
        XCTAssertEqual(pages[0].width, 160); XCTAssertEqual(pages[1].width, 160)
        XCTAssertEqual(pages[0].height, 200); XCTAssertEqual(pages[1].height, 200)
        let paint: (UInt8, UInt8, UInt8) = (255, 255, 255)
        func same(_ a: (UInt8, UInt8, UInt8), _ b: (UInt8, UInt8, UInt8)) -> Bool { a.0 == b.0 && a.1 == b.1 && a.2 == b.2 }
        for y in 0..<200 {
            for x in 0..<300 {
                let inFirst = x < 160 && same(pages[0].pixel(x, y), image.pixel(x, y))
                let inSecond = x >= 140 && same(pages[1].pixel(x - 140, y), image.pixel(x, y))
                XCTAssertTrue(inFirst != inSecond, "pixel \(x),\(y) is in \(inFirst && inSecond ? "both pages" : "neither page")")
                if x < 160, !inFirst { XCTAssertTrue(same(pages[0].pixel(x, y), paint)) }
                if x >= 140, !inSecond { XCTAssertTrue(same(pages[1].pixel(x - 140, y), paint)) }
            }
        }
        XCTAssertTrue(same(pages[1].pixel(0, 0), image.pixel(140, 0)))
        XCTAssertTrue(same(pages[0].pixel(159, 199), image.pixel(159, 199)))
    }

    func testAGutterAcrossCutsTopFromBottom() {
        let image = numbered(width: 200, height: 300)
        let pages = cutSpreadPages(image, report(gutter: [150, 150], axis: "y", extent: 300))
        XCTAssertEqual(pages.map(\.height), [150, 150])
        XCTAssertEqual(pages.map(\.width), [200, 200])
        XCTAssertEqual(pages[0].pixels, image.cropped(x: 0, y: 0, width: 200, height: 150).pixels)
        XCTAssertEqual(pages[1].pixels, image.cropped(x: 0, y: 150, width: 200, height: 150).pixels)
    }

    func testNothingIsCutFromAPictureLeftWholeOrOfAnotherSize() {
        let image = numbered(width: 300, height: 200)
        var whole = report(gutter: [150, 150], extent: 300)
        whole.split = false
        XCTAssertTrue(cutSpreadPages(image, whole).isEmpty)
        XCTAssertTrue(cutSpreadPages(image, report(gutter: [150, 150], extent: 280)).isEmpty)
    }

    func testABentGutterCutsEveryPixelOnceAndTurnsWithThePicture() {
        var image = numbered(width: 300, height: 200)
        var r = report(gutter: [140, 160], extent: 300)
        r.bend = [0, 6.2, 9.4, -4.3, -7.6, 0]
        var pages = cutSpreadPages(image, r)
        XCTAssertEqual(pages.count, 2)
        for y in 0..<200 {
            let cut = Int(r.gutter(at: (Double(y) + 0.5) / 200).rounded())
            let left = 300 - pages[1].width
            XCTAssertTrue(pages[0].pixel(cut - 1, y) == image.pixel(cut - 1, y))
            XCTAssertTrue(pages[1].pixel(cut - left, y) == image.pixel(cut, y))
            if cut < pages[0].width { XCTAssertTrue(pages[0].pixel(cut, y) == (255, 255, 255)) }
            if cut > left { XCTAssertTrue(pages[1].pixel(cut - left - 1, y) == (255, 255, 255)) }
        }
        for turn in 1...4 {
            r = r.turnedClockwise(height: image.height)
            image = image.rotatedClockwise()
            let turned = pages.map { $0.rotatedClockwise() }
            pages = r.axis == "x" ? turned.reversed() : turned
            for (a, b) in zip(cutSpreadPages(image, r), pages) {
                XCTAssertEqual(a.width, b.width, "turn \(turn)"); XCTAssertEqual(a.height, b.height, "turn \(turn)")
                XCTAssertEqual(a.pixels, b.pixels, "turn \(turn)")
            }
        }
        XCTAssertEqual(r.bend, [0, 6.2, 9.4, -4.3, -7.6, 0])
    }

    func testTheReportTurnsWithThePicture() {
        // Cutting the turned picture by the turned report gives the turned pages, through four quarter turns.
        var image = numbered(width: 300, height: 200)
        var r = report(gutter: [140, 160], extent: 300)
        var pages = cutSpreadPages(image, r)
        for turn in 1...4 {
            r = r.turnedClockwise(height: image.height)
            image = image.rotatedClockwise()
            // Pages side by side keep their order when the gutter comes to lie across; one above the
            // other change places when it comes to stand again.
            let turned = pages.map { $0.rotatedClockwise() }
            pages = r.axis == "x" ? turned.reversed() : turned
            let cut = cutSpreadPages(image, r)
            XCTAssertEqual(cut.count, 2, "turn \(turn)")
            XCTAssertEqual(r.extent, r.axis == "x" ? image.width : image.height)
            for (a, b) in zip(cut, pages) {
                XCTAssertEqual(a.width, b.width, "turn \(turn)"); XCTAssertEqual(a.height, b.height, "turn \(turn)")
                XCTAssertEqual(a.pixels, b.pixels, "turn \(turn)")
            }
        }
        XCTAssertEqual(r.gutter, [140, 160])
        XCTAssertEqual(r.axis, "x")
    }

    // MARK: the pages' outer edges

    /// The open book of `picture`, with its page block beside each page: the pages end `leftMM` and `rightMM`
    /// from the picture's sides, bowed by 2 mm, and beyond them lie the leaves' edges, grey with light lines.
    private func thickBook(leftMM: Double, rightMM: Double, gutter: Double) -> RGB8Image {
        var image = picture(print: .towardsGutter, line: { _ in gutter })
        // The print starts well inside the page.
        for y in 0..<image.height {
            let ym = (Double(y) + 0.5) * mmPerPixel, bow = 2 * Maths.sin(.pi * ym / heightMM)
            for x in 0..<image.width {
                let xm = (Double(x) + 0.5) * mmPerPixel
                let beyond = max(leftMM - bow - xm, xm - (widthMM - rightMM + bow))
                if beyond > -20, xm < 60 || xm > widthMM - 60 { image.setPixel(x, y, (238, 238, 238)) }
                if beyond > 0 {
                    let v: UInt8 = beyond.truncatingRemainder(dividingBy: 4) > 3.5 ? 225 : 185
                    image.setPixel(x, y, (v, v, v))
                }
            }
        }
        return image
    }

    func testThePagesOfAThickBookEndAtTheirOwnEdgesNotAtTheBlocks() throws {
        let image = thickBook(leftMM: 22, rightMM: 14, gutter: 176)
        var r = report(gutter: [176 / mmPerPixel, 176 / mmPerPixel], extent: image.width)
        let edges = findPageEdges(image, mmPerPixel: mmPerPixel, spread: r)
        XCTAssertEqual(edges.count, 2)
        let left = try XCTUnwrap(edges[0]), right = try XCTUnwrap(edges[1])
        print("PAGE EDGES: \(left.score) \(left.evidence) / \(right.score) \(right.evidence)")
        XCTAssertEqual(left.at[0] * mmPerPixel, 22, accuracy: 1.2)
        XCTAssertEqual(left.at[left.at.count / 2] * mmPerPixel, 20, accuracy: 1.2)
        XCTAssertEqual(widthMM - right.at[0] * mmPerPixel, 14, accuracy: 1.2)
        XCTAssertEqual(widthMM - right.at[right.at.count / 2] * mmPerPixel, 12, accuracy: 1.2)
        // The pages hold nothing of the block: all but the odd pixel at the edge is paper, print or paint.
        r.pageEdges = edges
        for page in cutSpreadPages(image, r) {
            var block = 0
            for y in 0..<page.height { for x in 0..<page.width where page.pixel(x, y).0 == 185 { block += 1 } }
            XCTAssertLessThan(Double(block), 0.002 * Double(page.width * page.height))
        }
    }

    func testAPageThatFillsItsOutlineIsLeftAsWideAsItIs() {
        // Print in columns that start on one line down the page, and nothing beyond the page.
        let image = picture(print: .towardsGutter, line: { _ in 176 })
        let r = report(gutter: [176 / mmPerPixel, 176 / mmPerPixel], extent: image.width)
        XCTAssertEqual(findPageEdges(image, mmPerPixel: mmPerPixel, spread: r), [nil, nil])
    }

    func testABoxPrintedOnThePageIsNotItsEdge() {
        // A tinted box 30 mm in from each outer side, from 25 mm under the head to 25 mm above the tail.
        var image = RGB8Image(width: Int(widthMM / mmPerPixel), height: Int(heightMM / mmPerPixel), fill: (238, 238, 238))
        for y in Int(25 / mmPerPixel)..<Int((heightMM - 25) / mmPerPixel) {
            for x in Int(30 / mmPerPixel)..<Int((widthMM - 30) / mmPerPixel) { image.setPixel(x, y, (200, 205, 220)) }
        }
        let r = report(gutter: [170 / mmPerPixel, 170 / mmPerPixel], extent: image.width)
        XCTAssertEqual(findPageEdges(image, mmPerPixel: mmPerPixel, spread: r), [nil, nil])
    }

    func testTheInnermostOfTheLinesAsGoodAsTheBestIsThePagesEdge() {
        func edge(_ at: Double, _ score: Double) -> PageOuterEdge { PageOuterEdge(at: [at, at], evidence: PageEdgeEvidence(), score: score) }
        let least = PageOfBookLimits.cutScore, near = PageOfBookLimits.asGoodAsBest
        XCTAssertNil(choosePageEdge([]))
        XCTAssertNil(choosePageEdge([edge(10, least - 0.1)]))
        XCTAssertEqual(choosePageEdge([edge(10, least + 3), edge(20, least + 3 - near + 0.1), edge(30, least + 3 - near - 0.1)])?.at, [20, 20])
        XCTAssertEqual(choosePageEdge([edge(10, least + 0.2), edge(20, least - 0.1)])?.at, [10, 10])
    }

    func testALineWithTheCoverInsideItGivesWayToThePageFurtherIn() {
        func edge(_ at: Double, _ score: Double, paper: Bool) -> PageOuterEdge {
            var e = PageEdgeEvidence()
            e.offPaper = paper ? 0 : 3 * PageOfBookLimits.paperColour
            return PageOuterEdge(at: [at, at], evidence: e, score: score)
        }
        let least = PageOfBookLimits.cutScore
        // The cover's line is far the strongest; of the lines further in the innermost good one is taken.
        XCTAssertEqual(choosePageEdge([edge(5, least + 4, paper: false), edge(24, least + 1.5, paper: true), edge(38, least + 0.3, paper: true)])?.at, [38, 38])
        // A picture printed to the page's rim: the lines with paper inside them are the block's, further out.
        XCTAssertEqual(choosePageEdge([edge(28, least + 1, paper: true), edge(40, least + 1.2, paper: false)])?.at, [40, 40])
        // Nothing good further in: the line stands.
        XCTAssertEqual(choosePageEdge([edge(5, least + 1, paper: false), edge(24, least - 1, paper: true)])?.at, [5, 5])
    }

    func testAGlossLineOnTheCoverIsNotThePagesEdge() throws {
        // The first page ends 24 mm in; beyond it lies a blue cover, light along its outermost 6 mm.
        var image = picture(print: .towardsGutter, line: { _ in 176 })
        for y in 0..<image.height { for x in 0..<Int(60 / mmPerPixel) {
            let xm = (Double(x) + 0.5) * mmPerPixel
            image.setPixel(x, y, xm < 6 ? (150, 200, 250) : xm < 24 ? (30, 80, 160) : (238, 238, 238))
        } }
        let r = report(gutter: [176 / mmPerPixel, 176 / mmPerPixel], extent: image.width)
        let left = try XCTUnwrap(findPageEdges(image, mmPerPixel: mmPerPixel, spread: r)[0])
        XCTAssertEqual(left.at[left.at.count / 2] * mmPerPixel, 24, accuracy: 1.2)
        XCTAssertLessThan(try XCTUnwrap(left.evidence.offPaper), PageOfBookLimits.paperColour)
    }

    func testTheOutlinesOwnSideIsNoCandidateHoweverDeepThePaintBesideIt() {
        // The outline runs 5 mm inside the picture's border on the left, with paint beyond it.
        var image = picture(print: .towardsGutter, line: { _ in 176 })
        // The paper has grain, so that the paint is the one colour that repeats along the border.
        for y in 0..<image.height { for x in 0..<image.width {
            let c = image.pixel(x, y).0, grain = UInt8((x * 7 + y * 13) % 11), other = UInt8((x + 3 * y) % 9)
            image.setPixel(x, y, x < Int(5 / mmPerPixel) ? (150, 150, 150) : (c - min(c, grain), c - min(c, grain), c - min(c, other)))
        } }
        let r = report(gutter: [176 / mmPerPixel, 176 / mmPerPixel], extent: image.width)
        XCTAssertEqual(findPageEdges(image, mmPerPixel: mmPerPixel, spread: r), [nil, nil])
    }

    func testPagesWithTheirOwnEdgesTurnWithThePicture() {
        var image = numbered(width: 300, height: 200)
        var r = report(gutter: [140, 160], extent: 300)
        r.pageEdges = [PageOuterEdge(at: [20, 30, 24], evidence: PageEdgeEvidence(), score: 5), nil]
        var pages = cutSpreadPages(image, r)
        XCTAssertEqual(pages.map(\.width), [140, 160])
        for turn in 1...4 {
            r = r.turnedClockwise(height: image.height)
            image = image.rotatedClockwise()
            let turned = pages.map { $0.rotatedClockwise() }
            pages = r.axis == "x" ? turned.reversed() : turned
            let cut = cutSpreadPages(image, r)
            XCTAssertEqual(cut.map(\.width), pages.map(\.width), "turn \(turn)")
            XCTAssertEqual(cut.map(\.pixels), pages.map(\.pixels), "turn \(turn)")
        }
        XCTAssertEqual(r.pageEdges?[0]?.at, [20, 30, 24])
        XCTAssertNil(r.pageEdges?[1])
    }

    // MARK: a page's numbers

    func testAPageHasItsOwnSizeAndNoOutline() throws {
        var s = FlattenSummary(stillIndex: 0, stillFile: "a.jpg", dpi: 254, widthPixels: 3000, heightPixels: 2000,
                               widthMM: 300, heightMM: 200, panelCount: 2, creases: [], residualRmsMM: 0.5,
                               poseMode: .tracked, stillPoseTracked: true, framesUsed: 31, frameCount: 31,
                               timings: FlattenTimings(), warnings: [], notes: [])
        s.pageFound = true; s.pageWidthMM = 300; s.pageHeightMM = 200
        s.pageCorners = [[0, 0], [1, 0], [1, 1], [0, 1]]
        s.spread = report(gutter: [1400, 1400], extent: 3000)
        let page = s.pageOfSpread(1, image: RGB8Image(width: 1600, height: 2000, fill: (200, 200, 200)))
        XCTAssertEqual(page.spreadPage, 2)
        XCTAssertNil(page.spread)
        XCTAssertNil(page.pageCorners)
        XCTAssertEqual(page.widthPixels, 1600); XCTAssertEqual(page.heightPixels, 2000)
        XCTAssertEqual(page.widthMM, 160, accuracy: 0.05); XCTAssertEqual(page.heightMM, 200)
        XCTAssertEqual(try XCTUnwrap(page.pageWidthMM), 160, accuracy: 0.05)
        XCTAssertEqual(page.dpi, 254)
    }

    func testTheGutterIsNotReadAsAPagesEdge() throws {
        // A spread to the picture's border all round, its gutter leaning: the paint past the gutter is
        // not the page stopping short.
        var image = RGB8Image(width: 400, height: 300, fill: (255, 255, 255))
        for y in 2..<298 { for x in 2..<398 { let v = UInt8(190 + (x * 7 + y * 13) % 30); image.setPixel(x, y, (v, v, UInt8(180 + (x + y) % 9))) } }
        var s = FlattenSummary(stillIndex: 0, stillFile: "a.jpg", dpi: 100, widthPixels: 400, heightPixels: 300,
                               widthMM: 100, heightMM: 75, panelCount: 2, creases: [], residualRmsMM: 0.5,
                               poseMode: .tracked, stillPoseTracked: true, framesUsed: 31, frameCount: 31,
                               timings: FlattenTimings(), warnings: [], notes: [])
        s.pageFound = true
        s.spread = report(gutter: [170, 230], extent: 400)
        let pages = spreadPages(of: image, summary: s)
        XCTAssertEqual(pages.count, 2)
        for page in pages {
            XCTAssertEqual(try XCTUnwrap(page.summary.edgePaint).share, 0, accuracy: 0.001)
        }
        // Read from the painted page itself, the same gutter would count as a ragged edge.
        XCTAssertGreaterThan(try XCTUnwrap(edgePaint(pages[0].image)).share, EvidenceLimits.edgePaintShare)
    }

    func testASingleSheetsNumbersCarryNoSpread() throws {
        let s = FlattenSummary(stillIndex: 0, stillFile: "a.jpg", dpi: 300, widthPixels: 10, heightPixels: 10,
                               widthMM: 1, heightMM: 1, panelCount: 1, creases: [], residualRmsMM: 0.5,
                               poseMode: .tracked, stillPoseTracked: true, framesUsed: 31, frameCount: 31,
                               timings: FlattenTimings(), warnings: [], notes: [])
        let json = String(decoding: try JSONEncoder().encode(s), as: UTF8.self)
        XCTAssertFalse(json.contains("spread"))
    }
}
