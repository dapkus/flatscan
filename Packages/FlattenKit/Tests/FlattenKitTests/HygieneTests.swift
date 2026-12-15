import XCTest
import FlattenKit

/// Things real ARKit captures do that the synthetic generator does not: repeated depth
/// maps, frames with poor tracking, and the optional `settings` / `warnings` extras.
final class RealCaptureHygieneTests: XCTestCase {
    private func burst(frames: Int, seed: UInt64) -> SyntheticCapture {
        var cfg = smallStillConfig()
        cfg.frameCount = frames; cfg.noiseSigma = 0.003; cfg.seed = seed
        return makeSyntheticCapture(cfg)
    }
    private func options() -> AnalysisOptions {
        var o = AnalysisOptions()
        o.computeCurve = false
        return o
    }

    // MARK: repeated depth maps

    func testRepeatedDepthMapsAreDroppedBeforeStacking() throws {
        let cap = burst(frames: 8, seed: 81)
        var maps = cap.depthMaps
        maps[2][0] = .nan            // a NaN must not stop two maps from comparing equal
        // Which original frame each recorded frame repeats: 4 repeats among 12 frames.
        let sourceOf = [0, 0, 1, 2, 2, 2, 3, 4, 5, 5, 6, 7]
        var manifest = cap.manifest
        manifest.depthFrames = sourceOf.enumerated().map { i, src in
            var r = cap.manifest.depthFrames[src]
            r.index = i
            r.timestamp = Double(i) / 60
            return r
        }
        let withRepeats = try analyze(manifest: manifest, options: options(), depth: { maps[sourceOf[$0.index]] })
        let r = withRepeats.report
        XCTAssertEqual(r.frameCount, 12)
        XCTAssertEqual(r.repeatedFramesDropped, 4)
        XCTAssertEqual(r.framesUsed, 8)
        XCTAssertEqual(r.frames.map { $0.index }, [0, 2, 3, 6, 7, 8, 10, 11])
        XCTAssertTrue(renderTextReport(r).contains("repeated depth maps dropped: 4"))

        // Same answer as the burst without the repeats.
        let clean = try analyze(manifest: cap.manifest, options: options(), depth: { maps[$0.index] }).report
        XCTAssertEqual(clean.repeatedFramesDropped, 0)
        XCTAssertEqual(r.cellScatterTrackedMM, clean.cellScatterTrackedMM)
        XCTAssertEqual(r.stackedFitAligned?.rmsMM, clean.stackedFitAligned?.rmsMM)
        XCTAssertEqual(r.stackedFitAligned?.panels, 3)

        // A map that returns after a different one is a new reading, not a repeat.
        var aba = cap.manifest
        aba.depthFrames = Array(aba.depthFrames.prefix(3))
        let order = [0, 1, 0]
        let abaReport = try analyze(manifest: aba, options: options(), depth: { maps[order[$0.index]] }).report
        XCTAssertEqual(abaReport.repeatedFramesDropped, 0)
    }

    // MARK: tracking state

    func testFramesWithPoorTrackingStayOutOfTheStack() throws {
        let cap = burst(frames: 10, seed: 82)
        let maps = cap.depthMaps
        var manifest = cap.manifest
        // Two frames lose tracking and report a pose 5 cm off.
        for (i, state) in [(3, "limited"), (6, "notAvailable")] {
            manifest.depthFrames[i].trackingState = state
            manifest.depthFrames[i].cameraToWorld![3] += 0.05
        }
        let r = try analyze(manifest: manifest, options: options(), depth: { maps[$0.index] }).report
        XCTAssertEqual(r.framesExcludedForTracking, 2)
        XCTAssertEqual(r.framesUsed, 8)
        XCTAssertEqual(r.frames.count, 10, "excluded frames still get per-frame figures")
        XCTAssertEqual(r.frames.filter { !$0.usedInStack }.map { $0.index }, [3, 6])
        XCTAssertNil(r.frames[3].rmsToModelAlignedMM)
        XCTAssertNotNil(r.frames[4].rmsToModelAlignedMM)
        XCTAssertTrue(renderTextReport(r).contains("left out of the stack for tracking: 2"))

        // Same stack as a burst that never had those frames.
        var without = cap.manifest
        without.depthFrames.removeAll { $0.index == 3 || $0.index == 6 }
        let w = try analyze(manifest: without, options: options(), depth: { maps[$0.index] }).report
        XCTAssertEqual(r.cellScatterAlignedMM, w.cellScatterAlignedMM)
        XCTAssertEqual(r.stackedFitAligned?.rmsMM, w.stackedFitAligned?.rmsMM)

        // If the first frame is the bad one, the page frame comes from the next.
        var firstBad = cap.manifest
        firstBad.depthFrames[0].trackingState = "limited"
        firstBad.depthFrames[0].cameraToWorld![3] += 0.05
        let fb = try analyze(manifest: firstBad, options: options(), depth: { maps[$0.index] }).report
        XCTAssertEqual(fb.framesExcludedForTracking, 1)
        XCTAssertEqual(fb.framesUsed, 9)
        XCTAssertEqual(fb.stackedFitAligned?.panels, 3)
        XCTAssertLessThan(try XCTUnwrap(fb.cellScatterAlignedMM), 4.0)

        // Nothing has normal tracking: fit the first frame, stack nothing.
        var allBad = cap.manifest
        for i in allBad.depthFrames.indices { allBad.depthFrames[i].trackingState = "limited" }
        let ab = try analyze(manifest: allBad, options: options(), depth: { maps[$0.index] }).report
        XCTAssertEqual(ab.framesUsed, 1)
        XCTAssertEqual(ab.framesExcludedForTracking, 10)
        XCTAssertNil(ab.stackedFitTracked)
        XCTAssertNotNil(ab.singleFrameFit)
    }

    func testTrackingStateIsNotJudgedForUntrackedSources() throws {
        let cap = burst(frames: 4, seed: 83)
        let maps = cap.depthMaps
        var manifest = cap.manifest
        manifest.source = "avfoundation"
        for i in manifest.depthFrames.indices { manifest.depthFrames[i].trackingState = "none" }
        let r = try analyze(manifest: manifest, options: options(), depth: { maps[$0.index] }).report
        XCTAssertEqual(r.framesExcludedForTracking, 0)
        XCTAssertEqual(r.framesUsed, 4)
    }

    // MARK: optional extras

    private func manifestJSON(extras: String) -> Data {
        Data("""
        {
          "formatVersion": 1, "source": "arkit", "label": "x", \(extras)
          "depthFrames": [], "stills": []
        }
        """.utf8)
    }

    func testReadsSettingsAndWarningsWhenPresent() throws {
        let m = try CaptureManifest.decode(from: manifestJSON(extras: """
            "settings": {"burstSeconds": 2.5, "smoothedDepth": true, "photoCount": 3,
                         "previewWidth": 480, "videoFormat": "1920x1440@60", "futureKey": [1]},
            "warnings": ["tracking was limited for 4 frames", "low light"],
            """))
        XCTAssertEqual(m.settings?.smoothedDepth, true)
        XCTAssertEqual(m.settings?.burstSeconds, 2.5)
        XCTAssertEqual(m.settings?.photoCount, 3)
        XCTAssertEqual(m.settings?.videoFormat, "1920x1440@60")
        XCTAssertEqual(m.warnings, ["tracking was limited for 4 frames", "low light"])
        XCTAssertEqual(try CaptureManifest.decode(from: m.encoded()), m)
    }

    func testExtrasAreNotNeeded() throws {
        let plain = try CaptureManifest.decode(from: manifestJSON(extras: ""))
        XCTAssertNil(plain.settings)
        XCTAssertEqual(plain.warnings, [])
        XCTAssertFalse(String(decoding: try plain.encoded(), as: UTF8.self).contains("settings"))

        // Extras of an unexpected shape must not stop the capture from loading.
        let odd = try CaptureManifest.decode(from: manifestJSON(extras: """
            "settings": {"smoothedDepth": "yes", "burstSeconds": 2}, "warnings": "none",
            """))
        XCTAssertNil(odd.settings?.smoothedDepth)
        XCTAssertEqual(odd.settings?.burstSeconds, 2)
        XCTAssertEqual(odd.warnings, [])
        let odder = try CaptureManifest.decode(from: manifestJSON(extras: "\"settings\": 3,"))
        XCTAssertNil(odder.settings)
    }

    func testSmoothedDepthAndWarningsReachTheReport() throws {
        let cap = burst(frames: 3, seed: 84)
        let maps = cap.depthMaps
        var manifest = cap.manifest
        let plain = try analyze(manifest: manifest, options: options(), depth: { maps[$0.index] }).report
        XCTAssertNil(plain.smoothedDepth)
        XCTAssertFalse(renderTextReport(plain).contains("NOT VALID"))

        manifest.settings = CaptureSettings(smoothedDepth: true)
        manifest.warnings = ["photo 2 was taken after the burst ended"]
        let r = try analyze(manifest: manifest, options: options(), depth: { maps[$0.index] }).report
        XCTAssertEqual(r.smoothedDepth, true)
        XCTAssertEqual(r.captureWarnings, ["photo 2 was taken after the burst ended"])
        let text = renderTextReport(r)
        XCTAssertTrue(text.contains("SMOOTHED DEPTH"))
        XCTAssertTrue(text.contains("NOT VALID"))
        XCTAssertTrue(text.contains("photo 2 was taken after the burst ended"))
        // Near the top, before any number a reader might copy.
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        XCTAssertLessThan(try XCTUnwrap(lines.firstIndex { $0.contains("SMOOTHED DEPTH") }), 4)

        let json = String(decoding: try JSONEncoder().encode(r), as: UTF8.self)
        XCTAssertTrue(json.contains("\"smoothedDepth\":true"))
        XCTAssertTrue(json.contains("\"repeatedFramesDropped\":0"))
        XCTAssertTrue(json.contains("\"framesExcludedForTracking\":0"))

        manifest.settings = CaptureSettings(smoothedDepth: false)
        let off = try analyze(manifest: manifest, options: options(), depth: { maps[$0.index] }).report
        XCTAssertFalse(renderTextReport(off).contains("NOT VALID"))
    }

    // MARK: pixel-centre switch

    func testPixelCenterOffsetSwitch() throws {
        let ref = Intrinsics(fx: 1450.5, fy: 1451.5, cx: 961.25, cy: 718.75)
        let literal = ref.scaled(fromWidth: 1920, height: 1440, toWidth: 256, height: 192)
        XCTAssertEqual(literal.cx, 961.25 * 256 / 1920, accuracy: 1e-12)   // the doc's rule
        let half = ref.scaled(fromWidth: 1920, height: 1440, toWidth: 256, height: 192, pixelCenterOffset: 0.5)
        XCTAssertEqual(half.cx, (961.25 + 0.5) * 256 / 1920 - 0.5, accuracy: 1e-12)
        XCTAssertEqual(half.cy, (718.75 + 0.5) * 192 / 1440 - 0.5, accuracy: 1e-12)
        XCTAssertEqual(half.fx, literal.fx)
        XCTAssertEqual(literal.cx - half.cx, 0.4333, accuracy: 1e-3)       // the size of the question
        // No change when the raster is the reference size.
        XCTAssertEqual(ref.scaled(fromWidth: 1920, height: 1440, toWidth: 1920, height: 1440, pixelCenterOffset: 0.5), ref)

        // The analyser carries the switch through and reports it.
        let cap = burst(frames: 1, seed: 85)
        let maps = cap.depthMaps
        var o = options()
        o.pixelCenterOffset = 0.5
        let r = try analyze(manifest: cap.manifest, options: o, depth: { maps[$0.index] })
        XCTAssertEqual(r.report.pixelCenterOffset, 0.5)
        XCTAssertEqual(r.pixelCenterOffset, 0.5)
        XCTAssertTrue(renderTextReport(r.report).contains("pixel-centre offset: 0.5"))
    }
}
