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
        // The net asked the photo. The polish still looks afterwards, and here finds
        // nothing worth doing.
        XCTAssertNotNil(m.printLines)
        XCTAssertFalse(fine.summary.linePolish?.passes.contains { $0.applied } ?? false)
        XCTAssertNotNil(plain.summary.linePolish)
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

    // MARK: the photo's say

    /// A net laid flat under `truth`, depth points that read the raised paper at only
    /// `share` of its height, and a camera.
    private func underRead(_ truth: SurfaceSheet, share: Double, h: Double = 0.008, room: Int = 0) -> (mesh: SheetMesh, data: [MeshDatum], eye: Vec3) {
        let nx = Int((truth.length / h).rounded(.up)) + 1 + 2 * room, ny = Int((truth.width / h).rounded(.up)) + 1 + 2 * room
        let o = truth.point(0, 0)
        var nodes: [Vec3] = []
        for j in 0..<ny { for i in 0..<nx { nodes.append(Vec3(o.x + Double(i - room) * h, o.y + Double(j - room) * h, 0)) } }
        let mesh = SheetMesh(s0: -Double(room) * h, t0: -Double(room) * h, spacing: h, nx: nx, ny: ny, rotation: 0, nodes: nodes)
        var data: [MeshDatum] = []
        var s = 0.002
        while s < truth.length {
            var t = 0.002
            while t < truth.width {
                var p = truth.point(s, t)
                p.z *= share
                data.append(MeshDatum(p: p, w: 1, sp: s, tp: t, grown: false))
                t += 0.004
            }
            s += 0.004
        }
        let mid = truth.point(truth.length / 2, truth.width / 2)
        return (mesh, data, Vec3(mid.x + 0.03, mid.y - 0.05, 0.32))
    }

    /// How far the photo's content lands from its true place on the flat sheet, RMS, for
    /// the paper raised at least `raised`: each true point is seen along its sight line
    /// from `eye`, and the place that line meets the net is compared with the truth.
    private func placement(_ mesh: SheetMesh, _ truth: SurfaceSheet, from eye: Vec3, where raised: Double) -> Double {
        var probe = MeshGuide(kind: .print, alongS: true, rays: [], sp: [], tp: [])
        var s = 0.01
        while s < truth.length - 0.005 {
            var t = 0.01
            while t < truth.width - 0.005 {
                let p = truth.point(s, t)
                if p.z >= raised { probe.rays.append((p - eye).normalized); probe.sp.append(s); probe.tp.append(t) }
                t += 0.01
            }
            s += 0.01
        }
        let want = zip(probe.sp, probe.tp).map { ($0, $1) }
        var copy = mesh, none: [MeshDatum] = [], guides = [probe]
        var o = SheetMeshOptions()
        o.iterations = 0
        _ = relaxSheetMesh(&copy, data: &none, creaseS: [], guides: &guides, eye: eye, sideGap: nil, options: o)
        var sum = 0.0
        for (i, w) in want.enumerated() {
            sum += (guides[0].sp[i] - w.0) * (guides[0].sp[i] - w.0) + (guides[0].tp[i] - w.1) * (guides[0].tp[i] - w.1)
        }
        return want.isEmpty ? 0 : (sum / Double(want.count)).squareRoot()
    }

    /// Depth reads a lifted corner too low; the print on it, seen from the camera, is
    /// bent on the net depth gives. Holding the lines straight puts the paper nearer
    /// where it is.
    func testPrintedLinesCorrectALiftedCornerThatDepthReadsLow() {
        let truth = ConeSheetSpec.liftedCorner(lift: 0.03).surface()
        var (mesh, data, eye) = underRead(truth, share: 0.5)
        var o = SheetMeshOptions()
        o.spacing = mesh.spacing
        o.iterations = 40
        _ = relaxSheetMesh(&mesh, data: &data, creaseS: [], options: o)
        let before = placement(mesh, truth, from: eye, where: 0.003)
        // Rows and columns of print, a point every 4 mm, as sight lines to the true paper.
        var guides: [MeshGuide] = []
        for alongS in [true, false] {
            var c = 0.02
            while c < (alongS ? truth.width : truth.length) - 0.01 {
                var g = MeshGuide(kind: .print, alongS: alongS, rays: [], sp: [], tp: [])
                var a = 0.01
                while a < (alongS ? truth.length : truth.width) - 0.005 {
                    let s = alongS ? a : c, t = alongS ? c : a
                    g.rays.append((truth.point(s, t) - eye).normalized); g.sp.append(s); g.tp.append(t)
                    a += 0.004
                }
                guides.append(g)
                c += 0.02
            }
        }
        o.iterations = 30
        let r = relaxSheetMesh(&mesh, data: &data, creaseS: [], guides: &guides, eye: eye, sideGap: nil, options: o)
        let after = placement(mesh, truth, from: eye, where: 0.003)
        print(String(format: "lines on a corner read low: lines off straight %.2f -> %.2f mm; raised paper's picture off by %.2f -> %.2f mm RMS; strings %.2f%%",
                     (r.printStartRms ?? 0) * 1000, (r.printEndRms ?? 0) * 1000, before * 1000, after * 1000, r.worstStretch * 100))
        XCTAssertGreaterThan(try XCTUnwrap(r.printStartRms), 0.0001)
        XCTAssertLessThan(try XCTUnwrap(r.printEndRms), 0.5 * (r.printStartRms ?? 0))
        XCTAssertLessThan(after, 0.75 * before)
        XCTAssertLessThan(r.worstStretch, 0.02)
    }

    /// A sheet folded lengthwise and laid open: the fold stands as a ridge, steep on one
    /// side, and depth reads it at a quarter of its height. The rows of print cross the
    /// fold. On the net depth gives they come out bent at the fold; the print itself
    /// says how high the paper stands, the net is raised to it, and the rows come out
    /// straight across the fold: no step, no kink.
    func testPrintCrossingALengthwiseFoldThatDepthReadsLowComesOutStraight() {
        let length = 0.2794, width = 0.2159, top = 0.105, height = 0.008, left = 0.02, right = 0.04
        let armL = (left * left + height * height).squareRoot(), armR = (right * right + height * height).squareRoot()
        // The paper's width runs flat, up the steep side, down the long one, flat again.
        let truth = SurfaceSheet(length: length, width: width) { s, t in
            var y = t, z = 0.0
            if t > top - armL, t <= top { let f = (t - (top - armL)) / armL; y = top - armL + f * left; z = f * height }
            else if t > top, t <= top + armR { let f = (t - top) / armR; y = top - armL + left + f * right; z = (1 - f) * height }
            else if t > top + armR { y = t - armL - armR + left + right }
            return Vec3(s - 0.14, y - 0.108, z)
        }
        var (mesh, data, eye) = underRead(truth, share: 0.25, h: 0.006)
        var o = SheetMeshOptions()
        o.spacing = mesh.spacing
        o.iterations = 40
        _ = relaxSheetMesh(&mesh, data: &data, creaseS: [], options: o)
        // Rows of print across the fold, a point every 2 mm, as sight lines to the true paper.
        var guides: [MeshGuide] = []
        var c = 0.012
        while c < length - 0.01 {
            var g = MeshGuide(kind: .print, alongS: false, rays: [], sp: [], tp: [])
            var a = 0.02
            while a < width - 0.02 { g.rays.append((truth.point(c, a) - eye).normalized); g.sp.append(c); g.tp.append(a); a += 0.002 }
            guides.append(g)
            c += 0.008
        }
        /// How far the rows are from straight on the flat sheet, at most, as the net places them.
        func bend(_ mesh: SheetMesh) -> Double {
            var copy = mesh, none: [MeshDatum] = [], g = guides
            var still = SheetMeshOptions()
            still.iterations = 0
            _ = relaxSheetMesh(&copy, data: &none, creaseS: [], guides: &g, eye: eye, sideGap: nil, options: still)
            var worst = 0.0
            for q in g {
                let n = Double(q.tp.count), ma = q.tp.reduce(0, +) / n, mc = q.sp.reduce(0, +) / n
                var sxx = 0.0, sxy = 0.0
                for i in q.tp.indices { sxx += (q.tp[i] - ma) * (q.tp[i] - ma); sxy += (q.tp[i] - ma) * (q.sp[i] - mc) }
                for i in q.tp.indices { worst = max(worst, abs(q.sp[i] - mc - sxy / sxx * (q.tp[i] - ma))) }
            }
            return worst
        }
        let before = bend(mesh)
        var home = mesh.nodes
        var free: [Double]?
        var raised = 0.0
        var sum = [Double](repeating: 0, count: mesh.nx * mesh.ny)
        o.iterations = o.photoRounds
        for pass in 0..<o.reliefPasses {
            var placed = guides, none: [MeshDatum] = [], copy = mesh
            var still = o
            still.iterations = 0
            _ = relaxSheetMesh(&copy, data: &none, creaseS: [], guides: &placed, eye: eye, sideGap: nil, options: still)
            if let found = liftPrintRelief(mesh: &mesh, home: &home, data: &data, guides: placed, eye: eye,
                                           minHeight: pass == 0 ? o.reliefMinHeight : o.reliefMoreHeight,
                                           raisedSum: &sum, options: o) {
                raised += found.relief.height
                free = free.map { zip($0, found.free).map { max($0, $1) } } ?? found.free
            }
            guides = placed
            _ = relaxSheetMesh(&mesh, data: &data, creaseS: [], guides: &guides, eye: eye, sideGap: nil, bendFree: free, options: o)
        }
        let after = bend(mesh)
        var stretch = 0.0
        for j in 0..<mesh.ny { for i in 0..<(mesh.nx - 1) {
            stretch = max(stretch, abs((mesh.nodes[j * mesh.nx + i + 1] - mesh.nodes[j * mesh.nx + i]).length / mesh.spacing - 1))
        } }
        print(String(format: "print across a lengthwise fold read low: rows off straight by %.2f mm at most, then %.2f mm; net raised %.1f mm in all (the fold stands %.1f mm above what depth read)",
                     before * 1000, after * 1000, raised * 1000, height * 0.75 * 1000))
        XCTAssertGreaterThan(before, 0.0015)
        XCTAssertLessThan(after, 0.0003)
        XCTAssertGreaterThan(raised, 0.003)
        XCTAssertLessThan(stretch, 0.02)
    }

    // MARK: relief from the paper's own sides

    /// A flat net under a sheet that truly has a gutter across it (a valley with a hump
    /// either side, as a sheet folded in half and opened lies), and the two long sides of
    /// the paper as sight lines to its true edges. `only` bends one side alone.
    private func gutter(depth: Double, onlyOneSide: Bool = false, lean: Double = 0, lowEnd: Double = 0, narrow: Bool = false) -> (mesh: SheetMesh, guides: [MeshGuide], eye: Vec3, truth: SurfaceSheet) {
        let length = 0.2794, width = 0.2159
        func rise(_ s: Double) -> Double {
            // Humps `depth` high, 45 mm either side of the middle; the fold and the ends lie low.
            // `narrow`: a valley `depth` deep and 30 mm to either side instead, the rest of the sheet flat.
            let d = abs(s - length / 2)
            if narrow { return -depth * max(0, 1 - d / 0.03) }
            return d < 0.045 ? depth * d / 0.045 : depth * max(0, 1 - (d - 0.045) / 0.07)
        }
        // `lean`: the fold crosses the sheet at a slant, this much further along at the far side.
        // `lowEnd`: the paper's first end stands this high, falling away over 80 mm, where the net lies flat.
        let truth = SurfaceSheet(length: length, width: width) { s, t in
            Vec3(s - 0.14, t - 0.108, rise(s - lean * (t / width - 0.5)) + lowEnd * max(0, 1 - s / 0.08))
        }
        let flat = SurfaceSheet(length: length, width: width) { s, t in Vec3(s - 0.14, t - 0.108, 0) }
        let (mesh, _, eye) = underRead(flat, share: 1, h: 0.006)
        var guides: [MeshGuide] = []
        for (t, outward) in [(0.0, -1.0), (width, 1.0)] {
            var g = MeshGuide(kind: .side, alongS: true, outward: outward, rays: [], sp: [], tp: [])
            var s = 0.08 * length
            while s <= 0.92 * length {
                let bent = !(onlyOneSide && outward > 0)
                let p = bent ? truth.point(s, t) : flat.point(s, t)
                // Where the sight line meets the flat net (z = 0).
                let d = (p - eye).normalized, hit = eye + d * (-eye.z / d.z)
                g.rays.append(d); g.sp.append(hit.x + 0.14); g.tp.append(hit.y + 0.108)
                s += 0.002
            }
            guides.append(g)
        }
        return (mesh, guides, eye, truth)
    }

    func testSidesThatBendTogetherRaiseTheNetBetweenThem() throws {
        let (mesh, guides, _, truth) = gutter(depth: 0.009)
        var o = SheetMeshOptions()
        // One look takes no more than `sideReliefMost`.
        o.sideReliefMost = 0.004
        let capped = try XCTUnwrap(sideRelief(mesh: mesh, guides: guides, alongS: true, minHeight: o.sideReliefMinHeight, options: o))
        XCTAssertEqual(capped.lift.map { abs($0) }.max() ?? 0, 0.004, accuracy: 1e-9)
        o.sideReliefMost = 0.025
        let found = try XCTUnwrap(sideRelief(mesh: mesh, guides: guides, alongS: true, minHeight: o.sideReliefMinHeight, options: o))
        // The humps, at both sides and in the middle of the sheet between them.
        var worst = 0.0
        for j in [1, mesh.ny / 2, mesh.ny - 2] { for i in 4..<(mesh.nx - 4) {
            let s = mesh.s0 + Double(i) * mesh.spacing
            guard s > 0.1 * truth.length, s < 0.9 * truth.length else { continue }
            worst = max(worst, abs(found.lift[j * mesh.nx + i] - truth.point(s, 0).z))
        } }
        print(String(format: "sides over a 9 mm gutter: the height read from them is off by %.1f mm at most; most raised %.1f mm", worst * 1000, found.relief.height * 1000))
        XCTAssertLessThan(worst, 0.004)
        XCTAssertGreaterThan(found.relief.height, 0.005)
        // The sides run along s′, so they say nothing of the other way.
        XCTAssertNil(sideRelief(mesh: mesh, guides: guides, alongS: false, minHeight: o.sideReliefMinHeight, options: o))
    }

    func testAFoldThatLeansIsReadWhereItLiesOnEachSide() throws {
        // The fold lies 24 mm further along at the far side than at the near one.
        let (mesh, guides, _, truth) = gutter(depth: 0.009, lean: 0.024, narrow: true)
        func worst(_ o: SheetMeshOptions) -> Double? {
            guard let found = sideRelief(mesh: mesh, guides: guides, alongS: true, minHeight: o.sideReliefMinHeight, options: o) else { return nil }
            var worst = 0.0
            for j in 1..<(mesh.ny - 1) { for i in 4..<(mesh.nx - 4) {
                let s = mesh.s0 + Double(i) * mesh.spacing, t = mesh.t0 + Double(j) * mesh.spacing
                guard s > 0.12 * truth.length, s < 0.88 * truth.length, t > 0, t < truth.width else { continue }
                worst = max(worst, abs(found.lift[j * mesh.nx + i] - truth.point(s, t).z))
            } }
            return worst
        }
        var o = SheetMeshOptions()
        o.sideReliefWhole = true
        let leaning = try XCTUnwrap(worst(o))
        o.sideSlantMost = 0
        let square = worst(o)
        print(String(format: "sides over a valley that leans 24 mm: read along leaning lines the height is off by %.1f mm at most; read square across, %@",
                     leaning * 1000, square.map { String(format: "%.1f mm", $0 * 1000) } ?? "the sides do not go together"))
        XCTAssertLessThan(leaning, 0.004)
        if let square = square { XCTAssertLessThan(leaning, square - 0.001) }
    }

    func testALowEndDoesNotTiltTheSidesLineWhenTheWholeSideIsRead() throws {
        // Both sides' first ends stand off a net that lies flat there (10 mm at the corner): a line
        // through the ends tilts and reads that error into the fold; the line the whole side lies nearest does not.
        let (mesh, guides, _, _) = gutter(depth: 0.009, lowEnd: 0.010, narrow: true)
        let (_, _, _, plainTruth) = gutter(depth: 0.009, narrow: true)
        func worst(_ o: SheetMeshOptions) throws -> Double {
            let found = try XCTUnwrap(sideRelief(mesh: mesh, guides: guides, alongS: true, minHeight: o.sideReliefMinHeight, options: o))
            var worst = 0.0
            for i in 4..<(mesh.nx - 4) {
                let s = mesh.s0 + Double(i) * mesh.spacing
                guard s > 0.35 * plainTruth.length, s < 0.85 * plainTruth.length else { continue }
                worst = max(worst, abs(found.lift[(mesh.ny / 2) * mesh.nx + i] - plainTruth.point(s, 0).z))
            }
            return worst
        }
        var o = SheetMeshOptions()
        let byEnds = try worst(o)
        o.sideReliefWhole = true
        let byWhole = try worst(o)
        print(String(format: "sides over a valley with one end of the sheet off the net: the valley's height is off by %.1f mm with the line through the ends, %.1f mm with the whole side's line",
                     byEnds * 1000, byWhole * 1000))
        XCTAssertLessThan(byWhole, byEnds - 0.0005)
        XCTAssertLessThan(byWhole, 0.004)
    }

    func testALiftedEdgesBandReachesLessTheFurtherItStandsOff() {
        let o = SheetMeshOptions()
        XCTAssertFalse(o.endsAndFolds); XCTAssertFalse(o.liftedEnds); XCTAssertFalse(o.sideReliefWhole)
        // An edge that rests on the table has no band.
        XCTAssertEqual(o.endReach(drop: 0.5 * o.edgeDrop), 0)
        XCTAssertEqual(o.endReach(drop: 0.010), o.endReach, accuracy: 1e-12)
        XCTAssertEqual(o.endReach(drop: o.endDropNear), o.endReach, accuracy: 1e-12)
        XCTAssertEqual(o.endReach(drop: o.endDropClear), o.endReachClear, accuracy: 1e-12)
        XCTAssertEqual(o.endReach(drop: 0.2), o.endReachClear, accuracy: 1e-12)
        let mid = o.endReach(drop: (o.endDropNear + o.endDropClear) / 2)
        XCTAssertEqual(mid, (o.endReach + o.endReachClear) / 2, accuracy: 1e-9)
        var on = SheetMeshOptions()
        on.endsAndFolds = true
        XCTAssertTrue(on.liftedEnds); XCTAssertTrue(on.sideReliefWhole)
    }

    func testOneBentSideAloneRaisesNothing() {
        let (mesh, guides, _, _) = gutter(depth: 0.009, onlyOneSide: true)
        let o = SheetMeshOptions()
        XCTAssertNil(sideRelief(mesh: mesh, guides: guides, alongS: true, minHeight: o.sideReliefMinHeight, options: o))
    }

    func testStraightSidesRaiseNothing() {
        let made = gutter(depth: 0)
        let mesh = made.mesh
        var guides = made.guides
        // A traced edge's own noise: half a millimetre, this way and that, not alike on the two sides.
        for q in guides.indices { for i in guides[q].tp.indices { guides[q].tp[i] += 0.0005 * sin(guides[q].sp[i] * (q == 0 ? 700 : 410)) } }
        let o = SheetMeshOptions()
        XCTAssertNil(sideRelief(mesh: mesh, guides: guides, alongS: true, minHeight: o.sideReliefMinHeight, options: o))
    }

    /// Print that is straight on a net that is right raises nothing.
    func testPrintReliefLeavesATrueNetAlone() {
        let truth = SurfaceSheet(length: 0.2794, width: 0.2159) { s, t in Vec3(s - 0.14, t - 0.108, 0) }
        var (mesh, data, eye) = underRead(truth, share: 1, h: 0.006)
        var guides: [MeshGuide] = []
        var c = 0.012
        while c < truth.length - 0.01 {
            var g = MeshGuide(kind: .print, alongS: false, rays: [], sp: [], tp: [])
            var a = 0.02
            // A traced line's own noise: a tenth of a millimetre, this way and that.
            while a < truth.width - 0.02 {
                let wob = 0.0001 * sin(a * 900 + c * 300)
                g.rays.append((truth.point(c + wob, a) - eye).normalized); g.sp.append(c + wob); g.tp.append(a); a += 0.004
            }
            guides.append(g)
            c += 0.008
        }
        var home = mesh.nodes
        let start = mesh.nodes
        var sum: [Double] = []
        XCTAssertNil(liftPrintRelief(mesh: &mesh, home: &home, data: &data, guides: guides, eye: eye,
                                     minHeight: SheetMeshOptions().reliefMinHeight, raisedSum: &sum, options: SheetMeshOptions()))
        XCTAssertEqual(mesh.nodes, start)
    }

    /// Straight print on a flat sheet that depth reads truly leaves the net where it is.
    func testPrintedLinesLeaveATrueNetAlone() {
        let truth = SurfaceSheet(length: 0.2794, width: 0.2159) { s, t in Vec3(s - 0.14, t - 0.108, 0) }
        var (mesh, data, eye) = underRead(truth, share: 1)
        let start = mesh.nodes
        var guides: [MeshGuide] = []
        var c = 0.02
        while c < truth.width - 0.01 {
            var g = MeshGuide(kind: .print, alongS: true, rays: [], sp: [], tp: [])
            var a = 0.01
            while a < truth.length - 0.005 {
                g.rays.append((truth.point(a, c) - eye).normalized); g.sp.append(a); g.tp.append(c)
                a += 0.004
            }
            guides.append(g)
            c += 0.02
        }
        var o = SheetMeshOptions()
        o.spacing = mesh.spacing
        o.iterations = 10
        let r = relaxSheetMesh(&mesh, data: &data, creaseS: [], guides: &guides, eye: eye, sideGap: nil, options: o)
        var worst = 0.0
        for k in mesh.nodes.indices { worst = max(worst, (mesh.nodes[k] - start[k]).length) }
        XCTAssertLessThan(worst, 0.0001)
        XCTAssertLessThan(try XCTUnwrap(r.printEndRms), 0.00002)
    }

    /// One end of the sheet curls up and depth reads the curl at 60% of its height, so
    /// the paper's far side, as the photo shows it, lands too far out on the net. Told
    /// the paper's size, the net takes the end up toward where it is.
    func testPaperSizeLiftsAnEndThatDepthReadsLow() {
        let length = 0.2794, width = 0.2159, flat = 0.18, radius = 0.08
        let truth = SurfaceSheet(length: length, width: width) { s, t in
            let a = max(0, s - flat) / radius
            return Vec3(min(s, flat) + radius * sin(a) - 0.14, t - 0.108, radius * (1 - cos(a)))
        }
        var (mesh, data, eye) = underRead(truth, share: 0.6, room: 3)
        var o = SheetMeshOptions()
        o.spacing = mesh.spacing
        o.iterations = 40
        _ = relaxSheetMesh(&mesh, data: &data, creaseS: [], options: o)
        let before = placement(mesh, truth, from: eye, where: 0.004)
        func side(alongS: Bool, at: Double, outward: Double) -> MeshGuide {
            var g = MeshGuide(kind: .side, alongS: alongS, outward: outward, rays: [], sp: [], tp: [])
            var a = 0.02
            while a < (alongS ? length : width) - 0.02 {
                let s = alongS ? a : at, t = alongS ? at : a
                g.rays.append((truth.point(s, t) - eye).normalized)
                g.sp.append(s); g.tp.append(t)
                a += 0.002
            }
            return g
        }
        var guides = [side(alongS: false, at: 0, outward: -1), side(alongS: false, at: length, outward: 1),
                      side(alongS: true, at: 0, outward: -1), side(alongS: true, at: width, outward: 1)]
        o.iterations = 40
        o.sideSigma = 0.0005; o.sideHuber = 0.002
        let r = relaxSheetMesh(&mesh, data: &data, creaseS: [], guides: &guides, eye: eye, sideGap: (length, width), options: o)
        let after = placement(mesh, truth, from: eye, where: 0.004)
        print(String(format: "paper size on an end read low: sides %.1f × %.1f -> %.1f × %.1f mm apart (paper %.1f × %.1f); raised paper's picture off by %.2f -> %.2f mm RMS; strings %.2f%%",
                     r.gapStart[0] * 1000, r.gapStart[1] * 1000, r.gapEnd[0] * 1000, r.gapEnd[1] * 1000, length * 1000, width * 1000,
                     before * 1000, after * 1000, r.worstStretch * 100))
        XCTAssertGreaterThan(abs(r.gapStart[0] / r.gapStart[1] / (length / width) - 1), 0.01)
        XCTAssertLessThan(abs(r.gapEnd[0] / r.gapEnd[1] / (length / width) - 1), 0.5 * abs(r.gapStart[0] / r.gapStart[1] / (length / width) - 1))
        XCTAssertLessThan(after, 0.9 * before)
        XCTAssertLessThan(r.worstStretch, 0.02)
    }

    /// The margin is the line most line starts lie on; an indented block beside it and a
    /// stray start are left out.
    func testMarginEndsFindsTheMarginAndLeavesIndentsOut() throws {
        var p: [Vec2] = []
        for k in 0..<14 { p.append(Vec2(20 + 0.01 * Double(k) + (k % 2 == 0 ? 0.1 : -0.1), 30 + 5 * Double(k))) }
        for k in 0..<5 { p.append(Vec2(32, 32.5 + 5 * Double(k))) }      // an indent
        p.append(Vec2(61, 80))                                           // a stray
        let m = try XCTUnwrap(marginEnds(p))
        XCTAssertEqual(Set(m), Set(0..<14))
        XCTAssertNil(marginEnds(Array(p[0..<6])))                        // too few to call a margin
    }

    /// Rows of print fix where the paper is across them, not along them. On a lifted
    /// corner that depth reads at half its height, the rows' starts stay off their
    /// straight line with the rows alone held, and come onto it when the margin is held too.
    func testMarginHoldsLineStartsSquareToTheRows() throws {
        let truth = ConeSheetSpec.liftedCorner(lift: 0.03).surface()
        func run(margin: Bool) throws -> (start: Double, end: Double, stretch: Double) {
            var (mesh, data, eye) = underRead(truth, share: 0.5)
            var o = SheetMeshOptions()
            o.spacing = mesh.spacing
            o.iterations = 40
            _ = relaxSheetMesh(&mesh, data: &data, creaseS: [], options: o)
            var guides: [MeshGuide] = []
            var starts = MeshGuide(kind: .margin, alongS: false, rays: [], sp: [], tp: [])
            let far = truth.length - 0.012
            var c = 0.02
            while c < truth.width - 0.01 {
                var g = MeshGuide(kind: .print, alongS: true, rays: [], sp: [], tp: [])
                var a = 0.02
                while a < far - 0.004 {
                    g.rays.append((truth.point(a, c) - eye).normalized); g.sp.append(a); g.tp.append(c)
                    a += 0.004
                }
                guides.append(g)
                // The rows end together at the lifted end.
                starts.rays.append((truth.point(far, c) - eye).normalized); starts.sp.append(far); starts.tp.append(c)
                c += 0.006
            }
            guides.append(starts)
            if !margin { o.marginSigma = 1 }            // seen and measured, but not held
            o.iterations = 30
            let r = relaxSheetMesh(&mesh, data: &data, creaseS: [], guides: &guides, eye: eye, sideGap: nil, options: o)
            return (try XCTUnwrap(r.marginStartRms), try XCTUnwrap(r.marginEndRms), r.worstStretch)
        }
        let without = try run(margin: false), with = try run(margin: true)
        print(String(format: "margin on a corner read low: line ends off straight %.2f mm; %.2f mm with rows alone, %.2f mm with the margin held; strings %.2f%%",
                     with.start * 1000, without.end * 1000, with.end * 1000, with.stretch * 100))
        XCTAssertGreaterThan(with.start, 0.0001)
        XCTAssertLessThan(with.end, 0.75 * without.end)
        XCTAssertLessThan(with.stretch, 0.02)
    }

    /// Depth that stands 0.4 mm off a flat net moves it; nodes held for want of evidence stay.
    func testHoldKeepsNodesWithNoEvidenceWhereTheyWere() {
        let truth = SurfaceSheet(length: 0.2, width: 0.15) { s, t in Vec3(s - 0.1, t - 0.075, 0) }
        func moved(hold: Bool) -> Double {
            var (mesh, data, _) = underRead(truth, share: 1)
            for q in data.indices { data[q].p.z += 0.0004 }
            let start = mesh.nodes
            var o = SheetMeshOptions()
            o.spacing = mesh.spacing
            o.iterations = 10
            var none: [MeshGuide] = []
            _ = relaxSheetMesh(&mesh, data: &data, creaseS: [], guides: &none, eye: .zero, sideGap: nil,
                               hold: hold ? (start, [Double](repeating: 1, count: start.count)) : nil, options: o)
            var sum = 0.0
            for k in start.indices { sum += (mesh.nodes[k] - start[k]).length }
            return sum / Double(start.count)
        }
        let free = moved(hold: false), held = moved(hold: true)
        print(String(format: "hold: nodes moved %.2f mm free, %.2f mm held", free * 1000, held * 1000))
        XCTAssertGreaterThan(free, 0.0002)
        XCTAssertLessThan(held, 0.5 * free)
    }

    /// The fine pass on a flat printed page that depth reads truly leaves the picture where
    /// the quick pass put it, and is quick about it.
    func testFinePassDefaultsAreTheQuickOnes() {
        let o = SheetMeshOptions()
        XCTAssertLessThanOrEqual(o.depthRounds + o.photoRounds, 20)
        XCTAssertTrue(o.margins); XCTAssertTrue(o.flatGate); XCTAssertTrue(o.paperByShape)
        XCTAssertLessThan(o.shapeReach, o.sizeReach)
    }

    // MARK: Fold length from the paper's sides, read finely

    func testFoldLengthIsOffAndTurnsOnEndsFoldsAndFineSides() {
        let o = SheetMeshOptions()
        XCTAssertFalse(o.foldLength); XCTAssertFalse(o.sideFine)
        var on = SheetMeshOptions()
        on.foldLength = true
        XCTAssertTrue(on.liftedEnds); XCTAssertTrue(on.sideReliefWhole); XCTAssertTrue(on.sideFine)
    }

    /// A side the colour put to the millimetre is found again in the photo to a tenth.
    func testASideIsFoundAgainInThePhotoToAFractionOfAPixel() throws {
        let flat = SurfaceSheet(length: 0.2794, width: 0.2159) { s, t in Vec3(s - 0.14, t - 0.108, 0) }
        let (mesh, _, _) = underRead(flat, share: 1, h: 0.006)
        // A camera 320 mm above the sheet, looking straight down: 4.7 pixels to the millimetre.
        let k = Intrinsics(fx: 1500, fy: 1500, cx: 700, cy: 550)
        let w2c = try XCTUnwrap(Mat4(rowMajor: [1, 0, 0, 0, 0, -1, 0, 0, 0, 0, -1, 0.32, 0, 0, 0, 1]))
        // The paper's low side wanders 0.4 mm either way; dark table beyond it.
        func edge(_ s: Double) -> Double { 0.0004 * sin(s * 40) }
        var still = RGB8Image(width: 1400, height: 1100)
        for y in 0..<1100 { for x in 0..<1400 {
            let wx = (Double(x) - k.cx) / k.fx * 0.32, wy = -(Double(y) - k.cy) / k.fy * 0.32
            let inside = (wy + 0.108 - edge(wx + 0.14)) * k.fy / 0.32
            let v = UInt8(40 + 190 * max(0, min(1, 0.5 + inside)))
            still.setPixel(x, y, (v, v, v))
        } }
        var trace = SideTrace(side: PageSide(alongT: false, outward: -1, at: 0, slope: 0, centre: 0.14))
        var s = 0.02
        while s < 0.26 { trace.along.append(s); trace.found.append(0); s += 0.002 }
        trace.stations = trace.along.count
        let fine = refineSideTraces([trace], mesh: mesh, still: still, intrinsics: k, worldToCamera: w2c, options: SheetMeshOptions())
        XCTAssertTrue(fine[0].fine)
        XCTAssertGreaterThan(fine[0].found.count, trace.found.count * 9 / 10)
        var worst = 0.0
        for i in fine[0].along.indices { worst = max(worst, abs(fine[0].found[i] - edge(fine[0].along[i]))) }
        print(String(format: "a side found again in the photo: off by %.2f mm at most (colour: 0.40 mm)", worst * 1000))
        XCTAssertLessThan(worst, 0.0001)
        // A photo with no edge in it leaves the side as it was.
        let blank = RGB8Image(width: 1400, height: 1100, fill: (200, 200, 200))
        let same = refineSideTraces([trace], mesh: mesh, still: blank, intrinsics: k, worldToCamera: w2c, options: SheetMeshOptions())
        XCTAssertFalse(same[0].fine)
        XCTAssertEqual(same[0].found, trace.found)
    }

    /// A narrow valley is read to its depth from sides found finely; the coarse reading rounds it off.
    func testFineSidesReadANarrowValleyToItsDepth() throws {
        let made = gutter(depth: 0.005, narrow: true)
        let mesh = made.mesh, truth = made.truth
        func worst(_ guides: [MeshGuide], _ o: SheetMeshOptions) throws -> Double {
            let found = try XCTUnwrap(sideRelief(mesh: mesh, guides: guides, alongS: true, minHeight: o.sideReliefMinHeight, options: o))
            var worst = 0.0
            for i in 4..<(mesh.nx - 4) {
                let s = mesh.s0 + Double(i) * mesh.spacing
                worst = max(worst, abs(found.lift[(mesh.ny / 2) * mesh.nx + i] - truth.point(s, 0).z))
            }
            return worst
        }
        var o = SheetMeshOptions()
        o.sideReliefWhole = true
        let coarse = try worst(made.guides, o)
        var guides = made.guides
        for q in guides.indices { guides[q].fine = true }
        // Sides not found finely are read as before, whatever the option says.
        o.sideFine = true
        XCTAssertEqual(try worst(made.guides, o), coarse, accuracy: 1e-12)
        let fine = try worst(guides, o)
        print(String(format: "sides over a valley 5 mm deep and 30 mm to either side: its height is off by %.1f mm read coarsely, %.1f mm read finely",
                     coarse * 1000, fine * 1000))
        XCTAssertLessThan(fine, coarse - 0.0005)
        XCTAssertLessThan(fine, 0.001)
    }

    /// A net whose rim the depth left low is carried straight on to its sides from
    /// further in, and the difference is the rim's lift.
    func testTheNetIsCarriedStraightOnToItsSides() {
        let flat = SurfaceSheet(length: 0.2794, width: 0.2159) { s, t in Vec3(s - 0.14, t - 0.108, 0) }
        let (start, _, _) = underRead(flat, share: 1, h: 0.006)
        var mesh = start
        // The rim, 12 mm in from the low side, lies up to 3 mm low about the middle of its length.
        for j in 0...2 { for i in 0..<mesh.nx {
            let d = (Double(i) * mesh.spacing - 0.14) / 0.05
            mesh.nodes[j * mesh.nx + i].z = -0.003 * exp(-0.5 * d * d)
        } }
        let bounds = FlatBounds(sMin: 0, sMax: flat.length, tMin: 0, tMax: flat.width)
        let o = SheetMeshOptions()
        let ruled = ruledNet(mesh, bounds: bounds, alongS: true, lean: nil, options: o)
        for k in ruled.nodes.indices { XCTAssertEqual(ruled.nodes[k].z, 0, accuracy: 1e-9) }
        // Further in than the strips it is the net itself.
        let j = mesh.ny / 2
        for i in 0..<mesh.nx { XCTAssertEqual(ruled.nodes[j * mesh.nx + i], mesh.nodes[j * mesh.nx + i]) }
        let lift = stripLift(mesh: mesh, ruled: ruled, bounds: bounds, alongS: true)
        let mid = Int((0.14 / mesh.spacing).rounded())
        // (Less than the 3 mm it lies low: what is even along the rim is not a lift.)
        XCTAssertGreaterThan(lift[mid], 0.001)
        XCTAssertEqual(lift[j * mesh.nx + mid], 0, accuracy: 1e-9)
        // A net that is straight to its sides already is left alone.
        XCTAssertEqual(ruledNet(start, bounds: bounds, alongS: false, lean: nil, options: o).nodes.map { $0.z }.map { abs($0) }.max() ?? 1, 0, accuracy: 1e-9)
    }

    /// Depth points under paper the sides raised go with it when asked, and keep their say.
    func testRaisedPaperTakesItsDepthPointsAlong() {
        let flat = SurfaceSheet(length: 0.2794, width: 0.2159) { s, t in Vec3(s - 0.14, t - 0.108, 0) }
        var (mesh, data, eye) = underRead(flat, share: 1, h: 0.006)
        var home = mesh.nodes
        let before = data
        var lift = [Double](repeating: 0, count: mesh.nodes.count)
        for j in 0..<mesh.ny { for i in 0..<mesh.nx {
            let d = (Double(i) * mesh.spacing - 0.14) / 0.02
            lift[j * mesh.nx + i] = -0.004 * exp(-0.5 * d * d)
        } }
        _ = raiseNet(mesh: &mesh, home: &home, data: &data, lift: lift, said: lift.map { abs($0) > 1e-5 ? 1 : 0 },
                     alongS: true, moveData: true, eye: eye, options: SheetMeshOptions())
        var lowest = 0.0
        for q in data.indices {
            XCTAssertEqual(data[q].w, before[q].w)
            lowest = min(lowest, data[q].p.z)
        }
        XCTAssertEqual(lowest, -0.004, accuracy: 0.0005)
        XCTAssertEqual(mesh.nodes.map { $0.z }.min() ?? 0, -0.004, accuracy: 0.0005)
    }
}
