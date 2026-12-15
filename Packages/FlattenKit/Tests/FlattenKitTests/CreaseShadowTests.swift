import XCTest
@testable import FlattenKit

/// Evening the light on crumpled paper, on drawn pages: rows of print under a soft
/// shadow, a grey step wedge, blocks of pale grey and pale yellow print, faint print,
/// paper burnt out to white. Light is evened where it changes gradually; print with an
/// edge keeps its tone; faint print keeps its depth against the paper.
///
/// tools/crease_shadows/selftest.py draws the same pages and runs the Python copy of
/// these steps over them; `testMatchesThePrototype` holds the two together.
final class CreaseShadowTests: XCTestCase {
    private let ppm = 150 / 0.0254
    private let mm = 25.4 / 150
    private typealias Box = (x0: Double, y0: Double, x1: Double, y1: Double)
    private typealias Tint = (Double, Double, Double)

    /// A page 120 × 160 mm at 150 DPI: rows of strokes 2 mm tall every 5 mm, blocks of
    /// tint over them (each a box in millimetres and what it multiplies the paper by), a
    /// light that multiplies each channel, a little fixed grain. No random numbers, so
    /// that the Python copy draws the very same page.
    private func page(paper: Tint = (228, 228, 228), ink: Double = 0.15, blocks: [(box: Box, tint: Tint)] = [],
                      light: (Double, Double) -> Tint = { _, _ in (1, 1, 1) }) -> (image: RGB8Image, ink: [Bool]) {
        let w = Int(120 / mm), h = Int(160 / mm)
        var isInk = [Bool](repeating: false, count: w * h)
        let widths = [0.3, 0.5, 0.2, 0.6, 0.4], gaps = [0.5, 0.4, 0.8, 0.3, 0.6, 0.9]
        var y = 12.0
        while y < 150 {
            var x = 12.0, k = 0
            while x < 108 {
                let width = widths[k % 5], gap = gaps[k % 6]
                if k % 7 != 6 {
                    for py in Int(y / mm)..<Int((y + 2) / mm) {
                        for px in Int(x / mm)...Int((x + width) / mm) { isInk[py * w + px] = true }
                    }
                }
                x += width + gap
                k += 1
            }
            y += 5
        }
        var tint = [Tint](repeating: (1, 1, 1), count: w * h)
        for b in blocks {
            for py in Int(b.box.y0 / mm)..<Int(b.box.y1 / mm) {
                for px in Int(b.box.x0 / mm)..<Int(b.box.x1 / mm) {
                    tint[py * w + px] = b.tint
                    isInk[py * w + px] = false
                }
            }
        }
        var image = RGB8Image(width: w, height: h)
        for py in 0..<h {
            for px in 0..<w {
                let l = light(Double(px) * mm, Double(py) * mm)
                let n = Double((px * 7 + py * 13) % 5) - 2
                let t = tint[py * w + px]
                let dark = isInk[py * w + px]
                func level(_ p: Double, _ k: Double, _ l: Double) -> UInt8 {
                    UInt8(max(0, min(255, (p * k * l + n + 0.5).rounded(.down))))
                }
                image.setPixel(px, py, (level(paper.0, dark ? ink : t.0, l.0), level(paper.1, dark ? ink : t.1, l.1),
                                        level(paper.2, dark ? ink : t.2, l.2)))
            }
        }
        return (image, isInk)
    }

    /// Mean colour of the pixels chosen, in a box given in millimetres.
    private func mean(_ image: RGB8Image, _ box: Box, where keep: (Int) -> Bool = { _ in true })
        -> (r: Double, g: Double, b: Double, lum: Double) {
        var s = (0.0, 0.0, 0.0), n = 0.0
        for py in Int(box.y0 / mm)..<Int(box.y1 / mm) {
            for px in Int(box.x0 / mm)..<Int(box.x1 / mm) {
                guard keep(py * image.width + px) else { continue }
                let p = image.pixel(px, py)
                s.0 += Double(p.0); s.1 += Double(p.1); s.2 += Double(p.2); n += 1
            }
        }
        let r = s.0 / n, g = s.1 / n, b = s.2 / n
        return (r, g, b, 0.299 * r + 0.587 * g + 0.114 * b)
    }

    private let left: Box = (x0: 14, y0: 20, x1: 50, y1: 140)
    private let right: Box = (x0: 70, y0: 20, x1: 106, y1: 140)
    /// The light falls from 1.0 at the left edge to 0.6 at the right: a soft shadow.
    private let fading: (Double, Double) -> Tint = { x, _ in let l = 1 - 0.4 * x / 120; return (l, l, l) }

    /// A step wedge: seven blocks 12 × 14 mm in a row, each this share of the paper.
    private let steps = [1.0, 0.875, 0.75, 0.65, 0.55, 0.4, 0.2]
    private func wedge() -> [(box: Box, tint: Tint)] {
        steps.enumerated().map { i, s in
            (box: (x0: 12 + 12 * Double(i), y0: 100, x1: 24 + 12 * Double(i), y1: 114), tint: (s, s, s))
        }
    }
    private func stepLevels(_ image: RGB8Image) -> [Double] {
        steps.indices.map { i in
            mean(image, (x0: 15 + 12 * Double(i), y0: 103, x1: 21 + 12 * Double(i), y1: 111)).lum
        }
    }

    func testOffByDefault() {
        XCTAssertFalse(CreaseShadowOptions().enabled)
        XCTAssertFalse(FlattenOptions().creaseShadows.enabled)
    }

    func testSoftShadowIsEvened() {
        var p = page(light: fading)
        let before = (mean(p.image, left) { !p.ink[$0] }.lum, mean(p.image, right) { !p.ink[$0] }.lum)
        XCTAssertGreaterThan(before.0 / before.1, 1.2)
        let r = evenCreaseShadows(&p.image, pixelsPerMeter: ppm)
        XCTAssertTrue(r.applied)
        XCTAssertTrue(r.colourCorrected)
        XCTAssertGreaterThan(r.followedShare, 0.95)
        XCTAssertLessThan(r.spreadAfterPercent, r.spreadBeforePercent / 3)
        let a = mean(p.image, left) { !p.ink[$0] }.lum, b = mean(p.image, right) { !p.ink[$0] }.lum
        XCTAssertEqual(a / b, 1, accuracy: 0.03)
        XCTAssertEqual(a, 240, accuracy: 6)
    }

    func testGreyStepsKeepTheirToneAndOrderInEvenLight() {
        var p = page(blocks: wedge())
        let before = stepLevels(p.image)
        XCTAssertTrue(evenCreaseShadows(&p.image, pixelsPerMeter: ppm).applied)
        let after = stepLevels(p.image)
        for i in steps.indices {
            // Each step is the share of the white step it was.
            XCTAssertEqual(after[i] / after[0], before[i] / before[0], accuracy: 0.02, "step \(i)")
            if i > 0 { XCTAssertLessThan(after[i], after[i - 1] - 10, "step \(i) against the one before") }
        }
    }

    func testGreyStepsKeepTheirToneUnderASoftShadow() {
        var p = page(blocks: wedge(), light: fading)
        XCTAssertTrue(evenCreaseShadows(&p.image, pixelsPerMeter: ppm).applied)
        let after = stepLevels(p.image)
        for i in steps.indices {
            // Against the bare paper just above it, each step is the share that was printed.
            let paper = mean(p.image, (x0: 15 + 12 * Double(i), y0: 93, x1: 21 + 12 * Double(i), y1: 95)) { !p.ink[$0] }.lum
            XCTAssertEqual(after[i] / paper, steps[i], accuracy: 0.04, "step \(i)")
            if i > 0 { XCTAssertLessThan(after[i], after[i - 1] - 8, "step \(i) against the one before") }
        }
    }

    func testPaleGreyBlockIsNotWhitened() {
        // A block of pale grey print, 80% of the paper, 50 × 35 mm: darker than the
        // paper by as much as a shadow might be, but with an edge all round.
        var p = page(blocks: [(box: (x0: 40, y0: 60, x1: 90, y1: 95), tint: (0.8, 0.8, 0.8))])
        XCTAssertTrue(evenCreaseShadows(&p.image, pixelsPerMeter: ppm).applied)
        let block = mean(p.image, (x0: 45, y0: 65, x1: 85, y1: 90)).lum
        let paper = mean(p.image, (x0: 14, y0: 20, x1: 34, y1: 140)) { !p.ink[$0] }.lum
        XCTAssertEqual(block / paper, 0.8, accuracy: 0.02)
    }

    func testPaleYellowBoxKeepsItsColour() {
        // Nearly as bright as the paper, but its blue is 70% of the paper's.
        var p = page(blocks: [(box: (x0: 40, y0: 60, x1: 90, y1: 95), tint: (1.0, 1.0, 0.7))])
        XCTAssertTrue(evenCreaseShadows(&p.image, pixelsPerMeter: ppm).applied)
        let m = mean(p.image, (x0: 45, y0: 65, x1: 85, y1: 90))
        XCTAssertEqual(m.b / m.r, 0.7, accuracy: 0.02)
    }

    func testFaintPrintKeepsItsDepth() {
        // Pale grey print (88% of the paper: pencil, a worn receipt) under the soft shadow.
        var p = page(ink: 0.88, light: fading)
        func contrast(_ image: RGB8Image, _ box: Box) -> (ratio: Double, step: Double) {
            let paper = mean(image, box) { !p.ink[$0] }.lum, ink = mean(image, box) { p.ink[$0] }.lum
            return (ink / paper, paper - ink)
        }
        let litBefore = contrast(p.image, left), shadeBefore = contrast(p.image, right)
        XCTAssertTrue(evenCreaseShadows(&p.image, pixelsPerMeter: ppm).applied)
        let lit = contrast(p.image, left), shade = contrast(p.image, right)
        // The ink is as far below the paper as it was, as a share …
        XCTAssertEqual(lit.ratio, litBefore.ratio, accuracy: 0.015)
        XCTAssertEqual(shade.ratio, shadeBefore.ratio, accuracy: 0.015)
        // … and in grey levels no nearer to it; in the shade, farther.
        XCTAssertGreaterThan(lit.step, litBefore.step * 0.97)
        XCTAssertGreaterThan(shade.step, shadeBefore.step * 1.2)
    }

    func testShadowWithAHardEdgeIsLeftAndItsPrintIsNotHarmed() {
        // Half the page at 60% with a sharp edge: by the picture alone that is as likely
        // a block of grey print as a shadow, so it is left. Faint print in it stays as it was.
        var p = page(ink: 0.88, light: { x, _ in x > 60 ? (0.6, 0.6, 0.6) : (1, 1, 1) })
        let before = (mean(p.image, right) { !p.ink[$0] }.lum, mean(p.image, right) { p.ink[$0] }.lum)
        XCTAssertTrue(evenCreaseShadows(&p.image, pixelsPerMeter: ppm).applied)
        let paper = mean(p.image, right) { !p.ink[$0] }.lum, ink = mean(p.image, right) { p.ink[$0] }.lum
        XCTAssertEqual(ink / paper, before.1 / before.0, accuracy: 0.015)
        XCTAssertGreaterThan(paper - ink, (before.0 - before.1) * 0.97)
        let lit = mean(p.image, left) { !p.ink[$0] }.lum
        XCTAssertEqual(paper / lit, 0.6, accuracy: 0.03)
    }

    func testBurntOutPaperComesToPaperWhiteAndTheSurroundIsNotTouched() {
        var p = page(light: fading)
        for py in Int(60 / mm)..<Int(80 / mm) { for px in Int(30 / mm)..<Int(50 / mm) { p.image.setPixel(px, py, (255, 255, 255)) } }
        for py in 0..<p.image.height { for px in 0..<12 { p.image.setPixel(px, py, (255, 255, 255)) } }
        XCTAssertTrue(evenCreaseShadows(&p.image, pixelsPerMeter: ppm).applied)
        // The white painted round the page is as it was …
        for py in stride(from: 0, to: p.image.height, by: 7) { XCTAssertTrue(p.image.pixel(5, py) == (255, 255, 255)) }
        // … and white inside the page is paper: it comes to paper white, no brighter than it was.
        let burnt = mean(p.image, (x0: 33, y0: 63, x1: 47, y1: 77)).lum
        XCTAssertGreaterThanOrEqual(burnt, 232)
        XCTAssertLessThanOrEqual(burnt, 255)
        let a = mean(p.image, right) { !p.ink[$0] }.lum
        XCTAssertEqual(a, 240, accuracy: 6)
    }

    func testColouredPaperKeepsItsColour() {
        var p = page(paper: (225, 200, 140), light: fading)
        let r = evenCreaseShadows(&p.image, pixelsPerMeter: ppm)
        XCTAssertTrue(r.applied)
        XCTAssertFalse(r.colourCorrected)
        XCTAssertNotNil(r.reason)
        let a = mean(p.image, left) { !p.ink[$0] }, b = mean(p.image, right) { !p.ink[$0] }
        XCTAssertEqual(a.b / a.r, 140.0 / 225, accuracy: 0.03)
        XCTAssertEqual(a.lum / b.lum, 1, accuracy: 0.04)
    }

    func testWarmShadeComesOutNeutral() {
        // Toward the right the light dims and turns warm, as where a second lamp fills in.
        var p = page(light: { x, _ in (1 - 0.25 * x / 120, 1 - 0.32 * x / 120, 1 - 0.45 * x / 120) })
        let r = evenCreaseShadows(&p.image, pixelsPerMeter: ppm)
        XCTAssertTrue(r.colourCorrected)
        let m = mean(p.image, right) { !p.ink[$0] }
        XCTAssertEqual(m.b / m.r, 1, accuracy: 0.03)
        XCTAssertEqual(m.lum, 240, accuracy: 6)
    }

    func testPagePrintedAllOverKeepsItsDarkBlocks() {
        var image = RGB8Image(width: 400, height: 400)
        for y in 0..<400 { for x in 0..<400 {
            let block = ((x / 40) + (y / 40)) % 2 == 0
            let v = UInt8(30 + (x * 7 + y * 13) % 20)
            image.setPixel(x, y, block ? (v, v, v) : (UInt8(200), UInt8(40), UInt8(40)))
        } }
        let copy = image
        let r = evenCreaseShadows(&image, pixelsPerMeter: ppm)
        if !r.applied { XCTAssertEqual(image, copy); XCTAssertNotNil(r.reason) }
        // Either way no pixel of the dark blocks is brought near white, and red stays red.
        XCTAssertLessThan(Double(image.pixel(20, 20).0), 120)
        let red = image.pixel(60, 20)
        XCTAssertGreaterThan(Double(red.0), 2 * Double(red.1))
    }

    func testMatchesThePrototype() {
        // The numbers tools/crease_shadows/selftest.py prints for the same drawn pages.
        var p = page(light: fading)
        evenCreaseShadows(&p.image, pixelsPerMeter: ppm)
        XCTAssertEqual(mean(p.image, left) { !p.ink[$0] }.lum, 238.05, accuracy: 1)
        XCTAssertEqual(mean(p.image, right) { !p.ink[$0] }.lum, 237.43, accuracy: 1)
        XCTAssertEqual(mean(p.image, left) { p.ink[$0] }.lum, 35.72, accuracy: 1)

        p = page(blocks: wedge())
        evenCreaseShadows(&p.image, pixelsPerMeter: ppm)
        for (got, want) in zip(stepLevels(p.image), [238.00, 209.40, 179.25, 155.09, 131.00, 95.30, 48.00]) {
            XCTAssertEqual(got, want, accuracy: 1)
        }

        p = page(blocks: wedge(), light: fading)
        evenCreaseShadows(&p.image, pixelsPerMeter: ppm)
        for (got, want) in zip(stepLevels(p.image), [238.18, 209.38, 179.77, 155.72, 131.83, 95.78, 47.80]) {
            XCTAssertEqual(got, want, accuracy: 1)
        }

        p = page(light: { x, _ in (1 - 0.25 * x / 120, 1 - 0.32 * x / 120, 1 - 0.45 * x / 120) })
        evenCreaseShadows(&p.image, pixelsPerMeter: ppm)
        let m = mean(p.image, right) { !p.ink[$0] }
        XCTAssertEqual(m.r, 237.59, accuracy: 1)
        XCTAssertEqual(m.g, 237.38, accuracy: 1)
        XCTAssertEqual(m.b, 236.95, accuracy: 1)
    }

    func testFollowingStopsAtAnEdge() {
        // One row of cells: 200, 195, 150, 148, 200. From the first cell the second is a
        // small step away; the third is an edge, so it and the fourth are not reached; the
        // fifth is bright but cut off.
        let row = [200.0, 195, 150, 148, 200]
        let back = [row, row, row]
        let all = [Bool](repeating: true, count: 5)
        let reached = followPaper(back, 5, 1, start: [true, false, false, false, false], allowed: all, step: 0.07)
        XCTAssertEqual(reached, [true, true, false, false, false])
        // A change in one channel alone is an edge too.
        let blue = [200.0, 195, 150, 148, 200].map { $0 == 195 ? 160 : $0 }
        let tinted = followPaper([row, row, blue], 5, 1, start: [true, false, false, false, false], allowed: all, step: 0.07)
        XCTAssertEqual(tinted, [true, false, false, false, false])
        // A slope of small steps is followed all the way down.
        let slope = [200.0, 190, 180, 170, 160]
        let down = followPaper([slope, slope, slope], 5, 1, start: [true, false, false, false, false], allowed: all, step: 0.07)
        XCTAssertEqual(down, all)
    }

    func testPaintedSurroundIsWhatTouchesTheBorder() {
        // Grey page with a white frame three pixels wide, and a white hole in the middle.
        var image = RGB8Image(width: 20, height: 20, fill: (255, 255, 255))
        for y in 3..<17 { for x in 3..<17 { image.setPixel(x, y, (120, 120, 120)) } }
        for y in 8..<12 { for x in 8..<12 { image.setPixel(x, y, (255, 255, 255)) } }
        let outside = paintedSurround(image, ignore: [(255, 255, 255)])
        XCTAssertTrue(outside[0])
        XCTAssertTrue(outside[2 * 20 + 10])
        XCTAssertFalse(outside[5 * 20 + 5])
        XCTAssertFalse(outside[10 * 20 + 10])
        XCTAssertEqual(outside.filter { $0 }.count, 400 - 14 * 14)
    }

    func testReportRoundTrips() throws {
        var p = page(light: fading)
        let r = evenCreaseShadows(&p.image, pixelsPerMeter: ppm)
        let back = try JSONDecoder().decode(CreaseShadowReport.self, from: JSONEncoder().encode(r))
        XCTAssertEqual(back, r)
        XCTAssertTrue(r.plainWords.contains("crease shadows evened"))
    }
}
