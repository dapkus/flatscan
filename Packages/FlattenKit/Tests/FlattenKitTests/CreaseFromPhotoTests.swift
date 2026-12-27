import XCTest
@testable import FlattenKit

/// The net bends at a fold where the paper's light steps, not where blurred depth put it.
final class CreaseFromPhotoTests: XCTestCase {
    /// A flat net seen from straight above; the paper on it is one brightness up to s = `foldS` and another beyond.
    /// `across`: over how much of the page's width the light steps.
    private func moved(from given: Double, foldS: Double = 0.150, dark: Double = 0.85, across: Double = 1) -> (s: Double, log: [String]) {
        let k = Intrinsics(fx: 2000, fy: 2000, cx: 800, cy: 650), depth = 0.4, h = 0.006, nx = 51, ny = 41
        var nodes: [Vec3] = []
        for j in 0..<ny { for i in 0..<nx { nodes.append(Vec3(Double(i) * h - 0.15, Double(j) * h - 0.12, depth)) } }
        let mesh = SheetMesh(s0: 0, t0: 0, spacing: h, nx: nx, ny: ny, rotation: 0, nodes: nodes)
        var still = RGB8Image(width: 1600, height: 1300, fill: (70, 50, 40))
        for y in 0..<still.height { for x in 0..<still.width {
            let s = (Double(x) - k.cx) / k.fx * depth + 0.15, t = (Double(y) - k.cy) / k.fy * depth + 0.12
            guard s >= 0.02, s <= 0.26, t >= 0.02, t <= 0.20 else { continue }
            let v = UInt8(230 * (s > foldS && t < 0.02 + 0.18 * across ? dark : 1))
            still.setPixel(x, y, (v, v, v))
        } }
        let page = flatPage(corners: [Vec2(0.02, 0.02), Vec2(0.26, 0.02), Vec2(0.26, 0.20), Vec2(0.02, 0.20)], refinedSides: 4)
        var log: [String] = []
        let out = creasesWhereLightSteps([given], foldDeg: [40], mesh: mesh, page: page, still: still, intrinsics: k,
                                         worldToCamera: .identity, log: &log)
        return (out[0], log)
    }

    func testACreaseMovesToTheStepInTheLight() {
        for off in [-0.005, -0.002, 0.003, 0.006] {
            let r = moved(from: 0.150 + off)
            XCTAssertEqual(r.s, 0.150, accuracy: 0.001, "\(off): \(r.log)")
            XCTAssertEqual(r.log.count, 1)
        }
    }

    func testACreaseStaysWhereTheLightSaysNothingOfIt() {
        // No step, a step too far off to be this fold, one over part of the page only.
        XCTAssertEqual(moved(from: 0.150, dark: 1).s, 0.150)
        XCTAssertEqual(moved(from: 0.135).s, 0.135)
        XCTAssertEqual(moved(from: 0.146, across: 0.6).s, 0.146)
    }
}
