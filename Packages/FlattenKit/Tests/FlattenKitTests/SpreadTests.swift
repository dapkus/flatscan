import XCTest
@testable import FlattenKit

/// Bound spreads: when a flattened picture is cut into two pages, and where.
final class SpreadTests: XCTestCase {
    /// Pixels per millimetre of the made-up pictures.
    let ppmm = 4.0

    struct Sheet {
        var widthMM: Double
        var heightMM: Double
        /// Height toward the camera at a distance across the sheet, mm.
        var height: (Double) -> Double
    }

    typealias Colour = (UInt8, UInt8, UInt8)

    /// A sheet with lines of print in blocks (from, to) mm across. `linesAcross`: the
    /// lines run across the sheet (as in a book); else down it.
    func picture(_ sheet: Sheet, blocks: [(Double, Double, Colour)], linesAcross: Bool = true,
                 gutterShadeAt: Double? = nil) -> RGB8Image {
        let w = Int(sheet.widthMM * ppmm), h = Int(sheet.heightMM * ppmm)
        var img = RGB8Image(width: w, height: h, fill: (238, 236, 230))
        func set(_ x: Int, _ y: Int, _ c: Colour) {
            guard x >= 0, y >= 0, x < w, y < h else { return }
            let i = (y * w + x) * 3
            img.pixels[i] = c.0; img.pixels[i + 1] = c.1; img.pixels[i + 2] = c.2
        }
        if let g = gutterShadeAt {
            for x in 0..<w {
                let d = abs(Double(x) / ppmm - g)
                guard d < 8 else { continue }
                let f = 1 - 0.35 * (1 - d / 8)
                for y in 0..<h {
                    let i = (y * w + x) * 3
                    for k in 0..<3 { img.pixels[i + k] = UInt8(Double(img.pixels[i + k]) * f) }
                }
            }
        }
        for (from, to, colour) in blocks {
            // Lines 1.2 mm thick every 5 mm; words of 8 to 14 mm with 2 mm between.
            let lineFrom = linesAcross ? 20.0 : from, lineTo = linesAcross ? sheet.heightMM - 20 : to
            let wordFrom = linesAcross ? from : 20.0, wordTo = linesAcross ? to : sheet.heightMM - 20
            var along = lineFrom
            var n = 0
            while along + 1.2 < lineTo {
                var pos = wordFrom
                var word = 0
                while pos < wordTo {
                    let len = min(wordTo - pos, 8 + Double((n * 7 + word * 3) % 7))
                    for a in Int(pos * ppmm)..<Int((pos + len) * ppmm) {
                        for b in Int(along * ppmm)..<Int((along + 1.2) * ppmm) {
                            if linesAcross { set(a, b, colour) } else { set(b, a, colour) }
                        }
                    }
                    pos += len + 2
                    word += 1
                }
                along += 5
                n += 1
            }
        }
        return img
    }

    func layout(_ sheet: Sheet) -> FlattenLayout {
        FlattenLayout(bounds: FlatBounds(sMin: 0, sMax: sheet.widthMM / 1000, tMin: 0, tMax: sheet.heightMM / 1000),
                      pixelsPerMeter: ppmm * 1000, sAlongX: true, sSign: 1, tSign: 1,
                      width: Int(sheet.widthMM * ppmm), height: Int(sheet.heightMM * ppmm))
    }

    func decide(_ sheet: Sheet, _ img: RGB8Image) -> SpreadReport? {
        findSpread(picture: img, layout: layout(sheet),
                   surface: { s, t in Vec3(s, t, sheet.height(s * 1000) / 1000) },
                   camera: Vec3(sheet.widthMM / 2000, sheet.heightMM / 2000, 0.35))
    }

    /// An open book: two pages rising from a deep gutter.
    func book(width: Double = 400, gutter: Double = 200) -> Sheet {
        Sheet(widthMM: width, heightMM: 260) { s in 22 * (1 - exp(-abs(s - gutter) / 25)) }
    }

    let blue: Colour = (20, 30, 120)
    let red: Colour = (130, 20, 20)

    func testBoundSpreadSplitsAtItsGutter() throws {
        let sheet = book()
        let img = picture(sheet, blocks: [(20, 180, blue), (220, 380, red)], gutterShadeAt: 200)
        let r = try XCTUnwrap(decide(sheet, img))
        XCTAssertTrue(r.split, "\(r)")
        XCTAssertEqual(r.axis, "x")
        XCTAssertEqual(r.gutterMM, 200, accuracy: 3)
        XCTAssertGreaterThan(r.confidence, 0.5)
        XCTAssertEqual(r.linesAcross, ["across", "across"])
        // Some of the gutter's shadow comes off each inner edge, but no print.
        XCTAssertLessThan(Double(r.firstEnd) / ppmm, 200)
        XCTAssertGreaterThan(Double(r.firstEnd) / ppmm, 185)
        XCTAssertGreaterThan(Double(r.secondStart) / ppmm, 200)
        XCTAssertLessThan(Double(r.secondStart) / ppmm, 215)
        XCTAssertEqual(r.firstMM[0] + r.secondMM[0], 400 - Double(r.secondStart - r.firstEnd) / ppmm, accuracy: 0.5)
    }

    /// The gutter off the middle of the outline (a strip of a cover taken in on one
    /// side) is still found where it is.
    func testGutterOffTheMiddle() throws {
        let sheet = book(width: 400, gutter: 230)
        let img = picture(sheet, blocks: [(50, 210, blue), (250, 385, red)], gutterShadeAt: 230)
        let r = try XCTUnwrap(decide(sheet, img))
        XCTAssertTrue(r.split, "\(r)")
        XCTAssertEqual(r.gutterMM, 230, accuracy: 3)
    }

    /// A spread whose outline took in a strip of a blue cover on the left: the left
    /// page is cut at the cover's edge, so the two pages are near the same width.
    func testCoverStripIsTakenOffTheWiderPage() throws {
        let sheet = book(width: 400, gutter: 220)
        var img = picture(sheet, blocks: [(60, 200, blue), (240, 380, red)], gutterShadeAt: 220)
        for y in 0..<img.height {
            for x in 0..<Int(30 * ppmm) {
                let i = (y * img.width + x) * 3
                img.pixels[i] = 40; img.pixels[i + 1] = 70; img.pixels[i + 2] = 150
            }
        }
        let r = try XCTUnwrap(decide(sheet, img))
        XCTAssertTrue(r.split, "\(r)")
        XCTAssertEqual(r.outerTrimMM[0], 30, accuracy: 2)
        XCTAssertEqual(r.outerTrimMM[1], 0)
        XCTAssertEqual(r.firstMM[0], r.secondMM[0], accuracy: 12)
        let pages = splitSpread(img, r)
        // No cover left on the left page.
        let p = pages[0]
        let blueCover = stride(from: 0, to: p.pixels.count, by: 3).filter { p.pixels[$0] == 40 && p.pixels[$0 + 2] == 150 }.count
        XCTAssertLessThan(blueCover, p.height * 4)
    }

    /// A letter folded once in half, hard, and opened (as sharp a valley as a book's
    /// gutter), its lines running across the fold.
    func testHalfFoldedLetterWithTextAcrossStaysOnePage() throws {
        let sheet = Sheet(widthMM: 279, heightMM: 216) { s in 0.3 * abs(s - 139.5) }
        let img = picture(sheet, blocks: [(20, 259, blue)])
        let r = try XCTUnwrap(decide(sheet, img))
        XCTAssertFalse(r.split, "split a letter with text across its fold: \(r)")
        XCTAssertGreaterThan(r.valleyDepthMM, 4, "the fold itself should look like a gutter here")
    }

    /// The same letter with its lines along the fold and a blank band at it.
    func testHalfFoldedLetterWithLinesAlongTheFoldStaysOnePage() throws {
        let sheet = Sheet(widthMM: 279, heightMM: 216) { s in 0.3 * abs(s - 139.5) }
        let img = picture(sheet, blocks: [(20, 125, blue), (155, 259, blue)], linesAcross: false)
        let r = try XCTUnwrap(decide(sheet, img))
        XCTAssertFalse(r.split, "split a letter whose lines run along the fold: \(r)")
    }

    /// A letter folded in thirds (a valley and a ridge), even with a clear band at a fold.
    func testZFoldStaysOnePage() throws {
        let sheet = Sheet(widthMM: 279, heightMM: 216) { s in
            s < 93 ? 0.25 * (93 - s) : (s < 186 ? 0.25 * (s - 93) : 0.25 * (279 - s))
        }
        let img = picture(sheet, blocks: [(15, 85, blue), (100, 265, blue)])
        let r = try XCTUnwrap(decide(sheet, img))
        XCTAssertFalse(r.split, "split a Z-folded letter: \(r)")
        XCTAssertTrue(r.reasons.contains { $0.contains("another fold") }, "\(r.reasons)")
    }

    func testFlatPageStaysOnePage() throws {
        let sheet = Sheet(widthMM: 279, heightMM: 216) { _ in 0 }
        let img = picture(sheet, blocks: [(20, 125, blue), (155, 259, blue)])
        let r = try XCTUnwrap(decide(sheet, img))
        XCTAssertFalse(r.split)
    }

    /// Each page is handed on alone: the reader is called once per page, and no page
    /// holds print of the other, though their lines sit at the same heights.
    func testEachPageIsHandedOnAlone() throws {
        let sheet = book()
        let img = picture(sheet, blocks: [(20, 180, blue), (220, 380, red)], gutterShadeAt: 200)
        let r = try XCTUnwrap(decide(sheet, img))
        XCTAssertTrue(r.split)
        var calls: [Int] = []
        let pages = eachSpreadPage(img, r) { index, page -> RGB8Image in
            calls.append(index)
            return page
        }
        XCTAssertEqual(calls, [0, 1])
        func has(_ p: RGB8Image, _ c: Colour) -> Bool {
            stride(from: 0, to: p.pixels.count, by: 3).contains {
                p.pixels[$0] == c.0 && p.pixels[$0 + 1] == c.1 && p.pixels[$0 + 2] == c.2
            }
        }
        XCTAssertTrue(has(pages[0], blue)); XCTAssertFalse(has(pages[0], red))
        XCTAssertTrue(has(pages[1], red)); XCTAssertFalse(has(pages[1], blue))
        XCTAssertEqual(pages[0].height, img.height)
        XCTAssertEqual(pages[0].width + pages[1].width + (r.secondStart - r.firstEnd), img.width)
        // Nothing is handed on for a picture that is one page.
        var whole = r
        whole.split = false
        XCTAssertEqual(eachSpreadPage(img, whole) { $1 }.count, 0)
    }

    /// Turned with the picture, the report cuts the same two pages.
    func testTurnedReportCutsTheSamePages() throws {
        let sheet = book()
        let img = picture(sheet, blocks: [(20, 180, blue), (220, 380, red)], gutterShadeAt: 200)
        let r = try XCTUnwrap(decide(sheet, img))
        var turned = img, report = r
        var pages = splitSpread(img, r)
        for _ in 0..<4 {
            turned = turned.rotatedClockwise()
            report = report.turnedClockwise()
            pages = pages.map { $0.rotatedClockwise() }
            let cut = splitSpread(turned, report)
            XCTAssertEqual(cut.count, 2)
            // As the picture turns the pages may change places: the same two either way.
            XCTAssertTrue((cut[0] == pages[0] && cut[1] == pages[1]) || (cut[0] == pages[1] && cut[1] == pages[0]))
        }
        XCTAssertEqual(report, r)
        XCTAssertTrue(r.turnedClockwise().turnedClockwise().splitsSideBySide)
        XCTAssertFalse(r.turnedClockwise().splitsSideBySide)
    }
}
