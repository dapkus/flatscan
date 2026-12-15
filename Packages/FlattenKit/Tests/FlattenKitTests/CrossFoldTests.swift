import XCTest
@testable import FlattenKit

final class CrossFoldTests: XCTestCase {
    /// Off by default; the tests turn it on.
    private var on: CrossFoldOptions { var o = CrossFoldOptions(); o.enabled = true; return o }

    /// A sheet folded once across (a valley of `across`° at x = 0.14) and once lengthwise
    /// (a tent of `along`° at y = 0.108), 0.28 by 0.216: heights add, which is right to
    /// first order for shallow folds. `flip`: the lengthwise fold turns the other way on
    /// the far side of the first one, as it does when made through the folded stack.
    private func sheet(across: Double, along: Double, flip: Bool = false, noise: Double = 0.0003) -> [Vec3] {
        var cloud: [Vec3] = []
        var rng = SeededRNG(seed: 5)
        let sa = tan(across / 2 * Double.pi / 180), sl = tan(along / 2 * Double.pi / 180)
        for x in stride(from: 0.0, to: 0.28, by: 0.003) {
            for y in stride(from: 0.0, to: 0.216, by: 0.003) {
                let sign: Double = flip && x > 0.14 ? -1 : 1
                let z = abs(x - 0.14) * sa - sign * abs(y - 0.108) * sl
                cloud.append(Vec3(x, y, z + noise * (rng.uniform() - 0.5)))
            }
        }
        return cloud
    }

    private func model(_ cloud: [Vec3]) throws -> FoldModel {
        var opt = FoldFitOptions()
        opt.smoothProfile = false
        return try XCTUnwrap(fitFoldModel(points: cloud, toward: Vec3(0.14, 0.1, 0.3), options: opt)).model
    }

    private func bounds(_ m: FoldModel, _ cloud: [Vec3]) -> FlatBounds {
        var b = FlatBounds(sMin: .infinity, sMax: -.infinity, tMin: .infinity, tMax: -.infinity)
        for p in cloud {
            let f = m.unfold(p)
            b.sMin = min(b.sMin, f.s); b.sMax = max(b.sMax, f.s); b.tMin = min(b.tMin, f.t); b.tMax = max(b.tMax, f.t)
        }
        return b
    }

    func testAFoldAcrossTheCreasesIsFound() throws {
        let cloud = sheet(across: 24, along: 12)
        let m = try model(cloud)
        XCTAssertEqual(m.creaseCount, 1, "the model holds the stronger fold only")
        let b = bounds(m, cloud)
        let cross = try XCTUnwrap(findCrossFold(model: m, points: cloud, weights: nil, bounds: b, options: on))
        XCTAssertEqual(cross.knots.count, 1)
        // At the middle of the sheet's width, whichever way the model's t runs.
        XCTAssertEqual(cross.knots[0] - b.tMin, 0.108, accuracy: 0.004)
        XCTAssertEqual(abs(cross.angleDeg(0)), 12, accuracy: 1.5)
        // The hinged surface lies on the depth points; the model's does not.
        var worst = 0.0, plain = 0.0
        for p in cloud {
            let f = m.unfold(p)
            let on = cross.surfacePoint(model: m, s: f.s, t: cross.flatT(s: f.s, t: f.t))
            worst = max(worst, (on - p).length); plain = max(plain, abs(f.height))
        }
        XCTAssertLessThan(worst, 0.002)
        XCTAssertGreaterThan(plain, 0.005)
        // Paper is kept along the cross fold's own direction: the hinged sheet is wider flat.
        let wide = cross.flatT(s: 0.5 * (b.sMin + b.sMax), t: b.tMax) - cross.flatT(s: 0.5 * (b.sMin + b.sMax), t: b.tMin)
        XCTAssertEqual(wide / (b.tMax - b.tMin), 1 / cos(6 * Double.pi / 180), accuracy: 0.001)
    }

    func testAFoldThatTurnsOverAtTheModelsCreaseIsFoundInItsStrips() throws {
        let cloud = sheet(across: 24, along: 12, flip: true)
        let m = try model(cloud)
        let b = bounds(m, cloud)
        let cross = try XCTUnwrap(findCrossFold(model: m, points: cloud, weights: nil, bounds: b, options: on))
        XCTAssertEqual(cross.knots.count, 1)
        let first = cross.foldAngle(strip: 0, knot: 0), last = cross.foldAngle(strip: cross.base.count - 1, knot: 0)
        XCTAssertEqual(abs(first), 12, accuracy: 2)
        XCTAssertEqual(first, -last, accuracy: 2)
    }

    func testASheetFoldedOneWayHasNone() throws {
        let cloud = sheet(across: 24, along: 0)
        let m = try model(cloud)
        XCTAssertNil(findCrossFold(model: m, points: cloud, weights: nil, bounds: bounds(m, cloud), options: on))
        // Nor has a sheet that only tilts along its creases, or one that curls gently.
        var curled: [Vec3] = []
        for p in cloud { curled.append(Vec3(p.x, p.y, p.z + 0.004 * p.y + 0.08 * (p.y - 0.108) * (p.y - 0.108))) }
        let mc = try model(curled)
        XCTAssertNil(findCrossFold(model: mc, points: curled, weights: nil, bounds: bounds(mc, curled), options: on))
    }
}
