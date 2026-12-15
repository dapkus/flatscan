import XCTest
import FlattenKit

final class UnfoldTests: XCTestCase {
    /// A three-panel model built by hand: no fitting, no noise.
    private func handModel() -> FoldModel {
        let d = Vec3(0.1, 1, 0.05).normalized
        let a = anyPerpendicular(to: d)
        let b = d.cross(a)
        return FoldModel(origin: Vec3(0.3, -0.2, 1.1), creaseDirection: d, profileAxis: a, normalAxis: b,
                         alphas: [-0.14, -0.05, 0.04, 0.13], betas: [0.03, -0.01, 0.02, -0.025])
    }

    func testUnfoldAndSurfacePointAreInverses() {
        let m = handModel()
        var rng = SeededRNG(seed: 2)
        for _ in 0..<500 {
            let s = -0.03 + rng.uniform() * 0.36, t = (rng.uniform() - 0.5) * 0.3
            let f = m.unfold(m.surfacePoint(s: s, t: t))
            XCTAssertEqual(f.s, s, accuracy: 1e-12)
            XCTAssertEqual(f.t, t, accuracy: 1e-12)
            XCTAssertEqual(f.height, 0, accuracy: 1e-12)
        }
        // A point lifted off a panel along its normal lands back where it started.
        let p = m.surfacePoint(s: 0.15, t: 0.02) + m.panelNormal(1) * 0.004
        let f = m.unfold(p)
        XCTAssertEqual(f.s, 0.15, accuracy: 1e-12)
        XCTAssertEqual(f.height, 0.004, accuracy: 1e-12)
    }

    func testUnfoldIsIsometricWithinAPanel() {
        let m = handModel()
        var rng = SeededRNG(seed: 3)
        for k in 0..<m.panelCount {
            let lo = m.arc[k], hi = m.arc[k + 1]
            for _ in 0..<200 {
                let s1 = lo + rng.uniform() * (hi - lo), s2 = lo + rng.uniform() * (hi - lo)
                let t1 = (rng.uniform() - 0.5) * 0.2, t2 = (rng.uniform() - 0.5) * 0.2
                let d3 = (m.surfacePoint(s: s1, t: t1) - m.surfacePoint(s: s2, t: t2)).length
                let d2 = ((s1 - s2) * (s1 - s2) + (t1 - t2) * (t1 - t2)).squareRoot()
                XCTAssertEqual(d3, d2, accuracy: 1e-9)
            }
        }
    }

    /// Across a crease the distance that must survive is the one measured along the
    /// paper. Compute it independently: the shortest two-leg path through the crease.
    func testUnfoldIsIsometricAcrossACrease() {
        let m = handModel()
        var rng = SeededRNG(seed: 4)
        for crease in 1...m.creaseCount {
            let sc = m.arc[crease]
            for _ in 0..<100 {
                let s1 = sc - rng.uniform() * (sc - m.arc[crease - 1])
                let s2 = sc + rng.uniform() * (m.arc[crease + 1] - sc)
                let t1 = (rng.uniform() - 0.5) * 0.2, t2 = (rng.uniform() - 0.5) * 0.2
                let p = m.surfacePoint(s: s1, t: t1), q = m.surfacePoint(s: s2, t: t2)
                func path(_ t: Double) -> Double {
                    let c = m.surfacePoint(s: sc, t: t)
                    return (p - c).length + (c - q).length
                }
                var lo = -0.5, hi = 0.5   // the path length is convex in t: ternary search
                for _ in 0..<200 {
                    let a = lo + (hi - lo) / 3, b = hi - (hi - lo) / 3
                    if path(a) < path(b) { hi = b } else { lo = a }
                }
                let along = path(0.5 * (lo + hi))
                let flat = ((s1 - s2) * (s1 - s2) + (t1 - t2) * (t1 - t2)).squareRoot()
                XCTAssertEqual(along, flat, accuracy: 1e-9)
                // And the straight line through the air is shorter: the fold is real.
                XCTAssertLessThanOrEqual((p - q).length, flat + 1e-12)
            }
        }
    }

    func testRayIntersectionHitsTheSurface() throws {
        let m = handModel()
        let eye = m.origin + m.normalAxis * 0.4 + m.profileAxis * 0.03
        var rng = SeededRNG(seed: 6)
        for _ in 0..<200 {
            let s = rng.uniform() * 0.28, t = (rng.uniform() - 0.5) * 0.2
            let target = m.surfacePoint(s: s, t: t)
            let hit = try XCTUnwrap(m.intersect(rayOrigin: eye, direction: target - eye))
            XCTAssertEqual(hit.lambda, 1, accuracy: 1e-9)
            XCTAssertEqual(hit.s, s, accuracy: 1e-9)
            XCTAssertEqual(hit.t, t, accuracy: 1e-9)
        }
    }

    func testRigidTransformOfTheModelKeepsFlatCoordinates() {
        let m = handModel()
        let move = Mat4(r: Mat3.rotation(Vec3(0.4, 0.2, -0.7)), t: Vec3(1, 2, 3))
        let moved = m.transformed(by: move)
        let p = m.surfacePoint(s: 0.11, t: -0.03)
        let f = moved.unfold(move.transformPoint(p))
        XCTAssertEqual(f.s, 0.11, accuracy: 1e-12)
        XCTAssertEqual(f.t, -0.03, accuracy: 1e-12)
    }
}

final class FoldFitTests: XCTestCase {
    /// A sheet folded 30° along a straight crease, whose raised panel is also twisted:
    /// one of its far corners stands higher than the other, as on real folded letters.
    /// The crease runs along y at x = 0.
    private func twistedSheet(twist: Double) -> [Vec3] {
        var points: [Vec3] = []
        let slope = tan(30 * Double.pi / 180)
        var y = -0.105
        while y <= 0.105 {
            var x = -0.09
            while x <= 0.09 {
                points.append(Vec3(x, y, x > 0 ? x * (slope + twist * y) : 0))
                x += 0.004
            }
            y += 0.004
        }
        return points
    }

    /// Depth alone puts the crease's direction where the far heights say, not where the
    /// crease's own line is; a direction given is kept, and the crease lands on the line.
    func testADirectionGivenIsKeptWhereATwistedPanelMisleadsTheFit() throws {
        let points = twistedSheet(twist: 0.9)   // the far corners differ by 17 mm in height
        var options = FoldFitOptions()
        options.smoothProfile = false
        options.edgeFallOff = false
        let free = try XCTUnwrap(fitFoldModel(points: points, toward: Vec3(0, 0, 1), options: options))
        func offDeg(_ fit: FoldFitResult) -> Double {
            let d = fit.model.creaseDirection
            return abs(atan2(d.x, abs(d.y))) * 180 / Double.pi
        }
        XCTAssertGreaterThan(offDeg(free), 2, "the twist no longer misleads the fit: this test and the note in FoldFitOptions are out of date")

        options.creaseDirection = Vec3(0, 1, 0)
        let held = try XCTUnwrap(fitFoldModel(points: points, toward: Vec3(0, 0, 1), options: options))
        // Not exactly zero: the direction is taken in the plane fitted to the whole sheet, which leans.
        XCTAssertLessThan(offDeg(held), 0.5)
        XCTAssertEqual(held.creases.count, free.creases.count)
        let crease = try XCTUnwrap(held.creases.min { abs($0.midpoint.x) < abs($1.midpoint.x) })
        XCTAssertLessThan(abs(crease.end0.x), 0.004, "crease end off by \(mm(crease.end0.x))")
        XCTAssertLessThan(abs(crease.end1.x), 0.004, "crease end off by \(mm(crease.end1.x))")
        let freeCrease = try XCTUnwrap(free.creases.min { abs($0.midpoint.x) < abs($1.midpoint.x) })
        XCTAssertGreaterThan(max(abs(freeCrease.end0.x), abs(freeCrease.end1.x)), 0.004)
    }

    func testNoiseFreeTriFoldIsRecoveredExactly() throws {
        var cfg = smallStillConfig()
        cfg.noiseSigma = 0; cfg.frameCount = 1
        let run = try Run(cfg)
        let fit = try XCTUnwrap(run.result.singleFrameFit)
        XCTAssertEqual(fit.panelCount, 3)
        let t = try run.truth(fit, aligned: false)
        XCTAssertLessThan(t.maxCreaseError, 2e-5, "crease off by \(mm(t.maxCreaseError))")   // depth is stored as Float32
        XCTAssertLessThan(t.maxAngleErrorDeg, 0.01)
        XCTAssertLessThan(t.maxPanelWidthError, 2e-5)
        XCTAssertLessThan(fit.residuals.rms, 1e-6)
        // Folds are +30° (valley from the camera) then −30° along +s; the fit may walk the
        // page in either direction, so compare as a set.
        XCTAssertEqual(fit.creases.map { ($0.foldAngleDeg).rounded() }.sorted(), [-30, 30])
        XCTAssertEqual(fit.creases[0].dihedralDeg, 150, accuracy: 0.01)
        // Flattened lines are straight and true to length.
        XCTAssertLessThan(try XCTUnwrap(t.lineStraightness), 2e-5)
        XCTAssertLessThan(try XCTUnwrap(t.lengthError), 1e-4)
    }

    func testFlatSheetGivesOnePanel() throws {
        for (sigma, corr, seed) in [(0.002, 0, 31), (0.005, 0, 32), (0.005, 6, 33)] {
            var cfg = smallStillConfig()
            cfg.sheet = .letter(foldAnglesDeg: [])
            cfg.noiseSigma = sigma; cfg.noiseCorrelationRadius = corr; cfg.frameCount = 8; cfg.seed = UInt64(seed)
            let run = try Run(cfg)
            XCTAssertEqual(run.result.singleFrameFit?.panelCount, 1, "single frame, sigma \(sigma) corr \(corr)")
            XCTAssertEqual(run.result.trackedFit?.panelCount, 1, "8 frames tracked, sigma \(sigma) corr \(corr)")
            XCTAssertEqual(run.result.alignedFit?.panelCount, 1, "8 frames aligned, sigma \(sigma) corr \(corr)")
        }
    }

    func testFoldCountIsFoundForOneToFourPanels() throws {
        let cases: [[Double]] = [[25], [30, -30], [35, 25], [-25, 30, -25]]
        for (i, angles) in cases.enumerated() {
            var cfg = smallStillConfig()
            cfg.sheet = .letter(foldAnglesDeg: angles)
            cfg.noiseSigma = 0.003; cfg.frameCount = 1; cfg.seed = UInt64(40 + i)
            let run = try Run(cfg)
            let fit = try XCTUnwrap(run.result.singleFrameFit)
            XCTAssertEqual(fit.panelCount, angles.count + 1, "folds \(angles)")
            let t = try run.truth(fit, aligned: false)
            XCTAssertLessThan(t.maxCreaseError, 0.002, "folds \(angles): \(mm(t.maxCreaseError))")
            XCTAssertLessThan(t.maxAngleErrorDeg, 1.0, "folds \(angles)")
        }
    }

    // MARK: the Phase 0 question, on synthetic data
    //
    // Letter in thirds, folds of 30° from flat, camera at 35 cm. "Crease error" is the
    // largest distance between a true crease line and the fitted one over the width of
    // the page. Each test prints what its seed gives; the bounds sit above the worst of
    // eight seeds in `flatscan-analyze --sweep`, so they describe the method, not one draw.

    /// With noise that is independent from pixel to pixel, one frame is already enough:
    /// ~17 000 page pixels average 5 mm of noise down to well under a millimetre.
    func testTriFold_whiteNoise5mm_singleFrame_creasesWithin2mm() throws {
        let run = try Shared.white5mm.get()
        let fit = try XCTUnwrap(run.result.singleFrameFit)
        XCTAssertEqual(fit.panelCount, 3)
        let t = try run.truth(fit, aligned: false)
        print("white 5 mm, 1 frame: crease \(mm(t.maxCreaseError)), angle \(t.maxAngleErrorDeg) deg, line \(mm(t.lineStraightness ?? -1))")
        XCTAssertLessThan(t.maxCreaseError, 0.002)
        XCTAssertLessThan(t.maxAngleErrorDeg, 1.0)
        XCTAssertLessThan(try XCTUnwrap(t.lineStraightness), 0.0005)
    }

    func testTriFold_whiteNoise5mm_stack60_creasesWithinHalfMM() throws {
        let run = try Shared.white5mm.get()
        let fit = try XCTUnwrap(run.result.alignedFit)
        XCTAssertEqual(fit.panelCount, 3)
        let t = try run.truth(fit, aligned: true)
        print("white 5 mm, 60 frames: crease \(mm(t.maxCreaseError)), angle \(t.maxAngleErrorDeg) deg, line \(mm(t.lineStraightness ?? -1))")
        XCTAssertLessThan(t.maxCreaseError, 0.0005)
        XCTAssertLessThan(t.maxAngleErrorDeg, 0.15)
        XCTAssertLessThan(t.maxPanelWidthError, 0.0003)
        XCTAssertLessThan(try XCTUnwrap(t.lineStraightness), 0.0001)
        // Stacking 60 frames cut the residual of the stack by roughly √60.
        let single = try XCTUnwrap(run.result.singleFrameFit)
        XCTAssertGreaterThan(single.residuals.rms / fit.residuals.rms, 5.5)
    }

    /// The honest hard case. Real LiDAR depth is interpolated from a sparse dot pattern,
    /// so neighbouring pixels share their error. With 5 mm noise blurred over ~12 pixels
    /// a single frame holds only a few hundred independent readings: it sees the folds
    /// but places creases several millimetres off (4–15 mm across seeds in the sweep).
    /// The loose bound below records that; it is not a target.
    func testTriFold_correlatedNoise5mm_singleFrame_isOnlyGoodToAboutACentimetre() throws {
        let run = try Shared.correlated5mm.get()
        let fit = try XCTUnwrap(run.result.singleFrameFit)
        XCTAssertEqual(fit.panelCount, 3, "even the single frame should see three panels at 30° folds")
        let t = try run.truth(fit, aligned: false)
        print("correlated 5 mm, 1 frame: crease \(mm(t.maxCreaseError)), angle \(t.maxAngleErrorDeg) deg, line \(mm(t.lineStraightness ?? -1))")
        XCTAssertLessThan(t.maxCreaseError, 0.020)
        XCTAssertLessThan(t.maxAngleErrorDeg, 8)
    }

    /// Stacking 60 such frames (noise independent from frame to frame, an assumption real
    /// captures must confirm) brings creases back to about a millimetre.
    func testTriFold_correlatedNoise5mm_stack60_creasesWithin2_5mm() throws {
        let run = try Shared.correlated5mm.get()
        let fit = try XCTUnwrap(run.result.alignedFit)
        XCTAssertEqual(fit.panelCount, 3)
        let t = try run.truth(fit, aligned: true)
        print("correlated 5 mm, 60 frames: crease \(mm(t.maxCreaseError)), angle \(t.maxAngleErrorDeg) deg, line \(mm(t.lineStraightness ?? -1))")
        XCTAssertLessThan(t.maxCreaseError, 0.0025)
        XCTAssertLessThan(t.maxAngleErrorDeg, 1.5)
        XCTAssertLessThan(try XCTUnwrap(t.lineStraightness), 0.001)
        let single = try run.truth(run.result.singleFrameFit, aligned: false)
        XCTAssertLessThan(t.maxCreaseError, single.maxCreaseError, "the stack should beat the single frame")
        // The fit notices the correlation and counts far fewer independent samples.
        XCTAssertGreaterThan(try XCTUnwrap(run.result.singleFrameFit).designEffect, 10)
    }

    func testForcePanelsOverridesSelection() throws {
        let run = try Shared.white5mm.get()
        var opt = FoldFitOptions()
        opt.forcePanels = 1
        let cam = run.result.pageFrame.toLocal(run.cap.reportedPoses[0].t)
        let hf = try XCTUnwrap(run.result.alignedFit)
        // Re-fit the stacked surface points with one panel: residual is the fold relief.
        var cloud: [Vec3] = []
        for s in stride(from: hf.bounds.sMin, to: hf.bounds.sMax, by: 0.004) {
            for t in stride(from: hf.bounds.tMin, to: hf.bounds.tMax, by: 0.004) {
                cloud.append(hf.model.surfacePoint(s: s, t: t))
            }
        }
        let flat = try XCTUnwrap(fitFoldModel(points: cloud, toward: cam, options: opt))
        XCTAssertEqual(flat.panelCount, 1)
        XCTAssertGreaterThan(flat.residuals.rms, 0.004)
        opt.forcePanels = 3
        let three = try XCTUnwrap(fitFoldModel(points: cloud, toward: cam, options: opt))
        XCTAssertEqual(three.panelCount, 3)
        XCTAssertLessThan(three.residuals.rms, 1e-6)
    }
}

final class EdgeFallOffTests: XCTestCase {
    /// A sheet folded in thirds lying as a channel: the middle on the table, both outer
    /// panels raised at 30°. `fallOff`: at the high end the depth reads as the sensor
    /// gives it at a lifted edge, sloping from the paper's edge down toward the table
    /// over this many meters before the sheet's end.
    private func channel(fallOff: Double, lastPanel: Double = 0.093) -> [Vec3] {
        var cloud: [Vec3] = []
        let third = 0.093, slope = tan(30 * Double.pi / 180), end = 2 * third + lastPanel
        var rng = SeededRNG(seed: 11)
        for x in stride(from: 0.0, to: end, by: 0.003) {
            for y in stride(from: 0.0, to: 0.21, by: 0.003) {
                var z = x < third ? (third - x) * slope : x < 2 * third ? 0 : (x - 2 * third) * slope
                if fallOff > 0, x > end - fallOff {
                    let top = (end - fallOff - 2 * third) * slope
                    z = top * (1 - (x - (end - fallOff)) / fallOff) * 0.9
                }
                cloud.append(Vec3(x, y, z + 0.0003 * (rng.uniform() - 0.5)))
            }
        }
        return cloud
    }

    func testDepthFallingAwayAtALiftedEdgeIsNotAFold() throws {
        let cloud = channel(fallOff: 0.04)
        let cam = Vec3(0.14, 0.1, 0.3)
        var opt = FoldFitOptions()
        opt.smoothProfile = false
        opt.edgeFallOff = false
        let asRead = try XCTUnwrap(fitFoldModel(points: cloud, toward: cam, options: opt))
        XCTAssertEqual(asRead.panelCount, 4, "without the rule the fall-off reads as a fourth panel")
        opt.edgeFallOff = true
        let fit = try XCTUnwrap(fitFoldModel(points: cloud, toward: cam, options: opt))
        XCTAssertEqual(fit.panelCount, 3)
        XCTAssertEqual(fit.fallOff.count, 1)
        // The raised panel carries on straight: a point of the true paper's last 40 mm lies on it.
        let truth = Vec3(0.27, 0.1, (0.27 - 0.186) * tan(30 * Double.pi / 180))
        XCTAssertLessThan(abs(fit.model.unfold(truth).height), 0.0015)
        XCTAssertGreaterThan(abs(asRead.model.unfold(truth).height), 0.008)
        // Its points are named, so that nothing later fits them either.
        XCTAssertTrue(fit.fallOff[0].covers(Vec3(0.275, 0.1, 0.01), model: fit.model))
        XCTAssertFalse(fit.fallOff[0].covers(Vec3(0.2, 0.1, 0.008), model: fit.model))
    }

    func testARealLastPanelIsKept() throws {
        // A true fourth panel, folded down from a raised one and as wide as a third of the sheet.
        var cloud: [Vec3] = []
        let third = 0.093, slope = tan(30 * Double.pi / 180)
        for x in stride(from: 0.0, to: 3 * third, by: 0.003) {
            for y in stride(from: 0.0, to: 0.21, by: 0.003) {
                let z = x < third ? 0 : x < 2 * third ? (x - third) * slope : (3 * third - x) * slope
                cloud.append(Vec3(x, y, z))
            }
        }
        var opt = FoldFitOptions()
        opt.smoothProfile = false
        let fit = try XCTUnwrap(fitFoldModel(points: cloud, toward: Vec3(0.14, 0.1, 0.3), options: opt))
        XCTAssertEqual(fit.panelCount, 3)
        XCTAssertTrue(fit.fallOff.isEmpty)
        // And a sheet whose raised panel simply ends: nothing to leave out.
        let plain = try XCTUnwrap(fitFoldModel(points: channel(fallOff: 0), toward: Vec3(0.14, 0.1, 0.3), options: opt))
        XCTAssertEqual(plain.panelCount, 3)
        XCTAssertTrue(plain.fallOff.isEmpty)
    }
}
