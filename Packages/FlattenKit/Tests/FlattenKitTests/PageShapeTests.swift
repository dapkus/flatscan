import XCTest
@testable import FlattenKit

final class PageShapeTests: XCTestCase {
    /// A sheet of `length` × `width` meters folded at s = `length / 2` by `foldDeg`, in an
    /// arbitrary world frame (turned and moved), seen through a 150 dpi picture.
    private func folded(foldDeg: Double) -> (FoldModel, FlattenLayout, length: Double, width: Double) {
        let length = 0.28, width = 0.21
        let a = foldDeg * Double.pi / 180
        // Profile in (alpha, beta); the far half climbs by the fold angle.
        let half = length / 2
        let model = FoldModel(origin: Vec3(0.3, -0.2, 0.5), creaseDirection: Vec3(0, 1, 0),
                              profileAxis: Vec3(1, 0, 0), normalAxis: Vec3(0, 0, 1),
                              alphas: [0, half, half + half * cos(a)],
                              betas: [0, 0, half * sin(a)])
        let ppm = 150 / 0.0254
        let w = Int((length * ppm).rounded()), h = Int((width * ppm).rounded())
        let layout = FlattenLayout(bounds: FlatBounds(sMin: 0, sMax: length, tMin: 0, tMax: width),
                                   pixelsPerMeter: ppm, sAlongX: true, sSign: 1, tSign: 1, width: w, height: h)
        return (model, layout, length, width)
    }

    func testFlatPageKeepsItsSizeAndIsFlat() throws {
        let (model, layout, length, width) = folded(foldDeg: 0)
        let shape = try XCTUnwrap(PageShape(model: model, mesh: nil, layout: layout, longSide: 40))
        XCTAssertEqual(shape.columns, 40)
        XCTAssertEqual(shape.rows, Int((40 * width / length).rounded()))
        let e = shape.extent
        XCTAssertEqual(e.x, length, accuracy: 0.004)
        XCTAssertEqual(e.z, width, accuracy: 0.004)
        XCTAssertEqual(e.y, 0, accuracy: 1e-5)
        // Centred.
        let mid = shape.point(0, 0) + shape.point(shape.columns - 1, shape.rows - 1)
        XCTAssertEqual(mid.length, 0, accuracy: 1e-4)
        // Right along the picture's x, down along z, out of the face along +y.
        XCTAssertGreaterThan(shape.point(shape.columns - 1, 0).x, shape.point(0, 0).x)
        XCTAssertGreaterThan(shape.point(0, shape.rows - 1).z, shape.point(0, 0).z)
    }

    func testFoldShowsAsRealHeight() throws {
        let (model, layout, length, _) = folded(foldDeg: 30)
        let shape = try XCTUnwrap(PageShape(model: model, mesh: nil, layout: layout, longSide: 56))
        // The sheet is stood on its ends' chord; the crease then stands off it by its
        // distance from the line between the profile's two ends.
        let half = length / 2, a = 30 * Double.pi / 180
        let end = (x: half + half * cos(a), y: half * sin(a))
        let off = abs(half * end.y) / (end.x * end.x + end.y * end.y).squareRoot()
        XCTAssertEqual(shape.extent.y, off, accuracy: 0.004)
        // Distances along the paper are kept (paper does not stretch): the row's length.
        var run = 0.0
        for i in 1..<shape.columns { run += (shape.point(i, 3) - shape.point(i - 1, 3)).length }
        XCTAssertEqual(run, length, accuracy: 0.004)
    }

    func testFileRoundTripIsExactAndSmall() throws {
        let (model, layout, _, _) = folded(foldDeg: 20)
        let shape = try XCTUnwrap(PageShape(model: model, mesh: nil, layout: layout))
        let data = shape.encoded()
        XCTAssertLessThan(data.count, 200_000)
        XCTAssertEqual(PageShape(data: data), shape)
        XCTAssertNil(PageShape(data: data.dropLast()))
        XCTAssertNil(PageShape(data: Data("nope".utf8)))
        var bad = data
        bad[4] = 9
        XCTAssertNil(PageShape(data: bad))
    }

    func testTextureFollowsThePictureTurns() throws {
        let (model, layout, _, _) = folded(foldDeg: 0)
        let shape = try XCTUnwrap(PageShape(model: model, mesh: nil, layout: layout, longSide: 10))
        let none = shape.uvs()
        XCTAssertEqual(Array(none[0..<2]), [0, 0])
        // A quarter turn clockwise takes the picture's top left to its top right.
        let one = shape.uvs(quarterTurnsClockwise: 1)
        XCTAssertEqual(Array(one[0..<2]), [1, 0])
        XCTAssertEqual(shape.uvs(quarterTurnsClockwise: 4), none)
        XCTAssertEqual(shape.uvs(quarterTurnsClockwise: -3), one)
    }

    func testFlatSheetNormalsFaceUpAndAFoldKeepsItsCrease() throws {
        let flat = folded(foldDeg: 0)
        let a = try XCTUnwrap(PageShape(model: flat.0, mesh: nil, layout: flat.1, longSide: 20))
        let soupA = a.triangleSoup()
        for k in stride(from: 0, to: soupA.normals.count, by: 3) {
            XCTAssertEqual(soupA.normals[k + 1], 1, accuracy: 1e-4)
        }
        XCTAssertEqual(soupA.positions.count, (a.columns - 1) * (a.rows - 1) * 6 * 3)

        // A 75° fold: how far a corner's normal may lean from its own triangle's. With the
        // crease at 35° no corner is averaged with a triangle across the fold; at 120° they are.
        let sharp = folded(foldDeg: 75)
        let b = try XCTUnwrap(PageShape(model: sharp.0, mesh: nil, layout: sharp.1, longSide: 40))
        func worstLean(_ degrees: Double) -> Double {
            let soup = b.triangleSoup(creaseDegrees: degrees)
            var worst = 0.0
            for f in 0..<(soup.positions.count / 9) {
                func p(_ c: Int) -> Vec3 { Vec3(Double(soup.positions[f * 9 + c * 3]), Double(soup.positions[f * 9 + c * 3 + 1]), Double(soup.positions[f * 9 + c * 3 + 2])) }
                let own = (p(1) - p(0)).cross(p(2) - p(0)).normalized
                for c in 0..<3 {
                    let n = Vec3(Double(soup.normals[f * 9 + c * 3]), Double(soup.normals[f * 9 + c * 3 + 1]), Double(soup.normals[f * 9 + c * 3 + 2]))
                    worst = max(worst, acos(min(1, own.dot(n))) * 180 / Double.pi)
                }
            }
            return worst
        }
        XCTAssertLessThanOrEqual(worstLean(35), 35.5)
        XCTAssertGreaterThan(worstLean(120), worstLean(35) + 3)
        let soupB = b.triangleSoup(creaseDegrees: 35)
        // Every normal is a unit vector.
        for k in stride(from: 0, to: soupB.normals.count, by: 3) {
            let n = Vec3(Double(soupB.normals[k]), Double(soupB.normals[k + 1]), Double(soupB.normals[k + 2]))
            XCTAssertEqual(n.length, 1, accuracy: 1e-4)
        }
    }
}
