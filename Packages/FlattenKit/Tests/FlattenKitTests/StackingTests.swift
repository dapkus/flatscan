import XCTest
import FlattenKit

final class PageRegionTests: XCTestCase {
    func testAutomaticRegionFindsTheSheetInFrontOfAFarBackground() throws {
        var cfg = smallStillConfig()
        cfg.frameCount = 1; cfg.noiseSigma = 0.003; cfg.backgroundDistance = 0.30; cfg.dropoutRate = 0.03
        let cap = makeSyntheticCapture(cfg)
        let k = cap.depthIntrinsics
        let region = try XCTUnwrap(findPageRegion(depth: cap.depthMaps[0], width: 256, height: 192, intrinsics: k))
        // Truth: which pixels really see the sheet.
        let clean = renderDepth(sheet: cap.sheet, cameraToWorld: cap.truePoses[0], intrinsics: k, width: 256, height: 192)
        var onSheet = 0, wrong = 0
        for i in 0..<clean.count {
            if clean[i] > 0 { onSheet += 1 }
            if region.mask[i] && clean[i] == 0 { wrong += 1 }
        }
        XCTAssertEqual(wrong, 0, "background pixels in the page region")
        // Dropouts (3 %) and the one-pixel rim are lost; nearly everything else is kept.
        XCTAssertGreaterThan(Double(region.count), 0.90 * Double(onSheet))
        XCTAssertFalse(region.usedROI)
        XCTAssertLessThan(region.plane.normal.z, 0, "plane should face the camera")
    }

    func testROIRestrictsTheRegion() throws {
        var cfg = smallStillConfig()
        cfg.frameCount = 1; cfg.noiseSigma = 0.002
        let cap = makeSyntheticCapture(cfg)
        let roi = PixelRect(x: 100, y: 70, width: 60, height: 50)
        let region = try XCTUnwrap(findPageRegion(depth: cap.depthMaps[0], width: 256, height: 192,
                                                  intrinsics: cap.depthIntrinsics, roi: roi))
        XCTAssertTrue(region.usedROI)
        XCTAssertEqual(region.count, 60 * 50)
        for v in 0..<192 { for u in 0..<256 where region.mask[v * 256 + u] {
            XCTAssertTrue(u >= 100 && u < 160 && v >= 70 && v < 120)
        } }
        XCTAssertNil(findPageRegion(depth: [Float](repeating: 0, count: 256 * 192), width: 256, height: 192,
                                    intrinsics: cap.depthIntrinsics))
    }
}

final class StackingTests: XCTestCase {
    /// Page-frame points of each frame, as the analysis prepares them.
    private func frames(_ run: Run) -> (frames: [[Vec3]], grid: GridSpec, toward: Vec3) {
        let cap = run.cap
        let pf = run.result.pageFrame
        let k = cap.depthIntrinsics
        let region = findPageRegion(depth: cap.depthMaps[0], width: 256, height: 192, intrinsics: k)!
        let first = liftDepthMap(cap.depthMaps[0], width: 256, height: 192, intrinsics: k,
                                 cameraToWorld: cap.reportedPoses[0], mask: region.mask).points.map { pf.toLocal($0) }
        let grid = GridSpec(covering: first, cell: run.result.report.region.cellSizeMM / 1000)
        // Keep well clear of the sheet's edge, where noise along the viewing ray biases
        // the rim (see Analysis.swift).
        var xmin = Double.infinity, xmax = -Double.infinity, ymin = Double.infinity, ymax = -Double.infinity
        for q in first { xmin = min(xmin, q.x); xmax = max(xmax, q.x); ymin = min(ymin, q.y); ymax = max(ymax, q.y) }
        let inset = 0.03
        var out: [[Vec3]] = []
        for i in 0..<cap.depthMaps.count {
            let pts = liftDepthMap(cap.depthMaps[i], width: 256, height: 192, intrinsics: k,
                                   cameraToWorld: cap.reportedPoses[i]).points.map { pf.toLocal($0) }
            out.append(pts.filter {
                $0.x > xmin + inset && $0.x < xmax - inset && $0.y > ymin + inset && $0.y < ymax - inset && abs($0.z) < 0.04
            })
        }
        return (out, grid, pf.toLocal(cap.reportedPoses[0].t))
    }

    func testHeightFieldAveragesAndRejectsOutliers() {
        let grid = GridSpec(x0: 0, y0: 0, cell: 0.01, nx: 4, ny: 4)
        var rng = SeededRNG(seed: 1)
        var frames: [[Vec3]] = []
        for f in 0..<40 {
            var pts: [Vec3] = []
            for j in 0..<4 { for i in 0..<4 {
                let x = (Double(i) + rng.uniform()) * 0.01, y = (Double(j) + rng.uniform()) * 0.01
                var h = 0.5 * x + rng.gaussian() * 0.001        // tilted plane, 1 mm noise
                if f == 7 && i == 2 && j == 1 { h += 0.05 }      // one wild reading
                pts.append(Vec3(x, y, h))
            } }
            frames.append(pts)
        }
        let hf = buildHeightField(frames: frames, grid: grid)
        let c = 1 * 4 + 2
        // The wild reading goes; clipping at 2.5 sigma may also take a legitimate one or two.
        XCTAssertLessThanOrEqual(hf.count[c], 39, "the wild reading should be dropped")
        XCTAssertGreaterThanOrEqual(hf.count[c], 36)
        XCTAssertEqual(hf.h[c], 0.5 * hf.x[c], accuracy: 0.0006, "and must not pull the mean (it would by 1.25 mm)")
        // Mean height sits on the plane at the mean position, tilt or no tilt.
        for i in 0..<16 { XCTAssertEqual(hf.h[i], 0.5 * hf.x[i], accuracy: 0.0006) }
        var plain = StackOptions(); plain.combine = .mean
        XCTAssertEqual(buildHeightField(frames: frames, grid: grid, options: plain).count[c], 40)
        var med = StackOptions(); med.combine = .median
        XCTAssertEqual(buildHeightField(frames: frames, grid: grid, options: med).h[c], 0.5 * hf.x[c], accuracy: 0.001)
        XCTAssertEqual(hf.medianCellSigma(), 0.001 * 1.9, accuracy: 0.0006)   // 1 mm noise + tilt across the cell
    }

    func testStackingReducesNoiseAsOneOverRootN_withPerfectPose() throws {
        var cfg = smallStillConfig()
        cfg.noiseSigma = 0.003; cfg.frameCount = 16; cfg.seed = 51
        let run = try Run(cfg)
        let fr = frames(run)
        let curve = stackingCurve(frames: fr.frames, grid: fr.grid, counts: [1, 4, 16], panels: 3, align: false,
                                  toward: fr.toward)
        XCTAssertEqual(curve.map { $0.frames }, [1, 4, 16])
        let r = curve.map { $0.cellRMS }
        print("stack noise mm: \(r.map { $0 * 1000 })")
        // Each 4× in frames should halve the noise. Allow ±20 %.
        XCTAssertEqual(r[0] / r[1], 2, accuracy: 0.4)
        XCTAssertEqual(r[1] / r[2], 2, accuracy: 0.4)
        XCTAssertEqual(r[0] / r[2], 4, accuracy: 0.8)
        // And the level is right: one reading's noise over √(readings per cell).
        let perCell = Double(fr.frames[0].count) / Double(curve[0].cells)
        XCTAssertEqual(r[0], curve[0].sampleRMS / perCell.squareRoot(), accuracy: 0.15 * r[0])
        XCTAssertEqual(curve[0].sampleRMS, 0.003, accuracy: 0.0004)   // 3 mm along the ray, a little less along the normal
        // One reading's scatter does not change with N.
        XCTAssertEqual(curve[2].sampleRMS, curve[0].sampleRMS, accuracy: 0.0003)
    }

    /// Tracking error of 3 mm / 0.3° per frame. What it costs, and what fine alignment
    /// gets back:
    ///  - each reading sits further from the merged surface (scatter up from ~2.8 to ~4 mm);
    ///    alignment brings that back to the sensor's own noise;
    ///  - the fold angles and the flattened lines are biased, because averaging shifted
    ///    copies of a folded sheet rounds its creases; alignment removes most of it.
    /// The plain "residual of the stack to its own fit" barely moves, because averaging
    /// rigidly displaced copies of a flat panel still gives a flat panel. That is a real
    /// property of the problem, so the test does not pretend otherwise.
    func testFineAlignmentRecoversMostOfTheLossFromPoseError() throws {
        var cfg = smallStillConfig()
        cfg.noiseSigma = 0.003; cfg.frameCount = 24; cfg.seed = 52
        let perfect = try Run(cfg)
        cfg.poseErrorTranslationSigma = 0.003; cfg.poseErrorRotationSigmaDeg = 0.3
        let bad = try Run(cfg)

        let base = try XCTUnwrap(perfect.result.report.cellScatterTrackedMM)
        let tracked = try XCTUnwrap(bad.result.report.cellScatterTrackedMM)
        let aligned = try XCTUnwrap(bad.result.report.cellScatterAlignedMM)
        print("one-reading scatter mm: perfect pose \(base), pose error tracked \(tracked), aligned \(aligned)")
        XCTAssertGreaterThan(tracked, base * 1.25, "pose error should visibly inflate the scatter")
        let recovered = (tracked - aligned) / (tracked - base)
        XCTAssertGreaterThan(recovered, 0.8, "alignment recovered only \(recovered) of the loss")

        let tt = try bad.truth(bad.result.trackedFit, aligned: false)
        let ta = try bad.truth(bad.result.alignedFit, aligned: true)
        let tp = try perfect.truth(perfect.result.trackedFit, aligned: false)
        print("angle error deg: perfect \(tp.maxAngleErrorDeg), tracked \(tt.maxAngleErrorDeg), aligned \(ta.maxAngleErrorDeg)")
        print("line straightness: perfect \(mm(tp.lineStraightness!)), tracked \(mm(tt.lineStraightness!)), aligned \(mm(ta.lineStraightness!))")
        XCTAssertTrue(tt.panelCountCorrect && ta.panelCountCorrect)
        XCTAssertLessThan(ta.maxAngleErrorDeg, 0.2)
        XCTAssertLessThan(try XCTUnwrap(ta.lineStraightness), 0.0003)
        XCTAssertLessThan(try XCTUnwrap(ta.lineStraightness), 0.5 * (try XCTUnwrap(tt.lineStraightness)))
        XCTAssertLessThan(ta.maxPanelWidthError, 0.0005)
        // The corrections are the right size: about the tracking error, not more.
        let shifts = bad.result.report.frames.compactMap { $0.alignShiftMM }
        XCTAssertEqual(median(shifts), 5, accuracy: 3)
        XCTAssertEqual(bad.result.report.motion?.pageMoved, false)
    }

    func testFineAlignmentLeavesAGoodBurstAlone() throws {
        let run = try Shared.white5mm.get()
        let shifts = run.result.report.frames.compactMap { $0.alignShiftMM }
        XCTAssertEqual(shifts.count, 60)
        // No tracking error was simulated: corrections should be small next to the 5 mm noise.
        XCTAssertLessThan(median(shifts), 0.6, "median nudge \(median(shifts)) mm")
        XCTAssertEqual(run.result.report.motion?.pageMoved, false)
        XCTAssertEqual(try XCTUnwrap(run.result.report.motion).ratio, 1, accuracy: 0.35)
    }

    func testPageMovedIsFlaggedWhenTheSheetLiftsMidBurst() throws {
        var cfg = smallStillConfig()
        cfg.noiseSigma = 0.003; cfg.frameCount = 24; cfg.seed = 61
        cfg.moveAtFrame = 12; cfg.moveLift = 0.005
        let run = try Run(cfg)
        let m = try XCTUnwrap(run.result.report.motion)
        print("lift 5 mm: rigid shift \(m.rigidShiftMM) mm, shape ratio \(m.ratio)")
        XCTAssertTrue(m.evaluated)
        XCTAssertTrue(m.pageMoved)
        XCTAssertTrue(m.rigidMoved)
        XCTAssertEqual(m.rigidShiftMM, 2.5, accuracy: 1.0)   // each half sits 2.5 mm from the mean
    }

    func testPageMovedIsFlaggedWhenTheFoldsSpringOpenMidBurst() throws {
        var cfg = smallStillConfig()
        cfg.noiseSigma = 0.003; cfg.frameCount = 24; cfg.seed = 62
        cfg.moveAtFrame = 14; cfg.moveFoldDeltaDeg = 6
        let run = try Run(cfg)
        let m = try XCTUnwrap(run.result.report.motion)
        print("folds open 6 deg: shape change \(m.shapeChangeMM) mm vs control \(m.controlMM) mm, ratio \(m.ratio)")
        XCTAssertTrue(m.pageMoved)
        XCTAssertTrue(m.shapeMoved)
        XCTAssertGreaterThan(m.ratio, 3)
    }

    func testPageMovedIsNotFlaggedForAStillPageWithOrdinaryTrackingError() throws {
        var cfg = smallStillConfig()
        cfg.noiseSigma = 0.003; cfg.frameCount = 24; cfg.seed = 63
        cfg.poseErrorTranslationSigma = 0.001; cfg.poseErrorRotationSigmaDeg = 0.1
        let run = try Run(cfg)
        let m = try XCTUnwrap(run.result.report.motion)
        print("still page: rigid shift \(m.rigidShiftMM) mm, shape ratio \(m.ratio)")
        XCTAssertFalse(m.pageMoved)
        XCTAssertLessThan(m.rigidShiftMM, 1.5)
        XCTAssertLessThan(m.ratio, 1.5)
    }

    func testMotionCheckDeclinesToJudgeAShortBurst() throws {
        var cfg = smallStillConfig()
        cfg.frameCount = 4; cfg.seed = 64
        let run = try Run(cfg)
        XCTAssertEqual(run.result.report.motion?.evaluated, false)
        XCTAssertEqual(run.result.report.motion?.pageMoved, false)
    }
}
