import XCTest
@testable import FlattenKit

/// The light evening must not add shade the photo does not have (ShadingBoundary.swift,
/// ShadingCheck.swift). Pages made up here: 152 by 102 mm at 150 dpi, one fold down the
/// middle unless said otherwise.
final class ShadingCheckTests: XCTestCase {
    private let ppm = 150 / 0.0254
    private let w = 900, h = 600
    private let foldX = 450

    private struct Scene {
        /// Paper's level left and right of the true fold.
        var left = 200.0, right = 200.0
        /// The true fold's place at the top and at the bottom of the page, pixels.
        var foldTop = 450.0, foldBottom = 450.0
        /// A printed block: its box and its level against the paper.
        var block: (xs: Range<Int>, ys: Range<Int>, ink: Double)?
        /// A soft round shadow: centre, radius (sigma) in pixels, and depth.
        var shadow: (x: Double, y: Double, sigma: Double, depth: Double)?
        var text = true
    }

    private func isMark(_ x: Int, _ y: Int) -> Bool { y % 14 < 3 && x % 9 < 5 && (y / 14) % 3 != 2 }
    private func inBlock(_ s: Scene, _ x: Int, _ y: Int) -> Bool {
        guard let b = s.block else { return false }
        return b.xs.contains(x) && b.ys.contains(y)
    }

    private func page(_ s: Scene) -> RGB8Image {
        var im = RGB8Image(width: w, height: h)
        for y in 0..<h {
            let fold = s.foldTop + (s.foldBottom - s.foldTop) * Double(y) / Double(h)
            for x in 0..<w {
                var light = Double(x) < fold ? s.left : s.right
                if let sh = s.shadow {
                    let dx = Double(x) - sh.x, dy = Double(y) - sh.y
                    light *= 1 - sh.depth * Maths.exp(-(dx * dx + dy * dy) / (2 * sh.sigma * sh.sigma))
                }
                var ink = 1.0
                if inBlock(s, x, y), let b = s.block {
                    ink = b.ink
                } else if s.text, isMark(x, y) {
                    ink = 0.25
                }
                let v = UInt8(max(0, min(255, light * ink)))
                im.setPixel(x, y, (v, v, v))
            }
        }
        return im
    }

    private var outline: [Vec2] {
        [Vec2(-0.5, -0.5), Vec2(Double(w) - 0.5, -0.5), Vec2(Double(w) - 0.5, Double(h) - 0.5), Vec2(-0.5, Double(h) - 0.5)]
    }
    private func crease(at x: Double) -> [(Vec2, Vec2)] { [(Vec2(x, 0), Vec2(x, Double(h)))] }

    /// Middle level of the bare paper in a box.
    private func paper(_ im: RGB8Image, _ s: Scene, _ xs: Range<Int>, _ ys: Range<Int>) -> Double {
        var v: [Double] = []
        for y in ys { for x in xs where !(s.text && isMark(x, y)) && !inBlock(s, x, y) { v.append(Double(im.pixel(x, y).1)) } }
        v.sort()
        return v.isEmpty ? .nan : v[v.count / 2]
    }
    private func mean(_ im: RGB8Image, _ xs: Range<Int>, _ ys: Range<Int>, where keep: (Int, Int) -> Bool) -> Double {
        var sum = 0.0, n = 0.0
        for y in ys { for x in xs where keep(x, y) { sum += Double(im.pixel(x, y).1); n += 1 } }
        return sum / n
    }
    /// The bare paper's level in every box of a grid over the page, lowest and highest.
    private func paperSpan(_ im: RGB8Image, _ s: Scene, box: Int = 30, skip: (Range<Int>) -> Bool = { _ in false }) -> (lo: Double, hi: Double) {
        var lo = Double.infinity, hi = -Double.infinity
        for y0 in stride(from: 6, to: h - box - 6, by: box) {
            for x0 in stride(from: 6, to: w - box - 6, by: box) where !skip(x0..<(x0 + box)) {
                let v = paper(im, s, x0..<(x0 + box), y0..<(y0 + box))
                if v.isNaN { continue }
                lo = min(lo, v); hi = max(hi, v)
            }
        }
        return (lo, hi)
    }

    func testEvenlyLitPaperWithAFoldAndADarkBlockByItGetsNoBand() throws {
        // A dark block 3 mm from the fold, most of the way down the page.
        var s = Scene()
        s.block = (470..<620, 60..<540, 0.3)
        var im = page(s)
        let r = try XCTUnwrap(evenShading(&im, page: outline, creases: crease(at: 450), pixelsPerMeter: ppm))
        let span = paperSpan(im, s)
        XCTAssertGreaterThan(span.lo, 233, "a band darker than the paper round it")
        XCTAssertLessThan(span.hi, 247, "a band lighter than the paper round it")
        // Right by the fold, between it and the block, and along the block's other side.
        XCTAssertEqual(paper(im, s, 452..<468, 100..<500), 240, accuracy: 6)
        XCTAssertEqual(paper(im, s, 425..<448, 100..<500), 240, accuracy: 6)
        XCTAssertEqual(paper(im, s, 624..<650, 100..<500), 240, accuracy: 6)
        // The block is as dark against the paper as it was.
        XCTAssertEqual(mean(im, 480..<610, 80..<520) { _, _ in true } / 240, 0.3, accuracy: 0.03)
        XCTAssertEqual(r.withdrawnShare, 0, accuracy: 0.02)
    }

    func testADarkBlockByAFoldKeepsItsContrastWhenThePanelsDifferInLight() throws {
        // The block lies on the brighter panel, by the fold; beyond the fold the paper is
        // darker. Neither the boundary nor the check may take the block for shaded paper.
        var s = Scene()
        s.left = 150; s.right = 225
        s.block = (470..<620, 60..<540, 0.3)
        var im = page(s)
        _ = try XCTUnwrap(evenShading(&im, page: outline, creases: crease(at: 450), pixelsPerMeter: ppm))
        XCTAssertEqual(mean(im, 480..<610, 80..<520) { _, _ in true } / 240, 0.3, accuracy: 0.04)
        XCTAssertEqual(paper(im, s, 300..<420, 100..<500), 240, accuracy: 6)
        XCTAssertEqual(paper(im, s, 650..<850, 100..<500), 240, accuracy: 6)
        XCTAssertEqual(paper(im, s, 454..<468, 100..<500), 240, accuracy: 10)
    }

    func testASmoothShadowAcrossAPanelIsStillEvened() throws {
        var s = Scene()
        s.left = 215; s.right = 180
        s.shadow = (250, 300, 150, 0.2)
        var im = page(s)
        // As it is, the shadow is deep: the test means something.
        XCTAssertLessThan(paper(im, s, 235..<265, 285..<315), 0.83 * paper(im, s, 20..<50, 20..<50))
        var plain = im
        let r = try XCTUnwrap(evenShading(&im, page: outline, creases: crease(at: 450), pixelsPerMeter: ppm))
        let span = paperSpan(im, s)
        XCTAssertGreaterThan(span.lo, 231, "the shadow is left")
        XCTAssertLessThan(span.hi, 249)
        XCTAssertEqual(paper(im, s, 235..<265, 285..<315), 240, accuracy: 8)
        // The check finds nothing to withdraw, and the picture is what it is without it.
        XCTAssertEqual(r.withdrawnShare, 0, accuracy: 0.005)
        var o = ShadingOptions()
        o.checkItself = false
        _ = try XCTUnwrap(evenShading(&plain, page: outline, creases: crease(at: 450), pixelsPerMeter: ppm, options: o))
        for y in stride(from: 3, to: h, by: 7) {
            for x in stride(from: 3, to: w, by: 7) {
                XCTAssertEqual(Double(im.pixel(x, y).1), Double(plain.pixel(x, y).1), accuracy: 2, "\(x),\(y)")
            }
        }
    }

    func testABoundaryAFewMillimetresOffTheFoldDoesNotPaintOnePanelsLightOnTheOther() throws {
        var s = Scene()
        s.left = 150; s.right = 225
        // The crease is given 5 mm to either side of the true fold, and is not looked for
        // in the light: the panels are still parted where the light steps.
        for off in [-30.0, 30.0] {
            var o = ShadingOptions()
            o.findCreases = false
            o.evenSeams = false
            var im = page(s)
            let r = try XCTUnwrap(evenShading(&im, page: outline, creases: crease(at: 450 + off), pixelsPerMeter: ppm, options: o))
            // The strip between where the crease was put and where the fold is.
            let strip = off < 0 ? 424..<446 : 454..<476
            XCTAssertEqual(paper(im, s, strip, 40..<560), 240, accuracy: 6, "crease \(off) px off")
            XCTAssertEqual(mean(im, strip, 40..<560, where: isMark) / 240, 0.25, accuracy: 0.04)
            let span = paperSpan(im, s) { $0.contains(450) }
            XCTAssertGreaterThan(span.lo, 233)
            XCTAssertLessThan(span.hi, 247)
            XCTAssertEqual(r.creases.count, 1)
            XCTAssertEqual(abs(r.creases.first?.bentMM ?? 0), 5, accuracy: 1.5)

            // The check on the test: with the boundary left on the crease's line and the
            // division not checked, the strip is a band.
            o.followLight = false
            o.checkItself = false
            var band = page(s)
            _ = try XCTUnwrap(evenShading(&band, page: outline, creases: crease(at: 450 + off), pixelsPerMeter: ppm, options: o))
            XCTAssertGreaterThan(abs(paper(band, s, strip, 40..<560) - 240), 12)
        }
    }

    func testAFoldAtASlantToItsCreaseIsFollowed() throws {
        // The fold runs 4 degrees off the crease the model gives: 7 mm off at each end.
        var s = Scene()
        s.left = 225; s.right = 160
        s.foldTop = 409; s.foldBottom = 491
        var o = ShadingOptions()
        o.findCreases = false
        o.evenSeams = false
        var im = page(s)
        let r = try XCTUnwrap(evenShading(&im, page: outline, creases: crease(at: 450), pixelsPerMeter: ppm, options: o))
        // Either side of the fold near the top and near the bottom, clear of the fold itself.
        XCTAssertEqual(paper(im, s, 424..<446, 30..<70), 240, accuracy: 8)
        XCTAssertEqual(paper(im, s, 380..<402, 30..<70), 240, accuracy: 8)
        XCTAssertEqual(paper(im, s, 454..<476, 530..<570), 240, accuracy: 8)
        XCTAssertEqual(paper(im, s, 498..<520, 530..<570), 240, accuracy: 8)
        XCTAssertGreaterThan(r.creases.first?.bentMM ?? 0, 4)
    }

    func testTheCheckWithdrawsWhatABoundaryFarOffTheFoldWouldAdd() throws {
        // The crease is 15 mm off and nothing moves it or bends the boundary: only the
        // check stands between the strip and the wrong panel's light.
        var s = Scene()
        s.left = 225; s.right = 150
        var o = ShadingOptions()
        o.findCreases = false
        o.evenSeams = false
        o.followLight = false
        var im = page(s)
        let r = try XCTUnwrap(evenShading(&im, page: outline, creases: crease(at: 450 + 88), pixelsPerMeter: ppm, options: o))
        // Dark paper divided by the bright panel's light would come out at 160. More than
        // a cell from the true fold it is the white of the paper beside it.
        XCTAssertEqual(paper(im, s, 500..<536, 40..<560), 240, accuracy: 10)
        XCTAssertEqual(mean(im, 500..<536, 40..<560, where: isMark) / paper(im, s, 500..<536, 40..<560), 0.25, accuracy: 0.04)
        XCTAssertEqual(paper(im, s, 600..<850, 40..<560), 240, accuracy: 6)
        XCTAssertEqual(paper(im, s, 50..<400, 40..<560), 240, accuracy: 6)
        XCTAssertGreaterThan(r.withdrawnShare, 0.02)
        XCTAssertGreaterThan(r.withdrawnMost, 0.2)

        o.checkItself = false
        var band = page(s)
        let plain = try XCTUnwrap(evenShading(&band, page: outline, creases: crease(at: 450 + 88), pixelsPerMeter: ppm, options: o))
        XCTAssertLessThan(paper(band, s, 500..<536, 40..<560), 175)
        XCTAssertEqual(plain.withdrawnShare, 0)
    }

    func testTheCheckNeverLightensPrintAgainstThePaperRoundIt() throws {
        // Blocks by a fold whose crease is 15 mm off: whatever the check does to the
        // strip, no block comes out lighter against bare paper than it was. (A block at
        // the very level of the next panel's paper, 0.67 here, is that paper to the check:
        // see the head of ShadingCheck.swift.)
        for ink in [0.15, 0.4, 0.55, 0.8, 0.9] {
            var s = Scene()
            s.left = 225; s.right = 150
            s.block = (300..<430, 150..<450, ink)
            var o = ShadingOptions()
            o.findCreases = false
            o.evenSeams = false
            o.followLight = false
            var im = page(s)
            _ = try XCTUnwrap(evenShading(&im, page: outline, creases: crease(at: 450 + 88), pixelsPerMeter: ppm, options: o))
            let block = mean(im, 310..<420, 160..<440) { _, _ in true } / paper(im, s, 100..<250, 150..<450)
            // Without the check the faintest block is already taken part of the way to the
            // paper, as a soft shadow would be: the check must add nothing to that.
            o.checkItself = false
            var plain = page(s)
            _ = try XCTUnwrap(evenShading(&plain, page: outline, creases: crease(at: 450 + 88), pixelsPerMeter: ppm, options: o))
            let was = mean(plain, 310..<420, 160..<440) { _, _ in true } / paper(plain, s, 100..<250, 150..<450)
            XCTAssertLessThanOrEqual(block, was + 0.01, "ink \(ink)")
            XCTAssertLessThanOrEqual(block, max(ink + 0.03, was + 0.01), "ink \(ink)")
        }
    }

    func testABlockAsDarkAsTheNextPanelsPaperDoesNotPullTheBoundaryRoundItself() throws {
        // A grey block on the bright panel, against the fold, over a third of its length,
        // a little darker than the dark panel's paper: slice by slice it reads as that
        // panel's paper in a soft shadow. The boundary keeps to the fold all the same.
        var s = Scene()
        s.left = 225; s.right = 150
        s.block = (330..<448, 200..<400, 0.61)
        var o = ShadingOptions()
        o.findCreases = false
        o.evenSeams = false
        var im = page(s)
        let r = try XCTUnwrap(evenShading(&im, page: outline, creases: crease(at: 450), pixelsPerMeter: ppm, options: o))
        let block = mean(im, 340..<440, 210..<390) { _, _ in true }
        XCTAssertEqual(block / paper(im, s, 100..<300, 200..<400), 0.61, accuracy: 0.03)
        XCTAssertEqual(abs(r.creases.first?.bentMM ?? 0), 0, accuracy: 1.5)
        XCTAssertEqual(paper(im, s, 460..<600, 40..<560), 240, accuracy: 6)
    }

    func testTheReportSaysWhatWasDone() throws {
        var s = Scene()
        s.left = 150; s.right = 225
        var im = page(s)
        let r = try XCTUnwrap(evenShading(&im, page: outline, creases: crease(at: 450), pixelsPerMeter: ppm))
        XCTAssertEqual(r.panels, 2)
        XCTAssertEqual(r.creases.count, 1)
        XCTAssertEqual(r.creases.first?.atMM ?? 0, 450 / ppm * 1000, accuracy: 4)
        // Left to right: the darker panel is scaled more.
        XCTAssertEqual(r.paperLevels.count, 2)
        XCTAssertEqual(r.paperLevels[0], 150, accuracy: 4)
        XCTAssertEqual(r.paperLevels[1], 225, accuracy: 4)
        XCTAssertEqual(r.gainLow[0], 1.6, accuracy: 0.06)
        XCTAssertEqual(r.gainHigh[0], 1.6, accuracy: 0.06)
        XCTAssertEqual(r.gainLow[1], 1.07, accuracy: 0.05)
        XCTAssertEqual(r.gainHigh[1], 1.07, accuracy: 0.05)

        // Left alone, with the reason given.
        var coloured = RGB8Image(width: w, height: h, fill: (230, 200, 60))
        var why = ""
        XCTAssertNil(evenShading(&coloured, page: outline, creases: [], pixelsPerMeter: ppm, declined: { why = $0 }))
        XCTAssertFalse(why.isEmpty)

        // flatten.json keeps it.
        var t = ToneReport()
        t.applied = true; t.panels = r.panels; t.creases = r.creases
        t.gainLow = r.gainLow; t.gainHigh = r.gainHigh; t.withdrawnShare = 0.031
        let back = try JSONDecoder().decode(ToneReport.self, from: JSONEncoder().encode(t))
        XCTAssertEqual(back, t)
    }
}
