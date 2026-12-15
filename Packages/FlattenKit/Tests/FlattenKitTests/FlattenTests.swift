import XCTest
import FlattenKit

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
        let across = measureLines(family: 0, at: [0.05, 0.11, 0.17], cap: run.cap, model: model,
                                  cameraToWorldUsed: used, flat: flat.image, layout: flat.layout)
        let alongFolds = measureLines(family: 1, at: [0.04, 0.14, 0.24], cap: run.cap, model: model,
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
        let bent = measureLines(family: 0, at: [0.05, 0.11, 0.17], cap: run.cap, model: plane.model,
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
