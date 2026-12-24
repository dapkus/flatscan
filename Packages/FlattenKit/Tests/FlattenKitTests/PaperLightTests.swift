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

    /// Clean colour: the shadow is lifted, and nothing under it is lost.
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

    /// Colour and grey that is content, however wide: a grey box wider than any window
    /// the estimate looks through, a pale printed tint a few percent under the paper,
    /// and a band of colour from edge to edge, on a page lit unevenly. None of them is
    /// taken for shaded paper, and Clean leaves each standing against the paper.
    func testWideBlocksAndPaleTintsAreNotEvenedAway() {
        let w = Int(120 / mm), h = Int(100 / mm)
        let greyBox = (x0: 10.0, y0: 10.0, x1: 62.0, y1: 56.0, level: 0.8)
        let paleBox = (x0: 68.0, y0: 14.0, x1: 114.0, y1: 40.0, level: 0.93)
        let band = (y0: 70.0, y1: 84.0)
        var seed: UInt64 = 11
        func rand() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 11) / Double(1 << 53)
        }
        var image = RGB8Image(width: w, height: h)
        for py in 0..<h { for px in 0..<w {
            let x = Double(px) * mm, y = Double(py) * mm
            let l = 1 - 0.15 * x / 120
            var c = (paperLevel, paperLevel, paperLevel)
            if x >= greyBox.x0, x < greyBox.x1, y >= greyBox.y0, y < greyBox.y1 {
                c = (paperLevel * greyBox.level, paperLevel * greyBox.level, paperLevel * greyBox.level)
            } else if x >= paleBox.x0, x < paleBox.x1, y >= paleBox.y0, y < paleBox.y1 {
                c = (paperLevel * paleBox.level, paperLevel * paleBox.level, paperLevel * paleBox.level)
            } else if y >= band.y0, y < band.y1 {
                c = (paperLevel, paperLevel * 0.9, paperLevel * 0.5)
            }
            let n = (rand() - 0.5) * 4
            func v(_ p: Double) -> UInt8 { UInt8(max(0, min(255, (p * l + n).rounded()))) }
            image.setPixel(px, py, (v(c.0), v(c.1), v(c.2)))
        } }
        let found = estimatePaperLight(image, pixelsPerMeter: ppm)
        XCTAssertTrue(found.found)
        func cell(_ x: Double, _ y: Double) -> Int { (Int(y / mm) / found.cell) * found.gridWidth + Int(x / mm) / found.cell }
        XCTAssertFalse(found.isPaper[cell(36, 33)], "the middle of the grey box was taken for paper")
        XCTAssertFalse(found.isPaper[cell(91, 27)], "the middle of the pale tint was taken for paper")
        XCTAssertFalse(found.isPaper[cell(60, 77)], "the band of colour was taken for paper")
        XCTAssertTrue(found.isPaper[cell(60, 62)])
        XCTAssertTrue(found.isPaper[cell(60, 92)], "the paper beyond the band was not reached")

        let out = applyPageLook(.clean, to: image, pixelsPerMeter: ppm).image
        func level(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> Double {
            var s = 0.0, n = 0.0
            for py in Int(y0 / mm)..<Int(y1 / mm) { for px in Int(x0 / mm)..<Int(x1 / mm) { s += lum(out.pixel(px, py)); n += 1 } }
            return s / n
        }
        // The paper is evened: its two ends, 15 % apart before, are within 2 % after.
        let left = level(2, 60, 8, 66), right = level(112, 60, 118, 66)
        XCTAssertEqual(left, right, accuracy: 0.02 * left)
        // Each block stands as far under its paper as it was printed, in its middle too.
        let paperByGrey = level(30, 2, 42, 7), paperByPale = level(85, 4, 97, 10)
        XCTAssertLessThan(level(30, 28, 42, 38), greyBox.level * paperByGrey + 3, "the grey box was lightened")
        XCTAssertLessThan(level(85, 22, 97, 32), paleBox.level * paperByPale + 3, "the pale tint was lightened")
        for x in [6.0, 60.0, 114.0] {
            let c = out.pixel(Int(x / mm), Int(77 / mm))
            XCTAssertGreaterThan(Int(c.0) - Int(c.2), 80, "the band lost its colour at \(x) mm: \(c)")
        }
    }

    /// The pale parts of a photograph and a pale panel, on white paper with text under a
    /// soft shade. The photograph's sky, left of a dark tree, is the paper's white at its top,
    /// with no edge there, and falls smoothly to a pale grey; the photograph's other sides are
    /// steps. The panel is
    /// lilac, as bright as the paper, and runs off the page's top and right, beside a dark
    /// picture. Clean keeps both and still whitens the paper, in the shade too.
    func testPalePartsOfAPhotographAndAPalePanelAreKept() {
        let w = Int(150 / mm), h = Int(120 / mm)
        let photo = (x0: 12.0, y0: 12.0, x1: 62.0, y1: 70.0)
        var seed: UInt64 = 23
        func rand() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 11) / Double(1 << 53)
        }
        func inPhoto(_ x: Double, _ y: Double) -> Bool { x >= photo.x0 && x < photo.x1 && y >= photo.y0 && y < photo.y1 }
        func inPanel(_ x: Double, _ y: Double) -> Bool { x >= 105 && y < 50 }
        func isText(_ x: Double, _ y: Double) -> Bool {
            y >= 80 && y < 112 && x >= 10 && x < 140 && y.truncatingRemainder(dividingBy: 5) < 2 && x.truncatingRemainder(dividingBy: 1.2) < 0.3
        }
        /// A soft shade across the text: down to 0.75 at its middle.
        func shade(_ x: Double, _ y: Double) -> Double {
            let u = max(0, 1 - abs(x - 110) / 25) * max(0, min(1, (y - 60) / 25))
            return 1 - 0.25 * u * u * (3 - 2 * u)
        }
        var image = RGB8Image(width: w, height: h)
        for py in 0..<h { for px in 0..<w {
            let x = Double(px) * mm, y = Double(py) * mm
            var c = (paperLevel, paperLevel, paperLevel)
            if inPhoto(x, y) {
                let down = (y - photo.y0) / (photo.y1 - photo.y0)
                let level = paperLevel * (1 - 0.5 * down)
                c = (level, level, level)
                if x > 34 || y > 60 { c = (70, 60, 50) }
            } else if inPanel(x, y) {
                c = (paperLevel * 0.95, paperLevel * 0.93, min(255, paperLevel * 1.05))
            } else if x >= 80, x < 105, y < 50 {
                c = (60, 70, 90)
            } else if isText(x, y) {
                c = (30, 30, 30)
            }
            let l = shade(x, y), n = (rand() - 0.5) * 4
            func v(_ p: Double) -> UInt8 { UInt8(max(0, min(255, (p * l + n).rounded()))) }
            image.setPixel(px, py, (v(c.0), v(c.1), v(c.2)))
        } }
        let out = applyPageLook(.clean, to: image, pixelsPerMeter: ppm).image
        func mean(_ im: RGB8Image, _ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> (Double, Double, Double) {
            var s = (0.0, 0.0, 0.0), n = 0.0
            for py in Int(y0 / mm)..<Int(y1 / mm) { for px in Int(x0 / mm)..<Int(x1 / mm) {
                let p = im.pixel(px, py)
                s.0 += Double(p.0); s.1 += Double(p.1); s.2 += Double(p.2); n += 1
            } }
            return (s.0 / n, s.1 / n, s.2 / n)
        }
        // The sky, 15 % and 30 % under the paper, stands at least as far under it.
        XCTAssertLessThan(mean(out, 16, 28, 30, 31).1, 0.87 * 255, "the photograph's pale part was whitened")
        XCTAssertLessThan(mean(out, 16, 45, 30, 48).1, 0.72 * 255, "the photograph's pale part was whitened")
        // The panel keeps its lilac.
        let panel = mean(out, 120, 15, 140, 35)
        XCTAssertGreaterThan(panel.2 - panel.1, 15, "the panel lost its colour: \(panel)")
        // Paper is white, in the light and in the middle of the shade.
        XCTAssertGreaterThan(mean(out, 68, 20, 76, 60).1, 245)
        XCTAssertLessThan(mean(image, 108, 113, 112, 118).1, 0.8 * paperLevel)
        XCTAssertGreaterThan(mean(out, 108, 113, 112, 118).1, 245)
    }

    /// Pale ground whose tint shifts while its level hardly does is paper still: only a step
    /// in level makes a dark patch a printed thing. Dark bars part the page in six panels. In
    /// one a tall band is 2.5 % darker and a little bluer, by an edge at its sides and softly
    /// at its ends, so it is one with the panel. It stays paper.
    func testAShiftOfTintAloneIsNotAPrintedThing() {
        let w = Int(150 / mm), h = Int(126 / mm)
        var seed: UInt64 = 29
        var image = RGB8Image(width: w, height: h)
        for py in 0..<h { for px in 0..<w {
            let x = Double(px) * mm, y = Double(py) * mm
            // The paper's grain: without any, the ground is flat fill and not paper.
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let n = Double(seed >> 32) / Double(1 << 32) * 3 - 1.5
            var c = (200.0, 200.0, 200.0)
            if x.truncatingRemainder(dividingBy: 52) >= 44 || (y >= 59 && y < 67) {
                c = (50, 50, 50)
            } else if x < 44 && y < 59 {
                let band = x >= 15 && x < 29 ? max(0, min(1, (y - 4) / 8, (55 - y) / 8)) : 0
                let level = 197 - 5 * band
                c = (level * (1 - 0.03 * band), level, level * (1 + 0.06 * band))
            }
            func v(_ p: Double) -> UInt8 { UInt8(max(0, min(255, (p + n).rounded()))) }
            image.setPixel(px, py, (v(c.0), v(c.1), v(c.2)))
        } }
        let light = estimatePaperLight(image, pixelsPerMeter: ppm)
        XCTAssertTrue(light.found)
        func at(_ x: Double, _ y: Double) -> Int {
            Int(y / mm / Double(light.cell)) * light.gridWidth + Int(x / mm / Double(light.cell))
        }
        XCTAssertTrue(light.isPaper[at(8, 30)])
        XCTAssertTrue(light.isPaper[at(22, 30)], "a shift of tint was taken for a picture")
    }
}
