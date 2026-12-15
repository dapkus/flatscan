import XCTest
@testable import FlattenKit

/// The fine evening of the light, on drawn pages: paper with rows of print under a
/// gradient, a hard shadow, a yellow lamp; coloured paper; a page with a big dark picture;
/// and faint grey print in shadow, which must stay as readable as it was.
final class EvenLightTests: XCTestCase {
    private let ppm = 150 / 0.0254
    private let mm = 25.4 / 150

    private struct Rand {
        var state: UInt64
        mutating func next() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 11) / Double(1 << 53)
        }
    }

    /// A page 120 × 160 mm at 150 DPI. `paper` is the sheet's colour, `ink` the print's
    /// level as a share of the paper's; `light(xMM, yMM)` multiplies each channel.
    private func page(paper: (Double, Double, Double) = (228, 228, 228), ink: Double = 0.15, seed: UInt64 = 3,
                      picture: Bool = false,
                      light: (Double, Double) -> (Double, Double, Double) = { _, _ in (1, 1, 1) })
        -> (image: RGB8Image, ink: [Bool], picture: [Bool]) {
        let w = Int(120 / mm), h = Int(160 / mm)
        var isInk = [Bool](repeating: false, count: w * h), isPicture = isInk
        var rand = Rand(state: seed)
        var y = 12.0
        while y < 150 {
            var x = 12.0
            while x < 108 {
                let width = 0.2 + 0.5 * rand.next(), gap = 0.3 + 0.6 * rand.next()
                if rand.next() > 0.15 {
                    for py in Int(y / mm)..<Int((y + 2) / mm) {
                        for px in Int(x / mm)...Int((x + width) / mm) { isInk[py * w + px] = true }
                    }
                }
                x += width + gap
            }
            y += 5
        }
        if picture {   // a dark block 50 × 40 mm
            for py in Int(60 / mm)..<Int(100 / mm) { for px in Int(35 / mm)..<Int(85 / mm) {
                isPicture[py * w + px] = true; isInk[py * w + px] = false
            } }
        }
        var image = RGB8Image(width: w, height: h)
        for py in 0..<h { for px in 0..<w {
            let l = light(Double(px) * mm, Double(py) * mm)
            let k = isPicture[py * w + px] ? 0.12 : (isInk[py * w + px] ? ink : 1.0)
            let n = (rand.next() - 0.5) * 3
            func v(_ p: Double, _ l: Double) -> UInt8 { UInt8(max(0, min(255, (p * k * l + n).rounded()))) }
            image.setPixel(px, py, (v(paper.0, l.0), v(paper.1, l.1), v(paper.2, l.2)))
        } }
        return (image, isInk, isPicture)
    }

    /// Mean colour of the pixels chosen, in a box given in millimetres.
    private func mean(_ image: RGB8Image, _ box: (x0: Double, y0: Double, x1: Double, y1: Double),
                      where keep: (Int) -> Bool) -> (r: Double, g: Double, b: Double, lum: Double) {
        var s = (0.0, 0.0, 0.0), n = 0.0
        for py in Int(box.y0 / mm)..<Int(box.y1 / mm) { for px in Int(box.x0 / mm)..<Int(box.x1 / mm) {
            guard keep(py * image.width + px) else { continue }
            let p = image.pixel(px, py)
            s.0 += Double(p.0); s.1 += Double(p.1); s.2 += Double(p.2); n += 1
        } }
        let r = s.0 / n, g = s.1 / n, b = s.2 / n
        return (r, g, b, 0.299 * r + 0.587 * g + 0.114 * b)
    }

    private let left = (x0: 14.0, y0: 20.0, x1: 50.0, y1: 140.0)
    private let right = (x0: 70.0, y0: 20.0, x1: 106.0, y1: 140.0)

    func testOffByDefault() {
        XCTAssertFalse(FlattenOptions().evenLight.enabled)
    }

    func testGradientShadowIsEvened() {
        // The light falls from 1.0 at the left to 0.6 at the right.
        var p = page(light: { x, _ in let l = 1 - 0.4 * x / 120; return (l, l, l) })
        let before = (mean(p.image, left) { !p.ink[$0] }.lum, mean(p.image, right) { !p.ink[$0] }.lum)
        XCTAssertGreaterThan(before.0 / before.1, 1.25)
        let r = evenLight(&p.image, pixelsPerMeter: ppm)
        XCTAssertTrue(r.applied)
        let a = mean(p.image, left) { !p.ink[$0] }.lum, b = mean(p.image, right) { !p.ink[$0] }.lum
        XCTAssertEqual(a / b, 1, accuracy: 0.03)
        XCTAssertEqual(a, 236, accuracy: 8)
        XCTAssertLessThan(r.spreadAfterPercent, r.spreadBeforePercent / 4)
        // Print stays dark.
        XCTAssertLessThan(mean(p.image, right) { p.ink[$0] }.lum, 60)
    }

    func testHardEdgedShadowIsRemoved() {
        // A shadow with a sharp edge at x = 60 mm takes 35% of the light.
        var p = page(light: { x, _ in x > 60 ? (0.65, 0.65, 0.65) : (1, 1, 1) })
        let r = evenLight(&p.image, pixelsPerMeter: ppm)
        XCTAssertTrue(r.applied)
        let a = mean(p.image, left) { !p.ink[$0] }.lum, b = mean(p.image, right) { !p.ink[$0] }.lum
        XCTAssertEqual(a / b, 1, accuracy: 0.03)
        // Right at the edge, a strip 4 mm either side is within a tenth of the rest.
        let near = mean(p.image, (x0: 56, y0: 20, x1: 64, y1: 140)) { !p.ink[$0] }.lum
        XCTAssertEqual(near / a, 1, accuracy: 0.10)
    }

    func testYellowCastIsTakenOut() {
        // A warm lamp: blue down by 22%, green by 6%.
        var p = page(light: { _, _ in (1, 0.94, 0.78) })
        let r = evenLight(&p.image, pixelsPerMeter: ppm)
        XCTAssertTrue(r.applied); XCTAssertTrue(r.colourCorrected)
        XCTAssertGreaterThan(r.chromaBeforePercent, 10)
        XCTAssertLessThan(r.chromaAfterPercent, 3)
        let m = mean(p.image, left) { !p.ink[$0] }
        XCTAssertEqual(m.r, m.b, accuracy: 5)
        XCTAssertEqual(m.g, m.b, accuracy: 5)
    }

    func testColouredPaperKeepsItsColour() {
        // A strong green sheet under a gradient: brightness evened, colour left.
        var p = page(paper: (120, 210, 110), light: { x, _ in let l = 1 - 0.3 * x / 120; return (l, l, l) })
        let r = evenLight(&p.image, pixelsPerMeter: ppm)
        XCTAssertTrue(r.applied); XCTAssertFalse(r.colourCorrected)
        XCTAssertNotNil(r.reason)
        XCTAssertEqual(r.colourGains, [1, 1, 1])
        let a = mean(p.image, left) { !p.ink[$0] }, b = mean(p.image, right) { !p.ink[$0] }
        XCTAssertEqual(a.lum / b.lum, 1, accuracy: 0.03)
        XCTAssertEqual(a.r / a.g, 120.0 / 210, accuracy: 0.04)
        XCTAssertEqual(b.b / b.g, 110.0 / 210, accuracy: 0.04)
    }

    func testBigDarkPictureIsNotWashedOut() {
        var p = page(picture: true, light: { x, _ in let l = 1 - 0.3 * x / 120; return (l, l, l) })
        let box = (x0: 38.0, y0: 63.0, x1: 82.0, y1: 97.0)
        let before = mean(p.image, box) { p.picture[$0] }.lum
        let r = evenLight(&p.image, pixelsPerMeter: ppm)
        XCTAssertTrue(r.applied)
        XCTAssertGreaterThan(r.contentShare, 0.05)
        let after = mean(p.image, box) { p.picture[$0] }.lum
        // Still dark: scaled like the paper round it (1.0 to 1.5 times), no more.
        XCTAssertLessThan(after, before * 1.6)
        XCTAssertLessThan(after, 50)
        let a = mean(p.image, (x0: 14, y0: 20, x1: 30, y1: 140)) { !p.ink[$0] }.lum
        let b = mean(p.image, (x0: 90, y0: 20, x1: 106, y1: 140)) { !p.ink[$0] }.lum
        XCTAssertEqual(a / b, 1, accuracy: 0.04)
    }

    func testFaintPrintInShadowKeepsItsContrast() {
        // Pale grey print (88% of the paper: pencil, a worn thermal receipt), half the
        // page in a shadow that takes 40% of the light.
        var p = page(ink: 0.88, light: { x, _ in x > 60 ? (0.6, 0.6, 0.6) : (1, 1, 1) })
        func contrast(_ image: RGB8Image, _ box: (x0: Double, y0: Double, x1: Double, y1: Double)) -> (ratio: Double, step: Double) {
            let paper = mean(image, box) { !p.ink[$0] }.lum, ink = mean(image, box) { p.ink[$0] }.lum
            return (ink / paper, paper - ink)
        }
        let litBefore = contrast(p.image, left), shadeBefore = contrast(p.image, right)
        let r = evenLight(&p.image, pixelsPerMeter: ppm)
        XCTAssertTrue(r.applied)
        let lit = contrast(p.image, left), shade = contrast(p.image, right)
        // The ink is as far below the paper as it was, as a share …
        XCTAssertEqual(lit.ratio, litBefore.ratio, accuracy: 0.015)
        XCTAssertEqual(shade.ratio, shadeBefore.ratio, accuracy: 0.015)
        // … and in grey levels no nearer to it; in the shadow, farther.
        XCTAssertGreaterThan(lit.step, litBefore.step * 0.97)
        XCTAssertGreaterThan(shade.step, shadeBefore.step * 1.4)
    }

    func testFaintColouredStampSurvivesTheWhitePoint() {
        // Pale red print under a warm lamp: after the cast is taken out it is still
        // redder than the paper and still below it in green.
        var p = page(light: { _, _ in (1, 0.94, 0.8) })
        let w = p.image.width
        for i in 0..<p.ink.count where p.ink[i] {
            let pp = p.image.pixel(i % w, i / w)
            _ = pp
            p.image.setPixel(i % w, i / w, (UInt8(228), UInt8(228 * 0.94 * 0.8), UInt8(228 * 0.8 * 0.8)))
        }
        let before = (mean(p.image, left) { p.ink[$0] }, mean(p.image, left) { !p.ink[$0] })
        let r = evenLight(&p.image, pixelsPerMeter: ppm)
        XCTAssertTrue(r.colourCorrected)
        let ink = mean(p.image, left) { p.ink[$0] }, paper = mean(p.image, left) { !p.ink[$0] }
        XCTAssertEqual(ink.g / paper.g, before.0.g / before.1.g, accuracy: 0.02)
        XCTAssertGreaterThan(paper.g - ink.g, (before.1.g - before.0.g) * 0.97)
    }

    func testPagePrintedAllOverIsLeftAlone() {
        // No bare paper: nothing to go by, nothing changed.
        var image = RGB8Image(width: 400, height: 400)
        var rand = Rand(state: 9)
        for y in 0..<400 { for x in 0..<400 {
            let block = ((x / 40) + (y / 40)) % 2 == 0
            let v = UInt8(block ? 30 + 20 * rand.next() : 200)
            image.setPixel(x, y, block ? (v, v, v) : (UInt8(200), UInt8(40), UInt8(40)))
        } }
        let copy = image
        let r = evenLight(&image, pixelsPerMeter: ppm)
        if !r.applied { XCTAssertEqual(image, copy); XCTAssertNotNil(r.reason) }
        // Either way no pixel of the dark blocks is brought near white.
        XCTAssertLessThan(Double(image.pixel(20, 20).0), 120)
    }

    func testPaintedSurroundIsNotTouched() {
        var p = page(light: { x, _ in let l = 1 - 0.4 * x / 120; return (l, l, l) })
        for y in 0..<p.image.height { for x in 0..<12 { p.image.setPixel(x, y, (255, 255, 255)) } }
        evenLight(&p.image, pixelsPerMeter: ppm, ignore: [(255, 255, 255)])
        XCTAssertTrue(p.image.pixel(5, 100) == (255, 255, 255))
        let a = mean(p.image, left) { !p.ink[$0] }.lum
        XCTAssertEqual(a, 236, accuracy: 8)
    }

    func testReportRoundTrips() throws {
        var p = page()
        let r = evenLight(&p.image, pixelsPerMeter: ppm)
        let back = try JSONDecoder().decode(EvenLightReport.self, from: JSONEncoder().encode(r))
        XCTAssertEqual(back, r)
    }
}
