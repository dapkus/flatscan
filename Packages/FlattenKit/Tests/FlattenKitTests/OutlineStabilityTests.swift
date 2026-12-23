import Foundation
import XCTest
@testable import FlattenKit

/// The page is looked for twice: on the plane of the middle of the view, then on the
/// plane of the outline found. The first search's outline is a candidate of the second
/// (OutlineSearch.swift): where a whole page and the page cut short at a band of print are
/// close, the second search must not come down on the other side from the first.
final class OutlineStabilityTests: XCTestCase {
    /// A white sheet 280 × 216 mm on a brown desk, seen from straight above at one pixel
    /// a millimetre, with a blue band of print 20 mm wide along its left end.
    private func picture(band: Int = 20) -> RectifiedPhoto {
        let w = 400, h = 340
        var rgb = [Float](repeating: 0, count: w * h * 3)
        var rng = SeededRNG(seed: 7)
        for y in 0..<h {
            for x in 0..<w {
                var c: (Float, Float, Float) = (120, 82, 50)
                if x >= 60, x < 340, y >= 60, y < 276 { c = x < 60 + band ? (60, 90, 170) : (236, 236, 232) }
                let n = Float(rng.uniform() - 0.5) * 3
                let i = (y * w + x) * 3
                rgb[i] = c.0 + n; rgb[i + 1] = c.1 + n; rgb[i + 2] = c.2 + n
            }
        }
        return RectifiedPhoto(width: w, height: h, pixelsPerMeter: 1000, x0: -0.2, y0: -0.17,
                              origin: Vec3(0, 0, 0), ex: Vec3(1, 0, 0), ey: Vec3(0, 1, 0), normal: Vec3(0, 0, -1),
                              eye: Vec3(0, 0, -0.4), rgb: rgb, valid: [Bool](repeating: true, count: w * h))
    }
    private let whole = [Vec2(60, 60), Vec2(340, 60), Vec2(340, 276), Vec2(60, 276)]
    private let lessBand = [Vec2(80, 60), Vec2(340, 60), Vec2(340, 276), Vec2(80, 276)]

    /// Largest distance from a wanted corner to the nearest corner found, pixels (= mm).
    private func miss(_ found: [Vec2], _ want: [Vec2]) -> Double {
        want.map { p in found.map { hypot($0.x - p.x, $0.y - p.y) }.min()! }.max()!
    }

    func testALargerOutlineFromTheFirstSearchStands() throws {
        let rect = picture()
        let free = searchForOutline(rect: rect, heights: nil, options: PageEdgeOptions(), wantDebug: false)
        let chosen = try XCTUnwrap(free.page, "no page found: \(free.log)")
        print("free search:", free.log.joined(separator: "\n"))
        let freeIsWhole = miss(chosen.cornersPixel, whole) < 3
        XCTAssertTrue(freeIsWhole || miss(chosen.cornersPixel, lessBand) < 3, "\(free.log)")

        // Given the whole sheet (as it comes from another picture: a millimetre or two
        // off), the search keeps the whole sheet, whichever it would take left alone.
        let s = searchForOutline(rect: rect, heights: nil, options: PageEdgeOptions(), wantDebug: false,
                                prior: whole.map { Vec2($0.x + 1.5, $0.y - 1.0) })
        let page = try XCTUnwrap(s.page, "no page found: \(s.log)")
        XCTAssertLessThan(miss(page.cornersPixel, whole), 3, "given the whole sheet, the search took another outline: \(s.log)")

        // Given the sheet less its band, the search never returns less than it would alone,
        // and never less than it was given.
        let t = searchForOutline(rect: rect, heights: nil, options: PageEdgeOptions(), wantDebug: false,
                                prior: lessBand.map { Vec2($0.x - 1.0, $0.y + 1.5) })
        let other = try XCTUnwrap(t.page, "no page found: \(t.log)")
        XCTAssertLessThan(miss(other.cornersPixel, freeIsWhole ? whole : lessBand), 3, "\(t.log)")
    }

    /// With a band 90 mm wide the search, left alone, takes the sheet less its band: the
    /// very mistake. Told that the first search took the whole sheet, it keeps the whole.
    func testTheSecondSearchDoesNotCutTheFirstOnesOutlineShort() throws {
        let rect = picture(band: 90)
        let short = [Vec2(150, 60), Vec2(340, 60), Vec2(340, 276), Vec2(150, 276)]
        let free = searchForOutline(rect: rect, heights: nil, options: PageEdgeOptions(), wantDebug: false)
        let chosen = try XCTUnwrap(free.page, "no page found: \(free.log)")
        print("free search, wide band:", free.log.joined(separator: "\n"))
        try XCTSkipUnless(miss(chosen.cornersPixel, short) < 3, "the free search takes the whole sheet here; nothing to show")
        let s = searchForOutline(rect: rect, heights: nil, options: PageEdgeOptions(), wantDebug: false,
                                prior: whole.map { Vec2($0.x + 1.5, $0.y - 1.0) })
        let page = try XCTUnwrap(s.page, "no page found: \(s.log)")
        XCTAssertLessThan(miss(page.cornersPixel, whole), 3, "\(s.log)")
        XCTAssertTrue(s.log.contains { $0.contains("the first stands") }, "\(s.log)")
    }

    func testAPriorThatIsNotInThePictureIsLetGo() throws {
        let rect = picture()
        // An outline 40 mm off on every side: nothing there. The search chooses afresh.
        let given = [Vec2(100, 100), Vec2(300, 100), Vec2(300, 236), Vec2(100, 236)]
        let free = searchForOutline(rect: rect, heights: nil, options: PageEdgeOptions(), wantDebug: false)
        let s = searchForOutline(rect: rect, heights: nil, options: PageEdgeOptions(), wantDebug: false, prior: given)
        let page = try XCTUnwrap(s.page, "no page found: \(s.log)")
        XCTAssertLessThan(miss(page.cornersPixel, try XCTUnwrap(free.page).cornersPixel), 0.5, "\(s.log)")
        XCTAssertTrue(s.log.contains { $0.contains("choosing afresh") }, "\(s.log)")
    }

    // MARK: a side the first search put well off

    /// A flat white sheet 200 × 140 mm on a brown desk, 0.4 m below the camera.
    private func flatScene() -> (still: RGB8Image, k: Intrinsics, model: FoldModel, corners: [Vec3]) {
        let w = 2000, h = 1500
        let k = Intrinsics(fx: 1500, fy: 1500, cx: 999.5, cy: 749.5)
        var still = RGB8Image(width: w, height: h)
        var rng = SeededRNG(seed: 11)
        let x0 = 999.5 - 375, x1 = 999.5 + 375, y0 = 749.5 - 262.5, y1 = 749.5 + 262.5
        for y in 0..<h {
            for x in 0..<w {
                let paper = Double(x) >= x0 && Double(x) <= x1 && Double(y) >= y0 && Double(y) <= y1
                let n = Int(rng.uniform() * 5) - 2
                let c = paper ? (236, 236, 232) : (120, 82, 50)
                let i = (y * w + x) * 3
                still.pixels[i] = UInt8(c.0 + n); still.pixels[i + 1] = UInt8(c.1 + n); still.pixels[i + 2] = UInt8(c.2 + n)
            }
        }
        let model = FoldModel(origin: Vec3(0, 0, 0.4), creaseDirection: Vec3(0, 1, 0), profileAxis: Vec3(1, 0, 0),
                              normalAxis: Vec3(0, 0, -1), alphas: [-0.25, 0.25], betas: [0, 0])
        let corners = [Vec3(-0.1, -0.07, 0.4), Vec3(0.1, -0.07, 0.4), Vec3(0.1, 0.07, 0.4), Vec3(-0.1, 0.07, 0.4)]
        return (still, k, model, corners)
    }

    func testASideThatLeansIsFoundFurtherOffWhenThatMakesARectangle() throws {
        let scene = flatScene()
        // The first search put the left side 9 mm inside the sheet at its top end.
        var given = scene.corners
        given[0].x += 0.009
        let coarse = CoarsePage(cornersPixel: [], cornersPlane: [], cornersWorld: given, confidence: 1,
                                coverage: [1, 1, 1, 1], depthConfirmed: 0, score: 1)
        func worstMissMM(_ fp: FlatPage) -> Double {
            let truth = scene.corners.map { c -> Vec2 in let u = scene.model.unfold(c); return Vec2(u.s, u.t) }
            return truth.map { t in fp.corners.map { hypot($0.x - t.x, $0.y - t.y) }.min()! }.max()! * 1000
        }
        var log: [String] = []
        let narrow = refinePageInFlat(coarse: coarse, eye: .zero, model: scene.model, still: scene.still, intrinsics: scene.k,
                                      worldToCamera: .identity, wideSearch: false, log: &log)
        XCTAssertGreaterThan(worstMissMM(narrow), 5, "the narrow search was not expected to reach: \(log)")
        log = []
        let wide = refinePageInFlat(coarse: coarse, eye: .zero, model: scene.model, still: scene.still, intrinsics: scene.k,
                                    worldToCamera: .identity, wideSearch: true, log: &log)
        XCTAssertLessThan(worstMissMM(wide), 1.0, "\(log)")
        XCTAssertLessThan(wide.worstAngleDeg, 0.5, "\(log)")
        XCTAssertEqual(wide.refinedSides, 4, "\(log)")
    }

    func testTheWiderSearchLeavesARectangleAlone() throws {
        let scene = flatScene()
        let coarse = CoarsePage(cornersPixel: [], cornersPlane: [], cornersWorld: scene.corners, confidence: 1,
                                coverage: [1, 1, 1, 1], depthConfirmed: 0, score: 1)
        var a: [String] = [], b: [String] = []
        let off = refinePageInFlat(coarse: coarse, eye: .zero, model: scene.model, still: scene.still, intrinsics: scene.k,
                                   worldToCamera: .identity, wideSearch: false, log: &a)
        let on = refinePageInFlat(coarse: coarse, eye: .zero, model: scene.model, still: scene.still, intrinsics: scene.k,
                                  worldToCamera: .identity, wideSearch: true, log: &b)
        XCTAssertEqual(off.corners, on.corners)
        XCTAssertFalse(b.contains { $0.contains("further off") }, "\(b)")
    }
}
