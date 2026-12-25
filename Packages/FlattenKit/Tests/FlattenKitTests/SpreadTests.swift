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
        let r = try XCTUnwrap(findSpread(image, mmPerPixel: mmPerPixel, heights: heights(deepMM: 12, gutterMM: gutter), creases: []))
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
        let r = try XCTUnwrap(findSpread(image, mmPerPixel: mmPerPixel, heights: heights(deepMM: 0, gutterMM: gutter), creases: []))
        print("SPREAD flat book: \(r.why) \(r.evidence)")
        XCTAssertTrue(r.split)
        XCTAssertEqual(r.gutter[0] * mmPerPixel, 168, accuracy: 1.0)
    }

    func testATallPictureIsCutAcross() throws {
        // The same book, the picture on its side: the gutter runs across it.
        let gutter: (Double) -> Double = { _ in 172 }
        let image = picture(print: .towardsGutter, line: gutter)
        let wide = try XCTUnwrap(findSpread(image, mmPerPixel: mmPerPixel, heights: nil, creases: []))
        let tall = try XCTUnwrap(findSpread(image.rotatedClockwise(), mmPerPixel: mmPerPixel, heights: nil, creases: []))
        XCTAssertEqual(tall.axis, "y")
        XCTAssertEqual(tall.split, wide.split)
        XCTAssertEqual(tall.gutter[0] * mmPerPixel, 172, accuracy: 1.0)
    }

    func testASheetFoldedInTwoWithPrintAcrossTheFoldIsLeftWhole() throws {
        let fold: (Double) -> Double = { _ in 170 }
        let image = picture(print: .acrossGutter, line: fold)
        let r = try XCTUnwrap(findSpread(image, mmPerPixel: mmPerPixel, heights: heights(deepMM: 12, gutterMM: fold), creases: []))
        print("SPREAD print across: \(r.why) \(r.evidence)")
        XCTAssertFalse(r.split)
        XCTAssertGreaterThan(r.evidence.printCrosses, 0.9)
    }

    func testASheetThatWasFoldedInTwoWithPrintAlongTheFoldIsLeftWhole() throws {
        // A mailer opened out and lying flat: the fold shows as a line, the print runs along it.
        let fold: (Double) -> Double = { _ in 170 }
        let image = picture(print: .alongGutter, line: fold)
        let r = try XCTUnwrap(findSpread(image, mmPerPixel: mmPerPixel, heights: heights(deepMM: 0, gutterMM: fold), creases: []))
        print("SPREAD print along: \(r.why) \(r.evidence)")
        XCTAssertFalse(r.split)
        XCTAssertGreaterThan(r.evidence.printAlong, 0.9)
    }

    func testAFlatPageInTwoColumnsIsLeftWhole() throws {
        // Two columns with a clear gap between them, no line there and no valley.
        let image = picture(print: .towardsGutter, line: nil)
        let flat = heights(deepMM: 0) { _ in 170 }
        let r = try XCTUnwrap(findSpread(image, mmPerPixel: mmPerPixel, heights: flat, creases: []))
        print("SPREAD two columns: \(r.why) \(r.evidence)")
        XCTAssertFalse(r.split)
    }

    func testABlankSheetWithALineDownItsMiddleIsLeftWhole() throws {
        let fold: (Double) -> Double = { _ in 170 }
        let image = picture(print: .none, line: fold)
        let r = try XCTUnwrap(findSpread(image, mmPerPixel: mmPerPixel, heights: heights(deepMM: 0, gutterMM: fold), creases: []))
        print("SPREAD blank fold: \(r.why) \(r.evidence)")
        XCTAssertFalse(r.split)
    }

    func testAPictureTooSmallSaysNothing() {
        XCTAssertNil(findSpread(RGB8Image(width: 60, height: 40, fill: (240, 240, 240)), mmPerPixel: 1, heights: nil, creases: []))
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
