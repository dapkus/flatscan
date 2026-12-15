import Foundation
import XCTest
@testable import FlattenKit

/// Creases laid over the net as cusps. A folded sheet is made here whole: a net that
/// lies flat (as depth gives it: the crease does not show), the paper standing off it
/// at a crease that runs 6° off square, and a camera that sees the paper's sides and
/// two lines of print along their sight lines. Nothing is shaded. The cusp must come
/// back in its place and direction, and print either side of it must land where it is
/// on the paper. A flat sheet, and a sheet whose sides alone are bowed, must be left
/// exactly as they were.
final class CreaseLayerTests: XCTestCase {
    private struct Dice {
        var state: UInt64
        mutating func next() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 11) / Double(1 << 53)
        }
        mutating func bell() -> Double { (0..<12).reduce(-6.0) { s, _ in s + next() } }
    }

    private let eye = Vec3(0.15, 0.10, 0.30)
    private let bounds = FlatBounds(sMin: 0.006, sMax: 0.276, tMin: 0.006, tMax: 0.210)

    private func flatNet() -> SheetMesh {
        let h = 0.006, nx = 48, ny = 37
        var nodes: [Vec3] = []
        for j in 0..<ny { for i in 0..<nx { nodes.append(Vec3(Double(i) * h, Double(j) * h, 0)) } }
        return SheetMesh(s0: 0, t0: 0, spacing: h, nx: nx, ny: ny, rotation: 0, nodes: nodes)
    }

    /// The crease as the paper has it: 6° off square to the long sides, 5 mm below the
    /// net at the crease, the flanks straight over 27 mm (a notch 54 mm wide).
    private func notch(height: Double = -0.005) -> SheetCrease {
        SheetCrease(sp: 0.141, tp: 0.108, alongS: tan(6 * Double.pi / 180), alongT: 1, height: height,
                    lo: -0.13, hi: 0.13, reach: 0.027, power: 1)
    }

    /// Where the camera sees a point of the paper, as a place on the flat net.
    private func seen(_ paper: SheetMesh, _ s: Double, _ t: Double) -> (ray: Vec3, sp: Double, tp: Double) {
        let p = paper.pointTurned(s, t)
        let ray = (p - eye).normalized
        let k = -eye.z / ray.z
        return (ray, eye.x + ray.x * k, eye.y + ray.y * k)
    }

    /// The paper's four sides and two lines of print (straight on the paper), traced.
    /// `bow` lifts the long sides alone, evenly from end to end (a curled edge).
    private func guides(paper: SheetMesh, printPaper: SheetMesh? = nil, noise: Double, bow: Double = 0, dice: inout Dice) -> [MeshGuide] {
        var out: [MeshGuide] = []
        for (t, kind, outward) in [(0.006, MeshGuide.Kind.side, -1.0), (0.210, .side, 1.0), (0.075, .print, 0.0), (0.150, .print, 0.0)] {
            var g = MeshGuide(kind: kind, alongS: true, outward: outward, rays: [], sp: [], tp: [])
            var s = 0.008
            while s <= 0.274 {
                let q = seen(kind == .print ? printPaper ?? paper : paper, s, t)
                let u = (s - 0.141) / 0.135
                let lift = kind == .side ? bow * (1 - u * u) : 0
                g.rays.append(q.ray); g.sp.append(q.sp); g.tp.append(q.tp + lift + noise * dice.bell())
                s += 0.002
            }
            out.append(g)
        }
        for (s, outward) in [(0.006, -1.0), (0.276, 1.0)] {
            var g = MeshGuide(kind: .side, alongS: false, outward: outward, rays: [], sp: [], tp: [])
            var t = 0.008
            while t <= 0.208 {
                let q = seen(paper, s, t)
                g.rays.append(q.ray); g.sp.append(q.sp + noise * dice.bell()); g.tp.append(q.tp)
                t += 0.002
            }
            out.append(g)
        }
        return out
    }

    /// The step at the fold: how much further apart print either side of the crease is
    /// drawn than it is on the paper.
    private func step(drawnOn mesh: SheetMesh, paper: SheetMesh) -> Double {
        var before = 0.0, after = 0.0, n = 0.0
        for t in [0.04, 0.108, 0.18] {
            for (s, isAfter) in [(0.085, false), (0.095, false), (0.185, true), (0.195, true)] {
                let q = seen(paper, s, t)
                let got = mesh.creases.isEmpty ? (sp: q.sp, tp: q.tp) : mesh.meet(eye: eye, ray: q.ray, from: q.sp, q.tp)
                if isAfter { after += got.sp - s } else { before += got.sp - s }
                n += 0.5
            }
        }
        return (after - before) / n
    }

    func testCuspKeepsThePapersLength() {
        for power in 0...3 {
            let c = SheetCrease(sp: 0, tp: 0, alongS: 0, alongT: 1, height: 0.006, lo: -0.1, hi: 0.1, reach: 0.03, reachOther: 0.018, power: power)
            for x in stride(from: -0.04, through: 0.04, by: 0.0037) {
                XCTAssertEqual(c.net(u: c.paper(x: x, v: 0), v: 0), x, accuracy: 2e-6, "shape \(power) at \(x)")
            }
            XCTAssertGreaterThan(c.extra(v: 0), 0)
        }
        // Straight flanks: the paper is the two slopes.
        let tent = SheetCrease(sp: 0, tp: 0, alongS: 0, alongT: 1, height: 0.005, lo: -0.1, hi: 0.1, reach: 0.027, power: 1)
        XCTAssertEqual(tent.extra(v: 0), 2 * ((0.027 * 0.027 + 0.005 * 0.005).squareRoot() - 0.027), accuracy: 1e-7)
        // Measured on a flat net, the same; and the paper's coordinates turn back.
        var mesh = flatNet()
        mesh.creases = [notch()]
        let plain = mesh.creases[0].extra(v: 0)
        mesh.measureCreases()
        XCTAssertEqual(mesh.creases[0].extra(v: 0), plain, accuracy: 2e-5)
        for (s, t) in [(0.05, 0.03), (0.13, 0.1), (0.146, 0.11), (0.2, 0.19)] {
            let p = mesh.paperTurned(fromNet: s, t)
            let back = mesh.netTurned(fromPaper: p.sp, p.tp)
            XCTAssertEqual(back.sp, s, accuracy: 2e-6); XCTAssertEqual(back.tp, t, accuracy: 2e-6)
        }
    }

    /// On a net that is itself bent under the cusp, paper standing off it on the outside
    /// of the bend is longer than the cusp's own shape says, and on the inside shorter.
    func testCuspOnABentNetIsMeasuredAsItLies() {
        let h = 0.006, nx = 48, ny = 37, radius = 0.25
        var nodes: [Vec3] = []
        for j in 0..<ny { for i in 0..<nx {
            let a = (Double(i) * h - 0.141) / radius
            nodes.append(Vec3(0.141 + radius * sin(a), Double(j) * h, radius * (cos(a) - 1)))
        } }
        var mesh = SheetMesh(s0: 0, t0: 0, spacing: h, nx: nx, ny: ny, rotation: 0, nodes: nodes)
        let flat = SheetCrease(sp: 0.141, tp: 0.108, alongS: 0, alongT: 1, height: 0.005, lo: -0.1, hi: 0.1, reach: 0.027, power: 1)
        // The net's normal is toward +z here, the outside of this bend.
        mesh.creases = [flat]
        mesh.measureCreases()
        let outside = mesh.creases[0].extra(v: 0)
        var under = flat
        under.height = -0.005
        mesh.creases = [under]
        mesh.measureCreases()
        let inside = mesh.creases[0].extra(v: 0)
        // Height × the net's turn under the flanks: 5 mm · ½ · 54 mm / 250 mm.
        let turn = 0.005 * 0.5 * 0.054 / radius
        XCTAssertEqual(outside - flat.extra(v: 0), turn, accuracy: 0.15e-3)
        XCTAssertEqual(inside - flat.extra(v: 0), -turn, accuracy: 0.15e-3)
    }

    func testSkewedNotchWithNoShadingIsFoundAndClosesTheStep() throws {
        var dice = Dice(state: 11)
        let net = flatNet()
        var paper = net
        paper.creases = [notch()]
        let traced = guides(paper: paper, noise: 0.00008, dice: &dice)
        let o = CreaseWitnessOptions()
        let found = findCusps(mesh: net, bounds: bounds, guides: traced, options: o)
        XCTAssertEqual(found.creases.count, 1, found.log.joined(separator: "\n"))
        let c = try XCTUnwrap(found.creases.first)
        let truth = notch()
        let angle = atan2(c.alongS, c.alongT) * 180 / Double.pi
        let at = c.sp + (truth.tp - c.tp) * c.alongS / c.alongT
        var mesh = net
        mesh.creases = found.creases
        mesh.measureCreases()
        let left = step(drawnOn: net, paper: paper), now = step(drawnOn: mesh, paper: paper)
        print(String(format: "skewed notch: found %.2f° (true 6), %.2f mm from its place, %.2f mm deep (true 5); step at the fold %.2f mm on the net, %.2f mm with the cusp laid",
                     angle, (at - truth.sp) * 1000, -c.height * 1000, left * 1000, now * 1000))
        XCTAssertEqual(angle, 6, accuracy: 1)
        XCTAssertEqual(at, truth.sp, accuracy: 0.001)
        XCTAssertGreaterThan(abs(left), 0.0007, "the net alone must show the step this test is about")
        XCTAssertLessThan(abs(now), 0.0005)
    }

    /// The flat page's guard: no cusp, and so not one number of the page changes.
    func testFlatSheetIsLeftExactlyAsItWas() {
        let o = CreaseWitnessOptions()
        let net = flatNet()
        for seed in 0..<6 {
            var dice = Dice(state: UInt64(300 + seed))
            // Sides that wander as traced sides do, and bow as a curled edge does.
            let traced = guides(paper: net, noise: 0.00015, bow: seed % 2 == 0 ? 0 : 0.0012, dice: &dice)
            let found = findCusps(mesh: net, bounds: bounds, guides: traced, options: o)
            XCTAssertTrue(found.creases.isEmpty, "seed \(seed): " + found.log.joined(separator: "\n"))
        }
        var mesh = net
        mesh.creases = []
        XCTAssertEqual(mesh.pointTurned(0.1234, 0.0567), net.netPointTurned(0.1234, 0.0567))
        let same = mesh.netTurned(fromPaper: 0.1234, 0.0567)
        XCTAssertEqual(same.sp, 0.1234); XCTAssertEqual(same.tp, 0.0567)
    }

    /// The paper's sides kinked and the print between them straight: an edge that
    /// lifts, not a crease. Nothing is laid.
    func testSidesAloneAreNotBelieved() {
        var dice = Dice(state: 21)
        let net = flatNet()
        var paper = net
        paper.creases = [notch()]
        let traced = guides(paper: paper, printPaper: net, noise: 0.00008, dice: &dice)
        let found = findCusps(mesh: net, bounds: bounds, guides: traced, options: CreaseWitnessOptions())
        XCTAssertTrue(found.creases.isEmpty, found.log.joined(separator: "\n"))
    }
}
