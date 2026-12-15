import XCTest
import FlattenKit

/// A page with a gutter (a sharp valley between two ridges, as an opened booklet has)
/// that the depth sensor blurs away, and several photos taken as the phone moves.
final class ParallaxReliefTests: XCTestCase {
    /// Ridges 30 mm either side of a valley 12.7 mm below them; the phone circles at
    /// `sweep`, and four photos are taken a quarter turn apart.
    private func gutter(sweep: Double) -> SyntheticConfig {
        var cfg = SyntheticConfig()
        cfg.sheet.creasePositions = [0.1097, 0.1397, 0.1697]
        cfg.sheet.foldAnglesDeg = [-25, 50, -25]
        cfg.noiseSigma = 0.001; cfg.frameCount = 12; cfg.seed = 71
        cfg.tiltDeg = 4
        cfg.sweepRadius = sweep
        cfg.poseErrorTranslationSigma = 0.0005   // more, and the sparse search slips a square of the 10 mm grid
        cfg.stillWidth = 2016; cfg.stillHeight = 1512
        cfg.extraStillFrames = [3, 6, 9]
        return cfg
    }

    /// Depth as the phone gives it: smoothed over about 30 mm, so the valley mostly fills.
    private func blurred(_ maps: [[Float]], width: Int, height: Int, radius: Int = 8) -> [[Float]] {
        maps.map { m in
            var v = m.map { Double($0) }, w = m.map { $0 > 0 ? 1.0 : 0.0 }
            for _ in 0..<2 {
                v = blur(v, width, height, radius); w = blur(w, width, height, radius)
            }
            return (0..<m.count).map { m[$0] > 0 && w[$0] > 1e-6 ? Float(v[$0] / w[$0]) : 0 }
        }
    }

    private func blur(_ src: [Double], _ w: Int, _ h: Int, _ r: Int) -> [Double] {
        var tmp = [Double](repeating: 0, count: src.count), out = tmp
        for y in 0..<h { for x in 0..<w {
            var s = 0.0
            for d in -r...r { let xx = x + d; if xx >= 0 && xx < w { s += src[y * w + xx] } }
            tmp[y * w + x] = s / Double(2 * r + 1)
        } }
        for y in 0..<h { for x in 0..<w {
            var s = 0.0
            for d in -r...r { let yy = y + d; if yy >= 0 && yy < h { s += tmp[yy * w + x] } }
            out[y * w + x] = s / Double(2 * r + 1)
        } }
        return out
    }

    private func flatten(_ cap: SyntheticCapture, parallax: Bool, extras: Bool = true, whenPhotosMeasure: Bool = false) throws -> FlattenResult {
        var options = FlattenOptions()
        options.dpi = 40
        options.findEdges = false
        options.parallax.enabled = parallax
        options.reliefWhenPhotosMeasure = whenPhotosMeasure
        let maps = blurred(cap.depthMaps, width: cap.config.depthWidth, height: cap.config.depthHeight)
        let others = extras ? zip(cap.manifest.stills.dropFirst(), cap.extraStills).map { ExtraStill(record: $0, image: $1) } : []
        return try flattenCapture(manifest: cap.manifest, still: try XCTUnwrap(cap.still), stillIndex: 0, options: options,
                                  extraStills: others, depth: { maps[$0.index] })
    }

    func testPhotosTakenWhileThePhoneMovesFindTheGutterDepthBlursAway() throws {
        let cap = makeSyntheticCapture(gutter(sweep: 0.015))
        XCTAssertEqual(cap.manifest.stills.count, 4)
        XCTAssertEqual(cap.extraStills.count, 3)

        let plain = try flatten(cap, parallax: false)
        XCTAssertNil(plain.relief)
        XCTAssertNil(plain.summary.parallax)

        let r = try flatten(cap, parallax: true)
        let rep = try XCTUnwrap(r.summary.parallax)
        print("gutter: \(rep)")
        for l in r.edgeLog where l.hasPrefix("parallax") { print("gutter: \(l)") }
        XCTAssertTrue(rep.used, rep.reason ?? "")
        XCTAssertEqual(rep.stills, 3)
        XCTAssertGreaterThan(rep.baselinesMM.max() ?? 0, 15)
        XCTAssertLessThan(try XCTUnwrap(rep.heightSigmaMM), 1.5)

        // The valley is taken deeper and the ridges higher; the flat ends are left alone.
        let field = try XCTUnwrap(r.relief)
        let sheet = cap.sheet, w = sheet.spec.width
        func mean(_ s: Double) -> Double {
            let ts = Array(stride(from: 0.25, through: 0.75, by: 0.05))
            return ts.map { field.delta(at: sheet.point(s: s, t: $0 * w)) }.reduce(0, +) / Double(ts.count)
        }
        let valley = mean(0.1397), ridges = 0.5 * (mean(0.1097) + mean(0.1697))
        let ends = max(abs(mean(0.03)), abs(mean(0.25)))
        print("gutter: valley \(mm(valley)), ridges \(mm(ridges)), flat ends \(mm(ends))")
        XCTAssertLessThan(valley, -0.003)
        XCTAssertGreaterThan(ridges - valley, 0.004, "of 12.7 mm, most of which the blur took")
        XCTAssertLessThan(ends, 0.0015)

        // And the page flattens better for it.
        let before = geometricStraightness(cap: cap, model: plain.model, cameraToWorldUsed: plain.worldToCamera.inverseRigid)
        let after = geometricStraightness(cap: cap, model: r.model, cameraToWorldUsed: r.worldToCamera.inverseRigid)
        print("gutter: lines straight to \(mm(before)) by depth alone, \(mm(after)) with the photos")
        XCTAssertLessThan(after, 0.7 * before)
    }

    func testAPhoneHeldStillIsLeftToDepth() throws {
        var cfg = gutter(sweep: 0)
        cfg.shakeTranslationSigma = 0.0005
        let cap = makeSyntheticCapture(cfg)
        let plain = try flatten(cap, parallax: false)
        let r = try flatten(cap, parallax: true)
        let rep = try XCTUnwrap(r.summary.parallax)
        print("held still: \(rep)")
        XCTAssertFalse(rep.used)
        XCTAssertNotNil(rep.reason)
        XCTAssertNil(r.relief)
        XCTAssertEqual(r.model, plain.model)
    }

    /// Photos that can measure (two or more others, the farthest 12 mm or more away) turn
    /// parallax on by themselves; photos taken a millimetre apart change not one pixel.
    func testReliefRunsOnlyWhenThePhotosCanMeasure() throws {
        let moving = makeSyntheticCapture(gutter(sweep: 0.015))
        XCTAssertTrue(photosCanMeasure(stills: moving.manifest.stills, stillIndex: 0))
        XCTAssertTrue(FlattenOptions().wantsOtherPhotos(stills: moving.manifest.stills, stillIndex: 0) == FlattenOptions().reliefWhenPhotosMeasure)
        let r = try flatten(moving, parallax: false, whenPhotosMeasure: true)
        let rep = try XCTUnwrap(r.summary.parallax)
        XCTAssertTrue(rep.used, rep.reason ?? "")
        XCTAssertTrue(r.edgeLog.contains { $0.hasPrefix("photos:") })

        var cfg = gutter(sweep: 0)
        cfg.shakeTranslationSigma = 0.0005
        let still = makeSyntheticCapture(cfg)
        XCTAssertFalse(photosCanMeasure(stills: still.manifest.stills, stillIndex: 0))
        var o = FlattenOptions()
        o.reliefWhenPhotosMeasure = true
        XCTAssertFalse(o.wantsOtherPhotos(stills: still.manifest.stills, stillIndex: 0))
        let plain = try flatten(still, parallax: false)
        let same = try flatten(still, parallax: false, whenPhotosMeasure: true)
        XCTAssertNil(same.summary.parallax)
        XCTAssertEqual(same.model, plain.model)
        XCTAssertEqual(same.flattened.pixels, plain.flattened.pixels)
        XCTAssertEqual(same.edgeLog, plain.edgeLog)
    }

    /// No strip of the page is drawn much longer than depth draws it: the heights about a
    /// steep step are scaled down until it is within `maxStripStretch`, and the rest stays.
    func testTheReliefDrawsNoStripMuchLongerThanDepth() throws {
        let cap = makeSyntheticCapture(gutter(sweep: 0.015))
        let free = try flatten(cap, parallax: true)
        let wide = try XCTUnwrap(free.summary.parallax?.stripStretchPercent)
        var options = FlattenOptions()
        options.dpi = 40
        options.findEdges = false
        options.parallax.enabled = true
        options.parallax.maxStripStretch = wide / 100 / 3
        let maps = blurred(cap.depthMaps, width: cap.config.depthWidth, height: cap.config.depthHeight)
        let others = zip(cap.manifest.stills.dropFirst(), cap.extraStills).map { ExtraStill(record: $0, image: $1) }
        let held = try flattenCapture(manifest: cap.manifest, still: try XCTUnwrap(cap.still), stillIndex: 0, options: options,
                                      extraStills: others, depth: { maps[$0.index] })
        let rep = try XCTUnwrap(held.summary.parallax)
        print("strip: \(wide)% free, \(rep.stripStretchPercent ?? -1)% held")
        XCTAssertLessThanOrEqual(try XCTUnwrap(rep.stripStretchPercent), wide / 3 * 1.05 + 0.1)
        XCTAssertTrue(held.edgeLog.contains { $0.contains("would be drawn") })
        // Held, the valley is still taken deeper than depth has it.
        let field = try XCTUnwrap(held.relief)
        let ts = Array(stride(from: 0.25, through: 0.75, by: 0.05)), w = cap.sheet.spec.width
        let valley = ts.map { field.delta(at: cap.sheet.point(s: 0.1397, t: $0 * w)) }.reduce(0, +) / Double(ts.count)
        XCTAssertLessThan(valley, -0.001)
    }

    /// Two photos are not enough, however far apart; nor is one without a tracked place.
    func testPhotosCanMeasureNeedsTwoPlacedOthersFarEnough() throws {
        func still(_ i: Int, _ x: Double?) -> StillRecord {
            StillRecord(index: i, timestamp: Double(i), imageFile: "image_\(i).jpg", imageWidth: 4032, imageHeight: 3024,
                        intrinsics: [3000, 0, 2016, 0, 3000, 1512, 0, 0, 1], intrinsicsReferenceWidth: 4032, intrinsicsReferenceHeight: 3024,
                        cameraToWorld: x.map { [1, 0, 0, $0, 0, 1, 0, 0, 0, 0, 1, 0.3, 0, 0, 0, 1] })
        }
        XCTAssertTrue(photosCanMeasure(stills: [still(0, 0), still(1, 0.004), still(2, 0.013)], stillIndex: 0))
        XCTAssertFalse(photosCanMeasure(stills: [still(0, 0), still(1, 0.004), still(2, 0.011)], stillIndex: 0))
        XCTAssertFalse(photosCanMeasure(stills: [still(0, 0), still(2, 0.020)], stillIndex: 0))
        XCTAssertFalse(photosCanMeasure(stills: [still(0, 0), still(1, nil), still(2, 0.020)], stillIndex: 0))
        XCTAssertFalse(photosCanMeasure(stills: [still(0, nil), still(1, 0.004), still(2, 0.020)], stillIndex: 0))
        XCTAssertTrue(photosCanMeasure(stills: [still(0, 0.02), still(1, 0.004), still(2, 0.019)], stillIndex: 0))
    }

    func testWithoutOtherPhotosNothingChanges() throws {
        XCTAssertFalse(FlattenOptions().parallax.enabled)
        let cap = makeSyntheticCapture(gutter(sweep: 0.015))
        let plain = try flatten(cap, parallax: false)
        let r = try flatten(cap, parallax: true, extras: false)
        XCTAssertNil(r.summary.parallax)
        XCTAssertNil(r.relief)
        XCTAssertEqual(r.model, plain.model)
    }
}
