import Foundation
import XCTest
@testable import FlattenKit

/// The outline by one score (OutlineJudge.swift): every candidate from every proposer is
/// measured with the same evidence and given one number, and the margin of the outline
/// chosen over the best different candidate is written to the summary. Properties, over a
/// random family of sheets, not cases: none of this knows a kind of document.
final class OutlineJudgeTests: XCTestCase {
    /// A sheet on a table at one pixel a millimetre: `inside(x, y)` says where the sheet
    /// is, `ink(x, y)` where it is printed on.
    private func picture(w: Int = 400, h: Int = 340, paper: (Float, Float, Float) = (236, 236, 232),
                         table: (Float, Float, Float) = (120, 82, 50), seed: UInt64 = 5,
                         inside: (Int, Int) -> Bool, ink: (Int, Int) -> Bool) -> RectifiedPhoto {
        var rgb = [Float](repeating: 0, count: w * h * 3)
        var rng = SeededRNG(seed: seed)
        for y in 0..<h {
            for x in 0..<w {
                var c = table
                if inside(x, y) { c = ink(x, y) ? (25, 25, 25) : paper }
                let n = Float(rng.uniform() - 0.5) * 3
                let i = (y * w + x) * 3
                rgb[i] = c.0 + n; rgb[i + 1] = c.1 + n; rgb[i + 2] = c.2 + n
            }
        }
        return RectifiedPhoto(width: w, height: h, pixelsPerMeter: 1000, x0: -0.2, y0: -0.17,
                              origin: Vec3(0, 0, 0), ex: Vec3(1, 0, 0), ey: Vec3(0, 1, 0), normal: Vec3(0, 0, -1),
                              eye: Vec3(0, 0, -0.4), rgb: rgb, valid: [Bool](repeating: true, count: w * h))
    }
    /// Heights: the sheet a millimetre above the table.
    private func heights(inside: (Int, Int) -> Bool) -> HeightMap {
        let cell = 4, nx = 100, ny = 85
        var mean = [Float](repeating: 0, count: nx * ny)
        for j in 0..<ny {
            for i in 0..<nx where inside(i * cell + cell / 2, j * cell + cell / 2) { mean[j * nx + i] = 0.001 }
        }
        return HeightMap(cell: cell, nx: nx, ny: ny, mean: mean, smooth: mean, px: [], py: [], above: [])
    }
    private func ring(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> [Vec2] {
        [Vec2(x0, y0), Vec2(x1, y0), Vec2(x1, y1), Vec2(x0, y1)]
    }

    func testOverlapOfOutlines() {
        let a = ring(0, 0, 100, 100)
        XCTAssertEqual(outlineOverlap(a, a), 1, accuracy: 1e-9)
        XCTAssertEqual(outlineOverlap(a, a.reversed()), 1, accuracy: 1e-9, "the winding does not matter")
        XCTAssertEqual(outlineOverlap(a, ring(200, 0, 300, 100)), 0, accuracy: 1e-9)
        // Half of each is shared: 5000 shared of 15000 covered.
        XCTAssertEqual(outlineOverlap(a, ring(50, 0, 150, 100)), 1.0 / 3, accuracy: 1e-9)
        // One inside the other: the share of the larger that the smaller fills.
        XCTAssertEqual(outlineOverlap(a, ring(25, 25, 75, 75)), 0.25, accuracy: 1e-9)
    }

    /// A plain sheet on a table: the search's pool holds its candidates, the judge's best
    /// is the sheet, it is the outline the rules chose, and it is well ahead.
    func testTheJudgeAndTheRulesAgreeOnAPlainSheet() throws {
        let inside = { (x: Int, y: Int) in x >= 60 && x < 340 && y >= 60 && y < 276 }
        let rect = picture(inside: inside, ink: { x, y in y >= 90 && y < 240 && x >= 90 && x < 310 && y % 12 < 2 })
        let s = findPageOutline(rect: rect, heights: heights(inside: inside), options: PageEdgeOptions(), wantDebug: false)
        let whole = ring(60, 60, 340, 276)
        let page = try XCTUnwrap(s.page, "no outline: \(s.log)")
        XCTAssertGreaterThan(outlineOverlap(page.cornersPixel, whole), 0.95)
        XCTAssertFalse(s.pool.candidates.isEmpty)
        let chosen = try XCTUnwrap(s.pool.chosen)
        XCTAssertTrue(s.pool.accepted)
        XCTAssertEqual(chosen.ring.map { $0.x }, page.cornersPixel.map { $0.x }, "the choice in the pool is the outline given")
        let best = s.pool.candidates[try XCTUnwrap(s.pool.best)]
        XCTAssertGreaterThan(outlineOverlap(best.ring, whole), 0.9, "the judge's best is not the sheet")
        let other = s.pool.candidates[try XCTUnwrap(s.pool.bestOther)]
        XCTAssertLessThan(outlineOverlap(other.ring, page.cornersPixel), OutlinePool.sameOutlineOverlap)
        let margin = try XCTUnwrap(s.pool.margin)
        XCTAssertEqual(margin, chosen.score - other.score, accuracy: 1e-12)
        XCTAssertGreaterThan(margin, 0.1, "a plain sheet on a plain table should be well ahead of any other outline")
        // The same search again gives the same numbers.
        let again = findPageOutline(rect: rect, heights: heights(inside: inside), options: PageEdgeOptions(), wantDebug: false)
        XCTAssertEqual(again.pool.margin, s.pool.margin)
        XCTAssertEqual(again.pool.candidates.map { $0.score }, s.pool.candidates.map { $0.score })
    }

    /// Random sheets (size, place, paper and table colours), each with a rule printed right
    /// across it. The whole sheet must score above the sheet cut short at the rule (a side
    /// that is a strong, straight edge, with more paper beyond it), and above the sheet
    /// with a side moved out onto the table. The score is asked directly, of outlines no
    /// proposer made: it must hold for a candidate from anywhere.
    func testTheWholeSheetOutscoresACutAndAnOvergrownOne() throws {
        var rng = SeededRNG(seed: 11)
        var cutLosses = 0, grownLosses = 0, trials = 0
        for trial in 0..<24 {
            let x0 = 40 + Int(rng.uniform() * 40), y0 = 40 + Int(rng.uniform() * 30)
            let x1 = x0 + 200 + Int(rng.uniform() * 110), y1 = y0 + 150 + Int(rng.uniform() * 90)
            let light = Float(205 + rng.uniform() * 45)
            let paper: (Float, Float, Float) = (light, light, light - Float(rng.uniform() * 12))
            let dark = Float(40 + rng.uniform() * 100)
            let table: (Float, Float, Float) = (dark, dark * Float(0.6 + rng.uniform() * 0.5), dark * Float(0.4 + rng.uniform() * 0.7))
            // The rule: across the sheet from side to side, 35 % to 65 % of the way along it.
            let ruleX = x0 + Int(Double(x1 - x0) * (0.35 + 0.3 * rng.uniform()))
            let inside = { (x: Int, y: Int) in x >= x0 && x < x1 && y >= y0 && y < y1 }
            let rect = picture(paper: paper, table: table, seed: UInt64(100 + trial), inside: inside,
                               ink: { x, y in x >= ruleX && x < ruleX + 3 })
            let s = findPageOutline(rect: rect, heights: heights(inside: inside), options: PageEdgeOptions(), wantDebug: false)
            let scene = try XCTUnwrap(s.scene)
            let whole = scene.evidence(ring: ring(Double(x0), Double(y0), Double(x1), Double(y1))).score
            let cut = scene.evidence(ring: ring(Double(x0), Double(y0), Double(ruleX) + 1.5, Double(y1))).score
            let grown = scene.evidence(ring: ring(Double(x0), Double(y0), Double(x1) + 30, Double(y1))).score
            trials += 1
            if cut >= whole { cutLosses += 1 }
            if grown >= whole { grownLosses += 1 }
        }
        XCTAssertEqual(cutLosses, 0, "of \(trials) sheets: cut short at a printed rule scored as high as the whole sheet")
        XCTAssertEqual(grownLosses, 0, "of \(trials) sheets: a side out on the table scored as high as the whole sheet")
    }

    /// The table's colour is not evidence of where the sheet is: on a darker or a lighter
    /// table (still unlike the paper), the true outline's score moves little.
    func testTheScoreDoesNotTurnOnTheTablesColour() throws {
        let inside = { (x: Int, y: Int) in x >= 70 && x < 330 && y >= 70 && y < 270 }
        var scores: [Double] = []
        for table in [(120, 82, 50), (40, 40, 44), (70, 110, 150), (150, 60, 60)] as [(Float, Float, Float)] {
            let rect = picture(table: table, inside: inside, ink: { _, _ in false })
            let s = findPageOutline(rect: rect, heights: heights(inside: inside), options: PageEdgeOptions(), wantDebug: false)
            scores.append(try XCTUnwrap(s.scene).evidence(ring: ring(70, 70, 330, 270)).score)
        }
        XCTAssertLessThan(scores.max()! - scores.min()!, 0.05, "scores \(scores)")
    }

    /// The score and the margin reach `flatten.json`, and a summary written before they
    /// existed still decodes.
    func testScoreAndMarginReachTheSummary() throws {
        var cfg = SyntheticConfig()
        cfg.sheet = .letter(foldAnglesDeg: [20])
        cfg.scene = .desk()
        cfg.tiltDeg = 20; cfg.distance = 0.42; cfg.seed = 8
        cfg.frameCount = 6; cfg.noiseSigma = 0.003
        cfg.stillWidth = 1008; cfg.stillHeight = 756
        let cap = makeSyntheticCapture(cfg)
        var options = FlattenOptions()
        options.dpi = 100
        let maps = cap.depthMaps
        let r = try flattenCapture(manifest: cap.manifest, still: try XCTUnwrap(cap.still), stillIndex: 0,
                                   options: options, depth: { maps[$0.index] })
        let s = r.summary
        XCTAssertEqual(s.pageFound, true)
        let score = try XCTUnwrap(s.outlineScore), margin = try XCTUnwrap(s.outlineMargin)
        let pool = try XCTUnwrap(r.outlinePools.first { $0.gaveTheOutline })
        XCTAssertEqual(score, try XCTUnwrap(pool.chosen).score, accuracy: 0.0006)
        XCTAssertEqual(margin, try XCTUnwrap(pool.margin), accuracy: 0.0006)
        XCTAssertEqual(r.outlinePools.filter { $0.gaveTheOutline }.count, 1)

        let data = try JSONEncoder().encode(s)
        XCTAssertEqual(try JSONDecoder().decode(FlattenSummary.self, from: data), s)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNotNil(object.removeValue(forKey: "outlineScore"))
        XCTAssertNotNil(object.removeValue(forKey: "outlineMargin"))
        let old = try JSONDecoder().decode(FlattenSummary.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(old.outlineScore)
        XCTAssertNil(old.outlineMargin)
        XCTAssertEqual(old.pageCorners, s.pageCorners)

        // With the page search off there is no outline and nothing to score.
        options.findEdges = false
        let bare = try flattenCapture(manifest: cap.manifest, still: try XCTUnwrap(cap.still), stillIndex: 0,
                                      options: options, depth: { maps[$0.index] })
        XCTAssertNil(bare.summary.outlineScore)
        XCTAssertNil(bare.summary.outlineMargin)
        XCTAssertTrue(bare.outlinePools.isEmpty)
    }
}
