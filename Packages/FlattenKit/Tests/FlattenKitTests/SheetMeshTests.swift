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

    /// A crease is as free to bend as its own fold needs: a slight one hardly more than the paper round it.
    func testASlightFoldIsNotAFreeCrease() {
        let o = SheetMeshOptions()
        XCTAssertEqual(creaseFreedom(foldDeg: 0, options: o), 1)
        XCTAssertLessThan(creaseFreedom(foldDeg: -3, options: o), 2)
        XCTAssertEqual(creaseFreedom(foldDeg: -20, options: o), o.creaseFreedom)
        XCTAssertEqual(creaseFreedom(foldDeg: 8, options: o), creaseFreedom(foldDeg: -8, options: o))
        XCTAssertLessThan(creaseFreedom(foldDeg: 5, options: o), creaseFreedom(foldDeg: 8, options: o))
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

    /// On a spread a line of print across the pages holds the net to its very ends, for the paper dives at the spine; on a sheet its rough end strips are left out.
    func testPrintAcrossABookIsHeldToItsEnds() throws {
        // Flat paper, 210 by 100 mm, from 400 mm above; on each half eight rules of print, one from 10 to 95 mm along, one from 115 to 200.
        let h = 0.006, nx = 36, ny = 18
        var nodes: [Vec3] = []
        for j in 0..<ny { for i in 0..<nx { nodes.append(Vec3(Double(i) * h, Double(j) * h, 0)) } }
        let mesh = SheetMesh(s0: 0, t0: 0, spacing: h, nx: nx, ny: ny, rotation: 0, nodes: nodes)
        let eye = Vec3(0.105, 0.05, 0.4), pose = lookAt(eye: eye, target: Vec3(0.105, 0.05, 0), rightHint: Vec3(1, 0, 0))
        let k = Intrinsics(fx: 2400, fy: 2400, cx: 750, cy: 450), w2c = pose.inverseRigid
        var photo = RGB8Image(width: 1500, height: 900, fill: (235, 235, 235))
        for row in 0..<8 {
            let t = 0.02 + Double(row) * 0.008
            for start in [0.01, 0.115] { for a in stride(from: start, through: start + 0.085, by: 0.0001) { for b in stride(from: 0, to: 0.0008, by: 0.0001) {
                let q = try XCTUnwrap(k.project(w2c.transformPoint(Vec3(a, t + b, 0))))
                photo.setPixel(Int(q.x), Int(q.y), (40, 40, 40))
            } } }
        }
        func ends(spread: Bool) throws -> (outer: Double, spine: Double, count: Int) {
            var o = SheetMeshOptions()
            o.spread = spread
            let guides = printGuides(mesh: mesh, bounds: FlatBounds(sMin: 0, sMax: 0.21, tMin: 0, tMax: 0.1), still: photo, intrinsics: k,
                                     worldToCamera: w2c, eye: eye, options: o).filter { $0.kind == .print && $0.alongS }
            // The left page's lines: how far the guides stop short of the print at each end.
            let left = guides.filter { ($0.sp.max() ?? 1) < 0.105 }
            return (try XCTUnwrap(left.compactMap { $0.sp.min() }.max()) - 0.01, 0.095 - (try XCTUnwrap(left.compactMap { $0.sp.max() }.min())), guides.count)
        }
        let book = try ends(spread: true), sheet = try ends(spread: false)
        print("print guides stop short of the print by (outer end, spine), mm: a book", book.outer * 1000, book.spine * 1000, "a sheet", sheet.outer * 1000, sheet.spine * 1000)
        XCTAssertEqual(book.count, 16)
        XCTAssertEqual(sheet.count, 16)
        XCTAssertLessThan(book.spine, sheet.spine - 0.003)
        XCTAssertLessThan(book.outer, sheet.outer - 0.003)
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
        for pass in 0..<SheetMeshLimits.reliefPasses {
            var placed = guides, none: [MeshDatum] = [], copy = mesh
            var still = o
            still.iterations = 0
            _ = relaxSheetMesh(&copy, data: &none, creaseS: [], guides: &placed, eye: eye, sideGap: nil, options: still)
            if let found = liftPrintRelief(mesh: &mesh, home: &home, data: &data, guides: placed, eye: eye,
                                           minHeight: pass == 0 ? SheetMeshLimits.reliefMinHeight : SheetMeshLimits.reliefMoreHeight,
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

    // MARK: print and sides of a sheet of known paper

    /// A flat Letter sheet under a camera, its paper known or not, seen by `rows` rows of print `askew` degrees off
    /// square to it, and by its four sides, each of them traced `sidesAskew` degrees off.
    /// Returns how far print lands from its place on the net settled on it all, RMS, meters, and the directions the
    /// rows and the short sides were held to, degrees.
    private func settled(rows: Int = 20, askew: Double = 0, sidesAskew: Double = 0, known: Bool = true) -> (off: Double, print: Double, sides: Double) {
        let truth = SurfaceSheet(length: 0.2794, width: 0.2159) { s, t in Vec3(s - 0.14, t - 0.108, 0) }
        var (mesh, data, eye) = underRead(truth, share: 1)
        var guides: [MeshGuide] = []
        func add(_ kind: MeshGuide.Kind, alongS: Bool, outward: Double = 0, at place: Double, askew: Double) {
            var g = MeshGuide(kind: kind, alongS: alongS, outward: outward, rays: [], sp: [], tp: [])
            let length = alongS ? truth.length : truth.width, lean = tan((alongS ? -askew : askew) * .pi / 180)
            for a in stride(from: 0.012, through: length - 0.012, by: 0.004) {
                let c = place + lean * (a - length / 2), s = alongS ? a : c, t = alongS ? c : a
                g.rays.append((truth.point(s, t) - eye).normalized); g.sp.append(s); g.tp.append(t)
            }
            guides.append(g)
        }
        for i in 0..<rows { add(.print, alongS: false, at: 0.03 + 0.011 * Double(i), askew: askew) }
        for alongS in [true, false] {
            add(.side, alongS: alongS, outward: -1, at: 0, askew: sidesAskew)
            add(.side, alongS: alongS, outward: 1, at: alongS ? truth.width : truth.length, askew: sidesAskew)
        }
        var o = SheetMeshOptions()
        o.spacing = mesh.spacing
        o.iterations = 40
        _ = relaxSheetMesh(&mesh, data: &data, creaseS: [], guides: &guides, eye: eye,
                           sideGap: known ? (truth.length, truth.width) : nil, options: o)
        func direction(_ kind: MeshGuide.Kind) -> Double { atan(guides.first { $0.kind == kind && !$0.alongS }?.slope ?? 0) * 180 / .pi }
        return (placement(mesh, truth, from: eye, where: -1), direction(.print), direction(.side))
    }

    /// The sides of a sheet of known paper are held square to its print, not to where each was traced; those of any
    /// other sheet are held to their own direction, and so are those of a sheet with next to no print on it.
    func testRowsRunSquareToTheSidesOfAKnownPaper() {
        let known = settled(sidesAskew: 0.5), other = settled(sidesAskew: 0.5, known: false), bare = settled(rows: 1, sidesAskew: 0.5)
        XCTAssertEqual(known.sides, known.print, accuracy: 1e-9)
        XCTAssertEqual(known.print, 0, accuracy: 0.05)
        XCTAssertGreaterThan(abs(other.sides - other.print), 0.2)
        XCTAssertGreaterThan(abs(bare.sides - bare.print), 0.2)
    }

    /// Print that is truly askew on its sheet does not bend the sheet.
    func testPrintAskewOnAKnownPaperDoesNotBendTheSheet() {
        for askew in [0, 0.5, 1.0, 2.0] { XCTAssertLessThan(settled(askew: askew).off, 0.0003, "print \(askew) degrees askew") }
    }

    // MARK: a side the net would move, and the outline judge's say on it

    /// A flat sheet seen from straight above, whose paper runs on 40 mm past one side of the outline given (the
    /// outline stops short there). The net moves that side out to the paper's edge. Asked, the outline judge's
    /// side terms decide whether the move stands: it does when they say as much for the outline moved, or less
    /// by under `OutlinePool.sureMargin`, and does not when they say plainly less.
    func testASideTheNetWouldMoveStandsOnlyIfTheJudgeDoesNotSayPlainlyLess() {
        let (mesh, page, look, k) = sheetCutShort(table: (70, 50, 40))
        func width(_ corners: [Vec3]) -> Double { (corners.map { $0.x }.max() ?? 0) - (corners.map { $0.x }.min() ?? 0) }
        func refit(_ say: (([Vec3]) -> SideSay)?) -> (moved: [Double], log: [String]) {
            var log: [String] = []
            let r = refitPageSides(mesh: mesh, page: page, look: look, intrinsics: k, worldToCamera: .identity,
                                   sideSay: say, log: &log)
            return (r.moved, log)
        }
        // Not asked: the side moves out to the paper's edge, the others stay.
        let alone = refit(nil)
        XCTAssertEqual(alone.moved[1], 0.04, accuracy: 0.0005, "\(alone.log)")
        XCTAssertEqual([alone.moved[0], alone.moved[2], alone.moved[3]], [0, 0, 0])
        // The judge says the same for the outline wherever that side is, or a little less: the move stands.
        XCTAssertEqual(refit { _ in SideSay(score: 1.2) }.moved[1], alone.moved[1], accuracy: 1e-9)
        let little = 0.5 * OutlinePool.sureMargin
        XCTAssertEqual(refit { SideSay(score: 1.2 - little * (width($0) - 0.2) / 0.04) }.moved[1], alone.moved[1], accuracy: 1e-9)
        // It says plainly less for the outline with the side moved: the side is left as it was, and the log says why.
        let plain = 2 * OutlinePool.sureMargin
        let held = refit { SideSay(score: 1.2 - plain * (width($0) - 0.2) / 0.04) }
        XCTAssertEqual(held.moved, [0, 0, 0, 0], "\(held.log)")
        XCTAssertTrue(held.log.contains { $0.contains("judge") }, "\(held.log)")
        // And more for it: the move stands.
        XCTAssertEqual(refit { SideSay(score: 1.2 + plain * (width($0) - 0.2) / 0.04) }.moved[1], alone.moved[1], accuracy: 1e-9)
        // The side as it stands is a little inside a good place, and poor for that alone: the move is weighed
        // against the good place. A good place further off than a side wanders does not count.
        for (good, moves) in [(0.002, false), (0.006, true)] {
            let r = refit { SideSay(score: abs(width($0) - 0.2 - good) < 0.0008 ? 1.2 : 1.0) }
            XCTAssertEqual(r.moved[1] > 0, moves, "a good place \(good * 1000) mm out: \(r.log)")
        }
        // The place it would move to is weighed the same way: poor to the millimetre, but good two millimetres short of it,
        // it stands; good only further off than a side wanders, it does not.
        for (short, moves) in [(0.002, true), (0.006, false)] {
            let r = refit { SideSay(score: width($0) < 0.21 ? 1.2 : abs(width($0) - 0.2 - (0.04 - short)) < 0.0008 ? 1.2 : 1.0) }
            XCTAssertEqual(r.moved[1] > 0, moves, "good \(short * 1000) mm short of the paper's edge: \(r.log)")
        }
    }

    /// What the paper's colour runs on to beyond a step up in height is another thing, lying on the sheet or
    /// standing beside it: the judge that finds the outlines alike otherwise does not let the side pass over it.
    /// A step down (the end of a thick book's page block over its lower leaves), or a small one, is no such thing.
    func testASideDoesNotMoveOverAStepUp() {
        let (mesh, page, look, k) = sheetCutShort(table: (70, 50, 40))
        for (step, moves) in [(-2 * OutlineWeight.stepUpMM, false), (-OutlineWeight.stepUpMM, false), (-0.5 * OutlineWeight.stepUpMM, true),
                              (2 * OutlineWeight.stepUpMM, true)] {
            var log: [String] = []
            let r = refitPageSides(mesh: mesh, page: page, look: look, intrinsics: k, worldToCamera: .identity,
                                   sideSay: { _ in SideSay(score: 1.2, stepDownMM: [nil, step, nil, nil]) }, log: &log)
            XCTAssertEqual(r.moved[1] > 0, moves, "a step of \(step) mm: \(log)")
        }
        // Across another side it says nothing of this one.
        var log: [String] = []
        let r = refitPageSides(mesh: mesh, page: page, look: look, intrinsics: k, worldToCamera: .identity,
                               sideSay: { _ in SideSay(score: 1.2, stepDownMM: [-20, nil, -20, -20]) }, log: &log)
        XCTAssertGreaterThan(r.moved[1], 0, "\(log)")
    }

    /// A side is placed where the paper ends in the photo, on a dark table and on one much the paper's colour,
    /// where the picture with its print wiped out shows paper for some millimetres more.
    func testTheTracedSideIsWhereThePaperEnds() {
        for table: (UInt8, UInt8, UInt8) in [(70, 50, 40), (150, 130, 110), (190, 165, 130)] {
            let (mesh, page, look, k) = sheetCutShort(table: table)
            let traces = tracePageSides(mesh: mesh, page: page, look: look, intrinsics: k, worldToCamera: .identity)
            XCTAssertEqual(traces.count, 4)
            for (i, end) in [0.02, 0.26, 0.20, 0.02].enumerated() {
                let t = traces[[3, 1, 2, 0][i]]
                XCTAssertTrue(t.seen, "table \(table), side \(i)")
                guard t.seen else { continue }
                let found = t.found.sorted()
                XCTAssertEqual(found[found.count / 2], end, accuracy: 0.0005, "table \(table), side \(i)")
            }
        }
    }

    /// Where what lies beyond the last paper seen is the paper's colour too, no edge is made up.
    func testNoEdgeIsTracedWhereTheColourDoesNotChange() {
        let (mesh, page, look, k) = sheetCutShort(table: (228, 226, 220))
        var strict = look
        strict.tol1 = 0; strict.tol2 = 0      // nothing but the paper's very colour passes, so the walk ends at the sheet's end
        let traces = tracePageSides(mesh: mesh, page: page, look: strict, intrinsics: k, worldToCamera: .identity)
        for t in traces { XCTAssertFalse(t.seen); XCTAssertEqual(t.found.count, 0) }
    }

    /// A flat net seen from straight above, paper from s = 20 to 260 mm and t = 20 to 200 mm in the photo on a
    /// table of the colour given, and an outline that stops 40 mm short of the sheet's high-s side.
    private func sheetCutShort(table: (UInt8, UInt8, UInt8)) -> (mesh: SheetMesh, page: FlatPage, look: PaperLook, k: Intrinsics) {
        let k = Intrinsics(fx: 2000, fy: 2000, cx: 800, cy: 650)
        let depth = 0.4
        // The net: flat, s and t from 0, the camera at the world's origin looking along z.
        let h = 0.006, nx = 51, ny = 41
        var nodes: [Vec3] = []
        for j in 0..<ny { for i in 0..<nx { nodes.append(Vec3(Double(i) * h - 0.15, Double(j) * h - 0.12, depth)) } }
        let mesh = SheetMesh(s0: 0, t0: 0, spacing: h, nx: nx, ny: ny, rotation: 0, nodes: nodes)
        // The photo: paper from s = 20 to 260 mm and t = 20 to 200 mm, on a dark table.
        var still = RGB8Image(width: 1600, height: 1300, fill: table)
        for y in 0..<still.height {
            for x in 0..<still.width {
                let s = (Double(x) - k.cx) / k.fx * depth + 0.15, t = (Double(y) - k.cy) / k.fy * depth + 0.12
                if s >= 0.02, s <= 0.26, t >= 0.02, t <= 0.20 { still.setPixel(x, y, (236, 234, 228)) }
            }
        }
        var look = PaperLook(still: still, mmPerPixel: depth / k.fx * 1000)
        XCTAssertTrue(look.learn([(Double, Double, Double)](repeating: (236, 234, 228), count: 60)))
        // The outline: the sheet cut 40 mm short at its high-s side.
        let page = flatPage(corners: [Vec2(0.02, 0.02), Vec2(0.22, 0.02), Vec2(0.22, 0.20), Vec2(0.02, 0.20)], refinedSides: 4)
        return (mesh, page, look, k)
    }

    // MARK: relief from the paper's own sides

    /// A flat net under a sheet that truly has a gutter across it (a valley with a hump
    /// either side, as a sheet folded in half and opened lies), and the two long sides of
    /// the paper as sight lines to its true edges. `only` bends one side alone.
    private func gutter(depth: Double, onlyOneSide: Bool = false) -> (mesh: SheetMesh, guides: [MeshGuide], eye: Vec3, truth: SurfaceSheet) {
        let length = 0.2794, width = 0.2159
        func rise(_ s: Double) -> Double {
            // Humps `depth` high, 45 mm either side of the middle; the fold and the ends lie low.
            let d = abs(s - length / 2)
            return d < 0.045 ? depth * d / 0.045 : depth * max(0, 1 - (d - 0.045) / 0.07)
        }
        let truth = SurfaceSheet(length: length, width: width) { s, t in
            Vec3(s - 0.14, t - 0.108, rise(s))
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
                                     minHeight: SheetMeshLimits.reliefMinHeight, raisedSum: &sum, options: SheetMeshOptions()))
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
        XCTAssertLessThan(SheetMeshLimits.shapeReach, o.sizeReach)
    }

    func testSidesThatAskForMoreThanDepthCanMissAreNotBelieved() {
        // A first look, within what depth can miss; a second that finds little left; one that finds as much again.
        XCTAssertNil(sidesNotBelieved(height: 0.006, before: nil, asked: 0.006))
        XCTAssertNil(sidesNotBelieved(height: 0.001, before: 0.006, asked: 0.007))
        XCTAssertNotNil(sidesNotBelieved(height: 0.005, before: 0.006, asked: 0.011))
        // Stiff sides: each look finds less than half of the one before, and in all they ask for 14.6 mm.
        XCTAssertNil(sidesNotBelieved(height: -0.0103, before: nil, asked: 0.0103))
        XCTAssertNotNil(sidesNotBelieved(height: -0.0043, before: -0.0103, asked: 0.0146))
    }
}
