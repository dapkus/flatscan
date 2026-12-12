import XCTest
import FlattenKit

/// What the first real capture got wrong or left unsaid (a napkin on an aircraft tray
/// table, 18 cm away, with ARKit reporting 3.5 m of camera travel in half a second):
/// zero noise figures, runaway pose taken on trust, no word on distance or depth jumps.
final class FirstCaptureTests: XCTestCase {
    private func flatConfig(frames: Int, seed: UInt64) -> SyntheticConfig {
        var cfg = smallStillConfig()
        cfg.sheet = .letter(foldAnglesDeg: [])
        cfg.frameCount = frames; cfg.noiseSigma = 0.003; cfg.seed = seed
        return cfg
    }
    private func options() -> AnalysisOptions {
        var o = AnalysisOptions()
        o.computeCurve = false
        return o
    }
    private func json(_ r: AnalysisReport) throws -> String {
        String(decoding: try JSONEncoder().encode(r), as: UTF8.self)
    }

    // MARK: 1. the 0.00 mm bug

    /// Frames with no points on the page used to report 0 mm for every noise figure, and
    /// the median over frames then came out as 0.00. Such frames now have no figures.
    func testFramesWithoutPagePointsDoNotZeroTheNoiseMedians() throws {
        let cap = makeSyntheticCapture(flatConfig(frames: 9, seed: 91))
        var maps = cap.depthMaps
        // Six of nine frames see the page 20 cm further away: outside the page band.
        for f in 2..<8 { maps[f] = maps[f].map { $0 > 0 ? $0 + 0.2 : $0 } }
        let r = try analyze(manifest: cap.manifest, options: options(), depth: { maps[$0.index] }).report

        XCTAssertEqual(r.framesWithoutFigures, 6)
        for f in r.frames {
            let empty = (2..<8).contains(f.index)
            XCTAssertEqual(f.planeRmsMM == nil, empty, "frame \(f.index)")
            XCTAssertEqual(f.pixelNoiseMM == nil, empty, "frame \(f.index)")
            XCTAssertEqual(f.planeMadSigmaMM == nil, empty)
            if empty { XCTAssertLessThan(f.points, 50) }
            XCTAssertNotNil(f.meanDepthMM, "mean depth needs no page points")
        }
        // The medians come from the three frames that could be measured: the 3 mm noise.
        XCTAssertEqual(try XCTUnwrap(r.medianPlaneRmsMM), 3.0, accuracy: 0.4)
        XCTAssertEqual(try XCTUnwrap(r.medianPixelNoiseMM), 3.0, accuracy: 0.5)
        let text = renderTextReport(r)
        XCTAssertFalse(text.contains("0.00 mm"), text)
        XCTAssertTrue(text.contains("median over the 3 of 9 frames that could be measured"), text)
        XCTAssertTrue(r.notes.contains { $0.contains("6 of 9 frame(s) had too few points") })
        XCTAssertFalse(try json(r).contains("\"planeRmsMM\":0"))

        // A clean burst is unchanged: every frame measured, nothing said about it.
        let clean = try analyze(manifest: cap.manifest, options: options(), depth: { cap.depthMaps[$0.index] }).report
        XCTAssertEqual(clean.framesWithoutFigures, 0)
        XCTAssertEqual(try XCTUnwrap(clean.medianPlaneRmsMM), 3.0, accuracy: 0.4)
        XCTAssertTrue(renderTextReport(clean).contains("Single-frame noise (median over frames)"))
    }

    // MARK: 2. implausible pose

    func testPosePlausibilityCheck() throws {
        // The real capture: steady 7 m/s for half a second.
        let t = (0..<31).map { Double($0) / 60 }
        let runaway = try XCTUnwrap(checkPosePlausibility(timestamps: t, positions: t.map { Vec3(1, 2, 7 * $0) }))
        XCTAssertTrue(runaway.implausible)
        XCTAssertEqual(runaway.pathLength, 3.5, accuracy: 1e-9)
        XCTAssertEqual(runaway.duration, 0.5, accuracy: 1e-9)
        XCTAssertEqual(runaway.speed, 7, accuracy: 1e-9)
        XCTAssertEqual(CaptureLimits.maxPlausibleCameraSpeed, 0.5)

        // A hand drifting 5 cm in a second is fine; just over the limit is not.
        let t60 = (0..<61).map { Double($0) / 60 }
        XCTAssertEqual(checkPosePlausibility(timestamps: t60, positions: t60.map { Vec3(0.05 * $0, 0, 0) })?.implausible, false)
        XCTAssertEqual(checkPosePlausibility(timestamps: t60, positions: t60.map { Vec3(0.45 * $0, 0, 0) })?.implausible, false)
        XCTAssertEqual(checkPosePlausibility(timestamps: t60, positions: t60.map { Vec3(0.55 * $0, 0, 0) })?.implausible, true)
        // One jump to somewhere else and it stays there.
        XCTAssertEqual(checkPosePlausibility(timestamps: t60, positions: t60.map { Vec3($0 > 0.5 ? 1 : 0, 0, 0) })?.implausible, true)

        // Tracker jitter of 6 mm per frame adds up to a long raw path, but is not travel.
        var rng = SeededRNG(seed: 5)
        let jitter = t60.map { _ in Vec3(rng.gaussian(), rng.gaussian(), rng.gaussian()) * 0.006 }
        let j = try XCTUnwrap(checkPosePlausibility(timestamps: t60, positions: jitter))
        XCTAssertGreaterThan(j.rawPathLength / j.duration, 0.5)
        XCTAssertLessThan(j.speed, 0.25)
        XCTAssertFalse(j.implausible)
        // Two frames a few millimetres apart are not judged a runaway, whatever the speed.
        XCTAssertEqual(checkPosePlausibility(timestamps: [0, 1.0 / 60], positions: [.zero, Vec3(0.012, 0, 0)])?.implausible, false)
        // Nothing to judge.
        XCTAssertNil(checkPosePlausibility(timestamps: [1], positions: [.zero]))
        XCTAssertNil(checkPosePlausibility(timestamps: [1, 1], positions: [.zero, Vec3(1, 0, 0)]))

        // The synthetic generator's worst tracking error stays plausible.
        var cfg = smallStillConfig()
        cfg.depthWidth = 16; cfg.depthHeight = 12; cfg.frameCount = 60
        cfg.poseErrorTranslationSigma = 0.006; cfg.poseErrorRotationSigmaDeg = 0.6
        let cap = makeSyntheticCapture(cfg)
        XCTAssertEqual(checkPosePlausibility(timestamps: cap.manifest.depthFrames.map { $0.timestamp },
                                             positions: cap.reportedPoses.map { $0.t })?.implausible, false)
    }

    /// Letter in thirds, 24 frames, 3 mm noise, ordinary hand shake. `runaway` reports a
    /// pose that leaves at 3.5 m/s with tracking "normal"; `good` reports the true pose.
    private static let trifold = Result { () throws -> (good: Run, runaway: Run) in
        var cfg = smallStillConfig()
        cfg.noiseSigma = 0.003; cfg.frameCount = 24; cfg.seed = 92
        let good = try Run(cfg)
        cfg.poseDriftPerFrame = Vec3(0.03, 0.01, 0.05)
        return (good, try Run(cfg))
    }

    func testImplausiblePoseIsReportedAndNotTrusted() throws {
        let (good, bad) = try Self.trifold.get()
        let r = bad.result.report
        XCTAssertTrue(r.poseImplausible)
        XCTAssertTrue(r.hasPose)
        let pc = try XCTUnwrap(r.poseCheck)
        XCTAssertEqual(pc.durationS, 23.0 / 60, accuracy: 1e-3)
        XCTAssertEqual(pc.pathM, 23 * 0.0592, accuracy: 0.03)
        XCTAssertGreaterThan(pc.speedMS, 3)

        let text = renderTextReport(r)
        let line = String(format: "tracking implausible: camera reported moving %.2f m in %.2f s", pc.pathM, pc.durationS)
        XCTAssertTrue(text.contains(line), text)
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        XCTAssertLessThan(try XCTUnwrap(lines.firstIndex { $0.contains("tracking implausible") }), 4, "must be at the top")
        XCTAssertTrue(text.contains("Stacking with tracked pose cannot be assessed for this capture"))
        XCTAssertTrue(text.contains("pose: yes, not trusted"))
        XCTAssertTrue(try json(r).contains("\"poseImplausible\":true"))

        // Nothing is reported as stacked with tracked pose, or as fine-aligned from it.
        XCTAssertNil(r.stackedFitTracked)
        XCTAssertNil(r.stackedFitAligned)
        XCTAssertNil(r.cellScatterTrackedMM)
        XCTAssertNil(r.cellScatterAlignedMM)
        XCTAssertNil(bad.result.trackedFit)
        XCTAssertFalse(text.contains("as tracked"))
        XCTAssertFalse(text.contains("Tier-2 fit, stacked with fine alignment"))
        XCTAssertTrue(r.frames.allSatisfy { $0.rmsToModelTrackedMM == nil })

        // Single-frame results are all there, and the same as with a good pose (noise
        // needs no pose; the first frame's fit is the same shape in any coordinates).
        let g = good.result.report
        XCTAssertEqual(r.framesWithoutFigures, 0)
        XCTAssertEqual(r.frames.count, 24)
        XCTAssertEqual(try XCTUnwrap(r.medianPixelNoiseMM), try XCTUnwrap(g.medianPixelNoiseMM), accuracy: 0.15)
        XCTAssertEqual(try XCTUnwrap(r.medianPlaneRmsMM), try XCTUnwrap(g.medianPlaneRmsMM), accuracy: 1.0)
        XCTAssertGreaterThan(try XCTUnwrap(r.medianPixelNoiseMM), 2)
        XCTAssertEqual(r.singleFrameFit?.panels, 3)
        XCTAssertEqual(try XCTUnwrap(r.singleFrameFit).rmsMM, try XCTUnwrap(g.singleFrameFit).rmsMM, accuracy: 0.05)

        // The control: a believable pose is used as before.
        XCTAssertFalse(g.poseImplausible)
        XCTAssertFalse(g.poseFreeAlignment)
        XCTAssertNotNil(g.stackedFitTracked)
        XCTAssertNotNil(g.stackedFitAligned)
        XCTAssertNil(g.stackedFitPoseFree)
        XCTAssertNil(g.cellScatterPoseFreeMM)
        XCTAssertFalse(renderTextReport(g).contains("implausible"))
        XCTAssertTrue(try json(g).contains("\"poseImplausible\":false"))
    }

    /// Pose-free alignment: with the tracked pose thrown away, registering each frame to
    /// the first from depth alone gets close to what a perfect pose gives.
    func testPoseFreeAlignmentStacksWithoutTrackedPose() throws {
        let (good, bad) = try Self.trifold.get()
        let r = bad.result.report, g = good.result.report
        XCTAssertTrue(r.poseFreeAlignment)
        XCTAssertTrue(bad.result.poseFree)
        let fit = try XCTUnwrap(r.stackedFitPoseFree)
        XCTAssertEqual(fit.panels, 3)
        let text = renderTextReport(r)
        XCTAssertTrue(text.contains("stacked by pose-free alignment"))
        XCTAssertTrue(text.contains("after pose-free alignment"))
        XCTAssertTrue(r.notes.contains { $0.contains("pose-free alignment") })

        // One reading's scatter comes back to the sensor noise, as with a good pose.
        let scatter = try XCTUnwrap(r.cellScatterPoseFreeMM)
        let reference = try XCTUnwrap(g.cellScatterAlignedMM)
        print("one-reading scatter mm: pose-free \(scatter), good pose aligned \(reference)")
        XCTAssertLessThan(scatter, reference * 1.15)
        // Every frame was registered, by about the hand shake and no more.
        let shifts = r.frames.compactMap { $0.alignShiftMM }
        XCTAssertEqual(shifts.count, 24)
        XCTAssertLessThan(median(shifts), 8, "median motion found \(median(shifts)) mm")
        XCTAssertTrue(r.frames.allSatisfy { $0.rmsToModelAlignedMM != nil })

        // Against the true sheet. The pose-free world is the first frame's camera space.
        let toWorld = bad.cap.truePoses[0]
        let still = bad.cap.manifest.stills[0]
        let truth = compareWithTruth(
            fit: try XCTUnwrap(bad.result.alignedFit).transformed(by: toWorld * bad.result.pageFrame.localToWorld),
            sheet: bad.cap.sheet, stillPoseTrue: bad.cap.stillTruePose,
            stillPoseUsed: toWorld * bad.result.worldToCamera(for: still).inverseRigid)
        let ref = try good.truth(good.result.alignedFit, aligned: true)
        print("pose-free: angle error \(truth.maxAngleErrorDeg) deg (good pose \(ref.maxAngleErrorDeg)), crease \(mm(truth.maxCreaseError)) (\(mm(ref.maxCreaseError))), lines \(mm(truth.lineStraightness!)) (\(mm(ref.lineStraightness!)))")
        XCTAssertTrue(truth.panelCountCorrect)
        XCTAssertLessThan(truth.maxAngleErrorDeg, 0.5)
        XCTAssertLessThan(truth.maxCreaseError, 0.003)
        XCTAssertLessThan(truth.maxPanelWidthError, 0.001)
        XCTAssertLessThan(try XCTUnwrap(truth.lineStraightness), 0.001)
    }

    func testPoseFreeStackingCurveIsLabelledAsSuch() throws {
        var cfg = flatConfig(frames: 6, seed: 93)
        cfg.poseDriftPerFrame = Vec3(0.05, 0, 0.05)
        let cap = makeSyntheticCapture(cfg)
        let r = try analyze(manifest: cap.manifest, depth: { cap.depthMaps[$0.index] }).report
        XCTAssertTrue(r.poseImplausible)
        XCTAssertEqual(r.stackingCurve.map { $0.frames }, [1, 4, 6])
        for p in r.stackingCurve {
            XCTAssertNil(p.cellRmsTrackedMM); XCTAssertNil(p.cellRmsAlignedMM)
            XCTAssertNil(p.sampleRmsTrackedMM); XCTAssertNil(p.sampleRmsAlignedMM)
            XCTAssertEqual(try XCTUnwrap(p.sampleRmsPoseFreeMM), 3.0, accuracy: 0.4)
        }
        let cells = try r.stackingCurve.map { try XCTUnwrap($0.cellRmsPoseFreeMM) }
        XCTAssertLessThan(cells[2], cells[0] * 0.6, "stacking six frames should cut the noise")
        let text = renderTextReport(r)
        XCTAssertTrue(text.contains("Stacking curve, pose-free alignment"))
        XCTAssertFalse(text.contains("stacked: tracked"))

        // Two frames cannot be aligned without pose: nothing is stacked, and it says so.
        var two = cap.manifest
        two.depthFrames = Array(two.depthFrames.prefix(2))
        two.depthFrames[1].cameraToWorld![3] += 1
        let t = try analyze(manifest: two, options: options(), depth: { cap.depthMaps[$0.index] }).report
        XCTAssertTrue(t.poseImplausible)
        XCTAssertFalse(t.poseFreeAlignment)
        XCTAssertNil(t.stackedFitTracked); XCTAssertNil(t.stackedFitPoseFree)
        XCTAssertNotNil(t.singleFrameFit)
        XCTAssertNotNil(t.medianPlaneRmsMM)
    }

    // MARK: 3. too close, too far

    func testDistanceOutsideTheReliableRangeIsCalledOut() throws {
        XCTAssertEqual(CaptureLimits.minReliableDistance, 0.25)
        XCTAssertEqual(CaptureLimits.maxReliableDistance, 0.6)
        for (distance, expect) in [(0.18, "PAGE TOO CLOSE"), (0.35, nil), (0.75, "PAGE TOO FAR")] as [(Double, String?)] {
            var cfg = flatConfig(frames: 3, seed: 94)
            cfg.distance = distance
            let cap = makeSyntheticCapture(cfg)
            let r = try analyze(manifest: cap.manifest, options: options(), depth: { cap.depthMaps[$0.index] }).report
            let pd = try XCTUnwrap(r.pageDepth)
            XCTAssertEqual(pd.medianDistanceM, distance, accuracy: 0.01)
            XCTAssertEqual(pd.frames, 3)
            let text = renderTextReport(r)
            XCTAssertTrue(text.contains(String(format: "page distance: %.1f cm", pd.medianDistanceM * 100)), text)
            XCTAssertEqual(r.distanceUnreliable, expect != nil, "at \(distance) m")
            XCTAssertEqual(text.contains("NOT REPRESENTATIVE"), expect != nil)
            XCTAssertEqual(r.notes.contains { $0.contains("LiDAR depth is unreliable") }, expect != nil)
            if let e = expect {
                XCTAssertTrue(text.contains(e), text)
                let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
                XCTAssertLessThan(try XCTUnwrap(lines.firstIndex { $0.contains(e) }), 4, "must be at the top")
            } else {
                XCTAssertFalse(text.contains("PAGE TOO"))
            }
            XCTAssertTrue(try json(r).contains("\"distanceUnreliable\":\(expect != nil)"))
        }
    }

    // MARK: 4. depth jumps between frames

    func testPerFrameMeanDepthAndItsSpreadAreReported() throws {
        var cfg = flatConfig(frames: 6, seed: 95)
        cfg.shakeTranslationSigma = 0; cfg.shakeRotationSigmaDeg = 0   // a tripod: any change is the depth's
        let cap = makeSyntheticCapture(cfg)
        let steady = try analyze(manifest: cap.manifest, options: options(), depth: { cap.depthMaps[$0.index] }).report
        let sd = try XCTUnwrap(steady.pageDepth)
        XCTAssertLessThan(sd.spreadMM, 0.3)
        XCTAssertFalse(steady.depthUnstable)
        XCTAssertFalse(renderTextReport(steady).contains("depth jumps"))
        XCTAssertEqual(try XCTUnwrap(steady.frames[0].meanDepthMM), 350, accuracy: 8)

        // The whole depth map reads further away by a different amount in each frame.
        let offsetsMM: [Float] = [0, 5, 12, 27, 20, 8]
        let maps = (0..<6).map { f in cap.depthMaps[f].map { $0 > 0 ? $0 + offsetsMM[f] / 1000 : $0 } }
        let r = try analyze(manifest: cap.manifest, options: options(), depth: { maps[$0.index] }).report
        let base = try XCTUnwrap(steady.frames[0].meanDepthMM)
        for (f, off) in offsetsMM.enumerated() {
            XCTAssertEqual(try XCTUnwrap(r.frames[f].meanDepthMM), base + Double(off), accuracy: 0.3, "frame \(f)")
        }
        let pd = try XCTUnwrap(r.pageDepth)
        XCTAssertEqual(pd.spreadMM, 27, accuracy: 0.4)
        XCTAssertEqual(pd.maxMM - pd.minMM, pd.spreadMM, accuracy: 1e-6)
        XCTAssertEqual(pd.maxStepMM, 15, accuracy: 0.4)
        XCTAssertTrue(r.depthUnstable, "27 mm at 35 cm is over 5 % of the distance")
        let text = renderTextReport(r)
        XCTAssertTrue(text.contains(String(format: "mean page depth per frame: %.1f to %.1f mm", pd.minMM, pd.maxMM)), text)
        XCTAssertTrue(text.contains("depth jumps"))
        XCTAssertTrue(text.contains("per frame, mm: "))
        XCTAssertTrue(r.notes.contains { $0.contains("Mean page depth ranged") })
        XCTAssertTrue(try json(r).contains("\"depthUnstable\":true"))

        // Ordinary hand shake is not a depth jump.
        let shaky = makeSyntheticCapture(flatConfig(frames: 12, seed: 96))
        let s = try analyze(manifest: shaky.manifest, options: options(), depth: { shaky.depthMaps[$0.index] }).report
        XCTAssertFalse(s.depthUnstable)
        XCTAssertGreaterThan(try XCTUnwrap(s.pageDepth).spreadMM, 0.5)
    }

    // MARK: 5. new optional extras from the app

    func testStatsAndStillsModeAreToleratedAndIgnored() throws {
        func manifest(_ extras: String) throws -> CaptureManifest {
            try CaptureManifest.decode(from: Data("""
                {"formatVersion": 1, "source": "arkit", "label": "x", \(extras) "depthFrames": [], "stills": []}
                """.utf8))
        }
        let m = try manifest("""
            "stats": {"medianCenterDepthMeters": 0.176, "cameraPathMeters": 3.53, "burstDurationSeconds": 0.5, "later": {}},
            "settings": {"stillsMode": "burst", "smoothedDepth": false},
            """)
        XCTAssertEqual(m.stats?.medianCenterDepthMeters, 0.176)
        XCTAssertEqual(m.stats?.cameraPathMeters, 3.53)
        XCTAssertEqual(m.stats?.burstDurationSeconds, 0.5)
        XCTAssertEqual(m.settings?.stillsMode, "burst")
        XCTAssertEqual(m.settings?.smoothedDepth, false)
        XCTAssertEqual(try CaptureManifest.decode(from: m.encoded()), m)

        // Any other shape must not stop the capture from loading.
        let odd = try manifest("""
            "stats": {"medianCenterDepthMeters": "near", "cameraPathMeters": null},
            "settings": {"stillsMode": 2, "smoothedDepth": true},
            """)
        XCTAssertNil(odd.stats?.medianCenterDepthMeters)
        XCTAssertNil(odd.stats?.cameraPathMeters)
        XCTAssertNil(odd.settings?.stillsMode)
        XCTAssertEqual(odd.settings?.smoothedDepth, true)
        XCTAssertNil(try manifest("\"stats\": [1, 2],").stats)
        XCTAssertNil(try manifest("\"stats\": \"none\", \"settings\": {\"stillsMode\": {\"a\": 1}},").settings?.stillsMode)
        XCTAssertNil(try manifest("").stats)
        XCTAssertFalse(String(decoding: try manifest("").encoded(), as: UTF8.self).contains("stats"))

        // The app's figures are not used: the analysis is the same with absurd ones.
        let cap = makeSyntheticCapture(flatConfig(frames: 3, seed: 97))
        var withStats = cap.manifest
        withStats.stats = CaptureStats(medianCenterDepthMeters: 9, cameraPathMeters: 99, burstDurationSeconds: 0.01)
        withStats.settings = CaptureSettings(stillsMode: "whatever")
        let a = try analyze(manifest: cap.manifest, options: options(), depth: { cap.depthMaps[$0.index] }).report
        let b = try analyze(manifest: withStats, options: options(), depth: { cap.depthMaps[$0.index] }).report
        XCTAssertEqual(renderTextReport(a), renderTextReport(b))
        XCTAssertFalse(b.poseImplausible)
        XCTAssertFalse(b.distanceUnreliable)
    }
}
