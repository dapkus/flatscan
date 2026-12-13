import Foundation
import XCTest
import FlattenKit

/// Pages that curve: a rolled sheet, curl at the ends, a book's page, and the pucker a
/// fold leaves behind. The paper bends along one direction only, so it still unrolls
/// without stretch; what must come out right is the length measured along the curve.
final class CurveTests: XCTestCase {
    private struct Score {
        var fit: FoldFitResult
        /// Largest relative error in the length of printed lines spanning the page.
        var size = 0.0
        /// Largest departure from straight of those lines, meters.
        var straightness = 0.0
        /// Worst and RMS distance of a 20 mm grid of known points from where they belong,
        /// after the best rigid fit of the flattened page onto the true one, meters.
        var gridWorst = 0.0, gridRMS = 0.0
        var seconds = 0.0
    }

    private func config(_ sheet: SheetSpec, seed: UInt64) -> SyntheticConfig {
        var cfg = smallStillConfig()
        cfg.sheet = sheet
        cfg.frameCount = 12; cfg.seed = seed      // 3 mm noise a reading, as elsewhere
        return cfg
    }

    private func score(_ cfg: SyntheticConfig, smooth: Bool = true) throws -> Score {
        var opt = AnalysisOptions()
        opt.computeCurve = false
        opt.fold.smoothProfile = smooth
        let t0 = Date()
        let run = try Run(cfg, options: opt)
        let seconds = Date().timeIntervalSince(t0)
        let fit = try XCTUnwrap(run.result.finalFit)
        let aligned = run.result.finalIsAligned
        let truth = try run.truth(fit, aligned: aligned)
        var out = Score(fit: fit)
        out.seconds = seconds
        out.size = try XCTUnwrap(truth.lengthError)
        out.straightness = try XCTUnwrap(truth.lineStraightness)

        // Known points: photo ray → fitted surface → unrolled, against the paper's own (s, t).
        let world = fit.transformed(by: run.result.pageFrame.localToWorld)
        let still = run.cap.manifest.stills[0]
        let used = try XCTUnwrap(aligned ? run.result.worldToCamera(for: still).inverseRigid : still.pose)
        let inv = try XCTUnwrap(run.cap.stillTruePose).inverseRigid
        let sheet = run.cap.sheet
        var truePts: [Vec2] = [], flatPts: [Vec2] = []
        var s = 0.015
        while s < sheet.spec.length - 0.01 {
            var t = 0.015
            while t < sheet.spec.width - 0.01 {
                let cam = inv.transformPoint(sheet.point(s: s, t: t))
                let ray = Vec3(cam.x / cam.z, cam.y / cam.z, 1)
                if let hit = world.model.intersect(rayOrigin: used.t, direction: used.r * ray) {
                    truePts.append(Vec2(s, t)); flatPts.append(Vec2(hit.s, hit.t))
                }
                t += 0.02
            }
            s += 0.02
        }
        XCTAssertGreaterThan(truePts.count, 100)
        let r = rigidResiduals(from: flatPts, to: truePts)
        out.gridWorst = r.worst; out.gridRMS = r.rms
        return out
    }

    /// Best rotation (or mirror) and shift of `a` onto `b`, no scaling; what is left over.
    private func rigidResiduals(from a: [Vec2], to b: [Vec2]) -> (worst: Double, rms: Double) {
        let n = Double(a.count)
        var ax = 0.0, ay = 0.0, bx = 0.0, by = 0.0
        for i in a.indices { ax += a[i].x; ay += a[i].y; bx += b[i].x; by += b[i].y }
        ax /= n; ay /= n; bx /= n; by /= n
        var best = (worst: Double.infinity, rms: Double.infinity)
        for mirror in [1.0, -1.0] {
            var sxx = 0.0, sxy = 0.0
            for i in a.indices {
                let px = a[i].x - ax, py = mirror * (a[i].y - ay)
                let qx = b[i].x - bx, qy = b[i].y - by
                sxx += px * qx + py * qy; sxy += px * qy - py * qx
            }
            let th = atan2(sxy, sxx), c = cos(th), sn = sin(th)
            var worst = 0.0, sum = 0.0
            for i in a.indices {
                let px = a[i].x - ax, py = mirror * (a[i].y - ay)
                let dx = c * px - sn * py - (b[i].x - bx), dy = sn * px + c * py - (b[i].y - by)
                let d = (dx * dx + dy * dy).squareRoot()
                worst = max(worst, d); sum += d * d
            }
            if worst < best.worst { best = (worst, (sum / n).squareRoot()) }
        }
        return best
    }

    private func report(_ name: String, _ s: Score) {
        var line = String(format: "curve %@: %@, %d panels, bulge %.1f mm; size %.2f%%, lines %.2f mm, grid worst %.2f rms %.2f mm; fit rms %.2f mm",
                          name, s.fit.model.isCurved ? "curved" : "panels", s.fit.panelCount, s.fit.model.bulge * 1000,
                          s.size * 100, s.straightness * 1000, s.gridWorst * 1000, s.gridRMS * 1000,
                          s.fit.residuals.rms * 1000)
        if let st = s.fit.smooth {
            line += String(format: " (curve %.2f vs panels %.2f, score %.0f vs %.0f, %.1f free, waves %.0f mm)",
                           st.weightedRMS * 1000, st.panelsWeightedRMS * 1000, st.score, st.panelsScore,
                           st.freedom, st.wavelength * 1000)
        }
        print(line + String(format: "; %.1f s", s.seconds))
    }

    /// What every curved sheet must meet: page size within 1%, a grid of known points
    /// within 0.2 mm, printed lines straight to 0.45 mm.
    ///
    /// Why 0.2 mm and not 1 mm: four flat panels, the most the old fit would use, already
    /// trace a gentle curve to 0.25–0.5 mm (a polygon hugs an arc closely), so a 1 mm
    /// mark would pass without the curve and prove nothing. The curve reaches 0.06–0.2 mm
    /// at this noise (3 mm a reading, 12 readings). The same sheet with the curve turned
    /// off must miss the mark.
    private func checkCurved(_ name: String, _ sheet: SheetSpec, seed: UInt64, kinks: Int? = 0,
                             grid: Double = 0.0002, lines: Double = 0.00045,
                             file: StaticString = #filePath, line: UInt = #line) throws {
        let cfg = config(sheet, seed: seed)
        let s = try score(cfg)
        report(name, s)
        XCTAssertTrue(s.fit.model.isCurved, "\(name): not unrolled as a curve", file: file, line: line)
        if let kinks { XCTAssertEqual(s.fit.creases.count, kinks, "\(name): sharp folds", file: file, line: line) }
        XCTAssertLessThan(s.size, 0.01, "\(name): page size", file: file, line: line)
        XCTAssertLessThan(s.gridWorst, grid, "\(name): grid points", file: file, line: line)
        XCTAssertLessThan(s.straightness, lines, "\(name): straight lines", file: file, line: line)
        let old = try score(cfg, smooth: false)
        report(name + " (panels only)", old)
        XCTAssertGreaterThan(old.gridWorst, grid, "\(name): flat panels already met the mark", file: file, line: line)
    }

    func testSheetRolledAcrossItsLongSide() throws {
        try checkCurved("rolled long", .rolled(radius: 0.30), seed: 301)
    }

    func testSheetRolledAcrossItsShortSide() throws {
        try checkCurved("rolled short", .rolled(radius: 0.25, length: 0.2159, width: 0.2794), seed: 302)
    }

    /// A tighter roll: the sheet turns through 80°, its ends 40° from level.
    func testTightRoll() throws {
        try checkCurved("rolled tight", .rolled(radius: 0.20), seed: 303, grid: 0.0004)
    }

    func testSCurve() throws {
        try checkCurved("s-curve", .sCurve(turnDeg: 25), seed: 304)
    }

    func testEndsCurlingUpFromAFlatMiddle() throws {
        try checkCurved("curled ends", .curledEnds(curl: 0.07, turnDeg: 30), seed: 305)
    }

    func testBookPageArchingFromTheSpine() throws {
        // The hardest of these: most of the turn sits in the 4 cm at the page's very edge,
        // where there are few readings, and it is tight enough that creases may be read
        // into it. The marks are looser, and four panels still miss them.
        try checkCurved("book page", .bookPage(turnDeg: 40), seed: 306, kinks: nil, grid: 0.00035, lines: 0.0006)
    }

    /// A fold as paper keeps it: a sharp ridge, the paper rolling back to level over a few
    /// centimetres on each side. The ridge must stay a kink (not be smoothed away) and the
    /// flanks must be free to curve (not forced straight).
    func testPuckeredFoldsKeepTheirRidgeAndUnrollTheirFlanks() throws {
        try checkCurved("pucker 20°/3 cm", .puckered(ridgeDeg: [20, -20], flank: 0.03), seed: 307, kinks: 2, grid: 0.0003)
        try checkCurved("pucker 12°/4 cm", .puckered(ridgeDeg: [12, -12], flank: 0.04), seed: 308, kinks: 2)
    }

    /// A gentle pucker (ridge 5°, rolling out over 2 cm) rises under a millimetre off the
    /// page: less than the depth noise left after stacking can show as a ridge. Whatever
    /// the fit calls it, the unrolled page must still be right to the same marks, because
    /// the length hidden in so slight a pucker is a few hundredths of a millimetre.
    func testGentlePuckerCostsNothingEitherWay() throws {
        let s = try score(config(.puckered(ridgeDeg: [5, -5], flank: 0.02), seed: 309))
        report("pucker 5°/2 cm", s)
        XCTAssertLessThan(s.size, 0.01)
        XCTAssertLessThan(s.gridWorst, 0.001)
        XCTAssertLessThan(s.straightness, 0.0006)
    }

    /// A flat page must stay flat: one panel, not a curve fitted to noise.
    func testFlatPageStaysFlat() throws {
        for (seed, radius) in [(311, 0), (313, 6)] as [(UInt64, Int)] {
            var cfg = config(.letter(foldAnglesDeg: []), seed: seed)
            cfg.noiseCorrelationRadius = radius
            let s = try score(cfg)
            report("flat seed \(seed)", s)
            XCTAssertFalse(s.fit.model.isCurved, "seed \(seed)")
            XCTAssertEqual(s.fit.panelCount, 1, "seed \(seed)")
            XCTAssertEqual(s.fit.smooth?.used, false)
        }
    }

    /// Sharp folds between flat panels stay what they were: panels, with the same creases.
    func testFoldedPagesStayPanels() throws {
        for (seed, folds) in [(321, [30.0, -30.0]), (323, [8.0, -8.0])] as [(UInt64, [Double])] {
            let cfg = config(.letter(foldAnglesDeg: folds), seed: seed)
            let s = try score(cfg)
            report("folds \(folds)", s)
            XCTAssertFalse(s.fit.model.isCurved, "\(folds)")
            XCTAssertEqual(s.fit.panelCount, folds.count + 1, "\(folds)")
            XCTAssertLessThan(s.gridWorst, 0.0001, "\(folds)")
            if seed == 321 {
                let old = try score(cfg, smooth: false)
                XCTAssertEqual(s.gridWorst, old.gridWorst, accuracy: 1e-9, "\(folds): the result changed")
            }
        }
    }

    // MARK: The model itself

    /// A dense profile unrolls by arc length and back, and the creases marked in it are
    /// the only ones reported.
    func testDenseProfileUnrollsByArcLength() {
        let d = Vec3(0.05, 1, 0.02).normalized
        let a = anyPerpendicular(to: d), b = d.cross(a)
        let radius = 0.2
        var alphas: [Double] = [], betas: [Double] = []
        for i in 0...200 {
            let th = -0.6 + 1.2 * Double(i) / 200
            alphas.append(radius * sin(th)); betas.append(radius * (1 - cos(th)))
        }
        let m = FoldModel(origin: Vec3(0.1, 0.2, 0.9), creaseDirection: d, profileAxis: a, normalAxis: b,
                          alphas: alphas, betas: betas, creaseVertices: [])
        XCTAssertTrue(m.isCurved)
        XCTAssertEqual(m.panelCount, 1)
        XCTAssertEqual(m.creaseCount, 0)
        XCTAssertEqual(m.arc[1], radius * 1.2, accuracy: 2e-6)          // the arc, not the 0.226 m chord
        XCTAssertEqual(m.bulge, -radius * (1 - cos(0.6)), accuracy: 1e-6)
        var rng = SeededRNG(seed: 5)
        for _ in 0..<300 {
            let s = rng.uniform() * m.arc[1], t = (rng.uniform() - 0.5) * 0.2
            let f = m.unfold(m.surfacePoint(s: s, t: t))
            XCTAssertEqual(f.s, s, accuracy: 1e-9)
            XCTAssertEqual(f.t, t, accuracy: 1e-9)
            XCTAssertEqual(f.height, 0, accuracy: 1e-9)
        }
        // With one vertex marked as a crease there are two panels and one fold angle.
        let k = FoldModel(origin: .zero, creaseDirection: d, profileAxis: a, normalAxis: b,
                          alphas: [-0.1, -0.05, 0, 0.05, 0.1], betas: [0.001, 0, 0, 0.005, 0.012], creaseVertices: [2])
        XCTAssertEqual(k.panelCount, 2)
        XCTAssertEqual(abs(k.foldAngleDeg(crease: 1)), atan(0.1) * 180 / Double.pi, accuracy: 1e-9)
    }

    // MARK: The declared limit

    /// One corner lifted off the desk makes a cone: the straight lines in the paper fan
    /// out from a point instead of running parallel. The model has parallel rulings only,
    /// so it cannot follow this; the test states how far off it is rather than hide it.
    /// Here a corner is lifted 40 mm, the bend fanning from a point on the long edge.
    func testLiftedCornerIsBeyondTheModel() throws {
        var rng = SeededRNG(seed: 41)
        let lift = 0.040
        // Page: x in ±0.14, y in ±0.108. Apex on the bottom edge, 14 cm from the corner
        // at (+0.14, −0.108). Height grows with the square of the angle past a ruling.
        let apex = Vec2(0.0, -0.108)
        let th0 = 0.9    // radians above the edge where the paper leaves the desk
        func height(_ x: Double, _ y: Double) -> Double {
            let dx = x - apex.x, dy = y - apex.y
            let r = (dx * dx + dy * dy).squareRoot()
            let th = atan2(dy, dx)
            guard dx > 0, th < th0 else { return 0 }
            let u = (th0 - th) / th0
            return lift * (r / 0.14) * u * u
        }
        var pts: [Vec3] = []
        var x = -0.14
        while x <= 0.14 {
            var y = -0.108
            while y <= 0.108 {
                pts.append(Vec3(x, y, 0.35 - height(x, y) + rng.gaussian() * 0.0006))
                y += 0.004
            }
            x += 0.004
        }
        let eye = Vec3.zero
        let fit = try XCTUnwrap(fitFoldModel(points: pts, toward: eye))
        // How far the true surface stands off the fitted one, noise aside.
        var worst = 0.0, sum = 0.0, count = 0.0
        x = -0.14
        while x <= 0.14 {
            var y = -0.108
            while y <= 0.108 {
                let h = abs(fit.model.unfold(Vec3(x, y, 0.35 - height(x, y))).height)
                worst = max(worst, h); sum += h * h; count += 1
                y += 0.004
            }
            x += 0.004
        }
        let rms = (sum / count).squareRoot()
        print(String(format: "lifted corner: %@, %d panels; surface off by worst %.1f mm, rms %.2f mm (noise 0.6 mm); fit rms %.2f mm",
                     fit.model.isCurved ? "curved" : "panels", fit.panelCount, worst * 1000, rms * 1000, fit.residuals.rms * 1000))
        // The limit, in numbers: the model misses the lifted corner by millimetres, well
        // over the noise, though it takes up most of the 40 mm.
        XCTAssertGreaterThan(worst, 0.002, "a cone was fitted by parallel rulings: the limit no longer holds, say so")
        XCTAssertLessThan(worst, lift)
        XCTAssertGreaterThan(fit.residuals.rms, 1.1 * 0.0006)
    }
}
