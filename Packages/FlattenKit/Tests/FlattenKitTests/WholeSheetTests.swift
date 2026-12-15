import Foundation
import XCTest
@testable import FlattenKit

/// A folded sheet is one page. Its crease is as straight as an edge and the panel beyond
/// it is another shade, so one panel alone can look like the page; and a stretch to a
/// paper size can then hide what was cut.
final class WholeSheetTests: XCTestCase {
    /// A white sheet 280 × 216 mm on a brown desk at one pixel a millimetre, folded
    /// across its middle: the right panel is in shade.
    private func picture() -> RectifiedPhoto {
        let w = 400, h = 340
        var rgb = [Float](repeating: 0, count: w * h * 3)
        var rng = SeededRNG(seed: 11)
        for y in 0..<h {
            for x in 0..<w {
                var c: (Float, Float, Float) = (120, 82, 50)
                if x >= 60, x < 340, y >= 60, y < 276 { c = x < 200 ? (236, 236, 232) : (150, 150, 147) }
                let n = Float(rng.uniform() - 0.5) * 3
                let i = (y * w + x) * 3
                rgb[i] = c.0 + n; rgb[i + 1] = c.1 + n; rgb[i + 2] = c.2 + n
            }
        }
        return RectifiedPhoto(width: w, height: h, pixelsPerMeter: 1000, x0: -0.2, y0: -0.17,
                              origin: Vec3(0, 0, 0), ex: Vec3(1, 0, 0), ey: Vec3(0, 1, 0), normal: Vec3(0, 0, -1),
                              eye: Vec3(0, 0, -0.4), rgb: rgb, valid: [Bool](repeating: true, count: w * h))
    }
    /// Heights for that picture: the sheet stands as a tent with its ridge on the fold
    /// (slope `slope` each way), or lies flat when `slope` is 0.
    private func heights(slope: Double) -> HeightMap {
        let cell = 4, nx = 100, ny = 85
        var mean = [Float](repeating: 0, count: nx * ny)
        for j in 0..<ny {
            for i in 0..<nx {
                let x = Double(i * cell + cell / 2), y = Double(j * cell + cell / 2)
                if x >= 60, x < 340, y >= 60, y < 276 { mean[j * nx + i] = Float(slope * (140 - abs(x - 200)) / 1000) }
            }
        }
        return HeightMap(cell: cell, nx: nx, ny: ny, mean: mean, smooth: mean, px: [], py: [], above: [])
    }
    private let whole = [Vec2(60, 60), Vec2(340, 60), Vec2(340, 276), Vec2(60, 276)]
    private func miss(_ found: [Vec2], _ want: [Vec2]) -> Double {
        want.map { p in found.map { hypot($0.x - p.x, $0.y - p.y) }.min()! }.max()!
    }

    func testASheetFoldedInTwoIsOnePage() throws {
        let s = findPageOutline(rect: picture(), heights: heights(slope: 0.3), options: PageEdgeOptions(), wantDebug: false)
        let page = try XCTUnwrap(s.page, "no page found: \(s.log)")
        XCTAssertLessThan(miss(page.cornersPixel, whole), 4, "one panel was taken for the page: \(s.log)")
    }

    /// Without a bend where the bright part stops there is no fold: the rule that joins
    /// panels must stay out of it (two sheets lying flat side by side are two pages).
    func testNoBendNoFold() throws {
        let s = findPageOutline(rect: picture(), heights: heights(slope: 0), options: PageEdgeOptions(), wantDebug: false)
        XCTAssertFalse(s.log.contains { $0.contains("stops at a fold") }, "\(s.log)")
    }

    func testTheStretchToPaperIsSmallAndEven() {
        let letter = (short: 0.2159, long: 0.2794)
        XCTAssertTrue(paperSnap(across: 0.970, down: 0.973, paper: letter).snap)
        XCTAssertTrue(paperSnap(across: 1.027, down: 1.020, paper: letter).snap)
        // 6.7% is a cut, not depth error.
        let far = paperSnap(across: 1.067, down: 1.067, paper: letter)
        XCTAssertFalse(far.snap); XCTAssertNotNil(far.why)
        // One side fits and the other does not: the outline is off.
        let uneven = paperSnap(across: 0.992, down: 0.962, paper: letter)
        XCTAssertFalse(uneven.snap); XCTAssertNotNil(uneven.why)
        // Half a Letter sheet is what one panel of a folded Letter sheet measures.
        let half = (short: 0.1397, long: 0.2159)
        XCTAssertFalse(paperSnap(across: 0.985, down: 0.970, paper: half).snap)
        XCTAssertTrue(paperSnap(across: 0.985, down: 0.980, paper: half).snap)
    }

    /// A sheet that does not lie flat reads larger than one that does, the same both ways
    /// (height the net does not have): it is allowed 5% to its paper, a flat one 4%. The
    /// sides must still agree, a page of another size is still left alone, and half
    /// sheets are held as closely as before.
    func testALiftedSheetIsAllowedALittleMoreToItsPaper() {
        let letter = (short: 0.2159, long: 0.2794)
        let flat = paperSnapAllowance(reliefRms: 0.001, cusps: false)
        let lifted = paperSnapAllowance(reliefRms: 0.006, cusps: false)
        XCTAssertEqual(flat, 0.04); XCTAssertEqual(lifted, 0.05)
        XCTAssertEqual(paperSnapAllowance(reliefRms: 0.001, cusps: true), 0.05)
        XCTAssertEqual(paperSnapAllowance(reliefRms: 0.006, cusps: true), 0.05)
        // 4.1% and 4.7% too large: a lifted sheet, not a flat one.
        XCTAssertFalse(paperSnap(across: 0.959, down: 0.953, paper: letter, most: flat).snap)
        XCTAssertTrue(paperSnap(across: 0.959, down: 0.953, paper: letter, most: lifted).snap)
        // The sides still have to agree, and 6% is still another page.
        XCTAssertFalse(paperSnap(across: 0.987, down: 0.957, paper: letter, most: lifted).snap)
        XCTAssertFalse(paperSnap(across: 0.940, down: 0.945, paper: letter, most: lifted).snap)
        // Half sheets do not get the wider allowance.
        let half = (short: 0.1397, long: 0.2159)
        XCTAssertFalse(paperSnap(across: 0.970, down: 0.968, paper: half, most: lifted).snap)
        // A receipt or a card is not shaped like one paper size at all.
        XCTAssertNil(paperSizeByShape(0.080, 0.200))
    }
}
