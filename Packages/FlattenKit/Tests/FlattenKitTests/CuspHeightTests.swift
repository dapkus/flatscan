import Foundation
import XCTest
@testable import FlattenKit

/// A cusp's height measured between photos. A folded sheet is made whole: a net that
/// lies flat (depth does not show the crease), the paper standing off it at a crease,
/// and three cameras a centimetre or two apart that each see patches of print on the
/// paper to a fraction of a pixel. Each patch is placed in space from the three views,
/// as parallax places it; the cusp's height and reach must come back from the patches,
/// whatever height the kinks first gave it.
final class CuspHeightTests: XCTestCase {
    private struct Dice {
        var state: UInt64
        mutating func next() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 11) / Double(1 << 53)
        }
        mutating func bell() -> Double { (0..<12).reduce(-6.0) { s, _ in s + next() } }
    }

    private func flatNet() -> SheetMesh {
        let h = 0.006, nx = 48, ny = 37
        var nodes: [Vec3] = []
        for j in 0..<ny { for i in 0..<nx { nodes.append(Vec3(Double(i) * h, Double(j) * h, 0)) } }
        return SheetMesh(s0: 0, t0: 0, spacing: h, nx: nx, ny: ny, rotation: 0, nodes: nodes)
    }

    private func crease(height: Double, reach: Double = 0.018, other: Double? = nil, power: Int = 2) -> SheetCrease {
        SheetCrease(sp: 0.141, tp: 0.108, alongS: tan(3 * Double.pi / 180), alongT: 1, height: height,
                    lo: -0.10, hi: 0.10, reach: reach, reachOther: other, power: power)
    }

    /// Patches of print every 4 mm on `paper`, each placed from three cameras looking
    /// down from 300 mm, the others `baseline` and half of it from the first, with
    /// `pixel` of noise in each view (focal length 1500 pixels).
    private func patches(paper: SheetMesh, baseline: Double, pixel: Double, dice: inout Dice) -> [ReliefPatch] {
        let f = 1500.0
        let eyes = [Vec3(0.14, 0.10, 0.30), Vec3(0.14 + baseline, 0.10, 0.30), Vec3(0.14, 0.10 + baseline / 2, 0.302)]
        var out: [ReliefPatch] = []
        var t = 0.012
        while t <= 0.204 {
            var s = 0.012
            while s <= 0.270 {
                let p = paper.pointTurned(s, t)
                // Each camera looks straight down: a pixel is f · (x, y) / depth.
                var seen: [(Double, Double)] = []
                for e in eyes {
                    let d = p - e
                    seen.append((f * d.x / -d.z + pixel * dice.bell(), f * d.y / -d.z + pixel * dice.bell()))
                }
                // On the first camera's sight line, the depth the other two agree on best.
                let ray = Vec3(seen[0].0 / f, seen[0].1 / f, -1)
                var num = 0.0, den = 0.0
                for k in 1..<3 {
                    let b = eyes[k] - eyes[0]
                    // Along the ray at depth z the point is e0 + ray · z; in camera k it
                    // lands at f · (ray.xy · z − b.xy) / (z + b.z): linear in 1/z for small b.z.
                    for (obs, rxy, bxy) in [(seen[k].0, ray.x, b.x), (seen[k].1, ray.y, b.y)] {
                        // obs · (z + b.z) = f · (rxy · z − bxy)  →  z · (obs − f · rxy) = −f · bxy − obs · b.z
                        let a = obs - f * rxy, c = -f * bxy - obs * b.z
                        num += a * c; den += a * a
                    }
                }
                if den > 0 {
                    let z = num / den
                    let at = eyes[0] + ray * z
                    out.append(ReliefPatch(at: at, height: at.z, sigma: pixel * 0.30 * 0.30 / (f * baseline), width: 0.004))
                }
                s += 0.004
            }
            t += 0.004
        }
        return out
    }

    /// The photos' measure of a cusp: within half a millimetre of the paper's own,
    /// though the kinks had first given it half as tall again and the wrong reach.
    func testCuspHeightIsRecoveredFromTwoOtherPhotos() {
        for (seed, truthHeight) in [(1, -0.005), (2, 0.004), (3, -0.0025)] {
            var dice = Dice(state: UInt64(900 + seed))
            var paper = flatNet()
            let truth = crease(height: truthHeight, reach: 0.018, other: 0.027)
            paper.creases = [truth]
            let seen = patches(paper: paper, baseline: 0.016, pixel: 0.15, dice: &dice)
            var mesh = flatNet()
            mesh.creases = [crease(height: truthHeight * 1.5, reach: 0.04, power: 1)]
            let said = measureCuspsByParallax(mesh: &mesh, patches: seen, options: CreaseWitnessOptions())
            XCTAssertTrue(said.changed, said.log.joined(separator: "\n"))
            XCTAssertEqual(mesh.creases.count, 1)
            guard let got = mesh.creases.first else { continue }
            XCTAssertEqual(got.height, truthHeight, accuracy: 0.0005, said.log.joined(separator: "\n"))
            // And the paper it holds, which is what the page's length rests on.
            XCTAssertEqual(got.extra(v: 0), truth.extra(v: 0), accuracy: 0.0004, said.log.joined(separator: "\n"))
        }
    }

    /// Kinks gave a cusp; the photos see flat paper there. It is taken off.
    func testACuspThePhotosDoNotSeeIsTakenOff() {
        var dice = Dice(state: 77)
        let seen = patches(paper: flatNet(), baseline: 0.016, pixel: 0.15, dice: &dice)
        var mesh = flatNet()
        mesh.creases = [crease(height: -0.004)]
        let said = measureCuspsByParallax(mesh: &mesh, patches: seen, options: CreaseWitnessOptions())
        XCTAssertTrue(said.changed)
        XCTAssertTrue(mesh.creases.isEmpty, said.log.joined(separator: "\n"))
    }

    /// Too little print about the crease: the photos say nothing and the cusp stays as it was.
    func testWithNoPrintAboutTheCreaseTheKinksStand() {
        var dice = Dice(state: 78)
        var paper = flatNet()
        paper.creases = [crease(height: -0.004)]
        let seen = patches(paper: paper, baseline: 0.016, pixel: 0.15, dice: &dice).filter { abs($0.at.x - 0.141) > 0.03 }
        var mesh = flatNet()
        let before = crease(height: -0.006)
        mesh.creases = [before]
        var kinks = CreaseWitnessOptions()
        kinks.kinkCusps = true
        let said = measureCuspsByParallax(mesh: &mesh, patches: seen, options: kinks)
        XCTAssertFalse(said.changed, said.log.joined(separator: "\n"))
        XCTAssertEqual(mesh.creases, [before])
        // Measured cusps only (the default): a height the photos cannot measure is not laid.
        var measured = flatNet()
        measured.creases = [before]
        let again = measureCuspsByParallax(mesh: &measured, patches: seen, options: CreaseWitnessOptions())
        XCTAssertTrue(again.changed)
        XCTAssertTrue(measured.creases.isEmpty, again.log.joined(separator: "\n"))
    }

    /// The kinks place a crease; with no photos that can measure it, no cusp is laid.
    /// With photos that can, it is laid at the height they measured.
    func testKinksAlonePlaceButDoNotLayACusp() {
        XCTAssertFalse(CreaseWitnessOptions().kinkCusps)
        var found = CuspSearch()
        found.creases = [crease(height: -0.008, reach: 0.04, power: 1)]
        found.reports = [CreaseWitnessReport(index: 1, depthAtMM: -1, atMM: 141, votes: [], placedBy: ["kink"])]
        let none = measuredKinkCusps(mesh: flatNet(), found: found, relief: nil, options: CreaseWitnessOptions())
        XCTAssertTrue(none.search.creases.isEmpty)
        XCTAssertTrue(none.search.reports.isEmpty)

        var dice = Dice(state: 901)
        var paper = flatNet()
        paper.creases = [crease(height: -0.004, reach: 0.018, other: 0.027)]
        let level = PlaneGrid(a0: 0, b0: 0, cell: 0.005, nx: 2, ny: 2, v: [0, 0, 0, 0])
        var field = ReliefField(frame: PlaneFrame(origin: .zero, e1: Vec3(1, 0, 0), e2: Vec3(0, 1, 0), n: Vec3(0, 0, 1)), grid: level, base: level)
        field.patches = patches(paper: paper, baseline: 0.016, pixel: 0.15, dice: &dice)
        field.namesHeights = true
        let laid = measuredKinkCusps(mesh: flatNet(), found: found, relief: field, options: CreaseWitnessOptions())
        XCTAssertEqual(laid.search.creases.count, 1, laid.log.joined(separator: "\n"))
        XCTAssertEqual(laid.search.reports.count, 1)
        XCTAssertEqual(laid.search.creases.first?.height ?? 0, -0.004, accuracy: 0.0006, laid.log.joined(separator: "\n"))
    }

    /// A flat sheet, seen in three photos: the patches wander by their noise and nothing
    /// is found in them.
    func testAFlatSheetShowsNoCuspBetweenPhotos() {
        let bounds = FlatBounds(sMin: 0.006, sMax: 0.276, tMin: 0.006, tMax: 0.210)
        for seed in 0..<4 {
            var dice = Dice(state: UInt64(500 + seed))
            let seen = patches(paper: flatNet(), baseline: 0.014, pixel: 0.3, dice: &dice)
            let found = findCuspsByParallax(mesh: flatNet(), bounds: bounds, patches: seen, known: [], options: CreaseWitnessOptions())
            XCTAssertTrue(found.creases.isEmpty, "seed \(seed): " + found.log.joined(separator: "\n"))
        }
    }

    /// A fold no straight thing shows (no kink was read) is found in the photos' heights
    /// alone, in its place, at its height.
    func testAFoldIsFoundInThePhotosAlone() {
        let bounds = FlatBounds(sMin: 0.006, sMax: 0.276, tMin: 0.006, tMax: 0.210)
        var dice = Dice(state: 41)
        var paper = flatNet()
        let truth = crease(height: -0.005, reach: 0.027, power: 1)
        paper.creases = [truth]
        let seen = patches(paper: paper, baseline: 0.016, pixel: 0.15, dice: &dice)
        let found = findCuspsByParallax(mesh: flatNet(), bounds: bounds, patches: seen, known: [], options: CreaseWitnessOptions())
        XCTAssertEqual(found.creases.count, 1, found.log.joined(separator: "\n"))
        guard let got = found.creases.first else { return }
        XCTAssertEqual(got.sp + (truth.tp - got.tp) * got.alongS / got.alongT, truth.sp, accuracy: 0.002)
        XCTAssertEqual(got.height, truth.height, accuracy: 0.0005)
    }

    /// One owner of a fold's relief. The photos' smooth sheet of corrections has already
    /// lowered the depth points at a fold; a cusp is then laid there too. Within the
    /// cusp's reach the sheet's part is taken back out, so the paper across the fold is
    /// no longer than the cusp alone makes it (and not the two added together).
    func testReliefAndCuspDoNotBothCountTheFold() {
        let net = flatNet()
        let cusp = SheetCrease(sp: 0.141, tp: 0.108, alongS: 0, alongT: 1, height: -0.005, lo: -0.10, hi: 0.10, reach: 0.027, power: 1)
        // The sheet of corrections: the same fold as the smooth sheet holds it, 6 mm deep.
        let cell = 0.005, nx = 60, ny = 46
        var grid = PlaneGrid(a0: 0, b0: 0, cell: cell, nx: nx, ny: ny, v: [Double](repeating: 0, count: nx * ny))
        for j in 0..<ny { for i in 0..<nx { grid.v[j * nx + i] = -0.006 * max(0, 1 - abs(Double(i) * cell - 0.141) / 0.03) } }
        let flat = PlaneGrid(a0: 0, b0: 0, cell: cell, nx: nx, ny: ny, v: [Double](repeating: 0, count: nx * ny))
        let relief = ReliefField(frame: PlaneFrame(origin: .zero, e1: Vec3(1, 0, 0), e2: Vec3(0, 1, 0), n: Vec3(0, 0, 1)), grid: grid, base: flat)
        // Depth points across the fold, as the sheet moved them.
        var moved: [(p: Vec3, s: Double)] = []
        var s = 0.06
        while s <= 0.22 { moved.append((relief.corrected(Vec3(s, 0.108, 0)), s)); s += 0.001 }
        func length(_ pts: [Vec3]) -> Double { zip(pts, pts.dropFirst()).reduce(0) { $0 + ($1.1 - $1.0).length } }
        let chord = moved.last!.s - moved.first!.s
        let reliefAlone = length(moved.map { $0.p }) - chord
        var mesh = net
        mesh.creases = [cusp]
        mesh.measureCreases()
        let cuspAlone = cusp.extra(v: 0)
        let released = moved.map { relief.released($0.p, sp: $0.s, tp: 0.108, mesh: mesh).p }
        let both = length(released) - chord + cuspAlone
        XCTAssertGreaterThan(reliefAlone, 0.0005, "the sheet alone must hold some of the fold for this test to mean anything")
        XCTAssertLessThanOrEqual(both, max(reliefAlone, cuspAlone) + 0.0001)
        // Not released: the fold counted twice.
        XCTAssertGreaterThan(reliefAlone + cuspAlone, max(reliefAlone, cuspAlone) + 0.0005)
        // And beyond the cusp's reach the sheet's corrections stand.
        let far = relief.corrected(Vec3(0.141, 0.108, 0))
        var none = net
        none.creases = []
        XCTAssertEqual(relief.released(far, sp: 0.141, tp: 0.108, mesh: none).p, far)
    }

    /// A cusp never opens a gap: no strip of the picture is drawn more than the limit
    /// wider than the net alone would draw it, however tall the cusp and however sharply
    /// the net turns under it.
    func testACuspNeverOpensAGap() {
        // A net folded sharply (40°) at the crease, and a tall cusp on it.
        let h = 0.006, nx = 48, ny = 37
        var nodes: [Vec3] = []
        let turn = 40 * Double.pi / 180
        for j in 0..<ny { for i in 0..<nx {
            let x = Double(i) * h - 0.141
            nodes.append(x < 0 ? Vec3(0.141 + x, Double(j) * h, 0) : Vec3(0.141 + x * cos(turn), Double(j) * h, -x * sin(turn)))
        } }
        var mesh = SheetMesh(s0: 0, t0: 0, spacing: h, nx: nx, ny: ny, rotation: 0, nodes: nodes)
        mesh.creases = [SheetCrease(sp: 0.141, tp: 0.108, alongS: 0, alongT: 1, height: 0.010, lo: -0.10, hi: 0.10, reach: 0.027, power: 1)]
        mesh.measureCreases(mostStretch: .infinity)
        let free = mesh.creases[0]
        var widest = 0.0
        var x = -0.03
        while x < 0.03 { widest = max(widest, (free.paper(x: x + 0.001, v: 0) - free.paper(x: x, v: 0)) / 0.001 - 1); x += 0.001 }
        XCTAssertGreaterThan(widest, 0.2, "with no limit this cusp must open a gap, or the test shows nothing")
        mesh.measureCreases(mostStretch: 0.08)
        let held = mesh.creases[0]
        x = -0.03
        while x < 0.03 {
            let stretch = (held.paper(x: x + 0.001, v: 0) - held.paper(x: x, v: 0)) / 0.001 - 1
            XCTAssertLessThanOrEqual(stretch, 0.08 + 1e-6, "at \(x)")
            x += 0.001
        }
        XCTAssertLessThan(held.extra(v: 0), free.extra(v: 0))
    }
}
