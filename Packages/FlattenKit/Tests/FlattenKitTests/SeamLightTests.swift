import XCTest
@testable import FlattenKit

/// The light at a fold the fold model has no crease for: it steps on a line across the
/// page and fades on each side. The step goes; print keeps its contrast; print that only
/// looks like a step is left alone.
final class SeamLightTests: XCTestCase {
    private let ppm = 150 / 0.0254
    private func mm(_ v: Double) -> Int { Int((v * ppm / 1000).rounded()) }

    /// A white page, 200 × 150 mm, with a ridge along x at mid-height: above it the
    /// paper is darker and warmer, fading over 25 mm; below it brighter and bluer.
    /// Lines of dark print cross the page every 6 mm. `flip`: the two flanks change
    /// places in the right half (a ridge lit from one end).
    private func page(flip: Bool = false, ridge: Bool = true, band: Bool = false, strength: Double = 1) -> RGB8Image {
        let w = mm(200), h = mm(150)
        var im = RGB8Image(width: w, height: h, fill: (0, 0, 0))
        let fold = Double(h) / 2
        var seed: UInt64 = 11
        func noise() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double((seed >> 33) % 7) - 3 }
        for y in 0..<h {
            for x in 0..<w {
                var c = (210.0, 208.0, 204.0)
                let d = (Double(y) - fold) / ppm * 1000   // mm from the fold
                if ridge {
                    let above = (d < 0) != (flip && x > w / 2)
                    let k = exp(-abs(d) / 12) * strength
                    if above { c = (c.0 * (1 - 0.15 * k), c.1 * (1 - 0.25 * k), c.2 * (1 - 0.40 * k)) }
                    else { c = (c.0 * (1 + 0.04 * k), c.1 * (1 + 0.08 * k), c.2 * (1 + 0.14 * k)) }
                }
                // A printed tinted band right across, 12 mm tall, with sharp edges.
                if band, d > 20, d < 32 { c = (c.0 * 0.8, c.1 * 0.85, c.2 * 0.6) }
                // Lines of print: 1 mm tall, broken into words.
                let line = (y % mm(6)) < mm(1) && (x / mm(3)) % 3 != 0 && x > mm(15) && x < w - mm(15)
                if line { c = (c.0 * 0.25, c.1 * 0.25, c.2 * 0.25) }
                let n = noise()
                im.setPixel(x, y, (UInt8(max(0, min(255, c.0 + n))), UInt8(max(0, min(255, c.1 + n))), UInt8(max(0, min(255, c.2 + n)))))
            }
        }
        return im
    }

    private func sides(_ im: RGB8Image) -> [(a: Double, b: Double, c: Double)] {
        let w = Double(im.width), h = Double(im.height)
        return [(0, 1, 0), (-1, 0, w - 1), (0, -1, h - 1), (1, 0, 0)]
    }

    /// Mean of the bright pixels (paper) in a box, per channel.
    private func paper(_ im: RGB8Image, x0: Int, y0: Int, x1: Int, y1: Int) -> [Double] {
        var px: [(Double, Double, Double)] = []
        for y in y0..<y1 { for x in x0..<x1 { let c = im.pixel(x, y); px.append((Double(c.0), Double(c.1), Double(c.2))) } }
        px.sort { $0.0 + $0.1 + $0.2 > $1.0 + $1.1 + $1.2 }
        let top = px.prefix(max(1, px.count / 3))
        let n = Double(top.count)
        return [top.reduce(0) { $0 + $1.0 } / n, top.reduce(0) { $0 + $1.1 } / n, top.reduce(0) { $0 + $1.2 } / n]
    }

    private func stepAcrossFold(_ im: RGB8Image, atX x: Int) -> Double {
        let f = im.height / 2
        let a = paper(im, x0: x - mm(8), y0: f - mm(5), x1: x + mm(8), y1: f - mm(3))
        let b = paper(im, x0: x - mm(8), y0: f + mm(3), x1: x + mm(8), y1: f + mm(5))
        return (0..<3).map { abs(a[$0] - b[$0]) }.max()!
    }

    func testAStepOfLightAtAFoldIsFoundAndEvened() {
        var im = page()
        let before = stepAcrossFold(im, atX: im.width / 3)
        XCTAssertGreaterThan(before, 60)
        let seams = evenSeams(&im, sides: sides(im), pixelsPerMeter: ppm, options: ShadingOptions())
        XCTAssertEqual(seams.count, 1)
        XCTAssertTrue(seams[0].alongX)
        XCTAssertEqual(seams[0].at, Double(im.height) / 2, accuracy: Double(mm(4)))
        XCTAssertLessThan(stepAcrossFold(im, atX: im.width / 3), 8)
        XCTAssertLessThan(stepAcrossFold(im, atX: im.width * 2 / 3), 8)
    }

    func testAStepThatChangesSignAlongTheFoldIsEvenedToo() {
        var im = page(flip: true)
        let seams = evenSeams(&im, sides: sides(im), pixelsPerMeter: ppm, options: ShadingOptions())
        XCTAssertEqual(seams.count, 1)
        XCTAssertLessThan(stepAcrossFold(im, atX: im.width / 4), 8)
        XCTAssertLessThan(stepAcrossFold(im, atX: im.width * 3 / 4), 8)
    }

    func testPrintKeepsItsContrastInTheShadow() {
        let raw = page()
        var im = raw
        evenSeams(&im, sides: sides(im), pixelsPerMeter: ppm, options: ShadingOptions())
        // A line of print 6 mm above the fold, in the deepest shadow: ink over paper.
        let f = im.height / 2
        let row = (f - mm(5)) / mm(6) * mm(6) + mm(1) / 2
        func ratio(_ p: RGB8Image) -> Double {
            var ink = 0.0, bare = 0.0, n = 0.0, m = 0.0
            for x in mm(20)..<mm(180) {
                let c = p.pixel(x, row), g = Double(c.1)
                if (x / mm(3)) % 3 != 0 { ink += g; n += 1 } else { bare += g; m += 1 }
            }
            return (ink / n) / (bare / m)
        }
        XCTAssertEqual(ratio(im), ratio(raw), accuracy: 0.04)
    }

    func testAPageWithNoFoldIsLeftAlone() {
        let raw = page(ridge: false)
        var im = raw
        XCTAssertTrue(evenSeams(&im, sides: sides(im), pixelsPerMeter: ppm, options: ShadingOptions()).isEmpty)
        XCTAssertEqual(im.pixels, raw.pixels)
    }

    func testAPrintedBandIsNotTakenForLight() {
        let raw = page(ridge: false, band: true)
        var im = raw
        evenSeams(&im, sides: sides(im), pixelsPerMeter: ppm, options: ShadingOptions())
        // The band's own colour stays: sharp edges are print.
        let f = im.height / 2
        let a = paper(raw, x0: mm(60), y0: f + mm(23), x1: mm(140), y1: f + mm(29))
        let b = paper(im, x0: mm(60), y0: f + mm(23), x1: mm(140), y1: f + mm(29))
        for ch in 0..<3 { XCTAssertEqual(a[ch], b[ch], accuracy: 3) }
    }

    func testEvenShadingBringsBothFlanksToOneWhite() throws {
        var im = page()
        let w = Double(im.width - 1), h = Double(im.height - 1)
        let report = try XCTUnwrap(evenShading(&im, page: [Vec2(0, 0), Vec2(w, 0), Vec2(w, h), Vec2(0, h)], creases: [],
                                               pixelsPerMeter: ppm))
        XCTAssertEqual(report.seams, 1)
        let f = im.height / 2
        let a = paper(im, x0: mm(60), y0: f - mm(5), x1: mm(140), y1: f - mm(3))
        let b = paper(im, x0: mm(60), y0: f + mm(3), x1: mm(140), y1: f + mm(5))
        for ch in 0..<3 {
            XCTAssertEqual(a[ch], b[ch], accuracy: 6)
            XCTAssertEqual(a[ch], 240, accuracy: 10)
        }
    }

    /// A weak step of light on a page whose depth shows no fold at all (a curled letter:
    /// the curl's shading and print set in columns make such lines) is not evened: it
    /// would be drawn as a band across the print. A strong one still is (the test above).
    func testAWeakSeamOnAPageWithNoFoldIsLeftAlone() throws {
        let raw = page(strength: 0.2)
        var probe = raw
        let found = evenSeams(&probe, sides: sides(probe), pixelsPerMeter: ppm, options: ShadingOptions())
        XCTAssertEqual(found.count, 1, "the weak step is not seen at all, so this tests nothing")
        let step = try XCTUnwrap(found.first).step
        XCTAssertLessThan(step, ShadingOptions().seamStepUnfolded)
        let w = Double(raw.width - 1), h = Double(raw.height - 1)
        let corners = [Vec2(0, 0), Vec2(w, 0), Vec2(w, h), Vec2(0, h)]
        var im = raw
        XCTAssertEqual(try XCTUnwrap(evenShading(&im, page: corners, creases: [], pixelsPerMeter: ppm)).seams, 0)
        // With a crease in the model the other way, the same step is a fold across it.
        var crossed = raw
        let x = Double(raw.width / 2)
        XCTAssertEqual(try XCTUnwrap(evenShading(&crossed, page: corners, creases: [(Vec2(x, 0), Vec2(x, h))],
                                                 pixelsPerMeter: ppm)).seams, 1)
    }

    /// A fold the model has is the panels' business: no seam is looked for along it.
    func testASeamAlongTheModelsCreasesIsLeftToThePanels() throws {
        var im = page()
        let w = Double(im.width - 1), h = Double(im.height - 1)
        let f = Double(im.height / 2)
        let report = try XCTUnwrap(evenShading(&im, page: [Vec2(0, 0), Vec2(w, 0), Vec2(w, h), Vec2(0, h)],
                                               creases: [(Vec2(0, f), Vec2(w, f))], pixelsPerMeter: ppm))
        XCTAssertEqual(report.seams, 0)
    }
}
