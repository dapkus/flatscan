import XCTest
import FlattenKit

final class GeometryTests: XCTestCase {
    func testVectorAndRotationBasics() {
        let a = Vec3(1, 2, 3), b = Vec3(-2, 0.5, 4)
        XCTAssertEqual(a.cross(b).dot(a), 0, accuracy: 1e-12)
        XCTAssertEqual(a.cross(b).dot(b), 0, accuracy: 1e-12)
        XCTAssertEqual(Vec3(3, 4, 0).length, 5, accuracy: 1e-12)

        let r = Mat3.rotation(Vec3(0.3, -0.2, 0.9))
        let rtr = r.transposed * r
        for (x, y) in zip(rtr.rowMajor, Mat3.identity.rowMajor) { XCTAssertEqual(x, y, accuracy: 1e-12) }
        XCTAssertEqual(r.determinant, 1, accuracy: 1e-12)
        // Quarter turn about z takes x to y.
        let q = Mat3.rotation(axis: Vec3(0, 0, 2), angle: Double.pi / 2) * Vec3(1, 0, 0)
        XCTAssertEqual(q.x, 0, accuracy: 1e-12); XCTAssertEqual(q.y, 1, accuracy: 1e-12)
    }

    func testMat4IsRowMajorWithTranslationAt3_7_11() throws {
        let m = try XCTUnwrap(Mat4(rowMajor: [1, 0, 0, 10,
                                              0, 1, 0, 20,
                                              0, 0, 1, 30,
                                              0, 0, 0, 1]))
        XCTAssertEqual(m.t, Vec3(10, 20, 30))
        XCTAssertEqual(m.transformPoint(Vec3(1, 2, 3)), Vec3(11, 22, 33))
        XCTAssertEqual(m.rowMajor[3], 10); XCTAssertEqual(m.rowMajor[7], 20); XCTAssertEqual(m.rowMajor[11], 30)
        XCTAssertNil(Mat4(rowMajor: [1, 2, 3]))

        let pose = Mat4(r: Mat3.rotation(Vec3(0.1, 0.7, -0.4)), t: Vec3(0.3, -1, 2))
        let p = Vec3(0.2, 0.5, -0.9)
        let back = pose.inverseRigid.transformPoint(pose.transformPoint(p))
        XCTAssertEqual((back - p).length, 0, accuracy: 1e-12)
        let composed = (pose * pose.inverseRigid).rowMajor
        for (x, y) in zip(composed, Mat4.identity.rowMajor) { XCTAssertEqual(x, y, accuracy: 1e-12) }
    }

    func testSymmetricEigen3x3() {
        // Known spectrum: rotate diag(1, 4, 9).
        let r = Mat3.rotation(Vec3(0.4, -0.3, 0.8))
        let d = Mat3(1, 0, 0, 0, 4, 0, 0, 0, 9)
        let m = r * d * r.transposed
        let e = symmetricEigen(m)
        XCTAssertEqual(e.values[0], 1, accuracy: 1e-10)
        XCTAssertEqual(e.values[1], 4, accuracy: 1e-10)
        XCTAssertEqual(e.values[2], 9, accuracy: 1e-10)
        for i in 0..<3 {
            let v = e.vectors[i]
            XCTAssertEqual(v.length, 1, accuracy: 1e-12)
            XCTAssertEqual((m * v - v * e.values[i]).length, 0, accuracy: 1e-10)
        }
        // Repeated eigenvalues must not break it.
        let iso = symmetricEigen(Mat3(2, 0, 0, 0, 2, 0, 0, 0, 2))
        XCTAssertEqual(iso.values, [2, 2, 2])
    }

    func testSymmetricEigenNxN() {
        var rng = SeededRNG(seed: 5)
        let n = 6
        var b = [Double](repeating: 0, count: n * n)
        for i in 0..<(n * n) { b[i] = rng.gaussian() }
        var a = [Double](repeating: 0, count: n * n)
        for i in 0..<n { for j in 0..<n { for k in 0..<n { a[i * n + j] += b[i * n + k] * b[j * n + k] } } }
        let e = symmetricEigen(a, n: n)
        for i in 0..<n {
            if i > 0 { XCTAssertLessThanOrEqual(e.values[i - 1], e.values[i]) }
            for r in 0..<n {
                var av = 0.0
                for c in 0..<n { av += a[r * n + c] * e.vectors[i][c] }
                XCTAssertEqual(av, e.values[i] * e.vectors[i][r], accuracy: 1e-9)
            }
        }
    }

    func testSolveLinearSystem() throws {
        let a: [Double] = [0, 2, 1,
                           1, 1, 1,
                           2, 0, -3]
        let x = [1.5, -2, 0.25]
        var b = [0.0, 0, 0]
        for i in 0..<3 { for j in 0..<3 { b[i] += a[i * 3 + j] * x[j] } }
        let got = try XCTUnwrap(solveLinearSystem(a, b, n: 3))   // needs pivoting: a[0][0] == 0
        for i in 0..<3 { XCTAssertEqual(got[i], x[i], accuracy: 1e-12) }
        XCTAssertNil(solveLinearSystem([1, 2, 2, 4], [1, 2], n: 2))
    }

    func testSeededRNGIsDeterministicAndRoughlyNormal() {
        var a = SeededRNG(seed: 42), b = SeededRNG(seed: 42), c = SeededRNG(seed: 43)
        XCTAssertEqual(a.next(), b.next())
        XCTAssertNotEqual(a.next(), c.next())
        var sum = 0.0, sq = 0.0
        let n = 20000
        for _ in 0..<n { let g = a.gaussian(); sum += g; sq += g * g }
        XCTAssertEqual(sum / Double(n), 0, accuracy: 0.03)
        XCTAssertEqual(sq / Double(n), 1, accuracy: 0.05)
    }
}

final class CameraTests: XCTestCase {
    func testIntrinsicsScaleFromReferenceSize() {
        let ref = Intrinsics(rowMajor: [1450, 0, 960, 0, 1440, 720, 0, 0, 1])!
        let k = ref.scaled(fromWidth: 1920, height: 1440, toWidth: 256, height: 192)
        XCTAssertEqual(k.fx, 1450 * 256 / 1920, accuracy: 1e-12)
        XCTAssertEqual(k.cx, 128, accuracy: 1e-12)
        XCTAssertEqual(k.fy, 1440 * 192 / 1440, accuracy: 1e-12)
        XCTAssertEqual(k.cy, 96, accuracy: 1e-12)
    }

    func testLiftFollowsTheDocumentedFormula() {
        let k = Intrinsics(fx: 200, fy: 210, cx: 128, cy: 96)
        let p = k.lift(u: 228, v: 54, depth: 0.5)
        XCTAssertEqual(p.x, (228 - 128) * 0.5 / 200, accuracy: 1e-15)   // +x right
        XCTAssertEqual(p.y, (54 - 96) * 0.5 / 210, accuracy: 1e-15)     // +y down: above centre is negative
        XCTAssertEqual(p.z, 0.5)                                        // z-depth, not ray length
    }

    func testLiftProjectRoundTrip() throws {
        let k = Intrinsics(fx: 193.3, fy: 193.3, cx: 127.4, cy: 95.1)
        var rng = SeededRNG(seed: 3)
        for _ in 0..<200 {
            let u = rng.uniform() * 255, v = rng.uniform() * 191, d = 0.2 + rng.uniform()
            let uv = try XCTUnwrap(k.project(k.lift(u: u, v: v, depth: d)))
            XCTAssertEqual(uv.x, u, accuracy: 1e-9)
            XCTAssertEqual(uv.y, v, accuracy: 1e-9)
        }
        XCTAssertNil(k.project(Vec3(0, 0, -1)))
    }

    func testLiftDepthMapThroughPoseAndBack() throws {
        let w = 8, h = 6
        let k = Intrinsics(fx: 6, fy: 6, cx: 3.5, cy: 2.5)
        var depth = [Float](repeating: 0.4, count: w * h)
        depth[0] = 0; depth[1] = .nan                       // both invalid per the format
        let pose = Mat4(r: Mat3.rotation(Vec3(0.2, -0.1, 0.3)), t: Vec3(1, 2, 3))
        let lifted = liftDepthMap(depth, width: w, height: h, intrinsics: k, cameraToWorld: pose)
        XCTAssertEqual(lifted.points.count, w * h - 2)
        let inv = pose.inverseRigid
        for (p, i) in zip(lifted.points, lifted.pixels) {
            let cam = inv.transformPoint(p)
            let uv = try XCTUnwrap(k.project(cam))
            XCTAssertEqual(uv.x, Double(i % w), accuracy: 1e-6)
            XCTAssertEqual(uv.y, Double(i / w), accuracy: 1e-6)
            XCTAssertEqual(cam.z, 0.4, accuracy: 1e-6)
        }
    }
}

final class PlaneTests: XCTestCase {
    private func noisyPlane(normal: Vec3, point: Vec3, sigma: Double, count: Int, seed: UInt64) -> [Vec3] {
        var rng = SeededRNG(seed: seed)
        let n = normal.normalized
        let e1 = anyPerpendicular(to: n), e2 = n.cross(e1)
        return (0..<count).map { _ in
            point + e1 * ((rng.uniform() - 0.5) * 0.28) + e2 * ((rng.uniform() - 0.5) * 0.21) + n * (rng.gaussian() * sigma)
        }
    }

    func testPlaneFitRecoversKnownPlaneUnder5mmNoise() throws {
        let n = Vec3(0.2, -0.3, 1).normalized, p0 = Vec3(0.05, -0.02, 0.35)
        let pts = noisyPlane(normal: n, point: p0, sigma: 0.005, count: 15000, seed: 7)
        var plane = try XCTUnwrap(fitPlane(pts))
        if plane.normal.dot(n) < 0 { plane = plane.flipped }
        let angle = acos(min(1, plane.normal.dot(n))) * 180 / Double.pi
        // 15 000 points at 5 mm: the plane is known far better than any one point.
        XCTAssertLessThan(angle, 0.08, "normal off by \(angle) deg")
        XCTAssertLessThan(abs(plane.signedDistance(p0)), 0.00015)
        let stats = ResidualStats(pts.map { plane.signedDistance($0) })
        XCTAssertEqual(stats.rms, 0.005, accuracy: 0.0002)
        XCTAssertEqual(stats.madSigma, 0.005, accuracy: 0.0003)
        XCTAssertEqual(stats.p95Abs, 1.96 * 0.005, accuracy: 0.0005)
    }

    func testRansacPlaneIgnoresASecondSurface() throws {
        let n = Vec3(0, 0.1, 1).normalized
        var pts = noisyPlane(normal: n, point: Vec3(0, 0, 0.35), sigma: 0.002, count: 4000, seed: 8)
        pts += noisyPlane(normal: Vec3(0.5, 0, 1), point: Vec3(0, 0, 0.5), sigma: 0.002, count: 1500, seed: 9)
        var rng = SeededRNG(seed: 1)
        let r = try XCTUnwrap(fitPlaneRANSAC(pts, threshold: 0.008, rng: &rng))
        let angle = acos(min(1, abs(r.plane.normal.dot(n)))) * 180 / Double.pi
        XCTAssertLessThan(angle, 0.3)
        XCTAssertGreaterThan(r.inlierCount, 3900)
        XCTAssertLessThan(r.inlierCount, 4300)
        // Plain least squares, by contrast, is dragged off by the second surface.
        let ls = try XCTUnwrap(fitPlane(pts))
        XCTAssertGreaterThan(acos(min(1, abs(ls.normal.dot(n)))) * 180 / Double.pi, 3)
    }

    func testPlaneFitRejectsDegenerateInput() {
        XCTAssertNil(fitPlane([Vec3(0, 0, 0), Vec3(1, 0, 0)]))
        XCTAssertNil(fitPlane((0..<10).map { Vec3(Double($0), 2 * Double($0), 0) }))   // collinear
    }

    func testPercentiles() {
        let s = ResidualStats([-3, -1, 0, 1, 3])
        XCTAssertEqual(s.count, 5)
        XCTAssertEqual(s.mean, 0, accuracy: 1e-12)
        XCTAssertEqual(s.rms, 2, accuracy: 1e-12)
        XCTAssertEqual(s.medianAbs, 1, accuracy: 1e-12)
        XCTAssertEqual(s.maxAbs, 3, accuracy: 1e-12)
        XCTAssertEqual(ResidualStats([]).count, 0)
    }
}

final class ImageTests: XCTestCase {
    func testPPMRoundTripAndBilinear() throws {
        var img = RGB8Image(width: 3, height: 2)
        img.setPixel(0, 0, (10, 20, 30)); img.setPixel(1, 0, (110, 120, 130))
        img.setPixel(2, 1, (255, 0, 7))
        let back = try XCTUnwrap(RGB8Image(ppm: img.ppmData()))
        XCTAssertEqual(back, img)
        let mid = try XCTUnwrap(img.sample(x: 0.5, y: 0))
        XCTAssertEqual(mid.0, 60, accuracy: 1e-9); XCTAssertEqual(mid.2, 80, accuracy: 1e-9)
        let corner = try XCTUnwrap(img.sample(x: 2, y: 1))
        XCTAssertEqual(corner.0, 255, accuracy: 1e-9)
        XCTAssertNil(img.sample(x: 2.01, y: 0))
        XCTAssertNil(img.sample(x: -0.01, y: 0))
        XCTAssertNil(RGB8Image(ppm: Data("P5\n1 1\n255\n\0".utf8)))
    }
}
