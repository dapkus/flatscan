import XCTest
import FlattenKit

/// Bursts taken while the phone circles on purpose. Tracked pose drifts with the travel
/// and the depth changes a little with the viewpoint; neither is the page moving.
final class MovingPhoneTests: XCTestCase {
    /// 48 readings over one 25 mm circle, pose drifting 4 mm, and a view-following depth
    /// error of 1.2 mm.
    private func circling() -> SyntheticConfig {
        var cfg = smallStillConfig()
        cfg.noiseSigma = 0.001; cfg.frameCount = 48; cfg.seed = 131
        cfg.sweepRadius = 0.025
        cfg.poseDriftPerFrame = Vec3(0.00004, -0.00003, 0.00007)   // 4 mm over the burst
        cfg.viewBias = 0.0012
        return cfg
    }

    func testAMovingPhoneWithPoseDriftIsNotTakenForAMovingPage() throws {
        let run = try Run(circling())
        let m = try XCTUnwrap(run.result.report.motion)
        print("circling phone: spread \(m.cameraSpreadMM ?? -1) mm, shape \(m.shapeChangeMM) mm (as read \(m.shapeChangeAsReadMM ?? -1)), control \(m.controlMM), shift \(m.rigidShiftMM) mm")
        XCTAssertTrue(m.evaluated)
        XCTAssertFalse(m.pageMoved)
        XCTAssertGreaterThan(m.rigidShiftMM, 1.0, "the drift should be there for alignment to take out")
        // The view-following error is what the old check tripped on.
        XCTAssertGreaterThan(try XCTUnwrap(m.shapeChangeAsReadMM), 0.3)
        XCTAssertGreaterThan(m.ratio, 2, "the old rule (ratio over 2, change over 0.3 mm) would have flagged this")
        XCTAssertLessThan(m.shapeChangeMM, 0.7 * (try XCTUnwrap(m.shapeChangeAsReadMM)), "the part that follows the camera should come out")
        // And the stack is as good as a still one: the folds come out right.
        let t = try run.truth(run.result.alignedFit, aligned: true)
        XCTAssertTrue(t.panelCountCorrect)
        XCTAssertLessThan(t.maxAngleErrorDeg, 0.5)
        XCTAssertLessThan(t.maxPanelWidthError, 0.001)
    }

    func testEveryReadingOfAMovingBurstIsStacked() throws {
        var cfg = circling()
        cfg.stillWidth = 504; cfg.stillHeight = 378
        let cap = makeSyntheticCapture(cfg)
        var options = FlattenOptions()
        options.dpi = 40
        options.findEdges = false
        let maps = cap.depthMaps
        let r = try flattenCapture(manifest: cap.manifest, still: try XCTUnwrap(cap.still), options: options,
                                   depth: { maps[$0.index] })
        XCTAssertEqual(r.summary.poseMode, .tracked)
        XCTAssertEqual(r.summary.framesUsed, 48)
        XCTAssertEqual(r.summary.panelCount, 3)
        XCTAssertFalse(r.summary.warnings.contains { $0.contains("moved during the capture") }, "\(r.summary.warnings)")
        let straight = geometricStraightness(cap: cap, model: r.model, cameraToWorldUsed: r.worldToCamera.inverseRigid)
        print("lean, circling phone: lines straight to \(mm(straight))")
        XCTAssertLessThan(straight, 0.0008)
    }

    /// With the phone moving, a change under 0.8 mm is stacked through (it cannot be told
    /// from the sensor's own change with viewpoint, and one reading alone would be worse).
    /// A page that really gives way is far past that.
    func testAPageWhoseFoldsSpringOpenIsStillFlaggedWhileThePhoneMoves() throws {
        var cfg = circling()
        cfg.moveAtFrame = 28; cfg.moveFoldDeltaDeg = 20
        let run = try Run(cfg)
        let m = try XCTUnwrap(run.result.report.motion)
        print("circling phone, folds open 20 deg: shape \(m.shapeChangeMM) mm vs control \(m.controlMM) mm, ratio \(m.ratio)")
        XCTAssertTrue(m.pageMoved)
        XCTAssertTrue(m.shapeMoved)
    }

    func testAPageLiftedWellClearOfPoseDriftIsStillFlaggedWhileThePhoneMoves() throws {
        var cfg = circling()
        cfg.moveAtFrame = 24; cfg.moveLift = 0.015
        let run = try Run(cfg)
        let m = try XCTUnwrap(run.result.report.motion)
        print("circling phone, lift 15 mm: rigid shift \(m.rigidShiftMM) mm")
        XCTAssertTrue(m.pageMoved)
    }

    func testAReadingThatDoesNotFitIsLeftOutAndTheRestStacked() throws {
        var cfg = smallStillConfig()
        cfg.noiseSigma = 0.003; cfg.frameCount = 16; cfg.seed = 133
        cfg.stillWidth = 504; cfg.stillHeight = 378
        let cap = makeSyntheticCapture(cfg)
        var maps = cap.depthMaps
        // One reading comes back warped: a depth glitch no rigid nudge can undo.
        for j in maps[9].indices where maps[9][j] > 0 {
            maps[9][j] += Float(0.006 * sin(Double(j % 256) / 256 * 4 * Double.pi))
        }
        var options = FlattenOptions()
        options.dpi = 40
        options.findEdges = false
        let fixed = maps
        let r = try flattenCapture(manifest: cap.manifest, still: try XCTUnwrap(cap.still), options: options,
                                   depth: { fixed[$0.index] })
        XCTAssertEqual(r.summary.framesUsed, 15)
        XCTAssertTrue(r.summary.warnings.contains { $0.contains("did not fit the others") }, "\(r.summary.warnings)")
        XCTAssertEqual(r.summary.panelCount, 3)
    }

    func testMisfitRuleKeepsOrdinaryReadingsAndTheOneThePhotoGoesWith() {
        XCTAssertEqual(misfitFrames([0.0003, 0.0004, 0.0003, 0.0035, 0.0003, 0.0004], keep: 0), [3])
        XCTAssertEqual(misfitFrames([0.0035, 0.0004, 0.0003, 0.0003, 0.0003, 0.0004], keep: 0), [])
        XCTAssertEqual(misfitFrames([0.0003, 0.0004, 0.0003, 0.0007, 0.0003, 0.0004], keep: 0), [], "under the floor")
        XCTAssertEqual(misfitFrames([0.0003, 0.004, 0.0003], keep: 0), [], "too few to judge")
    }
}
