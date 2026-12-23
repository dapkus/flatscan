import XCTest
@testable import FlattenKit

/// The one estimate of the paper and its light (PaperLight.swift), and the Clean colour
/// look made from it, on a drawn page at 300 DPI: white paper with dark text, a soft cast
/// shadow with faint strokes and a yellow highlight under it, and a grey photo.
final class PaperLightTests: XCTestCase {
    private let ppm = 300 / 0.0254
    private let mm = 25.4 / 300
    private let paperLevel = 232.0
    /// The shadow: its middle, how dark it is at its darkest, and where its edge runs.
    private let shadowDepth = 0.6, shadowInner = 12.0, shadowOuter = 26.0
    private let shadowAt = (x: 30.0, y: 30.0)

    private enum Kind: UInt8 { case paper, text, faint, highlight, photo }

    private func light(_ x: Double, _ y: Double) -> Double {
        let dx = x - shadowAt.x, dy = y - shadowAt.y
        let d = (dx * dx + dy * dy).squareRoot()
        let u = max(0, min(1, (d - shadowInner) / (shadowOuter - shadowInner)))
        return shadowDepth + (1 - shadowDepth) * u * u * (3 - 2 * u)
    }

    /// A page 90 × 70 mm; `paper` is the sheet's colour.
    private func page(paper: (Double, Double, Double)? = nil) -> (image: RGB8Image, kind: [Kind]) {
        let sheet = paper ?? (paperLevel, paperLevel, paperLevel)
        let w = Int(90 / mm), h = Int(70 / mm)
        var kind = [Kind](repeating: .paper, count: w * h)
        func fill(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, _ k: Kind) {
            for py in Int(y0 / mm)..<Int(y1 / mm) { for px in Int(x0 / mm)..<Int(x1 / mm) { kind[py * w + px] = k } }
        }
        var seed: UInt64 = 5
        func rand() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 11) / Double(1 << 53)
        }
        // Dark text across the light and the shadow: strokes 0.3 mm wide.
        for row in 0..<3 {
            var x = 5.0
            let y = 8.0 + Double(row) * 5
            while x < 58 { fill(x, y, x + 0.3, y + 2, .text); x += 0.8 + 0.6 * rand() }
        }
        // Faint strokes (pencil), in the shadow's middle and out in the light.
        for row in 0..<2 {
            var x = 5.0
            let y = 27.0 + Double(row) * 5
            while x < 58 { fill(x, y, x + 0.25, y + 2.5, .faint); x += 1.5 }
        }
        // A yellow highlight, half in the shadow.
        fill(22, 40, 58, 44, .highlight)
        // A grey photo out in the light, with a sharp edge.
        fill(64, 20, 86, 50, .photo)
        var image = RGB8Image(width: w, height: h)
        for py in 0..<h { for px in 0..<w {
            let l = light(Double(px) * mm, Double(py) * mm)
            let n = (rand() - 0.5) * 4
            var c = sheet
            switch kind[py * w + px] {
            case .paper: break
            case .text: c = (30, 30, 30)
            case .faint: c = (sheet.0 * 0.92, sheet.1 * 0.92, sheet.2 * 0.92)
            case .highlight: c = (sheet.0, sheet.1, sheet.2 * 0.45)
            case .photo: c = (120, 115, 105)
            }
            func v(_ p: Double) -> UInt8 { UInt8(max(0, min(255, (p * l + n).rounded()))) }
            image.setPixel(px, py, (v(c.0), v(c.1), v(c.2)))
        } }
        return (image, kind)
    }

    private func lum(_ p: (UInt8, UInt8, UInt8)) -> Double {
        0.299 * Double(p.0) + 0.587 * Double(p.1) + 0.114 * Double(p.2)
    }

    /// Mean luminance of the pixels of a kind within a box, mm.
    private func mean(_ image: RGB8Image, _ kind: [Kind], _ k: Kind, x0: Double, x1: Double, y0: Double, y1: Double) -> Double {
        var s = 0.0, n = 0.0
        for py in Int(y0 / mm)..<Int(y1 / mm) { for px in Int(x0 / mm)..<Int(x1 / mm) where kind[py * image.width + px] == k {
            s += lum(image.pixel(px, py)); n += 1
        } }
        return n > 0 ? s / n : .nan
    }

    func testTheEstimateFollowsACastShadow() {
        let p = page()
        let found = estimatePaperLight(p.image, pixelsPerMeter: ppm)
        XCTAssertTrue(found.found)
        XCTAssertTrue(found.neutral)
        // In the light, in the shadow's middle and on its edge the estimate is the paper's
        // level in the light there, under text and faint strokes alike. On the steepest
        // part of the edge a cell's high percentile leans to its brighter side: 6 % is allowed.
        for (x, y) in [(8.0, 60.0), (30.0, 30.0), (30.0, 9.0), (45.0, 30.0), (30.0, 50.0), (12.0, 28.0)] {
            let l = found.levels(x: Int(x / mm), y: Int(y / mm))
            let want = paperLevel * light(x, y)
            XCTAssertEqual(l.1, want, accuracy: 0.06 * want, "at \(x), \(y) mm")
            let cell = (Int(y / mm) / found.cell) * found.gridWidth + Int(x / mm) / found.cell
            XCTAssertTrue(found.isPaper[cell], "the paper at \(x), \(y) mm was not taken for paper")
        }
    }

    func testAPhotoIsNotPaperAndIsNotDividedAway() {
        let p = page()
        let found = estimatePaperLight(p.image, pixelsPerMeter: ppm)
        let x = 75.0, y = 35.0
        let cell = (Int(y / mm) / found.cell) * found.gridWidth + Int(x / mm) / found.cell
        XCTAssertFalse(found.isPaper[cell])
        // Its paper is the paper's round it, not its own grey.
        XCTAssertGreaterThan(found.levels(x: Int(x / mm), y: Int(y / mm)).1, 0.9 * paperLevel)
        let out = applyPageLook(.clean, to: p.image, pixelsPerMeter: ppm).image
        let before = mean(p.image, p.kind, .photo, x0: 68, x1: 82, y0: 24, y1: 46)
        let after = mean(out, p.kind, .photo, x0: 68, x1: 82, y0: 24, y1: 46)
        XCTAssertLessThan(after, before + 10, "the photo was lightened: \(before) to \(after)")
    }

    func testADarkPictureHasNoPaper() {
        let dark = RGB8Image(width: 400, height: 300, fill: (60, 60, 60))
        XCTAssertFalse(estimatePaperLight(dark, pixelsPerMeter: ppm).found)
        XCTAssertFalse(applyPageLook(.clean, to: dark, pixelsPerMeter: ppm).report.paperFound)
    }

    func testColouredPaperIsNotNeutral() {
        XCTAssertFalse(estimatePaperLight(page(paper: (245, 200, 215)).image, pixelsPerMeter: ppm).neutral)
    }

    /// The default look: the shadow is lifted, and nothing under it is lost.
    func testCleanLiftsACastShadowAndKeepsWhatLiesUnderIt() {
        let p = page()
        let out = applyPageLook(.clean, to: p.image, pixelsPerMeter: ppm).image
        // Bare paper below the rows, in the shadow's middle and out in the light.
        let shaded = mean(out, p.kind, .paper, x0: 24, x1: 36, y0: 34, y1: 39)
        let lit = mean(out, p.kind, .paper, x0: 4, x1: 16, y0: 58, y1: 66)
        XCTAssertGreaterThan(mean(p.image, p.kind, .paper, x0: 4, x1: 16, y0: 58, y1: 66)
                             - mean(p.image, p.kind, .paper, x0: 24, x1: 36, y0: 34, y1: 39), 70)
        XCTAssertGreaterThan(shaded, 245)
        XCTAssertGreaterThan(lit, 245)
        // Faint strokes under the shadow stand at least as far under their paper as before.
        let faintBefore = mean(p.image, p.kind, .paper, x0: 24, x1: 36, y0: 27, y1: 29.5)
            - mean(p.image, p.kind, .faint, x0: 24, x1: 36, y0: 27, y1: 29.5)
        let faintAfter = mean(out, p.kind, .paper, x0: 24, x1: 36, y0: 27, y1: 29.5)
            - mean(out, p.kind, .faint, x0: 24, x1: 36, y0: 27, y1: 29.5)
        XCTAssertGreaterThan(faintBefore, 8)
        XCTAssertGreaterThanOrEqual(faintAfter, faintBefore, "faint strokes under the shadow faded")
        // Dark text stays dark, and the highlight keeps its yellow in the shadow and out of it.
        XCTAssertLessThan(mean(out, p.kind, .text, x0: 20, x1: 40, y0: 8, y1: 20), 70)
        for x in [26.0, 55.0] {
            let c = out.pixel(Int(x / mm), Int(42 / mm))
            XCTAssertGreaterThan(Int(c.0) - Int(c.2), 80, "the highlight lost its colour at \(x) mm: \(c)")
        }
    }
}
