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
        let said = measureCuspsByParallax(mesh: &mesh, patches: seen, options: CreaseWitnessOptions())
        XCTAssertFalse(said.changed, said.log.joined(separator: "\n"))
        XCTAssertEqual(mesh.creases, [before])
    }
}
