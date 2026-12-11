import XCTest
import FlattenKit

/// Measures printed grid lines in a flattened image.
///
/// The synthetic sheet carries a 10 mm grid. For a true grid line we know where each
/// of its points appears in the photo; following that pixel's ray to the fitted surface
/// and unfolding gives where the flattening should put it. We then look for the ink in
/// the flattened image near that spot (darkness-weighted centroid across the line), so
/// the measurement is of the picture itself, resampling included.
private struct LineMeasurement {
    /// Largest departure of any measured line from its own best straight line, meters.
    var straightness = 0.0
    /// Mean flat position of each measured line along the axis it is constant in.
    var positions: [Double] = []
    var samples = 0
}

private func measureLines(family: Int, at constants: [Double], run: Run, model: FoldModel,
                          cameraToWorldUsed: Mat4, flat: RGB8Image, layout: FlattenLayout) -> LineMeasurement {
    var out = LineMeasurement()
    let sheet = run.cap.sheet
    let inv = run.cap.stillTruePose!.inverseRigid
    let extent = family == 0 ? sheet.spec.length : sheet.spec.width
    for c in constants {
        var pts: [Vec2] = []
        var along = 0.0225   // between grid lines and clear of the "text" rows
        while along < extent - 0.02 {
            defer { along += 0.010 }
            let p = family == 0 ? sheet.point(s: along, t: c) : sheet.point(s: c, t: along)
            let cam = inv.transformPoint(p)
            let ray = Vec3(cam.x / cam.z, cam.y / cam.z, 1)
            guard let hit = model.intersect(rayOrigin: cameraToWorldUsed.t, direction: cameraToWorldUsed.r * ray) else { continue }
            // Scan across the line: along t for lines of constant t, along s otherwise.
            var sw = 0.0, swd = 0.0
            var d = -0.0025
            while d <= 0.0025 {
                let px = family == 0 ? layout.pixel(s: hit.s, t: hit.t + d) : layout.pixel(s: hit.s + d, t: hit.t)
                if let lum = flat.luminance(x: px.x, y: px.y) {
                    let w = max(0, 215 - lum)
                    sw += w; swd += w * d
                }
                d += 0.00005
            }
            guard sw > 200 else { continue }   // no ink found here
            let off = swd / sw
            pts.append(family == 0 ? Vec2(hit.s, hit.t + off) : Vec2(hit.s + off, hit.t))
        }
        out.samples += pts.count
        out.straightness = max(out.straightness, maxDeviationFromLine(pts))
        let coords = pts.map { family == 0 ? $0.y : $0.x }
        out.positions.append(coords.reduce(0, +) / Double(max(1, coords.count)))
    }
    return out
}

final class FlattenTests: XCTestCase {
    func testFlattenedPhotoHasStraightGridLinesAndTrueSpacing() throws {
        var cfg = SyntheticConfig()
        cfg.noiseSigma = 0.003; cfg.frameCount = 16; cfg.seed = 71
        cfg.tiltDeg = 18                      // an oblique view makes folds bend lines visibly
        cfg.stillWidth = 1008; cfg.stillHeight = 756
        let run = try Run(cfg)
        let fit = try XCTUnwrap(run.result.finalFit)
        XCTAssertEqual(fit.panelCount, 3)
        let still = run.cap.manifest.stills[0]
        let photo = try XCTUnwrap(run.cap.still)
        let dpi = 100.0
        let flat = try XCTUnwrap(run.result.flatten(still: still, image: photo, dpi: dpi))
        let model = try XCTUnwrap(run.result.worldModel)
        let used = run.result.worldToCamera(for: still).inverseRigid

        // Lines of constant t run across both folds; lines of constant s run along them.
        let across = measureLines(family: 0, at: [0.05, 0.11, 0.17], run: run, model: model,
                                  cameraToWorldUsed: used, flat: flat.image, layout: flat.layout)
        let alongFolds = measureLines(family: 1, at: [0.04, 0.14, 0.24], run: run, model: model,
                                      cameraToWorldUsed: used, flat: flat.image, layout: flat.layout)
        print("flattened: lines across folds straight to \(mm(across.straightness)) (\(across.samples) samples), along folds \(mm(alongFolds.straightness)) (\(alongFolds.samples) samples)")
        XCTAssertGreaterThan(across.samples, 60)
        XCTAssertGreaterThan(alongFolds.samples, 45)
        // One output pixel is 0.254 mm. Lines should be straight to about a pixel.
        XCTAssertLessThan(across.straightness, 0.0004)
        XCTAssertLessThan(alongFolds.straightness, 0.0004)

        // True scale: grid lines 60 mm / 100 mm apart come out that far apart (spec: within 2 %).
        XCTAssertEqual(abs(across.positions[2] - across.positions[0]), 0.120, accuracy: 0.0012)
        XCTAssertEqual(abs(alongFolds.positions[2] - alongFolds.positions[0]), 0.200, accuracy: 0.002)

        // The same photo "flattened" as if the page were one plane (what a four-corner
        // scanner does): lines across the folds are visibly bent.
        var cloud: [Vec3] = []
        for s in stride(from: fit.bounds.sMin, to: fit.bounds.sMax, by: 0.004) {
            for t in stride(from: fit.bounds.tMin, to: fit.bounds.tMax, by: 0.004) {
                cloud.append(model.surfacePoint(s: s, t: t))
            }
        }
        var one = FoldFitOptions()
        one.forcePanels = 1
        let plane = try XCTUnwrap(fitFoldModel(points: cloud, toward: used.t, options: one))
        let k = still.intrinsics(forWidth: photo.width, height: photo.height)
        let w2c = used.inverseRigid
        let layout = makeFlattenLayout(model: plane.model, bounds: plane.bounds, dpi: dpi, margin: 0.012,
                                       intrinsics: k, worldToCamera: w2c)
        let naive = flattenImage(model: plane.model, layout: layout, still: photo, intrinsics: k, worldToCamera: w2c)
        let bent = measureLines(family: 0, at: [0.05, 0.11, 0.17], run: run, model: plane.model,
                                cameraToWorldUsed: used, flat: naive, layout: layout)
        print("single-plane flatten: lines across folds bent by \(mm(bent.straightness))")
        XCTAssertGreaterThan(bent.straightness, 0.0015)
        XCTAssertGreaterThan(bent.straightness, 5 * across.straightness)
    }

    func testFlattenedImageIsNotMirroredOrTurned() throws {
        var cfg = SyntheticConfig()
        cfg.noiseSigma = 0.002; cfg.frameCount = 1; cfg.seed = 72
        cfg.stillWidth = 320; cfg.stillHeight = 240
        for roll in [4.0, 184.0] {            // phone either way up
            cfg.rollDeg = roll
            let run = try Run(cfg)
            let still = run.cap.manifest.stills[0]
            let photo = try XCTUnwrap(run.cap.still)
            let flat = try XCTUnwrap(run.result.flatten(still: still, image: photo, dpi: 40))
            let model = try XCTUnwrap(run.result.worldModel)
            let k = try XCTUnwrap(run.cap.stillIntrinsics)
            let pose = try XCTUnwrap(run.cap.stillTruePose)
            func both(_ s: Double, _ t: Double) throws -> (photo: Vec2, out: (x: Double, y: Double)) {
                let p = run.cap.sheet.point(s: s, t: t)
                let uv = try XCTUnwrap(k.project(pose.inverseRigid.transformPoint(p)))
                let f = model.unfold(p)
                return (uv, flat.layout.pixel(s: f.s, t: f.t))
            }
            let a = try both(0.04, 0.10), b = try both(0.24, 0.10)
            let c = try both(0.14, 0.04), d = try both(0.14, 0.18)
            // The sheet's long side lies along image x; it must lie along output x, same way round.
            XCTAssertGreaterThan(flat.image.width, flat.image.height, "roll \(roll)")
            XCTAssertGreaterThan((b.photo.x - a.photo.x) * (b.out.x - a.out.x), 0, "left-right flipped, roll \(roll)")
            XCTAssertGreaterThan((d.photo.y - c.photo.y) * (d.out.y - c.out.y), 0, "top-bottom flipped, roll \(roll)")
            XCTAssertGreaterThan(abs(b.out.x - a.out.x), 5 * abs(b.out.y - a.out.y), "turned, roll \(roll)")
        }
    }
}
