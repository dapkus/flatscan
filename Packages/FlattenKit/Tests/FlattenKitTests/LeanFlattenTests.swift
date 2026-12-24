import Foundation
import XCTest
import FlattenKit

/// `flattenCapture`, the path the phone app runs: one capture and one photo in, the
/// flattened picture and the single-plane picture out, with warnings instead of errors.
final class LeanFlattenTests: XCTestCase {
    /// The capture as AVFoundation would record it: no pose anywhere.
    private func withoutPose(_ manifest: CaptureManifest) -> CaptureManifest {
        var m = manifest
        m.source = "avfoundation"
        for i in m.depthFrames.indices {
            m.depthFrames[i].cameraToWorld = nil
            m.depthFrames[i].trackingState = "none"
        }
        for i in m.stills.indices { m.stills[i].cameraToWorld = nil }
        return m
    }

    func testTrifoldBurstComesOutStraightAndTheSinglePlaneVersionBent() throws {
        var cfg = SyntheticConfig()
        cfg.noiseSigma = 0.003; cfg.frameCount = 12; cfg.seed = 71
        cfg.tiltDeg = 18                      // an oblique view makes folds bend lines visibly
        cfg.stillWidth = 1008; cfg.stillHeight = 756
        let cap = makeSyntheticCapture(cfg)
        let photo = try XCTUnwrap(cap.still)
        var options = FlattenOptions()
        options.dpi = 100
        // This test is of the path without edge finding: the region comes from depth
        // alone. PageEdgeTests runs the same scene with the edges looked for.
        options.findEdges = false
        var stages: [String] = []
        let maps = cap.depthMaps
        let r = try flattenCapture(manifest: cap.manifest, still: photo, stillIndex: 0, options: options,
                                   progress: { stages.append($0) }, depth: { maps[$0.index] })
        let s = r.summary
        print("lean: \(s.plainWords)")
        print("lean timings: \(s.timings)")

        XCTAssertEqual(s.poseMode, .tracked)
        XCTAssertTrue(s.stillPoseTracked)
        XCTAssertEqual(s.framesUsed, 12)
        XCTAssertEqual(s.frameCount, 12)
        XCTAssertEqual(s.panelCount, 3)
        XCTAssertEqual(s.creases.count, 2)
        XCTAssertEqual(s.creases.map { abs($0.foldAngleDeg) }.max() ?? 0, 30, accuracy: 1)
        XCTAssertEqual(s.creases.map { abs($0.foldAngleDeg) }.min() ?? 0, 30, accuracy: 1)
        XCTAssertLessThan(s.creases[0].foldAngleDeg * s.creases[1].foldAngleDeg, 0, "one valley, one mountain")
        XCTAssertEqual(abs(s.creases[1].positionMM - s.creases[0].positionMM), 279.4 / 3, accuracy: 1.5)
        XCTAssertEqual(try XCTUnwrap(s.medianPageDistanceM), 0.35, accuracy: 0.02)
        // The photo's own resolution on the page: focal length over distance. Here the photo is
        // small and gives far less than the picture's scale, and that is what is claimed.
        let focal = try XCTUnwrap(Intrinsics(rowMajor: try XCTUnwrap(cap.manifest.stills.first).intrinsics))
        let photoDPI = try XCTUnwrap(s.photoDPI)
        XCTAssertEqual(photoDPI, 0.5 * (focal.fx + focal.fy) / (try XCTUnwrap(s.medianPageDistanceM)) * 0.0254, accuracy: 0.5)
        XCTAssertEqual(try XCTUnwrap(s.realDPI), min(s.dpi, photoDPI))
        XCTAssertEqual(s.residualRmsMM, 3.0 / 12.0.squareRoot(), accuracy: 0.6)
        // The sheet departs from one plane by centimetres; the fold model takes that up.
        XCTAssertGreaterThan(try XCTUnwrap(s.singlePlaneRmsMM), 5 * s.residualRmsMM)
        XCTAssertTrue(s.warnings.isEmpty, "\(s.warnings)")
        XCTAssertTrue(s.notes.contains { $0.contains("depth alone") })
        XCTAssertFalse(s.notes.contains { $0.contains("reaches the edge") })
        XCTAssertTrue(s.plainWords.hasPrefix("3 panels; folds of 30° and 30°; phone 14 in (35 cm) from the page; 12 readings stacked; fit error "),
                      s.plainWords)
        XCTAssertEqual(stages.first, "reading depth")
        XCTAssertEqual(stages.last, "making the plain version")
        XCTAssertGreaterThan(s.timings.total, 0)
        XCTAssertEqual(s.timings.total, s.timings.load + s.timings.region + s.timings.points + s.timings.align
                       + s.timings.fit + s.timings.flatten + s.timings.plain, accuracy: 0.05)

        // Size: the sheet (Letter, long side across the creases) less the 6 mm rim the fit
        // leaves out, plus the 12 mm margin, at the DPI asked for. Sensor orientation kept.
        XCTAssertEqual(s.dpi, 100)
        XCTAssertEqual(s.widthPixels, r.flattened.width)
        XCTAssertEqual(s.heightPixels, r.flattened.height)
        XCTAssertEqual(s.widthMM, 279.4 - 12 + 24, accuracy: 6)
        XCTAssertEqual(s.heightMM, 215.9 - 12 + 24, accuracy: 6)
        XCTAssertEqual(Double(s.widthPixels) / s.widthMM * 25.4, 100, accuracy: 0.01)

        // The pictures themselves. Lines of constant t run across both folds.
        let used = r.worldToCamera.inverseRigid
        let across = measureLines(family: 0, at: [0.05, 0.11, 0.17], cap: cap, model: r.model,
                                  cameraToWorldUsed: used, flat: r.flattened, layout: r.layout)
        let along = measureLines(family: 1, at: [0.04, 0.14, 0.24], cap: cap, model: r.model,
                                 cameraToWorldUsed: used, flat: r.flattened, layout: r.layout)
        XCTAssertGreaterThan(across.samples, 60)
        XCTAssertGreaterThan(along.samples, 45)
        XCTAssertLessThan(across.straightness, 0.0004)
        XCTAssertLessThan(along.straightness, 0.0004)
        XCTAssertEqual(abs(across.positions[2] - across.positions[0]), 0.120, accuracy: 0.0012)

        let plain = try XCTUnwrap(r.plain)
        let plainLayout = try XCTUnwrap(r.plainLayout)
        let plainModel = try XCTUnwrap(r.plainModel)
        XCTAssertEqual(plainModel.panelCount, 1)
        XCTAssertEqual(plainLayout.pixelsPerMeter, r.layout.pixelsPerMeter)
        XCTAssertEqual(s.plainWidthPixels, plain.width)
        // Same way up and about the same size: the two can be flipped between.
        XCTAssertEqual(plainLayout.sAlongX, r.layout.sAlongX)
        XCTAssertEqual(plainLayout.sSign, r.layout.sSign)
        XCTAssertEqual(plainLayout.tSign, r.layout.tSign)
        XCTAssertEqual(Double(plain.width), Double(r.flattened.width), accuracy: 0.08 * Double(r.flattened.width))
        // (The picture now keeps the photo's orientation, a few degrees off the creases here,
        // and the box that takes in the same view on the one plane is a little taller for it.)
        XCTAssertEqual(Double(plain.height), Double(r.flattened.height), accuracy: 0.15 * Double(r.flattened.height))
        let bent = measureLines(family: 0, at: [0.05, 0.11, 0.17], cap: cap, model: plainModel,
                                cameraToWorldUsed: used, flat: plain, layout: plainLayout)
        print("lean: lines across folds straight to \(mm(across.straightness)) flattened, bent by \(mm(bent.straightness)) through one plane")
        XCTAssertGreaterThan(bent.samples, 60)
        XCTAssertGreaterThan(bent.straightness, 0.0015)
        XCTAssertGreaterThan(bent.straightness, 5 * across.straightness)

        // flatten.json round trip.
        let back = try JSONDecoder().decode(FlattenSummary.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back, s)

        // Turned upright for saving, as the app does for a phone held in portrait.
        let turned = s.turnedClockwise()
        let upright = r.flattened.rotatedClockwise()
        XCTAssertEqual(turned.quarterTurnsClockwise, 1)
        XCTAssertEqual(turned.widthPixels, upright.width)
        XCTAssertEqual(turned.heightPixels, upright.height)
        XCTAssertEqual(turned.widthMM, s.heightMM)
        XCTAssertEqual(turned.plainHeightPixels, plain.width)
        let saved = r.saved(quarterTurnsClockwise: 1)
        XCTAssertEqual(saved.flattened, upright)
        XCTAssertEqual(saved.plain, plain.rotatedClockwise())
        XCTAssertEqual(saved.summary, turned)
        XCTAssertEqual(r.saved(quarterTurnsClockwise: 4).flattened, r.flattened)
        XCTAssertEqual(r.saved(quarterTurnsClockwise: 0).summary, s)
    }

    func testQuarterTurnClockwise() throws {
        // 3 wide, 2 high:  a b c      turned:  d a
        //                  d e f               e b
        //                                      f c
        var img = RGB8Image(width: 3, height: 2)
        for (i, v) in [UInt8]([10, 20, 30, 40, 50, 60]).enumerated() { img.setPixel(i % 3, i / 3, (v, v + 1, v + 2)) }
        let t = img.rotatedClockwise()
        XCTAssertEqual(t.width, 2)
        XCTAssertEqual(t.height, 3)
        XCTAssertEqual([t.pixel(0, 0).0, t.pixel(1, 0).0, t.pixel(0, 1).0, t.pixel(1, 1).0, t.pixel(0, 2).0, t.pixel(1, 2).0],
                       [40, 10, 50, 20, 60, 30])
        XCTAssertEqual(t.pixel(1, 2).2, 32)
        XCTAssertEqual(img.rotatedClockwise().rotatedClockwise().rotatedClockwise().rotatedClockwise(), img)
    }

    func testCaptureWithoutPoseUsesThePhotosOwnDepthFrame() throws {
        // One photo with its depth map, as AVFoundation gives: nothing to stack.
        var cfg = SyntheticConfig()
        cfg.noiseSigma = 0.002; cfg.frameCount = 1; cfg.seed = 73
        cfg.tiltDeg = 18
        cfg.stillWidth = 504; cfg.stillHeight = 378
        let cap = makeSyntheticCapture(cfg)
        let photo = try XCTUnwrap(cap.still)
        var options = FlattenOptions()
        options.dpi = 60

        // Through a folder on disk, as the app calls it.
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("flattenkit-lean-\(UInt32.random(in: 0...UInt32.max))")
        defer { try? FileManager.default.removeItem(at: folder) }
        var onDisk = cap
        onDisk.manifest = withoutPose(cap.manifest)
        try onDisk.write(to: folder)
        let r = try flattenCapture(folder: folder, still: photo, stillIndex: 0, options: options)
        let s = r.summary
        XCTAssertEqual(s.poseMode, .singleFrame)
        XCTAssertFalse(s.stillPoseTracked)
        XCTAssertEqual(s.framesUsed, 1)
        XCTAssertEqual(s.panelCount, 3)
        // The photo and its depth map share one exposure: nothing is assumed, nothing to warn of.
        XCTAssertTrue(s.warnings.isEmpty, "\(s.warnings)")
        XCTAssertTrue(s.plainWords.contains("1 reading, not stacked"), s.plainWords)
        XCTAssertEqual(r.worldToCamera, .identity)
        let straight = geometricStraightness(cap: cap, model: r.model, cameraToWorldUsed: r.worldToCamera.inverseRigid)
        let bent = geometricStraightness(cap: cap, model: try XCTUnwrap(r.plainModel),
                                         cameraToWorldUsed: r.worldToCamera.inverseRigid)
        print("lean, one pose-less frame: lines straight to \(mm(straight)); through one plane \(mm(bent))")
        XCTAssertLessThan(straight, 0.0006)
        XCTAssertGreaterThan(bent, 0.0015)
        XCTAssertThrowsError(try flattenCapture(folder: folder, still: photo, stillIndex: 7)) {
            XCTAssertEqual("\($0)", "the capture has no photo number 7")
        }

        // Several photos without pose: lined up from depth alone, around the photo's own frame.
        cfg.frameCount = 5; cfg.stillFrame = 3; cfg.seed = 74
        cfg.stillWidth = 64; cfg.stillHeight = 48
        let burst = makeSyntheticCapture(cfg)
        let maps = burst.depthMaps
        options.dpi = 20
        let b = try flattenCapture(manifest: withoutPose(burst.manifest), still: try XCTUnwrap(burst.still),
                                   options: options, depth: { maps[$0.index] })
        XCTAssertEqual(b.summary.poseMode, .poseFree)
        XCTAssertEqual(b.summary.framesUsed, 5)
        XCTAssertEqual(b.summary.panelCount, 3)
        XCTAssertTrue(b.summary.warnings.isEmpty, "\(b.summary.warnings)")
        XCTAssertTrue(b.summary.notes.contains { $0.contains("no motion tracking") })
        let stacked = geometricStraightness(cap: burst, model: b.model, cameraToWorldUsed: b.worldToCamera.inverseRigid)
        print("lean, five pose-less frames: lines straight to \(mm(stacked))")
        XCTAssertLessThan(stacked, 0.0006)

        // Two are too few to line up without pose: the one nearest the photo is used.
        cfg.frameCount = 2; cfg.stillFrame = 1
        let pair = makeSyntheticCapture(cfg)
        let pairMaps = pair.depthMaps
        let p = try flattenCapture(manifest: withoutPose(pair.manifest), still: try XCTUnwrap(pair.still),
                                   options: options, depth: { pairMaps[$0.index] })
        XCTAssertEqual(p.summary.poseMode, .singleFrame)
        XCTAssertEqual(p.summary.framesUsed, 1)
        XCTAssertEqual(p.worldToCamera, .identity, "the photo's own frame is the reference")
    }

    func testDoubtfulCapturesGiveWarningsNotErrors() throws {
        var options = FlattenOptions()
        options.dpi = 20

        // Runaway tracking, as on the aircraft: ignored, said so, and still flattened.
        var cfg = smallStillConfig()
        cfg.noiseSigma = 0.003; cfg.frameCount = 12; cfg.seed = 92
        cfg.poseDriftPerFrame = Vec3(0.03, 0.01, 0.05)
        let cap = makeSyntheticCapture(cfg)
        let maps = cap.depthMaps
        let r = try flattenCapture(manifest: cap.manifest, still: try XCTUnwrap(cap.still), options: options,
                                   depth: { maps[$0.index] })
        XCTAssertEqual(r.summary.poseMode, .poseFree)
        XCTAssertFalse(r.summary.stillPoseTracked)
        XCTAssertEqual(r.summary.framesUsed, 12)
        XCTAssertEqual(r.summary.panelCount, 3)
        XCTAssertEqual(r.summary.warnings.count, 1, "\(r.summary.warnings)")
        XCTAssertTrue(r.summary.warnings[0].contains("Motion tracking was not believable"), r.summary.warnings[0])
        let straight = geometricStraightness(cap: cap, model: r.model, cameraToWorldUsed: r.worldToCamera.inverseRigid)
        print("lean, runaway pose: lines straight to \(mm(straight))")
        XCTAssertLessThan(straight, 0.001)

        // The page lifts 5 mm half-way through: the burst is not stacked.
        cfg = smallStillConfig()
        cfg.noiseSigma = 0.003; cfg.frameCount = 16; cfg.seed = 61
        cfg.moveAtFrame = 8; cfg.moveLift = 0.005
        let moved = makeSyntheticCapture(cfg)
        let movedMaps = moved.depthMaps
        let m = try flattenCapture(manifest: moved.manifest, still: try XCTUnwrap(moved.still), options: options,
                                   depth: { movedMaps[$0.index] })
        // Only readings from one side of the lift are used: the photo's own and its neighbours.
        XCTAssertLessThanOrEqual(m.summary.framesUsed, 8)
        XCTAssertTrue(m.summary.stillPoseTracked)
        XCTAssertTrue(m.summary.warnings.contains { $0.contains("moved during the capture") }, "\(m.summary.warnings)")

        // Too close, and the sheet runs off the depth image.
        cfg = smallStillConfig()
        cfg.noiseSigma = 0.002; cfg.frameCount = 1; cfg.distance = 0.18; cfg.seed = 93
        let near = makeSyntheticCapture(cfg)
        let nearMaps = near.depthMaps
        let n = try flattenCapture(manifest: near.manifest, still: try XCTUnwrap(near.still), options: options,
                                   depth: { nearMaps[$0.index] })
        XCTAssertTrue(n.summary.warnings.contains { $0.contains("18 cm (7 in)") && $0.contains("unreliable under 25 cm") },
                      "\(n.summary.warnings)")
        XCTAssertTrue(n.summary.notes.contains { $0.contains("reaches the edge of the depth image") })
        XCTAssertEqual(n.summary.poseMode, .singleFrame)
        XCTAssertTrue(n.summary.stillPoseTracked)

        // A huge region is drawn at a lower DPI rather than as a huge picture.
        options.dpi = 150
        options.maxOutputPixels = 50_000
        let capped = try flattenCapture(manifest: near.manifest, still: try XCTUnwrap(near.still), options: options,
                                        depth: { nearMaps[$0.index] })
        XCTAssertLessThanOrEqual(capped.flattened.width * capped.flattened.height, 50_000)
        XCTAssertLessThan(capped.summary.dpi, 150)
        XCTAssertTrue(capped.summary.notes.contains { $0.contains("DPI instead of 150") })

        // Nothing to show is an error.
        var empty = near.manifest
        empty.depthFrames = []
        XCTAssertThrowsError(try flattenCapture(manifest: empty, still: try XCTUnwrap(near.still),
                                                depth: { nearMaps[$0.index] }))
    }
}
