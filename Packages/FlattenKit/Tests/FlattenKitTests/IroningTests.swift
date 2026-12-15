import XCTest
@testable import FlattenKit
@testable import FlattenEval

final class IroningTests: XCTestCase {
    /// A picture with a different value at every place, so a wrong turn or flip shows.
    private func ramp(_ w: Int, _ h: Int) -> RGB8Image {
        var img = RGB8Image(width: w, height: h)
        for y in 0..<h {
            for x in 0..<w {
                img.setPixel(x, y, (UInt8(40 + 150 * x / w), UInt8(40 + 150 * y / h), UInt8((x / 8 + y / 8) % 2 == 0 ? 60 : 200)))
            }
        }
        return img
    }

    private func worstDifference(_ a: RGB8Image, _ b: RGB8Image) -> Int {
        XCTAssertEqual(a.width, b.width); XCTAssertEqual(a.height, b.height)
        var worst = 0
        for i in 0..<min(a.pixels.count, b.pixels.count) { worst = max(worst, abs(Int(a.pixels[i]) - Int(b.pixels[i]))) }
        return worst
    }

    func testBorderGoesOnAndComesOff() {
        let img = ramp(300, 200)
        let bordered = Ironing.addWhiteBorder(img)
        let b = Int(0.04 * 300.0)
        XCTAssertEqual(bordered.width, 300 + 2 * b)
        XCTAssertEqual(bordered.height, 200 + 2 * b)
        XCTAssertTrue(bordered.pixel(0, 0) == (255, 255, 255))
        XCTAssertTrue(bordered.pixel(b, b) == img.pixel(0, 0))
        XCTAssertEqual(Ironing.removeBorder(bordered, border: b), img)
    }

    func testQuarterTurnsUndoEachOther() {
        let img = ramp(120, 80)
        let t = Ironing.turnedCounterClockwise(img)
        XCTAssertEqual(t.width, 80); XCTAssertEqual(t.height, 120)
        // Counter-clockwise: the top-right corner becomes the top-left.
        XCTAssertTrue(t.pixel(0, 0) == img.pixel(119, 0))
        XCTAssertTrue(t.pixel(0, 119) == img.pixel(0, 0))
        XCTAssertEqual(Ironing.turnedClockwise(t), img)
    }

    func testModelInputHasTheModelsShapeAndTurnsAWidePicture() {
        let tall = Ironing.modelInput(from: ramp(244, 356))
        XCTAssertFalse(tall.turned)
        XCTAssertEqual(tall.floats.count, 3 * 712 * 488)
        XCTAssertTrue(tall.floats.allSatisfy { $0 >= 0 && $0 <= 1 })
        let wide = Ironing.modelInput(from: ramp(356, 244))
        XCTAssertTrue(wide.turned)
        // Red rises along x in the picture; turned counter-clockwise, x runs up the
        // input, so red falls down its first column.
        let plane = 712 * 488
        XCTAssertGreaterThan(wide.floats[0], wide.floats[700 * 488])
        // Green rises along y in the picture, which is along the turned input's rows.
        XCTAssertLessThan(wide.floats[plane + 5], wide.floats[plane + 480])
        // Upright: red rises along the rows.
        XCTAssertLessThan(tall.floats[5], tall.floats[480])
    }

    func testIdentityGridReturnsThePicture() {
        for (w, h) in [(310, 450), (450, 310)] {
            let img = ramp(w, h)
            let out = Ironing.applyGrid(Ironing.identityGrid(), to: img, turned: w > h, outputWidth: w, outputHeight: h)!
            XCTAssertLessThanOrEqual(worstDifference(out, img), 1, "\(w)x\(h)")
        }
    }

    func testAShiftGridShiftsThePicture() {
        // Read every place from 10 pixels to its right: the picture moves left by 10.
        let w = 311, h = 451
        var img = RGB8Image(width: w, height: h, fill: (250, 250, 250))
        for y in 100..<140 { for x in 150..<170 { img.setPixel(x, y, (10, 10, 10)) } }
        var g = Ironing.identityGrid()
        let plane = Ironing.gridWidth * Ironing.gridHeight
        for k in 0..<plane { g[k] += 2 * 10 / Float(w - 1) }
        let out = Ironing.applyGrid(g, to: img, turned: false, outputWidth: w, outputHeight: h)!
        XCTAssertLessThan(out.pixel(150, 120).0, 30)      // was at x = 160
        XCTAssertLessThan(out.pixel(141, 120).0, 30)
        XCTAssertGreaterThan(out.pixel(165, 120).0, 220)  // was at x = 175: paper
        // Beyond the right edge there is nothing to read: black.
        XCTAssertLessThan(out.pixel(w - 3, 300).0, 5)
        // Down the page instead: the y half of the grid.
        var gy = Ironing.identityGrid()
        for k in plane..<(2 * plane) { gy[k] += 2 * 10 / Float(h - 1) }
        let down = Ironing.applyGrid(gy, to: img, turned: false, outputWidth: w, outputHeight: h)!
        XCTAssertLessThan(down.pixel(160, 95).0, 30)      // was at y = 105
        XCTAssertGreaterThan(down.pixel(160, 135).0, 220) // was at y = 145: paper
    }

    func testTurnedAndUprightAgree() {
        // The same warp, given once for an upright picture and once for that picture
        // lying on its side, must give the same result once stood up again.
        let w = 310, h = 450
        let tallImg = ramp(w, h)
        var g = Ironing.identityGrid()
        let gw = Ironing.gridWidth, gh = Ironing.gridHeight
        for j in 0..<gh { for i in 0..<gw { g[j * gw + i] += 0.03 * Float(sin(Double(j) / 6)) } }
        let tall = Ironing.applyGrid(g, to: tallImg, turned: false, outputWidth: w, outputHeight: h)!
        let wideImg = Ironing.turnedClockwise(tallImg)   // lying down; the model sees it stood up again
        let wide = Ironing.applyGrid(g, to: wideImg, turned: true, outputWidth: h, outputHeight: w)!
        XCTAssertLessThanOrEqual(worstDifference(Ironing.turnedCounterClockwise(wide), tall), 1)
    }

    func testAreaResizeKeepsTheMeanAndTheSize() {
        let img = ramp(330, 470)
        let small = Ironing.resizedByArea(img, width: 300, height: 430)
        XCTAssertEqual(small.width, 300); XCTAssertEqual(small.height, 430)
        func mean(_ i: RGB8Image) -> Double { Double(i.pixels.reduce(0) { $0 + Int($1) }) / Double(i.pixels.count) }
        XCTAssertEqual(mean(small), mean(img), accuracy: 0.6)
        XCTAssertEqual(Ironing.resizedByArea(img, width: 330, height: 470), img)
    }

    // The rule, on drawn pages of print.

    private let dpi = 150.0
    private var mm: Double { 25.4 / dpi }

    /// 24 rows of print 6 mm apart; `source` says where on the true page each place of
    /// the picture is read from.
    private func page(source: (Vec2) -> Vec2 = { $0 }) -> RGB8Image {
        let ppm = dpi / 25.4
        let w = Int((215.9 * ppm).rounded()), h = Int((279.4 * ppm).rounded())
        var img = RGB8Image(width: w, height: h, fill: (240, 240, 240))
        for y in 0..<h {
            for x in 0..<w {
                var a = 0.0
                for (sx, sy) in [(0.25, 0.25), (0.75, 0.75)] {
                    let p = source(Vec2((Double(x) + sx) / ppm, (Double(y) + sy) / ppm))
                    guard p.x >= 20, p.x <= 196, p.y >= 28, p.y <= 172 else { continue }
                    let row = ((p.y - 30) / 6).rounded()
                    guard row >= 0, row <= 23 else { continue }
                    a += TargetGeometry.text(x: p.x - 20, y: p.y - (30 + row * 6), length: 176, row: Int(row))
                }
                let v = UInt8((240 - 205 * a / 2).rounded())
                img.setPixel(x, y, (v, v, v))
            }
        }
        return img
    }

    /// Blocks of rows each tilted its own way, as a crumpled page shows them.
    private func tiltedBlocks(_ p: Vec2) -> Vec2 {
        let block = Int(p.y / 36)
        let tilt = [0.9, -1.1, 0.6, -0.8, 1.2, -0.5, 0.7, -0.9][block % 8] * Double.pi / 180
        let c = Vec2(108, Double(block) * 36 + 18)
        let dx = p.x - c.x, dy = p.y - c.y
        return Vec2(c.x + dx * cos(tilt) - dy * sin(tilt), c.y + dx * sin(tilt) + dy * cos(tilt))
    }

    func testTheRuleKeepsAStraighterPageAndRefusesTheRest() {
        let straight = page(), crumpled = page(source: tiltedBlocks)
        // Ours crumpled, the ironed one straight: keep it.
        let better = Ironing.shouldKeepIroned(ours: crumpled, ironed: straight, mmPerPixel: mm)
        print("IRON better: \(better.why)")
        XCTAssertTrue(better.keep)
        XCTAssertGreaterThan(better.oursSpread ?? 0, 0.4)
        XCTAssertLessThan(better.ironedSpread ?? 9, 0.1)
        XCTAssertGreaterThanOrEqual(better.oursLines, 12)
        // Ours straight, the ironed one worse: refuse.
        let worse = Ironing.shouldKeepIroned(ours: straight, ironed: crumpled, mmPerPixel: mm)
        XCTAssertFalse(worse.keep)
        // The same picture twice: no clear gain, refuse.
        XCTAssertFalse(Ironing.shouldKeepIroned(ours: crumpled, ironed: crumpled, mmPerPixel: mm).keep)
        // A blank page: nothing to judge by, refuse.
        let blank = RGB8Image(width: 600, height: 800, fill: (240, 240, 240))
        let none = Ironing.shouldKeepIroned(ours: blank, ironed: blank, mmPerPixel: mm)
        XCTAssertFalse(none.keep)
        XCTAssertNil(none.oursSpread)
        XCTAssertTrue(none.why.contains("too few"))
    }

    func testFinishGivesThePictureAtItsOwnSize() {
        // Border on, identity grid, back to size: the page comes back a little smaller
        // inside its border, and at the size it went in.
        let img = ramp(450, 310)
        let prepared = Ironing.prepare(img)
        XCTAssertTrue(prepared.turned)
        XCTAssertEqual(prepared.floats.count, 3 * 712 * 488)
        let done = Ironing.finish(flattened: img, prepared: prepared, grid: Ironing.identityGrid(), mmPerPixel: mm)!
        XCTAssertEqual(done.ironed.width, 450); XCTAssertEqual(done.ironed.height, 310)
        XCTAssertTrue(done.ironed.pixel(2, 2) == (255, 255, 255))
        XCTAssertFalse(done.verdict.keep)
        XCTAssertNil(Ironing.applyGrid([0, 1, 2], to: img, turned: true, outputWidth: 10, outputHeight: 10))
    }

    /// The same picture and grid were put through a separate numpy version of the
    /// reference's steps (grid enlarged with corners aligned, then read bilinearly with
    /// corners aligned and nothing outside the picture, then cut to whole numbers).
    /// These are its answers.
    func testApplyGridMatchesTheNumpyReference() {
        let w = 97, h = 141
        var img = RGB8Image(width: w, height: h)
        for y in 0..<h {
            for x in 0..<w {
                img.setPixel(x, y, (UInt8((x * 7 + y * 3) % 256), UInt8((x * y) % 256), UInt8((x * x + y) % 256)))
            }
        }
        let gw = Ironing.gridWidth, gh = Ironing.gridHeight
        var g = [Float](repeating: 0, count: 2 * gw * gh)
        for j in 0..<gh {
            for i in 0..<gw {
                g[j * gw + i] = Float(-1 + 2 * Double(i) / Double(gw - 1) + 0.05 * sin(Double(j) * 0.7 + Double(i) * 0.3))
                g[gw * gh + j * gw + i] = Float(-1 + 2 * Double(j) / Double(gh - 1) + 0.04 * cos(Double(i) * 0.5 - Double(j) * 0.2))
            }
        }
        let out = Ironing.applyGrid(g, to: img, turned: false, outputWidth: w, outputHeight: h)!
        let expected: [(Int, Int, Int, Int, Int)] = [
            (0, 0, 8, 0, 2), (96, 140, 0, 0, 0), (50, 70, 55, 168, 174), (10, 120, 194, 169, 51),
            (80, 15, 81, 133, 175), (33, 99, 15, 146, 125), (64, 5, 210, 151, 50), (5, 64, 233, 180, 112),
            (90, 90, 128, 144, 245), (48, 1, 70, 97, 115), (1, 48, 0, 0, 0), (70, 130, 95, 94, 63)]
        for (x, y, r, gg, b) in expected {
            let p = out.pixel(x, y)
            XCTAssertLessThanOrEqual(abs(Int(p.0) - r), 1, "red at \(x),\(y)")
            XCTAssertLessThanOrEqual(abs(Int(p.1) - gg), 1, "green at \(x),\(y)")
            XCTAssertLessThanOrEqual(abs(Int(p.2) - b), 1, "blue at \(x),\(y)")
        }
        let sum = out.pixels.reduce(0) { $0 + Int($1) }
        XCTAssertLessThan(abs(sum - 5_012_595), 2_000)
    }
}
