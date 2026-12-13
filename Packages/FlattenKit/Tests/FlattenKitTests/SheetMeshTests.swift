import XCTest
@testable import FlattenKit

final class SheetMeshTests: XCTestCase {
    /// A cone sheet is paper: no distance along it changes, and the corner lifts as asked.
    func testConeSheetDoesNotStretchAndLiftsAsAsked() {
        for spec in [ConeSheetSpec.liftedCorner(lift: 0.04), .twoCorners(lift: 0.02), .pucker()] {
            let f = spec.surface()
            var worst = 0.0
            let d = 0.001
            for i in 1..<27 {
                for j in 1..<21 {
                    let s = Double(i) * 0.01, t = Double(j) * 0.01
                    let p = f.point(s, t)
                    worst = max(worst, abs((f.point(s + d, t) - p).length / d - 1))
                    worst = max(worst, abs((f.point(s, t + d) - p).length / d - 1))
                    worst = max(worst, abs((f.point(s + d, t + d) - p).length / (d * 2.0.squareRoot()) - 1))
                }
            }
            // Across a sharp crease a 1 mm chord is a little shorter than the paper.
            XCTAssertLessThan(worst, spec.kinks.isEmpty ? 0.002 : 0.2, "\(spec)")
        }
        let lifted = ConeSheetSpec.liftedCorner(lift: 0.04).surface()
        XCTAssertEqual(lifted.point(lifted.length, 0).z, 0.04, accuracy: 0.0005)
        XCTAssertEqual(lifted.point(0, lifted.width).z, 0, accuracy: 1e-9)
        // The pucker comes back down to the table on its far side.
        let pucker = ConeSheetSpec.pucker().surface()
        for (s, t) in [(0.02, 0.15), (0.0, 0.2159), (0.05, 0.05), (0.27, 0.1)] {
            XCTAssertEqual(pucker.point(s, t).z, 0, accuracy: 1e-4, "at \(s), \(t)")
        }
        XCTAssertGreaterThan(pucker.point(pucker.length / 2, 0.2).z, 0.015)
    }

    /// The surface renderer gives a flat sheet the depth the ray tracer gives it.
    func testSurfaceRendererAgreesWithTheRayTracerOnAFlatSheet() {
        let flat = FoldedSheet(.letter(foldAnglesDeg: []))
        let same = SurfaceSheet(length: flat.spec.length, width: flat.spec.width) { s, t in flat.point(s: s, t: t) }
        let pose = lookAt(eye: Vec3(0.05, -0.04, 0.35), target: .zero, rightHint: Vec3(1, 0, 0))
        let k = Intrinsics(fx: 190, fy: 190, cx: 128, cy: 96)
        let a = renderDepth(sheet: flat, cameraToWorld: pose, intrinsics: k, width: 256, height: 192)
        let b = renderSurface(same, cameraToWorld: pose, intrinsics: k, width: 256, height: 192)
        var both = 0, differ = 0
        for i in 0..<a.count {
            if a[i] > 0 && b.z[i] > 0 {
                both += 1
                XCTAssertEqual(Double(a[i]), Double(b.z[i]), accuracy: 2e-5)
            } else if (a[i] > 0) != (b.z[i] > 0) { differ += 1 }
        }
        XCTAssertGreaterThan(both, 10_000)
        XCTAssertLessThan(differ, both / 50)     // only along the sheet's edge
    }

    /// The net, started flat, settles on exact points of a lifted corner without stretching.
    func testNetSettlesOnALiftedCorner() {
        let truth = ConeSheetSpec.liftedCorner(lift: 0.025).surface()
        let h = 0.008
        let nx = Int((truth.length / h).rounded(.up)) + 1, ny = Int((truth.width / h).rounded(.up)) + 1
        var nodes: [Vec3] = []
        for j in 0..<ny { for i in 0..<nx { nodes.append(Vec3(Double(i) * h - truth.length / 2, Double(j) * h - truth.width / 2, 0)) } }
        var mesh = SheetMesh(s0: 0, t0: 0, spacing: h, nx: nx, ny: ny, rotation: 0, nodes: nodes)
        var data: [MeshDatum] = []
        var s = 0.002
        while s < truth.length {
            var t = 0.002
            while t < truth.width {
                data.append(MeshDatum(p: truth.point(s, t), w: 1, sp: s, tp: t, grown: false))
                t += 0.004
            }
            s += 0.004
        }
        var o = SheetMeshOptions()
        o.spacing = h
        o.iterations = 60
        let report = relaxSheetMesh(&mesh, data: &data, creaseS: [], options: o)
        print(String(format: "net on a lifted corner: %d rounds, points %.2f -> %.3f mm from the net, strings off by %.2f%% at most",
                     report.rounds, report.startRms * 1000, report.endRms * 1000, report.worstStretch * 100))
        XCTAssertGreaterThan(report.startRms, 0.003)
        XCTAssertLessThan(report.endRms, 0.0004)
        XCTAssertLessThan(report.worstStretch, 0.01)
        // The net puts each part of the paper where it truly is, not only on the surface.
        var worst = 0.0, sum = 0.0, count = 0.0
        for i in 1..<14 {
            for j in 1..<11 {
                let d = (mesh.point(s: Double(i) * 0.02, t: Double(j) * 0.02) - truth.point(Double(i) * 0.02, Double(j) * 0.02)).length
                worst = max(worst, d); sum += d * d; count += 1
            }
        }
        print(String(format: "  paper placed within %.2f mm RMS, %.2f mm at most", (sum / count).squareRoot() * 1000, worst * 1000))
        XCTAssertLessThan((sum / count).squareRoot(), 0.0015)
        XCTAssertLessThan(worst, 0.004)
    }

    /// The whole fine pass on a photographed sheet with one corner lifted: off by default,
    /// and when on it fits the depth at least as well and keeps the page's size.
    func testFinePassOnALiftedCornerScene() throws {
        var cfg = SyntheticConfig()
        cfg.surface = ConeSheetSpec.liftedCorner(lift: 0.04).surface()
        cfg.scene = .desk(otherSheets: 0)
        cfg.noiseSigma = 0.003; cfg.frameCount = 12; cfg.seed = 5
        cfg.stillWidth = 1008; cfg.stillHeight = 756
        let cap = makeSyntheticCapture(cfg)
        let photo = try XCTUnwrap(cap.still)
        let maps = cap.depthMaps
        var options = FlattenOptions()
        options.dpi = 100
        options.makePlain = false
        let plain = try flattenCapture(manifest: cap.manifest, still: photo, stillIndex: 0, options: options, depth: { maps[$0.index] })
        XCTAssertNil(plain.summary.sheetMesh)
        XCTAssertNil(plain.mesh)
        XCTAssertEqual(plain.summary.pageFound, true)
        options.sheetMesh = true
        let fine = try flattenCapture(manifest: cap.manifest, still: photo, stillIndex: 0, options: options, depth: { maps[$0.index] })
        let m = try XCTUnwrap(fine.summary.sheetMesh)
        print("fine pass on a lifted corner: \(m)")
        XCTAssertNotNil(fine.mesh)
        XCTAssertLessThanOrEqual(m.residualRmsMM, m.startRmsMM)
        XCTAssertLessThan(m.worstStretchPercent, 2)
        XCTAssertEqual(try XCTUnwrap(fine.summary.pageWidthMM), try XCTUnwrap(plain.summary.pageWidthMM), accuracy: 3)
        XCTAssertEqual(try XCTUnwrap(fine.summary.pageHeightMM), try XCTUnwrap(plain.summary.pageHeightMM), accuracy: 3)
        XCTAssertEqual(fine.flattened.width, plain.flattened.width, accuracy: 12)
        // The lifted corner's true place on the paper: the net puts it nearer than the quick pass does.
        let truth = try XCTUnwrap(cap.surface)
        let mesh = try XCTUnwrap(fine.mesh)
        let corner = truth.point(truth.length - 0.02, 0.02)
        var best = Double.infinity
        for k in mesh.nodes { best = min(best, (k - corner).length) }
        XCTAssertLessThan(best, 0.006)
    }
}
