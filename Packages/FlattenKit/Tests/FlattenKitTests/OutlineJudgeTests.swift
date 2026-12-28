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

    /// The judge's say on the sides alone (OutlineSides.swift) is a part of its one score, and it is the part
    /// that tells where a side lies: over random sheets, the true outline's sides score above the same outline
    /// with one side out on the table, and above it with one side well inside the paper.
    func testTheSideTermsAreAPartOfTheScoreAndTellWhereASideLies() throws {
        var rng = SeededRNG(seed: 29)
        for trial in 0..<12 {
            let x0 = 50 + Int(rng.uniform() * 30), y0 = 50 + Int(rng.uniform() * 20)
            let x1 = x0 + 220 + Int(rng.uniform() * 80), y1 = y0 + 160 + Int(rng.uniform() * 70)
            let inside = { (x: Int, y: Int) in x >= x0 && x < x1 && y >= y0 && y < y1 }
            let rect = picture(seed: UInt64(300 + trial), inside: inside, ink: { _, _ in false })
            let s = findPageOutline(rect: rect, heights: heights(inside: inside), options: PageEdgeOptions(), wantDebug: false)
            let scene = try XCTUnwrap(s.scene)
            let whole = scene.evidence(ring: ring(Double(x0), Double(y0), Double(x1), Double(y1)))
            let named = Set(whole.terms.map { $0.name })
            XCTAssertTrue(OutlineEvidence.sideTerms.isSubset(of: named), "a side term is not a term of the score")
            let rest = whole.terms.filter { !OutlineEvidence.sideTerms.contains($0.name) }.reduce(0) { $0 + $1.value * $1.weight }
            XCTAssertEqual(whole.sideScore + rest, whole.score, accuracy: 1e-12)
            let grown = scene.evidence(ring: ring(Double(x0), Double(y0), Double(x1) + 25, Double(y1)))
            let cut = scene.evidence(ring: ring(Double(x0), Double(y0), Double(x1) - 25, Double(y1)))
            XCTAssertGreaterThan(whole.sideScore, grown.sideScore, "trial \(trial): a side out on the table")
            XCTAssertGreaterThan(whole.sideScore, cut.sideScore, "trial \(trial): a side inside the paper")
        }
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
        XCTAssertEqual(s.outlineJudgeChose, pool.judgeChose)
        XCTAssertEqual(r.outlinePools.filter { $0.gaveTheOutline }.count, 1)

        let data = try JSONEncoder().encode(s)
        XCTAssertEqual(try JSONDecoder().decode(FlattenSummary.self, from: data), s)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNotNil(object.removeValue(forKey: "outlineScore"))
        XCTAssertNotNil(object.removeValue(forKey: "outlineMargin"))
        XCTAssertNotNil(object.removeValue(forKey: "outlineJudgeChose"))
        let old = try JSONDecoder().decode(FlattenSummary.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(old.outlineScore)
        XCTAssertNil(old.outlineMargin)
        XCTAssertNil(old.outlineJudgeChose)
        XCTAssertEqual(old.pageCorners, s.pageCorners)

        // With the page search off there is no outline and nothing to score.
        options.findEdges = false
        let bare = try flattenCapture(manifest: cap.manifest, still: try XCTUnwrap(cap.still), stillIndex: 0,
                                      options: options, depth: { maps[$0.index] })
        XCTAssertNil(bare.summary.outlineScore)
        XCTAssertNil(bare.summary.outlineMargin)
        XCTAssertNil(bare.summary.outlineJudgeChose)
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

    // MARK: The side of a sheet that does not lie flat

    /// Heights by a function of the pixel, metres.
    private func heights(by height: (Int, Int) -> Double) -> HeightMap {
        let cell = 4, nx = 100, ny = 85
        var mean = [Float](repeating: 0, count: nx * ny)
        for j in 0..<ny { for i in 0..<nx { mean[j * nx + i] = Float(height(i * cell + cell / 2, j * cell + cell / 2)) } }
        return HeightMap(cell: cell, nx: nx, ny: ny, mean: mean, smooth: mean, px: [], py: [], above: [])
    }

    /// A share held between nothing and all.
    private static func clampedToUnit(_ share: Double) -> Double { max(0, min(1, share)) }

    /// Random sheets whose right side bows inside the line between its corners. Where the
    /// heights along that side are a straight line the sheet is flat and its side may not
    /// bow: the line between the corners has no edge under it. Where the heights say the
    /// sheet is lifted there, the side is the bowed path: it lies on the edge, the paper is
    /// inside it and the table beyond. The straight sides measure the same either way, no
    /// side loses by being allowed to bow, and an outline 16 mm out on the table is not
    /// carried onto the edge, because a side starts and ends at its corners.
    func testASideBowsOnlyWhereTheSheetIsNotFlat() throws {
        var rng = SeededRNG(seed: 211)
        for trial in 0..<10 {
            let x0: Int = 50 + Int(rng.uniform() * 30)
            let y0: Int = 50 + Int(rng.uniform() * 30)
            let x1: Int = x0 + 220 + Int(rng.uniform() * 60)
            let y1: Int = y0 + 180 + Int(rng.uniform() * 40)
            let bowed: Double = 8 + rng.uniform() * 4
            let left = Double(x0), top = Double(y0), right = Double(x1), bottom = Double(y1)
            let inside: (Int, Int) -> Bool = { x, y in
                guard x >= x0, y >= y0, y <= y1 else { return false }
                let down: Double = (Double(y) - top) / (bottom - top)
                let arch: Double = sin(Double.pi * down)
                let edge: Double = right - bowed * arch
                return Double(x) <= edge
            }
            let paper: (Float, Float, Float) = (236, 236, 232), table: (Float, Float, Float) = (120, 82, 50)
            let rect = painted(seed: UInt64(900 + trial)) { x, y in inside(x, y) ? paper : table }
            // The right end lifted in an arch, 16 mm at the most; or nothing lifted at all.
            let lifted = heights(by: { (x: Int, y: Int) -> Double in
                let across: Double = Self.clampedToUnit((Double(x) - (right - 60)) / 50)
                let down: Double = Self.clampedToUnit((Double(y) - top) / (bottom - top))
                let arch: Double = sin(Double.pi * down)
                return 0.016 * across * arch
            })
            let flatScene = try XCTUnwrap(findPageOutline(rect: rect, heights: heights(by: { (_: Int, _: Int) -> Double in 0 }), options: PageEdgeOptions(), wantDebug: false).scene)
            let liftedScene = try XCTUnwrap(findPageOutline(rect: rect, heights: lifted, options: PageEdgeOptions(), wantDebug: false).scene)
            let corners = ring(left, top, right, bottom)
            let flat = flatScene.evidence(ring: corners), bows = liftedScene.evidence(ring: corners)
            // Side 1 runs from (x1, y0) to (x1, y1).
            XCTAssertEqual(flat.sideBowMM, [0, 0, 0, 0], "trial \(trial): a flat sheet's sides are straight lines")
            XCTAssertLessThan(flat.edgeShare[1], 0.5, "trial \(trial): \(flat.edgeShare)")
            XCTAssertGreaterThan(bows.sideBowMM[1], bowed, "trial \(trial): \(bows.sideBowMM)")
            XCTAssertGreaterThan(bows.edgeShare[1], 0.7, "trial \(trial): \(bows.edgeShare)")
            XCTAssertGreaterThan(bows.edgeShare[1], flat.edgeShare[1] + 0.3, "trial \(trial): \(bows.edgeShare) against \(flat.edgeShare)")
            XCTAssertLessThan(bows.paperBeyond[1], 0.1, "trial \(trial): the table lies beyond the bowed side")
            XCTAssertGreaterThan(bows.rimOneColour, 0.95, "trial \(trial): the paper lies inside the bowed side")
            XCTAssertGreaterThan(bows.rimOneColour, flat.rimOneColour, "trial \(trial)")
            XCTAssertEqual(bows.edgeShare[3], flat.edgeShare[3], "trial \(trial): the side on the table is measured as before")
            for i in 0..<4 { XCTAssertGreaterThanOrEqual(bows.edgeShare[i], flat.edgeShare[i], "trial \(trial), side \(i)") }
            // The same outline with its top side 16 mm out on the table, where the heights are lifted too.
            let liftedTop = heights(by: { (x: Int, y: Int) -> Double in
                let across: Double = Self.clampedToUnit((Double(x) - left) / (right - left))
                let arch: Double = sin(Double.pi * across)
                let up: Double = Self.clampedToUnit((top + 60 - Double(y)) / 50)
                return 0.016 * arch * up
            })
            let topScene = try XCTUnwrap(findPageOutline(rect: rect, heights: liftedTop, options: PageEdgeOptions(), wantDebug: false).scene)
            let out = topScene.evidence(ring: ring(left, top - 16, right, bottom))
            let on = topScene.evidence(ring: corners)
            XCTAssertGreaterThan(out.sideBowMM[0], 16, "trial \(trial): \(out.sideBowMM)")
            XCTAssertLessThan(out.edgeShare[0], 0.8, "trial \(trial): \(out.edgeShare)")
            XCTAssertGreaterThan(on.edgeShare[0], 0.95, "trial \(trial): \(on.edgeShare)")
        }
    }

    /// A corner is held to a right angle only beyond what the bow of its two sides may turn
    /// them: on a flat sheet in full, on a lifted one less, and never by less than nothing.
    func testACornerIsHeldSquareOnlyBeyondTheBowOfItsSides() throws {
        var rng = SeededRNG(seed: 223)
        for trial in 0..<8 {
            let x0: Double = 60.0 + rng.uniform() * 20
            let y0: Double = 60.0 + rng.uniform() * 20
            let x1: Double = x0 + 230 + rng.uniform() * 40
            let y1: Double = y0 + 180 + rng.uniform() * 30
            let lean: Double = 8 + rng.uniform() * 10         // the top right corner pushed out by so many mm
            let leaning: [Vec2] = [Vec2(x0, y0), Vec2(x1 + lean, y0), Vec2(x1, y1), Vec2(x0, y1)]
            let paper: (Float, Float, Float) = (236, 236, 232), table: (Float, Float, Float) = (120, 82, 50)
            let rect = painted(seed: UInt64(950 + trial)) { x, y in
                let px = Double(x), py = Double(y)
                let onSheet: Bool = px >= x0 && px < x1 && py >= y0 && py < y1
                return onSheet ? paper : table
            }
            let flatScene = try XCTUnwrap(findPageOutline(rect: rect, heights: heights(by: { (_: Int, _: Int) -> Double in 0 }), options: PageEdgeOptions(), wantDebug: false).scene)
            let lifted = heights(by: { (x: Int, y: Int) -> Double in
                let down: Double = Self.clampedToUnit((Double(y) - y0) / (y1 - y0))
                let arch: Double = sin(Double.pi * down)
                let across: Double = Self.clampedToUnit((Double(x) - (x1 - 80)) / 50)
                return 0.012 * arch * across
            })
            let liftedScene = try XCTUnwrap(findPageOutline(rect: rect, heights: lifted, options: PageEdgeOptions(), wantDebug: false).scene)
            let flat = flatScene.evidence(ring: leaning), bows = liftedScene.evidence(ring: leaning)
            XCTAssertGreaterThan(flat.offSquareDeg, 2, "trial \(trial)")
            XCTAssertEqual(flat.offSquareBeyondBowDeg, flat.offSquareDeg, accuracy: 1e-9, "trial \(trial): a flat sheet's corners are held square in full")
            XCTAssertEqual(bows.offSquareDeg, flat.offSquareDeg, accuracy: 1e-9, "trial \(trial)")
            XCTAssertLessThan(bows.offSquareBeyondBowDeg, flat.offSquareDeg - 1, "trial \(trial): \(bows.sideBowMM)")
            XCTAssertGreaterThanOrEqual(bows.offSquareBeyondBowDeg, 0, "trial \(trial)")
        }
    }

    // MARK: A side the photo does not show

    /// Random sheets whose left side lies on the rim of the photo or up to 5 mm off it. No edge is seen there, and the photo
    /// has nothing to say against one: the sheet is supported as well as its other sides are, and outscores the same sheet cut
    /// short at a rule printed across it. The same sheet with a side out on the table has no edge there in full view, and that
    /// counts against it.
    func testASideOffThePhotoIsNoWordAgainstTheOutline() throws {
        var rng = SeededRNG(seed: 191)
        for trial in 0..<10 {
            let x0 = Int(rng.uniform() * 6) - 5                      // its left edge is not in the photo
            let x1 = 270 + Int(rng.uniform() * 80), y0 = 50 + Int(rng.uniform() * 30), y1 = y0 + 190 + Int(rng.uniform() * 40)
            let ruleX = 90 + Int(rng.uniform() * 40)
            let inside = { (x: Int, y: Int) in x >= x0 && x < x1 && y >= y0 && y < y1 }
            let rect = picture(seed: UInt64(1900 + trial), inside: inside, ink: { x, _ in x >= ruleX && x < ruleX + 3 })
            let scene = try XCTUnwrap(findPageOutline(rect: rect, heights: heights(inside: inside), options: PageEdgeOptions(), wantDebug: false).scene)
            let whole = scene.evidence(ring: ring(Double(max(x0, 1)), Double(y0), Double(x1), Double(y1)))
            let cut = scene.evidence(ring: ring(Double(ruleX) + 1.5, Double(y0), Double(x1), Double(y1)))
            let grown = scene.evidence(ring: ring(Double(max(x0, 1)), Double(y0), Double(x1) + 25, Double(y1)))
            XCTAssertLessThan(whole.edgeShare[3], 0.5, "trial \(trial): \(whole.edgeShare)")
            XCTAssertGreaterThan(whole.sideUnseen[3], 0.5, "trial \(trial): \(whole.sideUnseen)")
            for i in 0..<3 { XCTAssertEqual(whole.sideUnseen[i], 0, "trial \(trial), side \(i): in full view") }
            XCTAssertGreaterThan(term("meanSideSupport", of: whole), 0.9, "trial \(trial)")
            XCTAssertGreaterThan(term("worstSideSupport", of: whole), 0.9, "trial \(trial)")
            XCTAssertGreaterThan(whole.score, cut.score, "trial \(trial): cut short at the rule")
            // Asked whether a side is to be moved there, the photo has nothing to say for it: it is no edge.
            var strict = whole
            strict.sideUnseen = [0, 0, 0, 0]
            XCTAssertEqual(whole.sideScore, strict.sideScore, "trial \(trial)")
            XCTAssertLessThan(whole.sideScore, whole.terms.reduce(0) { OutlineEvidence.sideTerms.contains($1.name) ? $0 + $1.value * $1.weight : $0 } - 0.1, "trial \(trial)")
            XCTAssertEqual(grown.sideUnseen[1], 0, "trial \(trial): the table is in view")
            XCTAssertLessThan(term("worstSideSupport", of: grown), 0.3, "trial \(trial)")
            XCTAssertGreaterThan(whole.score, grown.score, "trial \(trial)")
        }
    }

    // MARK: The gutter of a spread

    /// The value of one term of an outline's score.
    private func term(_ name: String, of e: OutlineEvidence) -> Double {
        e.terms.first { $0.name == name }?.value ?? .nan
    }

    /// Random spreads: two pages of one paper, one in a lower light, their two stacks at
    /// different heights, meeting in a gutter near the middle; the gutter runs down the
    /// picture or across it. The steps along the gutter are seen, are measured as the
    /// gutter's, and do not count against the spread, which then outscores either page by
    /// itself. The same steps count in full against an outline that takes in one page and
    /// a strip of the other: there the step is not near the middle, and is no gutter (the
    /// band across the other way holds no more of it than the strips beside that band do).
    func testTheGutterOfASpreadIsNoStepInside() throws {
        var rng = SeededRNG(seed: 417)
        for trial in 0..<10 {
            let turned: Bool = trial % 2 == 1                       // the gutter runs across the picture
            let pageAcross: Int = (turned ? 115 : 150) + Int(rng.uniform() * 20)
            let pageAlong: Int = (turned ? 230 : 190) + Int(rng.uniform() * 40)
            let a0: Int = 30 + Int(rng.uniform() * 15)              // where the spread starts, across the gutter
            let b0: Int = 40 + Int(rng.uniform() * 20)              // and along it
            let a1: Int = a0 + 2 * pageAcross, b1: Int = b0 + pageAlong
            let gutter: Int = a0 + pageAcross + Int((rng.uniform() - 0.5) * 16)
            let firstHigh: Double = 0.012 + rng.uniform() * 0.012
            let secondHigh: Double = 0.009 + rng.uniform() * 0.006
            let light: Float = Float(225 + rng.uniform() * 25)
            let paper: (Float, Float, Float) = (light, light, light - 6)
            let shaded: (Float, Float, Float) = (light * 0.75, light * 0.75, light * 0.75 - 5)
            let table: (Float, Float, Float) = (110, 75, 45)
            // A point of the picture as (across the gutter, along it).
            let place: (Int, Int) -> (Int, Int) = { x, y in turned ? (y, x) : (x, y) }
            let inside: (Int, Int) -> Bool = { x, y in
                let p = place(x, y)
                return p.0 >= a0 && p.0 < a1 && p.1 >= b0 && p.1 < b1
            }
            let rect = painted(seed: UInt64(1200 + trial)) { x, y in
                guard inside(x, y) else { return table }
                return place(x, y).0 < gutter ? shaded : paper
            }
            let spreadHeights = heights(by: { (x: Int, y: Int) -> Double in
                guard inside(x, y) else { return 0 }
                let fromGutter: Int = place(x, y).0 - gutter
                if abs(fromGutter) < 3 { return 0.001 }             // the bottom of the valley
                return fromGutter < 0 ? firstHigh : secondHigh
            })
            let sc = try XCTUnwrap(findPageOutline(rect: rect, heights: spreadHeights, options: PageEdgeOptions(), wantDebug: false).scene)
            func outline(_ fromA: Int, _ toA: Int) -> [Vec2] {
                turned ? ring(Double(b0), Double(fromA), Double(b1), Double(toA)) : ring(Double(fromA), Double(b0), Double(toA), Double(b1))
            }
            let spread = sc.evidence(ring: outline(a0, a1))
            let firstPage = sc.evidence(ring: outline(a0, gutter)), secondPage = sc.evidence(ring: outline(gutter, a1))
            let pageAndAStrip = sc.evidence(ring: outline(gutter - 35, a1))
            XCTAssertGreaterThan(spread.stepsInside, 0.1, "trial \(trial): the gutter is seen as steps")
            XCTAssertLessThan(spread.stepsInside - spread.stepsAtAGutter, 0.01, "trial \(trial): \(spread.stepsInside) \(spread.stepsAtAGutter)")
            XCTAssertLessThan(term("stepsInside", of: spread), 0.1, "trial \(trial)")
            XCTAssertGreaterThan(spread.score, firstPage.score, "trial \(trial): the spread against its first page")
            XCTAssertGreaterThan(spread.score, secondPage.score, "trial \(trial): the spread against its second page")
            XCTAssertLessThan(pageAndAStrip.stepsAtAGutter, 0.1 * pageAndAStrip.stepsInside, "trial \(trial): a step near one side is no gutter")
            XCTAssertGreaterThan(term("stepsInside", of: pageAndAStrip), 0.9, "trial \(trial): \(pageAndAStrip.stepsInside)")
        }
    }

    /// An open book as heights, metres: two stacks of pages, each arching down into the gutter at
    /// `gutter` across over some `rise` mm; `along` is the range the book covers along the gutter.
    private func bookHeights(turned: Bool, across: Range<Int>, along: Range<Int>, gutter: Int,
                             stacks: (Double, Double), bottom: Double, rise: Double = 12) -> HeightMap {
        heights(by: { (x: Int, y: Int) -> Double in
            let a: Int = turned ? y : x, b: Int = turned ? x : y
            guard across.contains(a), along.contains(b) else { return 0 }
            let fromGutter: Double = Double(a - gutter)
            let stack: Double = fromGutter < 0 ? stacks.0 : stacks.1
            let up: Double = 1 - exp(-abs(fromGutter) / rise)
            return bottom + (stack - bottom) * up
        })
    }

    /// Random open books, the gutter down the picture or across it: the pages arch down into the
    /// gutter with no step from one cell of the heights to the next, the two stacks at different
    /// heights. The gutter is seen as a valley along the middle of the spread, which is then a
    /// spread; neither page by itself is one, nor the book with as much table again beside it
    /// (the valley is then not near the middle), nor the same outline on a flat sheet, on a sheet
    /// that slopes, or on a sheet lying half on a pad (a step with no far side is no valley).
    func testAGutterIsAValleyAlongTheMiddleOfASpread() throws {
        var rng = SeededRNG(seed: 631)
        var booksAlike = 0
        defer { XCTAssertGreaterThanOrEqual(booksAlike, 3, "books whose two sides stand alike, for the side at a gutter") }
        for trial in 0..<10 {
            let turned: Bool = trial % 2 == 1
            let pageAcross: Int = (turned ? 110 : 140) + Int(rng.uniform() * 20)
            let pageAlong: Int = (turned ? 230 : 190) + Int(rng.uniform() * 40)
            let a0: Int = 30 + Int(rng.uniform() * 15), b0: Int = 40 + Int(rng.uniform() * 20)
            let a1: Int = a0 + 2 * pageAcross, b1: Int = b0 + pageAlong
            let gutter: Int = a0 + pageAcross + Int((rng.uniform() - 0.5) * 16)
            let bottom: Double = 0.002 + rng.uniform() * 0.006
            let stacks: (Double, Double) = (bottom + 0.008 + rng.uniform() * 0.010, bottom + 0.008 + rng.uniform() * 0.010)
            let paper: (Float, Float, Float) = (236, 236, 230), table: (Float, Float, Float) = (110, 75, 45)
            let inside: (Int, Int) -> Bool = { x, y in
                let a: Int = turned ? y : x, b: Int = turned ? x : y
                return a >= a0 && a < a1 && b >= b0 && b < b1
            }
            let rect = painted(seed: UInt64(1500 + trial)) { x, y in inside(x, y) ? paper : table }
            func outline(_ fromA: Int, _ toA: Int) -> [Vec2] {
                turned ? ring(Double(b0), Double(fromA), Double(b1), Double(toA)) : ring(Double(fromA), Double(b0), Double(toA), Double(b1))
            }
            func measured(_ hm: HeightMap, _ ring: [Vec2]) throws -> OutlineEvidence {
                try XCTUnwrap(findPageOutline(rect: rect, heights: hm, options: PageEdgeOptions(), wantDebug: false).scene).evidence(ring: ring)
            }
            let book = bookHeights(turned: turned, across: a0..<a1, along: b0..<b1, gutter: gutter, stacks: stacks, bottom: bottom)
            let spread = try measured(book, outline(a0, a1))
            XCTAssertGreaterThan(spread.gutterValley, 0.9, "trial \(trial): the gutter is a valley")
            XCTAssertTrue(spread.isASpread, "trial \(trial)")
            XCTAssertLessThan(spread.stepsInside, 0.02, "trial \(trial): no step from cell to cell in this gutter")
            for page in [outline(a0, gutter), outline(gutter, a1)] {
                let alone = try measured(book, page)
                XCTAssertLessThan(alone.gutterValley, 0.2, "trial \(trial): a page has no gutter along its middle")
                XCTAssertFalse(alone.isASpread, "trial \(trial)")
            }
            // A side at a gutter: the spread has none (the surface only falls away beyond a fore-edge);
            // each page alone has one, the side it shares with the other page, and the judge counts it against the page.
            XCTAssertLessThan(spread.sideAtAGutter.max() ?? 1, 0.1, "trial \(trial): no side of the spread is a gutter")
            XCTAssertEqual(spread.terms.first { $0.name == "endsAtAGutter" }?.value ?? 1, spread.sideAtAGutter.max() ?? 0, accuracy: 1e-12)
            // The two pages must stand alike above the gutter (the lower half as high as the other, or more):
            // a book open near one cover, one side a few sheets thick, is not told from a thick book's
            // fore-edge by this measure, and is left alone.
            let rises: (Double, Double) = (stacks.0 - bottom, stacks.1 - bottom)
            let alike: Double = min(rises.0, rises.1) / max(rises.0, rises.1)
            if alike >= 0.75 { booksAlike += 1 }
            for page in [outline(a0, gutter), outline(gutter, a1)] {
                let alone = try measured(book, page)
                // (The measure sets the two rises against the valley's bottom as the heights give it, a little
                // above the true one, so stacks between 0.4 and 0.75 alike may read either way.)
                if alike >= 0.75 {
                    XCTAssertGreaterThan(alone.sideAtAGutter.max() ?? 0, 0.9, "trial \(trial): one side of a page alone is the gutter")
                    XCTAssertEqual(alone.sideAtAGutter.filter { $0 > 0.5 }.count, 1, "trial \(trial): one side, not more: \(alone.sideAtAGutter)")
                    let term = try XCTUnwrap(alone.terms.first { $0.name == "endsAtAGutter" })
                    XCTAssertLessThan(term.value * term.weight, -0.1, "trial \(trial): it counts against the page")
                } else if alike < 0.4 {
                    XCTAssertLessThan(alone.sideAtAGutter.max() ?? 1, 0.1, "trial \(trial): the two sides stand too unlike")
                }
            }
            // Beyond a page alone lies as much page again; beyond the spread, and beyond half a flat sheet, no page at a gutter.
            func beyond(_ hm: HeightMap, _ ring: [Vec2]) throws -> Double {
                try XCTUnwrap(findPageOutline(rect: rect, heights: hm, options: PageEdgeOptions(), wantDebug: false).scene).pageBeyondASide(ring: ring)
            }
            if alike >= 0.75 {
                for page in [outline(a0, gutter), outline(gutter, a1)] {
                    XCTAssertGreaterThan(try beyond(book, page), 0.8, "trial \(trial): the other page lies beyond the gutter")
                }
            }
            // A book that lies flat shows no valley: the paper's own colour goes on beyond the side.
            let level = heights(by: { (x: Int, y: Int) -> Double in inside(x, y) ? 0.001 : 0 })
            XCTAssertGreaterThan(try beyond(level, outline(a0, gutter)), 0.8, "trial \(trial): the other page of a flat book")
            XCTAssertLessThan(try beyond(level, outline(a0, a1)), 0.05, "trial \(trial): the table lies beyond a flat sheet")
            XCTAssertLessThan(try beyond(book, outline(a0, a1)), 0.05, "trial \(trial): the table lies beyond the spread")
            // A thick book's fore-edge with a dip at its foot (as the depth reads a tall step): the page stands
            // high on one side, the table a few mm above the dip on the other. No gutter.
            let block = heights(by: { (x: Int, y: Int) -> Double in
                let a: Int = turned ? y : x
                guard inside(x, y) else { return 0.004 }
                if a >= a1 - 6 { return 0 }
                return 0.024
            })
            XCTAssertLessThan(try measured(block, outline(a0, a1 - 3)).sideAtAGutter.max() ?? 1, 0.1, "trial \(trial): a fore-edge")
            // The book and as much table again beyond its second page: the valley is a quarter of the way across.
            let withTable = try measured(book, outline(a0, a1 + (a1 - a0)))
            XCTAssertFalse(withTable.isASpread, "trial \(trial): \(withTable.gutterValley)")
            // The same outline where there is no book.
            let flat = heights(by: { (x: Int, y: Int) -> Double in inside(x, y) ? 0.001 : 0 })
            XCTAssertEqual(try measured(flat, outline(a0, a1)).gutterValley, 0, "trial \(trial): a flat sheet")
            // A flat sheet cut at the same place has no gutter there, and the end of a sheet on a pad is a step, not a valley.
            XCTAssertEqual(try measured(flat, outline(a0, gutter)).sideAtAGutter.max(), 0, "trial \(trial): half a flat sheet")
            let sloping = heights(by: { (x: Int, y: Int) -> Double in
                guard inside(x, y) else { return 0 }
                return 0.0002 * Double((turned ? y : x) - a0)
            })
            XCTAssertEqual(try measured(sloping, outline(a0, a1)).gutterValley, 0, "trial \(trial): a sheet that slopes")
            let onAPad = heights(by: { (x: Int, y: Int) -> Double in
                guard inside(x, y) else { return 0 }
                return (turned ? y : x) < gutter ? 0.001 : stacks.1
            })
            XCTAssertLessThan(try measured(onAPad, outline(a0, a1)).gutterValley, 0.2, "trial \(trial): a step, not a valley")
            XCTAssertLessThan(try measured(onAPad, outline(gutter, a1)).sideAtAGutter.max() ?? 1, 0.2, "trial \(trial): the pad's end is a step")
        }
    }

    /// Random thick books, tight and loose in the binding. The judge's first outline is the spread
    /// and is a spread, so it is the judge's to choose: had the rules taken one page, or nothing,
    /// it is taken in their outline's place (`spreadToTake`), and where they took the spread
    /// theirs stands. (The rules find these made-up books; the scans on which they take one page
    /// or none are in STAGES.md.) Where the judge chose, its lead is the margin and gives the
    /// confidence. With the switch `judge-spread` off the search gives what the rules chose. A
    /// flat sheet is no spread, and the switch moves nothing there.
    func testASpreadIsTheJudgesToChoose() throws {
        var rng = SeededRNG(seed: 733)
        for trial in 0..<8 {
            let turned: Bool = trial % 2 == 1
            let pageAcross: Int = (turned ? 115 : 145) + Int(rng.uniform() * 15)
            let pageAlong: Int = (turned ? 230 : 200) + Int(rng.uniform() * 30)
            let a0: Int = 35 + Int(rng.uniform() * 10), b0: Int = 45 + Int(rng.uniform() * 15)
            let a1: Int = a0 + 2 * pageAcross, b1: Int = b0 + pageAlong
            let gutter: Int = a0 + pageAcross + Int((rng.uniform() - 0.5) * 10)
            let stacks: (Double, Double) = (0.030 + rng.uniform() * 0.010, 0.026 + rng.uniform() * 0.010)
            // A tight binding comes up out of its gutter in a few mm, a loose one over more.
            let rise: Double = [1.5, 1.5, 3, 3, 6, 6, 12, 12][trial]
            let light: Float = Float(228 + rng.uniform() * 20)
            let paper: (Float, Float, Float) = (light, light, light - 6)
            let shaded: (Float, Float, Float) = (light * 0.8, light * 0.8, light * 0.8 - 5)
            let table: (Float, Float, Float) = (110, 75, 45)
            let inside: (Int, Int) -> Bool = { x, y in
                let a: Int = turned ? y : x, b: Int = turned ? x : y
                return a >= a0 && a < a1 && b >= b0 && b < b1
            }
            // The gutter is a dark line; the first page lies in a lower light.
            let rect = painted(seed: UInt64(1700 + trial)) { x, y in
                guard inside(x, y) else { return table }
                let a: Int = turned ? y : x
                if abs(a - gutter) < 2 { return (60, 58, 55) }
                return a < gutter ? shaded : paper
            }
            let book = bookHeights(turned: turned, across: a0..<a1, along: b0..<b1, gutter: gutter, stacks: stacks, bottom: 0.004, rise: rise)
            let whole: [Vec2] = turned ? ring(Double(b0), Double(a0), Double(b1), Double(a1)) : ring(Double(a0), Double(b0), Double(a1), Double(b1))
            var rulesOnly = PageEdgeOptions()
            rulesOnly.without = ["judge-spread"]
            let byRules = findPageOutline(rect: rect, heights: book, options: rulesOnly, wantDebug: false)
            let s = findPageOutline(rect: rect, heights: book, options: PageEdgeOptions(), wantDebug: false)
            XCTAssertFalse(byRules.pool.judgeChose, "trial \(trial)")
            let page = try XCTUnwrap(s.page, "trial \(trial): no outline: \(s.log)")
            XCTAssertGreaterThan(outlineOverlap(page.cornersPixel, whole), 0.93, "trial \(trial): \(s.log)")
            // The judge's first outline is the spread and is a spread, whoever chose.
            let first = try XCTUnwrap(byRules.pool.best, "trial \(trial)")
            let firstRing: [Vec2] = byRules.pool.candidates[first].ring
            XCTAssertTrue(byRules.pool.candidates[first].evidence.isASpread, "trial \(trial)")
            XCTAssertGreaterThan(outlineOverlap(firstRing, whole), 0.93, "trial \(trial)")
            // Had the rules taken one page, or nothing, the spread is taken in its place; not where they took the spread.
            let onePage: [Vec2] = turned ? ring(Double(b0), Double(a0), Double(b1), Double(gutter)) : ring(Double(a0), Double(b0), Double(gutter), Double(b1))
            XCTAssertEqual(byRules.pool.spreadToTake(inPlaceOf: onePage), first, "trial \(trial)")
            XCTAssertEqual(byRules.pool.spreadToTake(inPlaceOf: nil), first, "trial \(trial)")
            XCTAssertNil(byRules.pool.spreadToTake(inPlaceOf: whole), "trial \(trial)")
            let rulesOverlap: Double = byRules.page.map { outlineOverlap($0.cornersPixel, firstRing) } ?? 0
            if rulesOverlap < OutlinePool.sameOutlineOverlap {
                XCTAssertTrue(s.pool.judgeChose, "trial \(trial)")
                let chosen = try XCTUnwrap(s.pool.chosen)
                XCTAssertEqual(chosen.ring.map { $0.x }, page.cornersPixel.map { $0.x }, "trial \(trial): the choice in the pool is the outline given")
                let margin = try XCTUnwrap(s.pool.margin)
                XCTAssertGreaterThanOrEqual(margin, 0, "trial \(trial): the judge's first is behind no other outline")
                let least = PageEdgeLimits.minConfidence
                XCTAssertEqual(page.confidence, OutlinePool.confidence(margin: margin, least: least), accuracy: 0.006, "trial \(trial)")
            } else {
                XCTAssertFalse(s.pool.judgeChose, "trial \(trial)")
                XCTAssertEqual(page.cornersPixel.map { $0.x }, byRules.page?.cornersPixel.map { $0.x }, "trial \(trial): the rules' outline stands where it is the judge's")
            }
        }

        // The confidence of a choice of the judge's: the least a search accepts with no lead, full from `sureMargin` on.
        XCTAssertEqual(OutlinePool.confidence(margin: 0, least: 0.5), 0.5)
        XCTAssertEqual(OutlinePool.confidence(margin: nil, least: 0.5), 0.5)
        XCTAssertEqual(OutlinePool.confidence(margin: OutlinePool.sureMargin, least: 0.5), 1)
        XCTAssertEqual(OutlinePool.confidence(margin: 1, least: 0.5), 1)
        XCTAssertEqual(OutlinePool.confidence(margin: OutlinePool.sureMargin / 2, least: 0.5), 0.75, accuracy: 1e-12)

        // A flat sheet is no spread: the switch moves nothing.
        let sheet = { (x: Int, y: Int) in x >= 60 && x < 340 && y >= 60 && y < 276 }
        let plain = picture(inside: sheet, ink: { x, y in y >= 90 && y < 240 && x >= 90 && x < 310 && y % 12 < 2 })
        var rulesOnly = PageEdgeOptions()
        rulesOnly.without = ["judge-spread"]
        let a = findPageOutline(rect: plain, heights: heights(inside: sheet), options: PageEdgeOptions(), wantDebug: false)
        let b = findPageOutline(rect: plain, heights: heights(inside: sheet), options: rulesOnly, wantDebug: false)
        XCTAssertFalse(a.pool.judgeChose)
        XCTAssertNil(a.pool.spreadToTake(inPlaceOf: nil), "a flat sheet is not the judge's to choose, whatever the rules took")
        XCTAssertEqual(a.page?.cornersPixel.map { $0.x }, b.page?.cornersPixel.map { $0.x })
        XCTAssertEqual(a.page?.confidence, b.page?.confidence)
    }

    /// A side that two outlines share is measured once and reads the same in both; an
    /// outline measured a second time reads the same as the first.
    func testASharedSideIsMeasuredTheSameInEveryOutline() throws {
        let x0 = 60, y0 = 60, x1 = 320, y1 = 270
        let inside = { (x: Int, y: Int) in x >= x0 && x < x1 && y >= y0 && y < y1 }
        let rect = painted(seed: 77) { x, y in inside(x, y) ? (236, 236, 232) : (120, 82, 50) }
        let shared = try scene(rect, inside: inside)
        let whole = ring(Double(x0), Double(y0), Double(x1), Double(y1)), cut = ring(Double(x0), Double(y0), Double(x1), Double(y1 - 50))
        // In a scene of its own each outline measures every side afresh.
        let alone = try scene(rect, inside: inside)
        let wholeAlone = alone.evidence(ring: whole)
        let cutAlone = try scene(rect, inside: inside).evidence(ring: cut)
        XCTAssertEqual(shared.evidence(ring: whole), wholeAlone)
        XCTAssertEqual(shared.evidence(ring: cut), cutAlone)             // its top side was measured with the whole sheet
        XCTAssertEqual(shared.evidence(ring: whole), wholeAlone)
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
        // The cut is on record and its warning is told; since 0.31 it does not mark the page
        // (on the dev scans the pages it marked were good by eye three times in four).
        XCTAssertEqual(s.verdict.grade, .good)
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
