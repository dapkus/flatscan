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

    // MARK: - The sheet goes on, and one paper inside (step 3 of the outline by one score)

    /// Any scene at one pixel a millimetre, painted by `colour(x, y)`, with a little noise.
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

    /// The scene a search measures with, for a painted picture.
    private func scene(_ rect: RectifiedPhoto, inside: @escaping (Int, Int) -> Bool) throws -> OutlineScene {
        try XCTUnwrap(findPageOutline(rect: rect, heights: heights(inside: inside), options: PageEdgeOptions(), wantDebug: false).scene)
    }

    /// Random sheets with a band of another colour along one end (a coloured margin, the
    /// other page of a spread in another light). The sheet less its band has a side whose
    /// two neighbours run on past it as edges; the whole sheet has none; and the sheet with
    /// a side out on the table has none either.
    func testTheSidesOfASheetRunOnPastABand() throws {
        var rng = SeededRNG(seed: 31)
        for trial in 0..<12 {
            let x0 = 40 + Int(rng.uniform() * 30), y0 = 40 + Int(rng.uniform() * 30)
            let x1 = x0 + 220 + Int(rng.uniform() * 80), y1 = y0 + 160 + Int(rng.uniform() * 80)
            let bandX = x1 - 30 - Int(rng.uniform() * 40)
            let light = Float(215 + rng.uniform() * 35)
            let paper: (Float, Float, Float) = (light, light, light - 6)
            // The band: a colour, or the same paper in a lower light.
            let band: (Float, Float, Float) = trial % 2 == 0 ? (60, 90, Float(140 + rng.uniform() * 60)) : (light * 0.7, light * 0.7, light * 0.68)
            let table: (Float, Float, Float) = (110, 75, 45)
            let inside = { (x: Int, y: Int) in x >= x0 && x < x1 && y >= y0 && y < y1 }
            let rect = painted(seed: UInt64(300 + trial)) { x, y in inside(x, y) ? (x >= bandX ? band : paper) : table }
            let sc = try scene(rect, inside: inside)
            let cut = sc.evidence(ring: ring(Double(x0), Double(y0), Double(bandX), Double(y1)))
            let whole = sc.evidence(ring: ring(Double(x0), Double(y0), Double(x1), Double(y1)))
            let grown = sc.evidence(ring: ring(Double(x0), Double(y0), Double(x1) + 30, Double(y1)))
            // Side 1 runs from (bandX, y0) to (bandX, y1): the line where the band starts.
            XCTAssertGreaterThan(cut.sidesRunOn[1], 0.8, "trial \(trial): \(cut.sidesRunOn)")
            XCTAssertLessThan(whole.sidesRunOn.max()!, 0.25, "trial \(trial): \(whole.sidesRunOn)")
            XCTAssertLessThan(grown.sidesRunOn[1], 0.25, "trial \(trial): \(grown.sidesRunOn)")
        }
    }

    /// Random sheets printed all over with lines of text. Cut short across the print, the
    /// rays out of the cut side cross paper with print on it; out of the sheet's own sides
    /// they cross the table; and out of a side in the plain margin they cross plain paper.
    func testPrintRunsOnPastACutSide() throws {
        var rng = SeededRNG(seed: 47)
        for trial in 0..<12 {
            let x0 = 40 + Int(rng.uniform() * 30), y0 = 40 + Int(rng.uniform() * 30)
            let x1 = x0 + 240 + Int(rng.uniform() * 60), y1 = y0 + 200 + Int(rng.uniform() * 60)
            let pitch = 6 + Int(rng.uniform() * 4)
            let light = Float(215 + rng.uniform() * 35)
            let inside = { (x: Int, y: Int) in x >= x0 && x < x1 && y >= y0 && y < y1 }
            // Text in a block 20 mm in from every side: rows of strokes.
            let text = { (x: Int, y: Int) in x >= x0 + 20 && x < x1 - 20 && y >= y0 + 20 && y < y1 - 20 && y % pitch < 2 && (x / 3) % 3 != 0 }
            let rect = painted(seed: UInt64(500 + trial)) { x, y in
                inside(x, y) ? (text(x, y) ? (30, 30, 34) : (light, light, light - 5)) : (120, 84, 52)
            }
            let sc = try scene(rect, inside: inside)
            let mid = Double((x0 + x1) / 2)
            let cut = sc.evidence(ring: ring(Double(x0), Double(y0), mid, Double(y1)))
            let whole = sc.evidence(ring: ring(Double(x0), Double(y0), Double(x1), Double(y1)))
            // The print stops 20 mm short of the top and bottom: most of the side has print beyond it.
            XCTAssertGreaterThan(cut.printBeyond[1], 0.6, "trial \(trial): \(cut.printBeyond)")
            XCTAssertLessThan(whole.printBeyond.max()!, 0.1, "trial \(trial): \(whole.printBeyond)")
            XCTAssertLessThan(cut.printBeyond[0], 0.1, "the top side, in the margin with the table beyond: \(cut.printBeyond)")
        }
    }

    /// One paper inside: a light note on a darker envelope on the table. The envelope's
    /// outline holds a sheet lying on it; the note's does not; and a page with a dark block
    /// of print on it holds none (the block is darker than what it lies on).
    func testOnePaperInside() throws {
        var rng = SeededRNG(seed: 59)
        for trial in 0..<8 {
            let e0 = 40 + Int(rng.uniform() * 20), e1 = 340 + Int(rng.uniform() * 20)
            let f0 = 50 + Int(rng.uniform() * 20), f1 = 280 + Int(rng.uniform() * 20)
            let n0 = 120 + Int(rng.uniform() * 30), n1 = 230 + Int(rng.uniform() * 30)
            let m0 = 110 + Int(rng.uniform() * 20), m1 = 200 + Int(rng.uniform() * 20)
            let dark = Float(130 + rng.uniform() * 40)
            let envelope: (Float, Float, Float) = (dark, dark * 0.9, dark * 0.75), note: (Float, Float, Float) = (240, 240, 236)
            let inEnvelope = { (x: Int, y: Int) in x >= e0 && x < e1 && y >= f0 && y < f1 }
            let inNote = { (x: Int, y: Int) in x >= n0 && x < n1 && y >= m0 && y < m1 }
            let rect = painted(seed: UInt64(700 + trial)) { x, y in inNote(x, y) ? note : (inEnvelope(x, y) ? envelope : (50, 45, 40)) }
            let sc = try scene(rect, inside: inEnvelope)
            var pool = OutlinePool()
            for (name, r) in [("a", ring(Double(e0), Double(f0), Double(e1), Double(f1))), ("b", ring(Double(n0), Double(m0), Double(n1), Double(m1)))] {
                pool.candidates.append(OutlineCandidate(proposer: name, ring: r, evidence: sc.evidence(ring: r)))
            }
            pool.judge(chosen: nil, ring: nil, accepted: false)
            XCTAssertGreaterThan(pool.candidates[0].evidence.holdsASheet, 0.6, "trial \(trial): the envelope")
            XCTAssertEqual(pool.candidates[1].evidence.holdsASheet, 0, "trial \(trial): the note")

            // The page with a dark block printed on it.
            let block: (Float, Float, Float) = (dark * 0.5, dark * 0.5, dark * 0.6)
            let page = painted(seed: UInt64(800 + trial)) { x, y in inNote(x, y) ? block : (inEnvelope(x, y) ? note : (50, 45, 40)) }
            let sp = try scene(page, inside: inEnvelope)
            var pagePool = OutlinePool()
            for (name, r) in [("a", ring(Double(e0), Double(f0), Double(e1), Double(f1))), ("b", ring(Double(n0), Double(m0), Double(n1), Double(m1)))] {
                pagePool.candidates.append(OutlineCandidate(proposer: name, ring: r, evidence: sp.evidence(ring: r)))
            }
            pagePool.judge(chosen: nil, ring: nil, accepted: false)
            XCTAssertEqual(pagePool.candidates[0].evidence.holdsASheet, 0, "trial \(trial): the page with a block of print")
        }
    }

    /// The mark "to check" reads the judge's margin: a margin under the limit puts the
    /// confidence under 0.7 with a cut on record; a margin at or above it, no margin, or no
    /// outline leave the confidence alone; and `without` switches the cut off.
    func testAThinMarginMarksThePageToCheck() {
        let before = [ConfidenceCut(rule: "check-rectangle", factor: 0.8, measured: [])]
        let thin = confidenceAfterTheJudge(confidence: 1.0, cuts: before, margin: thinMarginLimit - 0.01, without: [])
        XCTAssertTrue(thin.thin)
        XCTAssertLessThan(thin.confidence!, 0.7)
        XCTAssertEqual(thin.cuts?.map { $0.rule }, ["check-rectangle", "thin-margin"])
        var s = FlattenSummary(stillIndex: 0, stillFile: "a.jpg", dpi: 300, widthPixels: 10, heightPixels: 10,
                               widthMM: 1, heightMM: 1, panelCount: 1, creases: [], residualRmsMM: 0.5,
                               poseMode: .tracked, stillPoseTracked: true, framesUsed: 1, frameCount: 1,
                               timings: FlattenTimings(), warnings: [], notes: [])
        s.pageFound = true
        s.pageConfidence = thin.confidence
        XCTAssertEqual(s.verdict.grade, .check)
        for (margin, confidence) in [(thinMarginLimit, 1.0), (0.3, 1.0), (nil, 1.0)] as [(Double?, Double?)] {
            let r = confidenceAfterTheJudge(confidence: confidence, cuts: before, margin: margin, without: [])
            XCTAssertFalse(r.thin)
            XCTAssertEqual(r.confidence, confidence)
            XCTAssertEqual(r.cuts, before)
        }
        let none = confidenceAfterTheJudge(confidence: nil, cuts: nil, margin: -1, without: [])
        XCTAssertNil(none.confidence)
        XCTAssertNil(none.cuts)
        XCTAssertFalse(confidenceAfterTheJudge(confidence: 1, cuts: [], margin: -1, without: ["thin-margin"]).thin)
    }
}
