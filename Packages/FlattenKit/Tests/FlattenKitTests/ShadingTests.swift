import XCTest
@testable import FlattenKit

final class ShadingTests: XCTestCase {
    private let ppm = 150 / 0.0254
    private let w = 900, h = 600
    /// True creases, pixels along x.
    private let creaseX = [300.0, 600.0]

    /// A page of three panels, each at its own brightness and tint, each with a gradient
    /// down it. On it: text-like marks at a quarter of the paper's level, a blue block in
    /// the first panel and a grey box in the last.
    private func page(levels: [Double] = [150, 232, 188], paper: (Double, Double, Double) = (1, 1, 1)) -> RGB8Image {
        var im = RGB8Image(width: w, height: h)
        let tint: [(Double, Double, Double)] = [(0.96, 1.0, 1.05), (1.0, 1.0, 1.0), (1.03, 1.0, 0.96)]
        for y in 0..<h {
            for x in 0..<w {
                let p = x < 300 ? 0 : (x < 600 ? 1 : 2)
                let light = levels[p] * (0.92 + 0.16 * Double(y) / Double(h))
                var ink = (1.0, 1.0, 1.0)
                if isMark(x, y) { ink = (0.25, 0.25, 0.25) }
                if isBlue(x, y) { ink = (0.35, 0.55, 0.95) }
                if isGrey(x, y) { ink = (0.8, 0.8, 0.8) }
                func v(_ k: Double, _ t: Double, _ pc: Double) -> UInt8 { UInt8(max(0, min(255, light * k * t * pc))) }
                im.setPixel(x, y, (v(ink.0, tint[p].0, paper.0), v(ink.1, tint[p].1, paper.1), v(ink.2, tint[p].2, paper.2)))
            }
        }
        return im
    }
    private func isMark(_ x: Int, _ y: Int) -> Bool { !isBlue(x, y) && !isGrey(x, y) && y % 14 < 3 && x % 9 < 5 && (y / 14) % 3 != 2 }
    private func isBlue(_ x: Int, _ y: Int) -> Bool { x >= 60 && x < 180 && y >= 80 && y < 200 }
    private func isGrey(_ x: Int, _ y: Int) -> Bool { x >= 660 && x < 840 && y >= 350 && y < 470 }

    private var outline: [Vec2] { [Vec2(-0.5, -0.5), Vec2(Double(w) - 0.5, -0.5), Vec2(Double(w) - 0.5, Double(h) - 0.5), Vec2(-0.5, Double(h) - 0.5)] }
    private func creases(at xs: [Double]) -> [(Vec2, Vec2)] { xs.map { (Vec2($0, 0), Vec2($0, Double(h))) } }

    /// Middle green level of the bare paper in a box.
    private func paper(_ im: RGB8Image, _ xs: Range<Int>, _ ys: Range<Int>) -> Double {
        var v: [Double] = []
        for y in ys { for x in xs where !isMark(x, y) && !isBlue(x, y) && !isGrey(x, y) { v.append(Double(im.pixel(x, y).1)) } }
        v.sort()
        return v[v.count / 2]
    }
    private func mean(_ im: RGB8Image, _ xs: Range<Int>, _ ys: Range<Int>, where keep: (Int, Int) -> Bool) -> (Double, Double, Double) {
        var s = (0.0, 0.0, 0.0), n = 0.0
        for y in ys { for x in xs where keep(x, y) {
            let p = im.pixel(x, y)
            s.0 += Double(p.0); s.1 += Double(p.1); s.2 += Double(p.2); n += 1
        } }
        return (s.0 / n, s.1 / n, s.2 / n)
    }

    private func assertEven(_ im: RGB8Image, file: StaticString = #filePath, line: UInt = #line) {
        // Bare paper is one white: in every panel, top and bottom.
        var all: [Double] = []
        for xs in [20..<280, 320..<580, 620..<880] {
            for ys in [20..<150, 230..<340, 480..<580] { all.append(paper(im, xs, ys)) }
        }
        XCTAssertLessThan((all.max() ?? 0) - (all.min() ?? 0), 8, "paper levels \(all)", file: file, line: line)
        XCTAssertEqual(all.reduce(0, +) / Double(all.count), 240, accuracy: 6, file: file, line: line)
        // The marks are as dark against the paper as they were.
        for xs in [20..<280, 320..<580] {
            let m = mean(im, xs, 230..<340, where: isMark).1
            XCTAssertEqual(m / paper(im, xs, 230..<340), 0.25, accuracy: 0.04, file: file, line: line)
        }
        // The blue block is still blue, and as dark against the paper.
        let blue = mean(im, 70..<170, 90..<190, where: { _, _ in true })
        XCTAssertGreaterThan(blue.2, blue.0 * 2.0, "\(blue)", file: file, line: line)
        XCTAssertEqual(blue.1 / 240, 0.55, accuracy: 0.07, "\(blue)", file: file, line: line)
        // The grey box is still grey.
        let grey = mean(im, 670..<830, 360..<460, where: { _, _ in true })
        XCTAssertEqual(grey.1 / 240, 0.8, accuracy: 0.05, "\(grey)", file: file, line: line)
    }

    func testPanelsOfDifferentBrightnessComeOutOneWhite() throws {
        var im = page()
        // As it is, the panels are far apart: the test means something.
        XCTAssertGreaterThan(paper(im, 320..<580, 230..<340) - paper(im, 20..<280, 230..<340), 60)
        var o = ShadingOptions()
        o.findCreases = false
        let r = try XCTUnwrap(evenShading(&im, page: outline, creases: creases(at: creaseX), pixelsPerMeter: ppm, options: o))
        XCTAssertEqual(r.panels, 3)
        assertEven(im)
        // No seam: right at a crease the paper is no darker or brighter than beside it.
        for cx in [300, 600] {
            let at = paper(im, (cx - 6)..<(cx + 6), 230..<340)
            XCTAssertEqual(at, 240, accuracy: 30, "seam at \(cx)")
        }
    }

    func testCreasesPlacedWronglyAreMovedToTheJumpInBrightness() throws {
        var im = page()
        // 15 mm off, as depth places a shallow crease.
        let off = 0.015 * ppm
        // The panels' own creases are what is tried here: not the fold lines found first.
        var o = ShadingOptions()
        o.evenSeams = false
        let r = try XCTUnwrap(evenShading(&im, page: outline, creases: creases(at: creaseX.map { $0 - off }), pixelsPerMeter: ppm, options: o))
        XCTAssertEqual(r.creasesMoved, 2)
        XCTAssertEqual(r.panels, 3)
        assertEven(im)
        // The strips between where the creases were put and where they are.
        XCTAssertEqual(paper(im, 225..<290, 230..<340), 240, accuracy: 8)
        XCTAssertEqual(paper(im, 525..<590, 230..<340), 240, accuracy: 8)
    }

    /// A window lights one panel and a lamp the other: at a known fold the light's change of colour is no reason to
    /// pass over its step.
    func testAStepBetweenLightsOfTwoColoursIsFoundAtAKnownFold() throws {
        var im = RGB8Image(width: w, height: h)
        for y in 0..<h { for x in 0..<w {
            let k = isMark(x, y) ? 0.25 : 1.0
            let l = x < 400 ? (178.0, 160.0, 134.0) : (212.0, 211.0, 208.0)
            im.setPixel(x, y, (UInt8(l.0 * k), UInt8(l.1 * k), UInt8(l.2 * k)))
        } }
        let r = try XCTUnwrap(evenShading(&im, page: outline, creases: creases(at: [400 - 0.012 * ppm]), pixelsPerMeter: ppm))
        XCTAssertEqual(r.creasesMoved, 1)
        for xs in [20..<320, 340..<390, 410..<600] {
            let p = mean(im, xs, 300..<308, where: { x, y in !self.isMark(x, y) })
            for v in [p.0, p.1, p.2] { XCTAssertEqual(v, 240, accuracy: 6, "\(xs): \(p)") }
        }
    }

    /// A panel that is not white paper takes its neighbour's light as it is at the crease: one gain in all three
    /// channels all over it, so it keeps its own look and no colour is made up. It is no more than half the page.
    func testAPanelWithNoWhitePaperKeepsItsOwnLook() throws {
        func make(_ edge: Int) -> RGB8Image {
            var im = RGB8Image(width: w, height: h)
            for y in 0..<h { for x in 0..<w {
                // The white panel darkens towards the crease, faster and faster.
                let u = Double(x) / Double(edge), l = 235 - 60 * u * u
                im.setPixel(x, y, x < edge ? (UInt8(l), UInt8(l * 0.98), UInt8(l * (0.98 - 0.08 * u))) : (170, 128, 80))
            } }
            return im
        }
        for edge in [720, 540, 360] {
            let before = make(edge)
            var im = before
            _ = try XCTUnwrap(evenShading(&im, page: outline, creases: creases(at: [Double(edge)]), pixelsPerMeter: ppm))
            var gains: [Double] = []
            for x in [edge + 30, (edge + w) / 2, w - 30] {
                let a = before.pixel(x, 300), b = im.pixel(x, 300)
                gains.append(Double(b.0) / Double(a.0))
                XCTAssertEqual(Double(b.2) / Double(a.2), gains.last!, accuracy: 0.25)
            }
            XCTAssertLessThan(gains.max()! - gains.min()!, 0.05, "\(gains)")
        }
        // Hardly any of the page is white paper: it is left alone.
        let before = make(220)
        var im = before
        XCTAssertNil(evenShading(&im, page: outline, creases: creases(at: [220]), pixelsPerMeter: ppm))
        XCTAssertEqual(im, before)
    }

    /// Whether a page is evened is asked of its cells: a strip of tinted shade beside the picture that is not paper, a little
    /// to this or that side of the tint that is still white paper, does not turn the light of the whole page on and off.
    func testAStripNearTheLimitOfTintDoesNotDecideForThePage() throws {
        func evened(stripBlue: Double) throws -> (RGB8Image, Int?) {
            var im = RGB8Image(width: w, height: h)
            for y in 0..<h { for x in 0..<w {
                // Print on white paper 40 %, a strip of warm shade 14 %, a coloured picture 46 %.
                let paper = 200.0 + 20 * Double(y) / Double(h), ink = isMark(x, y) ? 0.25 : 1
                if x < 360 { im.setPixel(x, y, (UInt8(paper * ink), UInt8(paper * ink), UInt8(paper * 0.97 * ink))) }
                else if x < 486 { im.setPixel(x, y, (150, 140, UInt8(140 * stripBlue))) }
                else { im.setPixel(x, y, (170, 128, 80)) }
            } }
            let r = evenShading(&im, page: outline, creases: creases(at: [360, 486]), pixelsPerMeter: ppm)
            return (im, r?.paperLevels.count)
        }
        let within = try evened(stripBlue: 0.80), beyond = try evened(stripBlue: 0.76)
        XCTAssertNotNil(within.1)
        XCTAssertNotNil(beyond.1)
        for ys in [30..<150, 400..<560] {
            XCTAssertEqual(paper(within.0, 30..<330, ys), paper(beyond.0, 30..<330, ys), accuracy: 2)
            XCTAssertEqual(paper(beyond.0, 30..<330, ys), 240, accuracy: 6)
        }
    }

    func testLightTooDimToMakeWhiteIsHeldBackInAllChannelsAlike() {
        // Within the limit each channel is brought to white; beyond it the colour stays and only the level falls short.
        let within = shadingGains(120, 100, 90, white: 240)
        XCTAssertEqual(within.0, 2, accuracy: 1e-9); XCTAssertEqual(within.1, 2.4, accuracy: 1e-9); XCTAssertEqual(within.2, 240 / 90, accuracy: 1e-9)
        let beyond = shadingGains(100, 75, 40, white: 240)
        XCTAssertEqual(beyond.2, ShadingLimits.maxGain, accuracy: 1e-9)
        XCTAssertEqual(100 * beyond.0, 40 * beyond.2, accuracy: 1e-9)
        XCTAssertEqual(75 * beyond.1, 40 * beyond.2, accuracy: 1e-9)
    }

    /// The paper falls into a shade by the page's side too steep to follow; the light there is no colour the paper does not have.
    func testAShadeTooSteepToFollowComesOutInNoFalseColour() throws {
        var im = RGB8Image(width: w, height: h)
        for y in 0..<h { for x in 0..<w {
            let into = max(0, Double(x) - 780) / 120, l = 225 * Maths.exp(-1.6 * into)
            let ink = isMark(x, y) && x < 760 ? 0.25 : 1.0
            im.setPixel(x, y, (UInt8(l * ink), UInt8(l * (1 - 0.10 * into) * ink), UInt8(l * (1 - 0.22 * into) * ink)))
        } }
        let before = im
        _ = try XCTUnwrap(evenShading(&im, page: outline, creases: [], pixelsPerMeter: ppm))
        for x in stride(from: 790, to: 895, by: 10) {
            let a = before.pixel(x, 300), b = im.pixel(x, 300)
            let tint = { (p: (UInt8, UInt8, UInt8)) in Double(p.2) / Double(max(1, p.0)) }
            XCTAssertGreaterThan(tint(b), tint(a) - 0.04, "at \(x): \(a) came out \(b)")
        }
    }

    /// Towards its side the warm paper lies in brighter and whiter light, and its blue grows by more from cell to cell than
    /// print's edge would fall: it is paper all the same, and is not blown out as if the dimmer light reached that far.
    func testPaperThatGrowsWhiterSteeplyIsPaperInMoreLight() throws {
        var im = RGB8Image(width: w, height: h)
        for y in 0..<h { for x in 0..<w {
            let cells = min(5, max(0, (Double(x) / (ShadingLimits.cell * ppm)).rounded(.down) - 13))
            let ink = isMark(x, y) ? 0.6 : 1.0
            let at = { (level: Double, step: Double) in UInt8(level * Maths.exp(step * cells) * ink) }
            im.setPixel(x, y, (at(186, 0.045), at(172, 0.055), at(150, 0.085)))
        } }
        _ = try XCTUnwrap(evenShading(&im, page: outline, creases: [], pixelsPerMeter: ppm))
        for x in stride(from: 640, to: 890, by: 25) {
            let level = paper(im, x..<(x + 10), 100..<500)
            XCTAssertLessThan(level, 246, "blown out at \(x)")
            XCTAssertGreaterThan(level, 224, "at \(x)")
        }
    }

    func testEachCreaseHasItsOwnJumpAndTheyKeepTheirOrder() {
        // The gutter's step, large, lies nearer the gutter; the book's outer fold is in reach of it too, and has a small one of its own.
        let jumps = [(at: 0.100, size: 0.30), (at: 0.128, size: 0.05)]
        XCTAssertEqual(jumpsOfCreases(at: [0.105, 0.120], jumps: jumps, reach: 0.025), [0, 1])
        XCTAssertEqual(jumpsOfCreases(at: [0.120, 0.105], jumps: jumps, reach: 0.025), [1, 0])
        // Whether the large jump is just in the other's reach or just out of it changes nothing.
        XCTAssertEqual(jumpsOfCreases(at: [0.103, 0.1245], jumps: jumps, reach: 0.025), [0, 1])
        XCTAssertEqual(jumpsOfCreases(at: [0.103, 0.1255], jumps: jumps, reach: 0.025), [0, 1])
        // Nothing in reach, nothing claimed; one jump is one crease's.
        XCTAssertEqual(jumpsOfCreases(at: [0.2], jumps: jumps, reach: 0.025), [nil])
        XCTAssertEqual(jumpsOfCreases(at: [0.098, 0.106], jumps: [jumps[0]], reach: 0.025), [0, nil])
        XCTAssertEqual(jumpsOfCreases(at: [0.1], jumps: [], reach: 0.025), [nil])
    }

    func testCreasesTheModelDoesNotHaveAreFoundFromTheLight() throws {
        var im = page()
        let r = try XCTUnwrap(evenShading(&im, page: outline, creases: [], pixelsPerMeter: ppm))
        XCTAssertEqual(r.creasesAdded, 2)
        assertEven(im)
    }

    func testWithoutCreaseFindingWrongCreasesLeaveBands() throws {
        // The check on the test above: the same wrong creases, not moved, do not come out even.
        var im = page()
        var o = ShadingOptions()
        o.findCreases = false
        o.evenSeams = false
        // Nor are the two later remedies at work here: the panels parted where the light
        // steps, and the check on the division (ShadingCheckTests has those).
        o.followLight = false
        o.checkItself = false
        let off = 0.015 * ppm
        _ = evenShading(&im, page: outline, creases: creases(at: creaseX.map { $0 - off }), pixelsPerMeter: ppm, options: o)
        XCTAssertGreaterThan(abs(paper(im, 225..<290, 230..<340) - 240), 20)
    }

    /// A small facet of the paper turned to the light, 18% brighter than the paper round
    /// it, with faint print on it (8% under the facet's own paper). The light map cannot
    /// follow so small a patch, so the facet comes out above paper white. Its faint print
    /// must stay darker than its paper, not vanish with it into 255.
    func testFaintPrintOnABrightFacetIsNotWipedOut() throws {
        func facet(_ x: Int, _ y: Int) -> Bool { x >= 400 && x < 424 && y >= 250 && y < 274 }
        func faint(_ x: Int, _ y: Int) -> Bool { facet(x, y) && x >= 408 && x < 416 }
        func make() -> RGB8Image {
            var im = RGB8Image(width: w, height: h)
            for y in 0..<h { for x in 0..<w {
                var l = 200.0
                if facet(x, y) { l *= 1.18 }
                if faint(x, y) { l *= 0.92 }
                let v = UInt8(l)
                im.setPixel(x, y, (v, v, v))
            } }
            return im
        }
        var soft = make()
        XCTAssertNotNil(evenShading(&soft, page: outline, creases: [], pixelsPerMeter: ppm))
        let paperOn = mean(soft, 400..<424, 250..<274) { x, y in !faint(x, y) }.1
        let printOn = mean(soft, 400..<424, 250..<274) { x, y in faint(x, y) }.1
        XCTAssertGreaterThanOrEqual(paperOn - printOn, 3, "faint print \(printOn) against its paper \(paperOn)")
        XCTAssertLessThan(paperOn, 255)
        // Paper at the common level is where it always was.
        XCTAssertEqual(paper(soft, 100..<300, 100..<200), 240, accuracy: 3)

        // Cut off at 255, as it used to be, the print is gone.
        var hard = make()
        var o = ShadingOptions(); o.softWhite = false
        XCTAssertNotNil(evenShading(&hard, page: outline, creases: [], pixelsPerMeter: ppm, options: o))
        let hardPaper = mean(hard, 400..<424, 250..<274) { x, y in !faint(x, y) }.1
        let hardPrint = mean(hard, 400..<424, 250..<274) { x, y in faint(x, y) }.1
        XCTAssertLessThan(hardPaper - hardPrint, 1)
    }

    /// Nothing at or below paper white is changed by the squeeze above it.
    func testSoftWhiteLeavesPaperAndPrintAlone() throws {
        var a = page(), b = page()
        var o = ShadingOptions(); o.softWhite = false
        XCTAssertNotNil(evenShading(&a, page: outline, creases: creases(at: creaseX), pixelsPerMeter: ppm))
        XCTAssertNotNil(evenShading(&b, page: outline, creases: creases(at: creaseX), pixelsPerMeter: ppm, options: o))
        for y in stride(from: 0, to: h, by: 3) { for x in stride(from: 0, to: w, by: 3) {
            let p = a.pixel(x, y), q = b.pixel(x, y)
            if q.0 <= 240 { XCTAssertEqual(p.0, q.0) } else { XCTAssertGreaterThanOrEqual(p.0, 240); XCTAssertLessThanOrEqual(p.0, q.0) }
            if q.1 <= 240 { XCTAssertEqual(p.1, q.1) } else { XCTAssertGreaterThanOrEqual(p.1, 240); XCTAssertLessThanOrEqual(p.1, q.1) }
        } }
    }

    func testColouredPaperIsLeftAlone() {
        let before = page(paper: (1.0, 0.92, 0.3))
        var im = before
        XCTAssertNil(evenShading(&im, page: outline, creases: creases(at: creaseX), pixelsPerMeter: ppm))
        XCTAssertEqual(im, before)
    }

    func testOutsideThePageIsNotTouched() throws {
        var im = page()
        let before = im
        let inner = [Vec2(100, 60), Vec2(800, 60), Vec2(800, 540), Vec2(100, 540)]
        _ = try XCTUnwrap(evenShading(&im, page: inner, creases: creases(at: creaseX), pixelsPerMeter: ppm))
        for (x, y) in [(10, 10), (850, 300), (450, 20), (450, 580), (50, 300)] {
            XCTAssertTrue(im.pixel(x, y) == before.pixel(x, y), "\(x),\(y)")
        }
        XCTAssertFalse(im.pixel(450, 300) == before.pixel(450, 300) && im.pixel(200, 300) == before.pixel(200, 300))
    }

    func testIsQuick() throws {
        var im = RGB8Image(width: 1700, height: 1300, fill: (200, 200, 200))
        for y in 0..<1300 { for x in 0..<1700 where y % 20 < 3 && x % 11 < 6 { im.setPixel(x, y, (40, 40, 40)) } }
        let page = [Vec2(0, 0), Vec2(1699, 0), Vec2(1699, 1299), Vec2(0, 1299)]
        let start = Date()
        _ = try XCTUnwrap(evenShading(&im, page: page, creases: [(Vec2(560, 0), Vec2(560, 1299)), (Vec2(1130, 0), Vec2(1130, 1299))], pixelsPerMeter: ppm))
        #if !DEBUG
        XCTAssertLessThan(Date().timeIntervalSince(start), 1.0)
        #else
        _ = start
        #endif
    }
}
