import XCTest
@testable import FlattenKit

/// `paintOutside` and `RGB8Image.warped` run a band of rows at a time on every core. They
/// must give the same picture (and the same page box), bit for bit, as one pass row by row.
final class TrimBandsTests: XCTestCase {
    private let ppm = 150 / 0.0254
    private let paper: (UInt8, UInt8, UInt8) = (235, 235, 232)

    /// A page with a bowed top side and a speck, the trim found on it, the edge-shift field
    /// that straightens it, and a picture with something different in every pixel.
    private func scene() throws -> (image: RGB8Image, trim: PageTrim, field: EdgeShiftField, quad: [Vec2]) {
        let m = Int((0.012 * ppm).rounded())
        let w = Int((0.2 * ppm).rounded()) + 2 * m, h = Int((0.15 * ppm).rounded()) + 2 * m
        let quad = [Vec2(Double(m), Double(m)), Vec2(Double(w - m), Double(m)),
                    Vec2(Double(w - m), Double(h - m)), Vec2(Double(m), Double(h - m))]
        let plain = RGB8Image(width: w, height: h, fill: paper)
        var o = TrimOptions(); o.minValidShare = 2
        var trim = try XCTUnwrap(findPageTrim(plain, page: quad, pixelsPerMeter: ppm, options: o))
        let n = trim.sides[0].offsets.count
        trim.sides[0].offsets = (0..<n).map { -0.002 * ppm * sin(Double.pi * Double($0) / Double(n - 1)) }
        trim.sides[0].found = n
        var inside = trim.sides.map { [Bool](repeating: false, count: $0.offsets.count) }
        inside[0][n / 2] = true
        let identity = [1.0, 0, 0, 0, 1, 0, 0, 0, 1]
        let plan = planEdgeStraightening(trim: trim, toPicture: identity, corners: quad, pixelsPerMeter: ppm,
                                         tableInside: inside, options: EdgeStraightenOptions())
        let field = try XCTUnwrap(plan.field)
        var image = RGB8Image(width: w, height: h)
        var rng = SeededRNG(seed: 7)
        for i in image.pixels.indices { image.pixels[i] = UInt8.random(in: 0...255, using: &rng) }
        return (image, trim, field, quad)
    }

    func testPaintOutsideIsTheSameAsRowByRow() throws {
        let s = try scene()
        for fill in [(255, 255, 255), (235, 235, 232)] as [(UInt8, UInt8, UInt8)] {
            var a = s.image, b = s.image
            let boxA = paintOutside(&a, trim: s.trim, fill: fill)
            let boxB = paintOutsideRowByRow(&b, trim: s.trim, fill: fill)
            XCTAssertEqual(a.pixels, b.pixels)
            XCTAssertEqual(boxA.map { [$0.x, $0.y, $0.width, $0.height] }, boxB.map { [$0.x, $0.y, $0.width, $0.height] })
        }
        // A picture of a few rows, fewer than there are bands.
        var tiny = RGB8Image(width: s.image.width, height: 5, fill: paper), tiny2 = tiny
        XCTAssertEqual(paintOutside(&tiny, trim: s.trim).map { [$0.x, $0.y] }, paintOutsideRowByRow(&tiny2, trim: s.trim).map { [$0.x, $0.y] })
        XCTAssertEqual(tiny.pixels, tiny2.pixels)
    }

    func testWarpedIsTheSameAsRowByRow() throws {
        let s = try scene()
        let w = s.image.width, h = s.image.height
        // A slight turn and squeeze, reaching past the picture at one corner.
        let hm = [1.01, 0.02, -6.5, -0.015, 0.99, 4.25, 2e-6, -1e-6, 1]
        for shift in [nil, s.field] as [EdgeShiftField?] {
            for fill in [(255, 255, 255), (10, 20, 30)] as [(UInt8, UInt8, UInt8)] {
                let a = s.image.warped(width: w + 7, height: h - 3, toSource: hm, shift: shift, fill: fill)
                let b = s.image.warpedRowByRow(width: w + 7, height: h - 3, toSource: hm, shift: shift, fill: fill)
                XCTAssertEqual(a.width, b.width); XCTAssertEqual(a.height, b.height)
                XCTAssertEqual(a.pixels, b.pixels, "shift \(shift != nil)")
            }
        }
    }
}

/// `paintOutside` as it was written before the bands.
private func paintOutsideRowByRow(_ image: inout RGB8Image, trim: PageTrim,
                                  fill: (UInt8, UInt8, UInt8) = (255, 255, 255)) -> (x: Int, y: Int, width: Int, height: Int)? {
    let w = image.width, h = image.height
    var rowMin = [Int](repeating: w, count: h), rowMax = [Int](repeating: -1, count: h)
    var colMin = [Int](repeating: h, count: w), colMax = [Int](repeating: -1, count: w)
    image.pixels.withUnsafeMutableBufferPointer { px in
        for y in 0..<h {
            for x in 0..<w {
                if trim.isOutside(Double(x), Double(y)) {
                    let i = (y * w + x) * 3
                    px[i] = fill.0; px[i + 1] = fill.1; px[i + 2] = fill.2
                } else {
                    if x < rowMin[y] { rowMin[y] = x }
                    if x > rowMax[y] { rowMax[y] = x }
                    if y < colMin[x] { colMin[x] = y }
                    if y > colMax[x] { colMax[x] = y }
                }
            }
        }
    }
    func level(_ values: [Int], _ share: Double) -> Int? {
        guard !values.isEmpty else { return nil }
        let v = values.sorted()
        return v[min(v.count - 1, max(0, Int((Double(v.count - 1) * share).rounded())))]
    }
    let rows = (0..<h).filter { rowMax[$0] >= 0 }, cols = (0..<w).filter { colMax[$0] >= 0 }
    let lowShare = trim.sides.contains { !$0.overhang.isEmpty } ? 0.0 : 0.05
    guard let x0 = level(rows.map { rowMin[$0] }, lowShare), let x1 = level(rows.map { rowMax[$0] }, 1 - lowShare),
          let y0 = level(cols.map { colMin[$0] }, lowShare), let y1 = level(cols.map { colMax[$0] }, 1 - lowShare),
          x1 > x0, y1 > y0 else { return nil }
    return (x0, y0, x1 - x0 + 1, y1 - y0 + 1)
}

extension RGB8Image {
    /// `warped` as it was written before the bands.
    fileprivate func warpedRowByRow(width nw: Int, height nh: Int, toSource h: [Double], shift: EdgeShiftField? = nil,
                                    fill: (UInt8, UInt8, UInt8) = (255, 255, 255)) -> RGB8Image {
        let blank = [Double(fill.0), Double(fill.1), Double(fill.2)]
        var out = RGB8Image(width: nw, height: nh)
        let w = width, hh = height
        pixels.withUnsafeBufferPointer { src in
            out.pixels.withUnsafeMutableBufferPointer { dst in
                for y in 0..<nh {
                    for x in 0..<nw {
                        var qx = Double(x), qy = Double(y)
                        if let f = shift { let q = f.source(qx, qy); qx = q.x; qy = q.y }
                        let p = applyHomography(h, qx, qy)
                        let o = (y * nw + x) * 3
                        guard p.x > -1, p.y > -1, p.x < Double(w), p.y < Double(hh) else {
                            dst[o] = fill.0; dst[o + 1] = fill.1; dst[o + 2] = fill.2
                            continue
                        }
                        let fx = p.x.rounded(.down), fy = p.y.rounded(.down)
                        let ax = p.x - fx, ay = p.y - fy
                        let x0 = Int(fx), y0 = Int(fy)
                        for c in 0..<3 {
                            func at(_ xi: Int, _ yi: Int) -> Double {
                                guard xi >= 0, yi >= 0, xi < w, yi < hh else { return blank[c] }
                                return Double(src[(yi * w + xi) * 3 + c])
                            }
                            let v = (at(x0, y0) * (1 - ax) + at(x0 + 1, y0) * ax) * (1 - ay)
                                + (at(x0, y0 + 1) * (1 - ax) + at(x0 + 1, y0 + 1) * ax) * ay
                            dst[o + c] = UInt8(max(0, min(255, v.rounded())))
                        }
                    }
                }
            }
        }
        return out
    }
}
