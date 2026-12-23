import Foundation
import XCTest
@testable import FlattenKit

/// The proposer of the paper's four corners (OutlineProposers.swift). Properties over
/// made-up sheets, not cases: none of this knows a kind of document.
final class OutlineProposersTests: XCTestCase {
    /// A picture at one pixel a millimetre, flat: `colour(x, y)` paints it.
    private func painted(w: Int = 400, h: Int = 340, seed: UInt64, colour: (Int, Int) -> (Float, Float, Float)) -> RectifiedPhoto {
        var rgb = [Float](repeating: 0, count: w * h * 3)
        var rng = SeededRNG(seed: seed)
        for y in 0..<h {
            for x in 0..<w {
                let c = colour(x, y)
                let n = Float(rng.uniform() - 0.5) * 3
                let i = (y * w + x) * 3
                rgb[i] = c.0 + n; rgb[i + 1] = c.1 + n; rgb[i + 2] = c.2 + n
            }
        }
        return RectifiedPhoto(width: w, height: h, pixelsPerMeter: 1000, x0: -0.2, y0: -0.17,
                              origin: Vec3(0, 0, 0), ex: Vec3(1, 0, 0), ey: Vec3(0, 1, 0), normal: Vec3(0, 0, -1),
                              eye: Vec3(0, 0, -0.4), rgb: rgb, valid: [Bool](repeating: true, count: w * h))
    }
    private func ring(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> [Vec2] {
        [Vec2(x0, y0), Vec2(x1, y0), Vec2(x1, y1), Vec2(x0, y1)]
    }
    private let paper: (Float, Float, Float) = (236, 236, 232)
    private let table: (Float, Float, Float) = (120, 82, 50)

    func testTheHullGoesRoundThePoints() {
        var points = ring(10, 10, 110, 70)
        var rng = SeededRNG(seed: 3)
        for _ in 0..<200 { points.append(Vec2(10 + rng.uniform() * 100, 10 + rng.uniform() * 60)) }
        let hull = convexHull(points)
        XCTAssertEqual(hull.count, 4)
        XCTAssertEqual(outlineOverlap(hull, ring(10, 10, 110, 70)), 1, accuracy: 1e-9)
        XCTAssertEqual(convexHull([Vec2(0, 0), Vec2(1, 1)]).count, 2, "two points are their own hull")
    }

    /// A hull with many corners along a side that swells a little: the four corners left are the sheet's.
    func testFourCornersOfAHullWithASwollenSide() throws {
        var points = ring(0, 0, 200, 100)
        for k in 1..<10 { points.append(Vec2(Double(k) * 20, -3 * sin(Double.pi * Double(k) / 10))) }
        let four = try XCTUnwrap(fourCorners(of: convexHull(points)))
        XCTAssertEqual(four.count, 4)
        XCTAssertGreaterThan(outlineOverlap(four, ring(0, 0, 200, 100)), 0.999)
        XCTAssertNil(fourCorners(of: [Vec2(0, 0), Vec2(1, 0), Vec2(0, 1)]), "three corners are no page")
    }

    /// Random sheets with one or two sides that bow inside the line between their corners
    /// (a curled end, a crumpled side): the pool holds, from the paper-region proposer, the
    /// four corners joined, which no four lines along the sides give. The same again on a second run.
    func testASheetWithBowedSidesGetsItsFourCorners() throws {
        var rng = SeededRNG(seed: 77)
        for trial in 0..<10 {
            let x0 = 50 + Int(rng.uniform() * 30), y0 = 50 + Int(rng.uniform() * 30)
            let x1 = x0 + 220 + Int(rng.uniform() * 60), y1 = y0 + 170 + Int(rng.uniform() * 50)
            let bowRight = 8 + rng.uniform() * 8, bowBottom = trial % 2 == 0 ? 6 + rng.uniform() * 6 : 0
            let inside: (Int, Int) -> Bool = { x, y in
                guard x >= x0, y >= y0, x <= x1, y <= y1 else { return false }
                let v = Double(y - y0) / Double(y1 - y0), u = Double(x - x0) / Double(x1 - x0)
                return Double(x) <= Double(x1) - bowRight * sin(Double.pi * v) && Double(y) <= Double(y1) - bowBottom * sin(Double.pi * u)
            }
            let paper = self.paper, table = self.table
            let rect = painted(seed: UInt64(100 + trial)) { x, y in inside(x, y) ? paper : table }
            let found = searchForOutline(rect: rect, heights: nil, options: PageEdgeOptions(), wantDebug: false)
            let corners = ring(Double(x0), Double(y0), Double(x1), Double(y1))
            let regions = found.pool.candidates.filter { $0.proposer == OutlinePool.paperRegionProposer }
            let best = regions.map { outlineOverlap($0.ring, corners) }.max() ?? 0
            XCTAssertGreaterThanOrEqual(best, 0.95, "trial \(trial): the paper's four corners are in the pool")
            let again = searchForOutline(rect: rect, heights: nil, options: PageEdgeOptions(), wantDebug: false)
            XCTAssertEqual(again.pool.candidates.map { $0.corners }, found.pool.candidates.map { $0.corners }, "trial \(trial)")
        }
    }

    /// A frame drawn on a table of the frame's own inside colour: the paper about any outline
    /// is most of the picture, and that is the table, not a sheet. No region is proposed.
    func testNoRegionWhereTheTableIsThePapersColour() throws {
        let paper = self.paper
        let rect = painted(seed: 9) { x, y in
            let onFrame = (x == 80 || x == 320) && (80...260).contains(y) || (y == 80 || y == 260) && (80...320).contains(x)
            return onFrame ? (40, 40, 40) : paper
        }
        let found = searchForOutline(rect: rect, heights: nil, options: PageEdgeOptions(), wantDebug: false)
        let scene = try XCTUnwrap(found.scene)
        let grid = try XCTUnwrap(scene.regions)
        let frame = ring(80, 80, 320, 260)
        XCTAssertNil(grid.paperHull(about: frame, paper: try XCTUnwrap(scene.paper(of: frame))))
        XCTAssertTrue(found.pool.candidates.allSatisfy { $0.proposer != OutlinePool.paperRegionProposer })
    }

    /// A sheet that is the paper about an outline lying inside it: the hull is the whole sheet's.
    func testTheRegionGrowsFromAnOutlineInsideTheSheet() throws {
        let paper = self.paper, table = self.table
        let rect = painted(seed: 12) { x, y in (60...330).contains(x) && (50...280).contains(y) ? paper : table }
        let found = searchForOutline(rect: rect, heights: nil, options: PageEdgeOptions(), wantDebug: false)
        let scene = try XCTUnwrap(found.scene)
        let grid = try XCTUnwrap(scene.regions)
        let part = ring(100, 90, 250, 200)
        // The one reading of the outline's paper: the judge measures the outline against the same colour.
        let read = try XCTUnwrap(scene.paper(of: part))
        XCTAssertEqual(Double(PaperModel.light(read)), scene.evidence(ring: part).paperLight, accuracy: 1e-6)
        let hull = try XCTUnwrap(grid.paperHull(about: part, paper: read))
        let four = try XCTUnwrap(fourCorners(of: hull))
        XCTAssertGreaterThanOrEqual(outlineOverlap(four, ring(60, 50, 330, 280)), 0.95)
    }

    /// The paper-region proposer makes its outlines from the pool's own: it is no witness
    /// for the others, and its own witnesses are those of the proposer it was made from.
    func testThePaperRegionIsNoWitness() throws {
        let paper = self.paper, table = self.table
        let rect = painted(seed: 15) { x, y in (60...330).contains(x) && (50...280).contains(y) ? paper : table }
        let scene = try XCTUnwrap(searchForOutline(rect: rect, heights: nil, options: PageEdgeOptions(), wantDebug: false).scene)
        let a = ring(60, 50, 330, 280), b = ring(60, 50, 300, 280), c = ring(60, 50, 330, 250)
        var pool = OutlinePool()
        pool.pixelsPerMM = 1
        pool.candidates.append(OutlineCandidate(proposer: OutlinePool.edgeProposer, ring: a, evidence: scene.evidence(ring: a)))
        pool.candidates.append(OutlineCandidate(proposer: "first-search", ring: c, evidence: scene.evidence(ring: c)))
        var region = OutlineCandidate(proposer: OutlinePool.paperRegionProposer, ring: b, evidence: scene.evidence(ring: b))
        region.madeFrom = OutlinePool.edgeProposer
        pool.candidates.append(region)
        pool.judge()
        XCTAssertEqual(pool.candidates[0].evidence.agreement.count, 1, "the region is no witness for the outline it was made from")
        XCTAssertEqual(pool.candidates[0].evidence.agreement[0], outlineOverlap(a, c), accuracy: 1e-9)
        XCTAssertEqual(pool.candidates[1].evidence.agreement.count, 1, "nor for any other")
        XCTAssertEqual(pool.candidates[1].evidence.agreement[0], outlineOverlap(c, a), accuracy: 1e-9)
        XCTAssertEqual(pool.candidates[2].evidence.agreement.count, 1, "the outline it was made from is no witness for it")
        XCTAssertEqual(pool.candidates[2].evidence.agreement[0], outlineOverlap(b, c), accuracy: 1e-9)
    }
}
