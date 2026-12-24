import XCTest
@testable import FlattenKit

/// Page looks on drawn pages at 300 DPI: shaded paper with dark text, faint grey strokes
/// (pencil, a faded receipt), a thin hairline, a yellow highlight over text and a photo.
final class PageLookTests: XCTestCase {
    private let ppm = 300 / 0.0254
    private let mm = 25.4 / 300

    private struct Rand {
        var state: UInt64
        mutating func next() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 11) / Double(1 << 53)
        }
    }

    /// What each pixel of the drawn page is.
    private enum Kind: UInt8 { case paper, text, faint, hairline, highlight, highlightText, photo }

    /// A page 70 × 90 mm. `paper` is the sheet's colour; the light falls off from 1 at
    /// the left to `shade` at the right; `faint` is the faint strokes' level as a share of
    /// the paper's.
    private func page(paper: (Double, Double, Double) = (238, 238, 238), shade: Double = 0.75,
                      faint: Double = 0.92, tint: (Double, Double, Double) = (1, 1, 1))
        -> (image: RGB8Image, kind: [Kind]) {
        let w = Int(70 / mm), h = Int(90 / mm)
        var kind = [Kind](repeating: .paper, count: w * h)
        func fill(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, _ k: Kind) {
            for py in Int(y0 / mm)..<Int(y1 / mm) { for px in Int(x0 / mm)..<Int(x1 / mm) { kind[py * w + px] = k } }
        }
        var rand = Rand(state: 11)
        // Rows of dark text: strokes 0.3 mm wide, 2 mm tall.
        for row in 0..<4 {
            var x = 5.0
            let y = 6.0 + Double(row) * 5
            while x < 64 { fill(x, y, x + 0.3, y + 2, .text); x += 0.8 + 0.6 * rand.next() }
        }
        // Faint strokes (pencil, faded print): 0.25 mm wide, across the shade.
        for row in 0..<3 {
            var x = 5.0
            let y = 30.0 + Double(row) * 5
            while x < 64 { fill(x, y, x + 0.25, y + 2.5, .faint); x += 1.5 }
        }
        // Hairlines, one pixel thick, in the light and in the shade.
        fill(18, 24, 18 + mm, 29, .hairline)
        fill(64.5, 24, 64.5 + mm, 29, .hairline)
        // A yellow highlight 5 mm tall with text under it.
        fill(5, 50, 60, 55, .highlight)
        var x = 7.0
        while x < 58 { fill(x, 51.5, x + 0.3, 53.5, .highlightText); x += 1.0 }
        // A photo: a smooth grey ramp 25 × 25 mm.
        fill(10, 60, 35, 85, .photo)
        var image = RGB8Image(width: w, height: h)
        for py in 0..<h { for px in 0..<w {
            let light = 1 - (1 - shade) * Double(px) / Double(w)
            let n = (rand.next() - 0.5) * 4
            var c = paper
            switch kind[py * w + px] {
            case .paper: break
            case .text, .highlightText: c = (30, 30, 30)
            case .faint, .hairline: c = (paper.0 * faint, paper.1 * faint, paper.2 * faint)
            case .highlight: c = (paper.0, paper.1, paper.2 * 0.45)
            case .photo:
                let t = Double(px - Int(10 / mm)) / (25 / mm)
                let v = 40 + 160 * t
                c = (v, v * 0.9, v * 0.8)
            }
            func v(_ p: Double, _ k: Double) -> UInt8 { UInt8(max(0, min(255, (p * light * k + n).rounded()))) }
            image.setPixel(px, py, (v(c.0, tint.0), v(c.1, tint.1), v(c.2, tint.2)))
        } }
        if kind[0] != .paper { XCTFail("page drawn wrong") }
        return (image, kind)
    }

    private func lum(_ p: (UInt8, UInt8, UInt8)) -> Double {
        0.299 * Double(p.0) + 0.587 * Double(p.1) + 0.114 * Double(p.2)
    }

    /// Mean luminance of the pixels of a kind within a box (mm); `edge` keeps pixels
    /// with a pixel of another kind beside them out.
    private func mean(_ image: RGB8Image, _ kind: [Kind], _ k: Kind,
                      x0: Double = 0, x1: Double = 70, y0: Double = 0, y1: Double = 90) -> Double {
        var s = 0.0, n = 0.0
        let w = image.width
        for py in max(1, Int(y0 / mm))..<min(image.height - 1, Int(y1 / mm)) {
            for px in max(1, Int(x0 / mm))..<min(w - 1, Int(x1 / mm)) where kind[py * w + px] == k {
                s += lum(image.pixel(px, py)); n += 1
            }
        }
        return n > 0 ? s / n : .nan
    }

    /// Mean luminance of paper pixels right beside the strokes of a kind (within 1 mm).
    private func paperNear(_ image: RGB8Image, _ kind: [Kind], _ k: Kind, x0: Double, x1: Double) -> Double {
        var s = 0.0, n = 0.0
        let w = image.width, reach = Int(1 / mm)
        for py in reach..<(image.height - reach) { for px in Int(x0 / mm)..<Int(x1 / mm) where kind[py * w + px] == .paper {
            if kind[py * w + px - reach] == k || kind[py * w + px + reach] == k {
                s += lum(image.pixel(px, py)); n += 1
            }
        } }
        return s / n
    }

    func testOriginalIsTheIdentity() {
        let p = page()
        let out = applyPageLook(.original, to: p.image, pixelsPerMeter: ppm)
        XCTAssertEqual(out.image, p.image)
    }

    func testCleanBringsShadedPaperToWhite() {
        let p = page()
        let out = applyPageLook(.clean, to: p.image, pixelsPerMeter: ppm)
        XCTAssertTrue(out.report.paperFound)
        // Left (full light) and right (three quarters) both come out near white.
        let left = mean(out.image, p.kind, .paper, x0: 1, x1: 15, y0: 25, y1: 45)
        let right = mean(out.image, p.kind, .paper, x0: 55, x1: 69, y0: 25, y1: 45)
        XCTAssertGreaterThan(left, 245)
        XCTAssertGreaterThan(right, 245)
        // Dark text stays dark.
        XCTAssertLessThan(mean(out.image, p.kind, .text), 70)
        // Colour is kept: the highlight is still yellow.
        let w = out.image.width
        let hx = Int(6 / mm), hy = Int(50.5 / mm)
        let c = out.image.pixel(hx, hy)
        XCTAssertEqual(p.kind[hy * w + hx], .highlight)
        XCTAssertGreaterThan(Int(c.0) - Int(c.2), 80, "the highlight lost its colour: \(c)")
    }

    /// Clean colour's curve: no level fainter against white than it was against the paper,
    /// the order of levels kept, and just under white no steeper than the photo (a steeper
    /// curve deepens the paper's grain, and print reads worse on it).
    func testCleanToneNeitherFadesInkNorRaisesGrain() {
        XCTAssertEqual(tone(0), 0, accuracy: 1e-12)
        XCTAssertEqual(tone(1), 1, accuracy: 1e-12)
        for k in 0..<100 {
            let t = Double(k) / 100, next = t + 0.01
            XCTAssertLessThanOrEqual(tone(t), t)
            XCTAssertGreaterThan(tone(next), tone(t))
        }
        // Grain 4% under the paper keeps that depth, within a twentieth of it.
        XCTAssertEqual((1 - tone(0.96)) / 0.04, 1, accuracy: 0.05)
        // Print at half the paper's level comes out plainly darker.
        XCTAssertLessThan(tone(0.5), 0.4)
    }

    /// Faint strokes must read at least as well in every look as in the original: their
    /// step down from the paper beside them may not shrink.
    func testFaintStrokesSurviveEveryLook() {
        for shade in [1.0, 0.7] {
            let p = page(shade: shade)
            for (x0, x1) in [(4.0, 20.0), (50.0, 66.0)] {
                let before = paperNear(p.image, p.kind, .faint, x0: x0, x1: x1)
                    - mean(p.image, p.kind, .faint, x0: x0, x1: x1)
                XCTAssertGreaterThan(before, 10)
                for look in [PageLook.clean, .greyscale, .blackAndWhite] {
                    let out = applyPageLook(look, to: p.image, pixelsPerMeter: ppm).image
                    let after = paperNear(out, p.kind, .faint, x0: x0, x1: x1) - mean(out, p.kind, .faint, x0: x0, x1: x1)
                    XCTAssertGreaterThanOrEqual(after, before * 0.95,
                        "\(look) shade \(shade) at \(x0) mm: faint strokes stood \(before) under the paper, now \(after)")
                    // The hairline too.
                    let hairBefore = paperNear(p.image, p.kind, .hairline, x0: x0, x1: x1)
                        - mean(p.image, p.kind, .hairline, x0: x0, x1: x1)
                    let hairAfter = paperNear(out, p.kind, .hairline, x0: x0, x1: x1)
                        - mean(out, p.kind, .hairline, x0: x0, x1: x1)
                    XCTAssertGreaterThanOrEqual(hairAfter, hairBefore * 0.95, "\(look): the hairline faded")
                }
            }
        }
    }

    func testBlackAndWhiteIsCleanTextAndKeepsPicturesInGrey() {
        let p = page()
        let out = applyPageLook(.blackAndWhite, to: p.image, pixelsPerMeter: ppm)
        let image = out.image
        // Paper white, text black, everywhere across the shade.
        XCTAssertGreaterThan(mean(image, p.kind, .paper, x0: 50, x1: 69, y0: 25, y1: 45), 252)
        XCTAssertLessThan(mean(image, p.kind, .text, x0: 50, x1: 66), 20)
        // Faint strokes come out plainly visible (their step from the paper is checked
        // against the original's in testFaintStrokesSurviveEveryLook).
        XCTAssertLessThan(mean(image, p.kind, .faint), 215)
        // Text under the highlight stays dark, and the highlight does not turn into a black bar.
        XCTAssertLessThan(mean(image, p.kind, .highlightText), 90)
        let band = mean(image, p.kind, .highlight)
        XCTAssertGreaterThan(band, 150, "the highlight went dark")
        XCTAssertLessThan(band, 250, "the highlight vanished")
        // The photo keeps its tones in order, not cut to black and white.
        let w = image.width
        var levels: [Double] = []
        for k in 1...9 {
            let px = Int((10 + 2.5 * Double(k)) / mm), py = Int(72 / mm)
            XCTAssertEqual(p.kind[py * w + px], .photo)
            levels.append(lum(image.pixel(px, py)))
        }
        for k in 1..<levels.count { XCTAssertGreaterThan(levels[k], levels[k - 1] - 6, "photo tones out of order: \(levels)") }
        XCTAssertGreaterThan(levels.last! - levels.first!, 100)
        XCTAssertGreaterThan(levels.filter { $0 > 40 && $0 < 215 }.count, 4, "photo was cut to black and white: \(levels)")
        XCTAssertGreaterThan(out.report.greyShare, 0.05)
    }

    func testBlackAndWhiteOfBarePaperIsWhite() {
        var image = RGB8Image(width: 600, height: 600)
        var rand = Rand(state: 5)
        for y in 0..<600 { for x in 0..<600 {
            let v = UInt8(220 - Double(x) / 20 + (rand.next() - 0.5) * 8)
            image.setPixel(x, y, (v, v, v))
        } }
        let out = applyPageLook(.blackAndWhite, to: image, pixelsPerMeter: ppm).image
        let dark = stride(from: 0, to: out.pixels.count, by: 3).filter { out.pixels[$0] < 200 }.count
        XCTAssertLessThan(Double(dark) / 360_000, 0.001, "noise turned into specks")
    }

    func testGreyscaleKeepsTheHighlightVisible() {
        let p = page()
        let out = applyPageLook(.greyscale, to: p.image, pixelsPerMeter: ppm).image
        let c = out.pixel(Int(6 / mm), Int(50.5 / mm))
        XCTAssertEqual(c.0, c.1); XCTAssertEqual(c.1, c.2)
        let paper = mean(out, p.kind, .paper, x0: 1, x1: 20, y0: 25, y1: 45)
        let band = mean(out, p.kind, .highlight)
        XCTAssertGreaterThan(paper - band, 20, "the highlight vanished in grey")
        XCTAssertLessThan(mean(out, p.kind, .highlightText), 80)
    }

    func testCleanTakesOutAWarmCastButKeepsColouredPaper() {
        // White paper under a warm lamp: neutral afterwards.
        let warm = page(shade: 0.9, tint: (1.0, 0.95, 0.85))
        let out = applyPageLook(.clean, to: warm.image, pixelsPerMeter: ppm)
        XCTAssertTrue(out.report.castRemoved)
        let c = out.image.pixel(Int(3 / mm), Int(27 / mm))
        XCTAssertLessThan(abs(Int(c.0) - Int(c.2)), 8, "cast left: \(c)")
        // Pink paper stays pink.
        let pink = page(paper: (245, 200, 215), shade: 0.9)
        let pinkOut = applyPageLook(.clean, to: pink.image, pixelsPerMeter: ppm)
        XCTAssertFalse(pinkOut.report.castRemoved)
        let q = pinkOut.image.pixel(Int(3 / mm), Int(27 / mm))
        XCTAssertGreaterThan(Int(q.0) - Int(q.1), 15, "the paper lost its colour: \(q)")
    }

    func testLooksKeepTheSize() {
        let p = page()
        for look in PageLook.allCases {
            let out = applyPageLook(look, to: p.image, pixelsPerMeter: ppm).image
            XCTAssertEqual(out.width, p.image.width)
            XCTAssertEqual(out.height, p.image.height)
        }
    }
}
