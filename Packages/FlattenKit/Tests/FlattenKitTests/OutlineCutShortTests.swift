import Foundation
import XCTest
@testable import FlattenKit

/// The outline must not stop at a line printed on the page. Losing part of the page is
/// the worst thing the outline can do; taking in a little too much is far less bad.
final class OutlineCutShortTests: XCTestCase {
    /// A white sheet on a brown desk at one pixel a millimetre. `inside(x, y)` says where
    /// the sheet is; `ink(x, y)` where it is printed on.
    private func picture(w: Int = 400, h: Int = 340, inside: (Int, Int) -> Bool,
                         ink: (Int, Int) -> Bool) -> RectifiedPhoto {
        var rgb = [Float](repeating: 0, count: w * h * 3)
        var rng = SeededRNG(seed: 5)
        for y in 0..<h {
            for x in 0..<w {
                var c: (Float, Float, Float) = (120, 82, 50)
                if inside(x, y) { c = ink(x, y) ? (25, 25, 25) : (236, 236, 232) }
                let n = Float(rng.uniform() - 0.5) * 3
                let i = (y * w + x) * 3
                rgb[i] = c.0 + n; rgb[i + 1] = c.1 + n; rgb[i + 2] = c.2 + n
            }
        }
        return RectifiedPhoto(width: w, height: h, pixelsPerMeter: 1000, x0: -0.2, y0: -0.17,
                              origin: Vec3(0, 0, 0), ex: Vec3(1, 0, 0), ey: Vec3(0, 1, 0), normal: Vec3(0, 0, -1),
                              eye: Vec3(0, 0, -0.4), rgb: rgb, valid: [Bool](repeating: true, count: w * h))
    }
    /// Heights: the sheet a millimetre above the desk (so its rim steps down), plus `bump`.
    private func heights(inside: (Int, Int) -> Bool, bump: (Int, Int) -> Double = { _, _ in 0 }) -> HeightMap {
        let cell = 4, nx = 100, ny = 85
        var mean = [Float](repeating: 0, count: nx * ny)
        for j in 0..<ny {
            for i in 0..<nx {
                let x = i * cell + cell / 2, y = j * cell + cell / 2
                if inside(x, y) { mean[j * nx + i] = Float(0.001 + bump(x, y)) }
            }
        }
        return HeightMap(cell: cell, nx: nx, ny: ny, mean: mean, smooth: mean, px: [], py: [], above: [])
    }
    private func miss(_ found: [Vec2], _ want: [Vec2]) -> Double {
        want.map { p in found.map { hypot($0.x - p.x, $0.y - p.y) }.min()! }.max()!
    }

    /// A rule printed down the page, and something standing on the page beyond it (a
    /// lifted patch, as a pen or a curled scrap would make): the whole page has a step in
    /// height inside it, the part up to the rule has none. The paper beyond the rule is
    /// the page all the same.
    func testThePageGoesOnPastAPrintedRule() throws {
        let inside = { (x: Int, y: Int) in x >= 60 && x < 340 && y >= 60 && y < 276 }
        let rect = picture(inside: inside, ink: { x, y in
            x >= 240 && x < 243 && y >= 66 && y < 270              // the rule
        })
        let hm = heights(inside: inside, bump: { x, y in x >= 290 && x < 320 && y >= 130 && y < 170 ? 0.015 : 0 })
        let s = searchForOutline(rect: rect, heights: hm, options: PageEdgeOptions(), wantDebug: false)
        let page = try XCTUnwrap(s.best, "no outline: \(s.log)")
        let whole = [Vec2(60, 60), Vec2(340, 60), Vec2(340, 276), Vec2(60, 276)]
        XCTAssertLessThan(miss(page.cornersPixel, whole), 4, "the outline stops at the rule: \(s.log)")
    }

    /// A crumpled sheet leans at its corners, seen from above, by more than a flat one
    /// may; the part of it that is square enough stops at a column of print. The whole
    /// sheet is the page.
    func testACrumpledSheetThatLeansIsTakenWhole() throws {
        // The left side runs from (60, 60) to (78, 276): about 4.8° off square.
        let inside = { (x: Int, y: Int) -> Bool in
            let left = 60.0 + 18.0 * Double(y - 60) / 216
            return Double(x) >= left && x < 340 && y >= 60 && y < 276
        }
        let rect = picture(inside: inside, ink: { x, y in
            // A board of squares over most of the sheet, its columns square to the picture.
            x >= 110 && x < 320 && y >= 80 && y < 256 && ((x - 110) / 15 + (y - 80) / 15) % 2 == 0
        })
        let s = searchForOutline(rect: rect, heights: heights(inside: inside), options: PageEdgeOptions(), wantDebug: false)
        let page = try XCTUnwrap(s.best, "no outline: \(s.log)")
        let whole = [Vec2(60, 60), Vec2(340, 60), Vec2(340, 276), Vec2(78, 276)]
        XCTAssertLessThan(miss(page.cornersPixel, whole), 6, "part of the sheet was cut off: \(s.log)")
    }

    /// A field of print (here speckle) with a plain margin of paper round it has four
    /// straight sides, one colour inside and another all round outside: as page-like as
    /// the page. The margin tells them apart.
    func testABlockOfPrintIsNotThePage() throws {
        let inside = { (x: Int, y: Int) in x >= 60 && x < 340 && y >= 60 && y < 276 }
        let rect = picture(inside: inside, ink: { x, y in
            guard x >= 100, x < 300, y >= 90, y < 246 else { return false }
            var h = UInt32(truncatingIfNeeded: (x / 2) &* 73856093 ^ (y / 2) &* 19349663)
            h = (h ^ (h >> 13)) &* 1274126177
            return (h >> 7) % 2 == 0
        })
        let s = searchForOutline(rect: rect, heights: heights(inside: inside), options: PageEdgeOptions(), wantDebug: false)
        let page = try XCTUnwrap(s.best, "no outline: \(s.log)")
        let whole = [Vec2(60, 60), Vec2(340, 60), Vec2(340, 276), Vec2(60, 276)]
        XCTAssertLessThan(miss(page.cornersPixel, whole), 4, "the block of print was taken for the page: \(s.log)")
    }

    /// Paper of another shade beside the page is not more of the page by the rule above:
    /// two sheets lying flat side by side stay two.
    func testPaperOfAnotherShadeIsNotJoinedOn() {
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
        let rect = RectifiedPhoto(width: w, height: h, pixelsPerMeter: 1000, x0: -0.2, y0: -0.17,
                                  origin: Vec3(0, 0, 0), ex: Vec3(1, 0, 0), ey: Vec3(0, 1, 0), normal: Vec3(0, 0, -1),
                                  eye: Vec3(0, 0, -0.4), rgb: rgb, valid: [Bool](repeating: true, count: w * h))
        let inside = { (x: Int, y: Int) in x >= 60 && x < 340 && y >= 60 && y < 276 }
        let s = searchForOutline(rect: rect, heights: heights(inside: inside), options: PageEdgeOptions(), wantDebug: false)
        XCTAssertFalse(s.log.contains { $0.contains("goes on past") }, "\(s.log)")
    }
}
