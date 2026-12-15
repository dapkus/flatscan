import Foundation
import XCTest
@testable import FlattenKit

/// Paper lost at creases. The sensor smooths its depth map, so a sharp crease reaches the
/// flattener rounded off, and paper measured along the rounded corner is shorter than
/// the paper is: marks printed evenly down the sheet come out closer together beside
/// each crease. These tests smooth a synthetic sheet's depth the same way and measure
/// the spacing of such marks in the flat sheet, by geometry alone: a mark's true place
/// in the photo, followed along its sight line to the fitted surface and unrolled.
final class CreaseLengthTests: XCTestCase {
    /// Marks every 10 mm down the sheet (across the creases), on three lines.
    private let pitch = 0.010
    private let firstMark = 0.015

    private struct Spacing {
        /// Distance between neighbouring marks in the flat sheet, mean over the lines, meters.
        var gaps: [Double] = []
        /// Paper missing within 30 mm of each crease, meters: the sum of (pitch − gap).
        var eaten: [Double] = []
        /// The same over the whole sheet.
        var eatenInAll = 0.0
        var words: String {
            gaps.map { String(format: "%.2f", $0 * 1000) }.joined(separator: " ")
                + " | eaten at creases " + eaten.map { String(format: "%.2f", $0 * 1000) }.joined(separator: ", ")
                + String(format: " mm, %.2f mm in all", eatenInAll * 1000)
        }
    }

    private func config(_ sheet: SheetSpec, smoothing: Int, seed: UInt64) -> SyntheticConfig {
        var cfg = SyntheticConfig()
        cfg.sheet = sheet
        cfg.scene = .desk(otherSheets: 0)
        cfg.noiseSigma = 0.003; cfg.frameCount = 12; cfg.seed = seed
        cfg.depthSmoothingRadius = smoothing
        cfg.stillWidth = 1008; cfg.stillHeight = 756
        return cfg
    }

    /// `asItWas`: one smoothing everywhere in the quick pass, and every string of the net
    /// as long as the flat paper between its ends. `free`: the net is not held to the
    /// quick pass's surface where it has no print near, as it is not on a printed page.
    private func options(net: Bool, asItWas: Bool = false, free: Bool = false) -> FlattenOptions {
        var o = FlattenOptions()
        o.dpi = 100
        o.makePlain = false
        o.evenShading = false
        o.polishLines = false
        o.reportWrinkles = false
        o.sheetMesh = net
        if asItWas {
            o.analysis.fold.flankWavelength = 0
            o.mesh.creaseStrings = false
        } else {
            o.analysis.fold.flankWavelength = 0.015
            o.mesh.creaseStrings = true
        }
        if free { o.mesh.flatGate = false }
        return o
    }

    /// Where a sight line meets the net, in the net's turned flat coordinates.
    private func meet(_ mesh: SheetMesh, eye: Vec3, direction: Vec3, from start: (sp: Double, tp: Double)) -> (sp: Double, tp: Double) {
        var sp = start.sp, tp = start.tp
        let d = direction.normalized
        let e = mesh.spacing * 0.05
        for _ in 0..<40 {
            let on = mesh.pointTurned(sp, tp)
            let su = (mesh.pointTurned(sp + e, tp) - mesh.pointTurned(sp - e, tp)) / (2 * e)
            let sv = (mesh.pointTurned(sp, tp + e) - mesh.pointTurned(sp, tp - e)) / (2 * e)
            let r = on - eye
            let pr = r - d * r.dot(d), pu = su - d * su.dot(d), pv = sv - d * sv.dot(d)
            let uu = pu.dot(pu), uv = pu.dot(pv), vv = pv.dot(pv)
            let det = uu * vv - uv * uv
            guard det > 1e-9 else { break }
            let ru = -pu.dot(pr), rv = -pv.dot(pr)
            var ds = (vv * ru - uv * rv) / det, dt = (uu * rv - uv * ru) / det
            let len = (ds * ds + dt * dt).squareRoot()
            if len > mesh.spacing { ds *= mesh.spacing / len; dt *= mesh.spacing / len }
            sp += ds; tp += dt
            if len < 1e-8 { break }
        }
        return (sp, tp)
    }

    /// Spacing of the marks in the flat sheet a result gives: through its net when it
    /// has one, else through the quick pass's surface.
    private func spacing(_ cap: SyntheticCapture, _ r: FlattenResult) throws -> Spacing {
        let sheet = cap.sheet
        let inv = try XCTUnwrap(cap.stillTruePose).inverseRigid
        let used = r.worldToCamera.inverseRigid
        let count = Int(((sheet.spec.length - 2 * firstMark) / pitch).rounded(.down)) + 1
        var sums = [Double](repeating: 0, count: count - 1)
        var lines = 0.0
        for f in [0.25, 0.5, 0.75] {
            var flat: [Vec2] = []
            for i in 0..<count {
                let cam = inv.transformPoint(sheet.point(s: firstMark + Double(i) * pitch, t: f * sheet.spec.width))
                let dir = used.r * Vec3(cam.x / cam.z, cam.y / cam.z, 1)
                guard let hit = r.model.intersect(rayOrigin: used.t, direction: dir) else { break }
                if let mesh = r.mesh {
                    let q = meet(mesh, eye: used.t, direction: dir, from: mesh.turned(hit.s, hit.t))
                    flat.append(Vec2(q.sp, q.tp))
                } else {
                    flat.append(Vec2(hit.s, hit.t))
                }
            }
            guard flat.count == count else { continue }
            for i in 0..<(count - 1) {
                let dx = flat[i + 1].x - flat[i].x, dy = flat[i + 1].y - flat[i].y
                sums[i] += (dx * dx + dy * dy).squareRoot()
            }
            lines += 1
        }
        XCTAssertGreaterThan(lines, 0)
        var out = Spacing()
        out.gaps = sums.map { $0 / max(1, lines) }
        for c in sheet.spec.creasePositions {
            var lost = 0.0
            for i in out.gaps.indices where abs(firstMark + (Double(i) + 0.5) * pitch - c) <= 0.03 { lost += pitch - out.gaps[i] }
            out.eaten.append(lost)
        }
        out.eatenInAll = out.gaps.reduce(0) { $0 + pitch - $1 }
        return out
    }

    private func flatten(_ cap: SyntheticCapture, _ o: FlattenOptions) throws -> FlattenResult {
        let photo = try XCTUnwrap(cap.still)
        let maps = cap.depthMaps
        return try flattenCapture(manifest: cap.manifest, still: photo, stillIndex: 0, options: o, depth: { maps[$0.index] })
    }

    /// Each sheet at each smoothing of the depth, through the quick pass and the net, as
    /// they were and as they are. Printed, and held to what was measured.
    func testFoldedPaperKeepsItsLengthAtTheCreases() throws {
        let sheets: [(String, SheetSpec)] = [
            // Flat panels meeting at sharp creases: nothing hidden beside the crease.
            ("thirds 30°", .letter(foldAnglesDeg: [-30, -30])),
            // A letter as it lies when opened: a ridge at each crease, the paper rolling
            // up to it over 3 cm. Each ridge holds 2.6 mm more paper than its footprint.
            ("puckers 60°/3 cm", .puckered(ridgeDeg: [-60, -60], flank: 0.03)),
        ]
        let variants: [(String, FlattenOptions)] = [
            ("quick as it was", options(net: false, asItWas: true)),
            ("quick", options(net: false)),
            ("net as it was", options(net: true, asItWas: true)),
            ("net", options(net: true)),
            ("free net as it was", options(net: true, asItWas: true, free: true)),
            ("free net", options(net: true, free: true)),
        ]
        var eaten: [String: [Double]] = [:]
        for (name, sheet) in sheets {
            for smoothing in [0, 2, 4] {
                let cap = makeSyntheticCapture(config(sheet, smoothing: smoothing, seed: 411))
                for (label, o) in variants {
                    let t0 = Date()
                    let r = try flatten(cap, o)
                    let sp = try spacing(cap, r)
                    let s = r.summary
                    eaten["\(name), \(smoothing), \(label)"] = sp.eaten
                    print(String(format: "crease length [%@, smoothing %d] %@: %@; %@, %d creases (%@), net %@; %.1f s",
                                 name, smoothing, label, sp.words,
                                 r.model.isCurved ? "curve" : "panels", s.creases.count,
                                 s.creases.map { String(format: "%.0f mm %.1f°", $0.positionMM, $0.foldAngleDeg) }.joined(separator: ", "),
                                 r.mesh == nil ? "no" : "yes", Date().timeIntervalSince(t0)))
                    XCTAssertEqual(sp.eaten.count, 2)
                    XCTAssertEqual(r.mesh != nil, o.sheetMesh, "\(name), smoothing \(smoothing), \(label)")
                }
            }
        }
        func worst(_ key: String) -> Double { (eaten[key] ?? [.infinity]).max() ?? .infinity }
        func least(_ key: String) -> Double { (eaten[key] ?? [-.infinity]).min() ?? -.infinity }
        let puckers = "puckers 60°/3 cm", thirds = "thirds 30°"
        // The defect: a puckered crease lost a millimetre and a half, even with depth as
        // sharp as the paper (measured 1.66 and 1.52 mm through the quick pass).
        XCTAssertGreaterThan(least("\(puckers), 0, quick as it was"), 0.0012)
        XCTAssertGreaterThan(least("\(puckers), 0, net as it was"), 0.0012)
        // Now, with sharp depth: 0.49 and 0.38 mm, and the net keeps it.
        for path in ["quick", "net", "free net"] {
            XCTAssertLessThan(worst("\(puckers), 0, \(path)"), 0.0007, path)
        }
        // With the depth smoothed the sensor's rounding is still there: part comes back
        // (1.85 → 1.05 mm at radius 2, 2.14 → 1.71 mm at radius 4), not all.
        XCTAssertLessThan(worst("\(puckers), 2, quick"), worst("\(puckers), 2, quick as it was") - 0.0004)
        XCTAssertLessThan(worst("\(puckers), 4, quick"), worst("\(puckers), 4, quick as it was") - 0.0002)
        // Nowhere is a crease worse off than it was, and nowhere is paper made up.
        for sheet in [thirds, puckers] {
            for smoothing in [0, 2, 4] {
                for path in ["quick", "net", "free net"] {
                    let key = "\(sheet), \(smoothing), \(path)"
                    XCTAssertLessThan(worst(key), worst(key + " as it was") + 0.00005, key)
                    XCTAssertGreaterThan(least(key), -0.00015, key)
                }
            }
        }
        // Flat panels at sharp creases: the net cut each corner by a node's width of
        // paper (0.11 and 0.15 mm at the second crease); its strings now know the fold.
        XCTAssertLessThan(worst("\(thirds), 0, net"), 0.00006)
        XCTAssertLessThan(worst("\(thirds), 0, free net"), 0.00006)
    }

    /// A string across a fold is the chord, not the paper; along the fold it is the paper.
    func testStringAcrossAFoldIsTheChord() {
        let turn = 60 * Double.pi / 180
        // Square across the crease, half on each side: two halves at 60° to each other.
        XCTAssertEqual(foldedChord(from: -0.003, to: 0.003, flat: 0.006, creaseS: [0], creaseTurn: [turn]),
                       0.006 * cos(turn / 2), accuracy: 1e-12)
        // A third on one side.
        let a = 0.002, b = 0.004
        XCTAssertEqual(foldedChord(from: -a, to: b, flat: a + b, creaseS: [0], creaseTurn: [turn]),
                       (a * a + b * b + 2 * a * b * cos(turn)).squareRoot(), accuracy: 1e-12)
        // A diagonal string: only its part across the crease turns. Its ends, in space.
        let p = Vec3(-0.003, 0, 0), q = Vec3(0.003 * cos(turn), 0.006, 0.003 * sin(turn))
        XCTAssertEqual(foldedChord(from: -0.003, to: 0.003, flat: 0.006 * 2.0.squareRoot(), creaseS: [0], creaseTurn: [turn]),
                       (q - p).length, accuracy: 1e-12)
        // Not across any crease, or with no fold known: the paper's own length.
        XCTAssertEqual(foldedChord(from: 0.001, to: 0.007, flat: 0.006, creaseS: [0], creaseTurn: [turn]), 0.006)
        XCTAssertEqual(foldedChord(from: -0.003, to: 0.003, flat: 0.006, creaseS: [0], creaseTurn: []), 0.006)
        XCTAssertEqual(foldedChord(from: 0.002, to: 0.002, flat: 0.006, creaseS: [0.002], creaseTurn: [turn]), 0.006)
    }
}
