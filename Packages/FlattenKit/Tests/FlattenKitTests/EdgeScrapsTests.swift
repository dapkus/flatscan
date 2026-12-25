import XCTest
@testable import FlattenKit

/// The last of the table inside the trimmed edge goes, whatever its colour; print that runs to
/// the page's edge stays.
final class EdgeScrapsTests: XCTestCase {
    private typealias Colour = (UInt8, UInt8, UInt8)
    private let ppm = 300 / 0.0254
    private let wood: Colour = (150, 105, 60), cover: Colour = (30, 45, 110)
    private let paper: Colour = (225, 225, 222), black: Colour = (25, 25, 25)
    private let width = 100.0, height = 80.0, margin = 12.0

    private func grainy(_ draw: (Double, Double) -> Colour) -> RGB8Image {
        let w = Int(width * ppm / 1000), h = Int(height * ppm / 1000)
        var im = RGB8Image(width: w, height: h, fill: wood)
        var seed: UInt64 = 11
        for y in 0..<h {
            for x in 0..<w {
                let c = draw((Double(x) + 0.5) * 1000 / ppm, (Double(y) + 0.5) * 1000 / ppm)
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                let n = Int((seed >> 33) % 9) - 4
                func v(_ a: UInt8) -> UInt8 { UInt8(max(0, min(255, Int(a) + n))) }
                im.setPixel(x, y, (v(c.0), v(c.1), v(c.2)))
            }
        }
        return im
    }

    /// Straight sides, `margin` millimeters in from the picture's edge.
    private func trim(plainShare: Double = 1) -> PageTrim {
        let k = ppm / 1000, a = margin * k, x1 = (width - margin) * k, y1 = (height - margin) * k
        func side(_ p: Vec2, _ d: Vec2, _ n: Vec2, _ length: Double) -> TrimSide {
            TrimSide(a: p, d: d, n: n, length: length, spacing: k, offsets: [Double](repeating: 0, count: Int(length / k) + 1),
                     found: 0, plainShare: plainShare, table: [150, 105, 60])
        }
        return PageTrim(sides: [side(Vec2(a, a), Vec2(1, 0), Vec2(0, -1), x1 - a), side(Vec2(x1, a), Vec2(0, 1), Vec2(1, 0), y1 - a),
                                side(Vec2(x1, y1), Vec2(-1, 0), Vec2(0, 1), x1 - a), side(Vec2(a, y1), Vec2(0, -1), Vec2(-1, 0), y1 - a)])
    }

    /// Cleans the picture and gives the changed area, square millimeters, and the picture.
    private func cleared(_ im: RGB8Image, _ t: PageTrim) -> (area: Double, image: RGB8Image) {
        var out = im
        let painted = clearEdgeScraps(&out, before: im, trim: t, rim: [], background: nil, reachIn: 0.012, pixelsPerMeter: ppm)
        return (Double(painted.count) * 1e6 / (ppm * ppm), out)
    }
    private func onPage(_ x: Double, _ y: Double) -> Bool { x > margin && x < width - margin && y > margin && y < height - margin }
    private func at(_ im: RGB8Image, _ x: Double, _ y: Double) -> Colour { im.pixel(Int(x * ppm / 1000), Int(y * ppm / 1000)) }

    func testAScrapOfASecondSurfaceGoes() {
        // Another surface along half the foot stands 3 mm inside the edge that was laid.
        let im = grainy { x, y in
            if x > 50, y > height - margin - 3 { return cover }
            return onPage(x, y) ? paper : wood
        }
        let r = cleared(im, trim())
        for x in stride(from: 53.0, to: width - margin - 3, by: 1) {
            for d in [0.5, 1.5, 2.5] { XCTAssertGreaterThan(at(r.image, x, height - margin - d).0, 200, "\(x) \(d)") }
        }
        // The paper stays from half a millimeter inside its edge.
        var lost = 0
        for x in stride(from: margin + 0.5, to: width - margin - 0.5, by: 0.1) {
            for y in stride(from: margin + 0.5, to: height - margin - (x > 49.5 ? 3.5 : 0.5), by: 0.1) where at(im, x, y) != at(r.image, x, y) { lost += 1 }
        }
        XCTAssertEqual(lost, 0)
    }

    func testAWideBlurOfTheEdgeGoes() {
        // The top edge fades over 2 mm, from 1 mm outside the trimmed edge to 1 mm inside.
        let im = grainy { x, y in
            guard x > margin, x < width - margin, y < height - margin else { return wood }
            let f = max(0, min(1, (y - margin + 1) / 2))
            func v(_ a: UInt8, _ b: UInt8) -> UInt8 { UInt8(Double(a) + f * (Double(b) - Double(a))) }
            return (v(wood.0, paper.0), v(wood.1, paper.1), v(wood.2, paper.2))
        }
        XCTAssertLessThan(at(im, 50, margin + 0.2).2, 170)
        let r = cleared(im, trim())
        for x in stride(from: margin + 4, to: width - margin - 4, by: 1) { XCTAssertGreaterThan(at(r.image, x, margin + 0.2).2, 200, "\(x)") }
    }

    func testPrintThatRunsToTheEdgeStays() {
        // A black bar that ends at the right edge, a photograph that bleeds off the top
        // (its colours lie outside the edge too), and a thin rule along the left edge.
        let photo: (Double, Double) -> Colour = { x, y in
            let v = 0.5 + 0.5 * sin(x * 1.3) * cos(y * 0.9)
            return (UInt8(70 + 90 * v), UInt8(50 + 60 * v), UInt8(30 + 40 * v))
        }
        let im = grainy { x, y in
            if x > 30, x < 60, y < margin + 20, y > margin - 4 { return photo(x, y) }
            if x > 70, x < width - margin, y > 50, y < 53 { return black }
            if x > margin + 1, x < margin + 1.5, y > 30, y < 60 { return black }
            // Something black on the table beside the bar.
            if x > width - margin, y > 40, y < 60 { return black }
            return onPage(x, y) ? paper : wood
        }
        let r = cleared(im, trim())
        func changed(_ x: ClosedRange<Double>, _ y: ClosedRange<Double>) -> Int {
            var n = 0
            for a in stride(from: x.lowerBound, through: x.upperBound, by: 0.2) {
                for b in stride(from: y.lowerBound, through: y.upperBound, by: 0.2) where at(im, a, b) != at(r.image, a, b) { n += 1 }
            }
            return n
        }
        XCTAssertEqual(changed(30.3...59.7, (margin + 0.1)...(margin + 19)), 0, "photograph")
        XCTAssertEqual(changed(70...(width - margin - 0.1), 50.1...52.9), 0, "bar")
        XCTAssertEqual(changed((margin + 1.1)...(margin + 1.4), 30.5...59.5), 0, "rule")
    }

    func testAPrintedBlockAlongTheFootStays() {
        // Longer than it is deep, like a shadow, and with a black strip on the table below it.
        let im = grainy { x, y in
            if x > 40, x < 52, y > height - margin - 4, y < height - margin { return black }
            if x > 35, x < 60, y > height - margin + 1 { return black }
            return onPage(x, y) ? paper : wood
        }
        let r = cleared(im, trim())
        var lost = 0
        for x in stride(from: 40.2, to: 51.8, by: 0.1) {
            for y in stride(from: height - margin - 3.9, to: height - margin - 0.1, by: 0.1) where at(im, x, y) != at(r.image, x, y) { lost += 1 }
        }
        XCTAssertEqual(lost, 0)
    }

    /// Paper lost further inside the edge than 0.5 mm, in samples of 0.1 mm along the foot.
    private func lostAtTheFoot(_ im: RGB8Image, _ out: RGB8Image) -> Int {
        var lost = 0
        for x in stride(from: margin + 1, to: width - margin - 1, by: 0.1) {
            for y in stride(from: height - margin - 5, to: height - margin - 0.5, by: 0.1) where at(im, x, y) != at(out, x, y) { lost += 1 }
        }
        return lost
    }

    func testPaperThatFallsIntoShadeIsNotBitten() {
        // The foot curls into shade over 3 mm, unevenly, down to the greys of the table below.
        let table: Colour = (120, 115, 108)
        let im = grainy { x, y in
            guard x > margin, x < width - margin, y > margin else { return table }
            if y > height - margin { return table }
            let depth = 3 + 0.5 * sin(x * 7) * cos(x * 3.1)
            let f = 1 - 0.45 * max(0, min(1, (y - (height - margin - depth)) / depth))
            func v(_ a: UInt8) -> UInt8 { UInt8(Double(a) * f) }
            return (v(paper.0), v(paper.1), v(paper.2))
        }
        XCTAssertEqual(lostAtTheFoot(im, cleared(im, trim()).image), 0)
    }

    func testNoNotchIsCutOutOfAShadedStrip() {
        // A shaded strip 1.2 mm deep along the whole foot; the table has its colour only in part.
        let strip: Colour = (135, 133, 128)
        let im = grainy { x, y in
            guard x > margin, x < width - margin, y > margin else { return wood }
            if y > height - margin { return x > 40 && x < 60 ? strip : (60, 40, 25) }
            return y > height - margin - 1.2 ? strip : paper
        }
        XCTAssertEqual(lostAtTheFoot(im, cleared(im, trim()).image), 0)
    }

    func testAPageAmongOtherThingsIsLeftAlone() {
        let im = grainy { x, y in
            if x > 50, y > height - margin - 3 { return cover }
            return onPage(x, y) ? paper : wood
        }
        XCTAssertEqual(cleared(im, trim(plainShare: 0.3)).area, 0)
    }
}
