import XCTest
@testable import FlattenKit

/// Stacking, the wrinkle measure, the line polish's resample and the photo's downsample
/// run in bands on every core. Each must give the same answer, bit for bit, as the code
/// as it was before, kept below.
final class MoreBandsTests: XCTestCase {
    private func noise(_ w: Int, _ h: Int, seed: UInt64) -> RGB8Image {
        var im = RGB8Image(width: w, height: h)
        var rng = SeededRNG(seed: seed)
        for i in im.pixels.indices { im.pixels[i] = UInt8.random(in: 0...255, using: &rng) }
        return im
    }

    /// Frames of a gently curved sheet, each a little off and noisy.
    private func frames() -> (frames: [[Vec3]], grid: GridSpec) {
        var rng = SeededRNG(seed: 11)
        var out: [[Vec3]] = []
        for f in 0..<9 {
            let dz = Double(f % 3) * 0.0004, dx = Double(f % 2) * 0.0003
            var pts: [Vec3] = []
            for j in 0..<90 {
                for i in 0..<120 {
                    let x = Double(i) * 0.0025 - 0.15 + dx, y = Double(j) * 0.0025 - 0.11
                    let z = 0.02 * (x * x * 8) + 0.004 * sin(y * 20) + dz + Double.random(in: -0.0008...0.0008, using: &rng)
                    pts.append(Vec3(x + Double.random(in: -0.0004...0.0004, using: &rng), y, z))
                }
            }
            out.append(pts)
        }
        return (out, GridSpec(covering: out.flatMap { $0 }, cell: 0.004))
    }

    func testHeightFieldIsTheSameAsCellByCell() {
        let s = frames()
        for combine in [CellCombine.sigmaClippedMean, .median, .mean] {
            var o = StackOptions(); o.combine = combine
            let a = buildHeightField(frames: s.frames, grid: s.grid, options: o)
            let b = buildHeightFieldOneByOne(frames: s.frames, grid: s.grid, options: o)
            XCTAssertEqual(a.count, b.count)
            XCTAssertEqual(a.h.map(\.bitPattern), b.h.map(\.bitPattern))
            XCTAssertEqual(a.x.map(\.bitPattern), b.x.map(\.bitPattern))
            XCTAssertEqual(a.y.map(\.bitPattern), b.y.map(\.bitPattern))
            XCTAssertEqual(a.sigma.map(\.bitPattern), b.sigma.map(\.bitPattern))
            XCTAssertGreaterThan(a.count.filter { $0 > 0 }.count, 100)
        }
    }

    func testFineAlignIsTheSameAsFrameByFrame() {
        let s = frames()
        let a = fineAlign(frames: s.frames, grid: s.grid)
        let b = fineAlignOneByOne(frames: s.frames, grid: s.grid)
        XCTAssertEqual(a.corrections, b.corrections)
        XCTAssertTrue(a.corrections.contains { $0 != .identity })
        XCTAssertEqual(a.frames.count, b.frames.count)
        for (p, q) in zip(a.frames, b.frames) {
            XCTAssertEqual(p.map { [$0.x.bitPattern, $0.y.bitPattern, $0.z.bitPattern] }, q.map { [$0.x.bitPattern, $0.y.bitPattern, $0.z.bitPattern] })
        }
    }

    func testShadingRoughnessIsTheSameAsBlockByBlock() throws {
        // A page on a white ground: paper with light that wanders, specks of ink.
        let w = 900, h = 1100, m = 60
        var im = RGB8Image(width: w, height: h, fill: (255, 255, 255))
        var rng = SeededRNG(seed: 3)
        for y in m..<(h - m) {
            for x in m..<(w - m) {
                let l = 215 + 12 * sin(Double(x) / 37) * cos(Double(y) / 53) + Double.random(in: -4...4, using: &rng)
                var c = UInt8(max(0, min(255, l)))
                if (x / 9 + y / 23) % 17 == 0, y % 23 < 4 { c = 40 }
                im.setPixel(x, y, (c, c, UInt8(max(0, Int(c) - 3))))
            }
        }
        for background in [(255, 255, 255), (235, 235, 232)] as [(UInt8, UInt8, UInt8)] {
            let a = shadingRoughness(im, mmPerPixel: 0.2, background: background)
            let b = shadingRoughnessOneByOne(im, mmPerPixel: 0.2, background: background)
            XCTAssertNotNil(a)
            XCTAssertEqual(a, b)
        }
    }

    func testShiftedIsTheSameAsRowByRow() {
        let im = noise(301, 207, seed: 4)
        var rng = SeededRNG(seed: 9)
        for alongX in [true, false] {
            var f = ShiftField()
            f.alongX = alongX; f.cell = 4; f.nAlong = 18; f.nAcross = 14
            f.values = (0..<(18 * 14)).map { _ in Double.random(in: -1.5...1.5, using: &rng) }
            let a = shifted(im, by: f, mmPerPixel: 0.25)
            let b = shiftedRowByRow(im, by: f, mmPerPixel: 0.25)
            XCTAssertEqual(a.pixels, b.pixels)
            XCTAssertNotEqual(a.pixels, im.pixels)
        }
    }

    func testBoxDownsampleIsTheSameAsRowByRow() {
        let im = noise(403, 299, seed: 6)
        for f in [1, 2, 3, 5, 8] {
            let a = boxDownsample(im, factor: f), b = boxDownsampleRowByRow(im, factor: f)
            XCTAssertEqual(a.width, b.width); XCTAssertEqual(a.height, b.height)
            XCTAssertEqual(a.pixels, b.pixels, "factor \(f)")
        }
    }
}

// The code as it was before the bands.

fileprivate func buildHeightFieldOneByOne(frames: [[Vec3]], grid: GridSpec,
                             options: StackOptions = StackOptions()) -> HeightField {
    let nc = grid.nx * grid.ny
    var start = [Int](repeating: 0, count: nc + 1)
    for f in frames {
        for p in f {
            let c = grid.cellIndex(x: p.x, y: p.y)
            if c >= 0 { start[c + 1] += 1 }
        }
    }
    for c in 0..<nc { start[c + 1] += start[c] }
    let total = start[nc]
    var sx = [Float](repeating: 0, count: total), sy = sx, sh = sx
    var fill = Array(start[0..<nc])
    for f in frames {
        for p in f {
            let c = grid.cellIndex(x: p.x, y: p.y)
            if c < 0 { continue }
            let k = fill[c]
            sx[k] = Float(p.x); sy[k] = Float(p.y); sh[k] = Float(p.z)
            fill[c] = k + 1
        }
    }
    var hf = HeightField(grid: grid, count: [Int](repeating: 0, count: nc),
                         h: [Double](repeating: .nan, count: nc),
                         x: [Double](repeating: .nan, count: nc),
                         y: [Double](repeating: .nan, count: nc),
                         sigma: [Double](repeating: 0, count: nc))
    var scratch: [Float] = []
    for c in 0..<nc {
        let a = start[c], b = start[c + 1]
        let m = b - a
        if m == 0 { continue }
        var lo = -Float.infinity, hi = Float.infinity
        switch options.combine {
        case .mean:
            break
        case .median:
            scratch.removeAll(keepingCapacity: true)
            scratch.append(contentsOf: sh[a..<b])
            scratch.sort()
            let med = m % 2 == 1 ? scratch[m / 2] : 0.5 * (scratch[m / 2 - 1] + scratch[m / 2])
            // Average the middle half around the median: robust, less grainy than the
            // bare median.
            if m >= 4 { lo = scratch[m / 4]; hi = scratch[m - 1 - m / 4] } else { lo = med; hi = med }
        case .sigmaClippedMean:
            if m >= 4 {
                for _ in 0..<2 {
                    var s = 0.0, ss = 0.0
                    var k = 0
                    for i in a..<b where sh[i] >= lo && sh[i] <= hi {
                        let v = Double(sh[i]); s += v; ss += v * v; k += 1
                    }
                    if k < 3 { break }
                    let mean = s / Double(k)
                    let sd = max(0, ss / Double(k) - mean * mean).squareRoot()
                    lo = Float(mean - options.clipSigma * sd)
                    hi = Float(mean + options.clipSigma * sd)
                }
            }
        }
        var s = 0.0, ss = 0.0, mx = 0.0, my = 0.0
        var k = 0
        for i in a..<b where sh[i] >= lo && sh[i] <= hi {
            let v = Double(sh[i])
            s += v; ss += v * v; mx += Double(sx[i]); my += Double(sy[i]); k += 1
        }
        if k == 0 { continue }
        let mean = s / Double(k)
        hf.count[c] = k
        hf.h[c] = mean
        hf.x[c] = mx / Double(k)
        hf.y[c] = my / Double(k)
        hf.sigma[c] = k >= 2 ? (max(0, ss / Double(k) - mean * mean) * Double(k) / Double(k - 1)).squareRoot() : 0
    }
    return hf
}

fileprivate func fineAlignOneByOne(frames: [[Vec3]], grid: GridSpec, stack: StackOptions = StackOptions(),
                      options: FineAlignOptions = FineAlignOptions()) -> FineAlignResult {
    let pivot = grid.center
    var corr = [RigidCorrection](repeating: .identity, count: frames.count)
    var cur = frames
    guard frames.count >= 3 else { return FineAlignResult(corrections: corr, pivot: pivot, frames: cur) }
    let pt = 1 / (options.priorTranslationSigma * options.priorTranslationSigma)
    let prs = options.priorRotationSigmaDeg * Double.pi / 180
    let pr = 1 / (prs * prs)
    let step = max(1, options.stride)
    let reach = max(grid.cell, 0.5 * (Double(grid.nx * grid.nx + grid.ny * grid.ny)).squareRoot() * grid.cell)
    for _ in 0..<options.iterations {
        let surf = SmoothSurface(buildHeightFieldOneByOne(frames: cur, grid: grid, options: stack),
                                 radius: options.smoothingRadius)
        for f in 0..<frames.count {
            let pts = cur[f]
            // Robust scale of this frame's residuals.
            var absr: [Double] = []
            var i = 0
            let scaleStep = max(step, pts.count / 4000)
            while i < pts.count {
                let q = pts[i]
                if let sm = surf.sample(x: q.x, y: q.y) {
                    absr.append(abs(q.z - sm.h) / (1 + sm.gx * sm.gx + sm.gy * sm.gy).squareRoot())
                }
                i += scaleStep
            }
            guard absr.count >= 50 else { continue }
            let sigma = max(1e-6, 1.4826 * median(absr))
            let clip = options.huberK * sigma
            var a = [Double](repeating: 0, count: 36)
            var g = [Double](repeating: 0, count: 6)
            var used = 0
            i = 0
            while i < pts.count {
                let q = pts[i]
                i += step
                guard let sm = surf.sample(x: q.x, y: q.y) else { continue }
                let inv = 1 / (1 + sm.gx * sm.gx + sm.gy * sm.gy).squareRoot()
                let m = Vec3(-sm.gx * inv, -sm.gy * inv, inv)
                let e = (q.z - sm.h) * inv
                let w = abs(e) <= clip ? 1.0 : clip / abs(e)
                let lever = (q - pivot).cross(m)
                let j0 = lever.x, j1 = lever.y, j2 = lever.z, j3 = m.x, j4 = m.y, j5 = m.z
                let we = w * e
                g[0] -= j0 * we; g[1] -= j1 * we; g[2] -= j2 * we
                g[3] -= j3 * we; g[4] -= j4 * we; g[5] -= j5 * we
                a[0] += w * j0 * j0; a[1] += w * j0 * j1; a[2] += w * j0 * j2
                a[3] += w * j0 * j3; a[4] += w * j0 * j4; a[5] += w * j0 * j5
                a[7] += w * j1 * j1; a[8] += w * j1 * j2; a[9] += w * j1 * j3
                a[10] += w * j1 * j4; a[11] += w * j1 * j5
                a[14] += w * j2 * j2; a[15] += w * j2 * j3; a[16] += w * j2 * j4; a[17] += w * j2 * j5
                a[21] += w * j3 * j3; a[22] += w * j3 * j4; a[23] += w * j3 * j5
                a[28] += w * j4 * j4; a[29] += w * j4 * j5
                a[35] += w * j5 * j5
                used += 1
            }
            guard used >= 50 else { continue }
            for r in 0..<6 { for c in r..<6 { a[c * 6 + r] = a[r * 6 + c] } }
            // Work in units where a rotation is measured by the movement it causes at
            // the page edge, so rotations and translations can be compared.
            let unit = [1 / reach, 1 / reach, 1 / reach, 1.0, 1.0, 1.0]
            let s2 = 1 / (sigma * sigma)
            for r in 0..<6 {
                for c in 0..<6 { a[r * 6 + c] *= s2 * unit[r] * unit[c] }
                g[r] *= s2 * unit[r]
            }
            // Depth says nothing about some motions (sliding a flat panel in its own
            // plane, sliding along a crease). In those directions the equations hold
            // only noise, and solving them would shuffle frames about at random. Keep
            // the directions that at least `minObservability` of a fully seen
            // translation's information supports; leave the rest alone.
            let eig = symmetricEigen(a, n: 6)
            let floor = options.minObservability * Double(used) * s2
            let basis = (0..<6).filter { eig.values[$0] >= floor }.map { eig.vectors[$0] }
            let kdim = basis.count
            if kdim == 0 { continue }
            // Prior on the total correction, in the same units.
            let rv = corr[f].rotation, tv = corr[f].translation
            let total = [rv.x * reach, rv.y * reach, rv.z * reach, tv.x, tv.y, tv.z]
            for k in 0..<6 {
                let prec = k < 3 ? pr / (reach * reach) : pt
                a[k * 6 + k] += prec
                g[k] -= prec * total[k]
            }
            var ra = [Double](repeating: 0, count: kdim * kdim)
            var rg = [Double](repeating: 0, count: kdim)
            for i in 0..<kdim {
                var av = [Double](repeating: 0, count: 6)
                for r in 0..<6 { for c in 0..<6 { av[r] += a[r * 6 + c] * basis[i][c] } }
                for j in 0..<kdim { for r in 0..<6 { ra[j * kdim + i] += basis[j][r] * av[r] } }
                for r in 0..<6 { rg[i] += basis[i][r] * g[r] }
            }
            guard let y = solveLinearSystem(ra, rg, n: kdim) else { continue }
            var d = [Double](repeating: 0, count: 6)
            for i in 0..<kdim { for r in 0..<6 { d[r] += basis[i][r] * y[i] } }
            for r in 0..<6 { d[r] *= unit[r] }
            corr[f].rotation += Vec3(d[0], d[1], d[2])
            corr[f].translation += Vec3(d[3], d[4], d[5])
        }
        for f in 0..<frames.count { cur[f] = corr[f].apply(frames[f], pivot: pivot) }
    }
    return FineAlignResult(corrections: corr, pivot: pivot, frames: cur)
}

fileprivate func shadingRoughnessOneByOne(_ image: RGB8Image, mmPerPixel: Double,
                          background: (UInt8, UInt8, UInt8) = (255, 255, 255),
                          options o: WrinkleOptions = WrinkleOptions()) -> WrinkleReport? {
    guard mmPerPixel > 0 else { return nil }
    let b = max(2, Int((o.block * 1000 / mmPerPixel).rounded()))
    let w = image.width / b, h = image.height / b
    guard w >= 8, h >= 8 else { return nil }
    let mmPerBlock = Double(b) * mmPerPixel
    let rl = max(2, Int((o.large * 1000 / mmPerBlock).rounded()))
    let rs = max(1, Int((o.small * 1000 / mmPerBlock).rounded()))
    let n = b * b
    let qTop = Int(o.paperQuantile * Double(n - 1)), qLow = Int(0.1 * Double(n - 1))

    var top = [Double](repeating: 0, count: w * h), low = top, chroma = top
    var onPage = [Bool](repeating: false, count: w * h)
    var lum = [Double](repeating: 0, count: n)
    image.pixels.withUnsafeBufferPointer { p in
        for by in 0..<h {
            for bx in 0..<w {
                var k = 0, bg = 0
                var sr = 0.0, sg = 0.0, sb = 0.0
                for y in (by * b)..<(by * b + b) {
                    var i = (y * image.width + bx * b) * 3
                    for _ in 0..<b {
                        let r = p[i], g = p[i + 1], bl = p[i + 2]
                        if (r == background.0 && g == background.1 && bl == background.2) || (r == 255 && g == 255 && bl == 255) { bg += 1 }
                        sr += Double(r); sg += Double(g); sb += Double(bl)
                        lum[k] = luma(Double(r), Double(g), Double(bl))
                        k += 1; i += 3
                    }
                }
                lum.sort()
                let c = by * w + bx
                top[c] = lum[qTop]; low[c] = lum[qLow]
                chroma[c] = (max(sr, sg, sb) - min(sr, sg, sb)) / Double(n)
                onPage[c] = 2 * bg < n
            }
        }
    }
    // Fill counts as off the page only where it joins the border; fill-coloured blocks
    // inside the page are paper.
    var outside = [Bool](repeating: false, count: w * h)
    var stack: [Int] = []
    func seed(_ c: Int) { if !onPage[c] && !outside[c] { outside[c] = true; stack.append(c) } }
    for x in 0..<w { seed(x); seed((h - 1) * w + x) }
    for y in 0..<h { seed(y * w); seed(y * w + w - 1) }
    while let c = stack.popLast() {
        let x = c % w, y = c / w
        if x > 0 { seed(c - 1) }
        if x < w - 1 { seed(c + 1) }
        if y > 0 { seed(c - w) }
        if y < h - 1 { seed(c + w) }
    }
    for c in 0..<(w * h) { onPage[c] = !outside[c] }
    let pageCount = onPage.reduce(0) { $0 + ($1 ? 1 : 0) }
    guard pageCount >= o.minBlocks else { return nil }

    func mask(_ m: [Bool]) -> [Double] { m.map { $0 ? 1 : 0 } }
    // The paper's level round each block, and the page's own colour cast.
    let pageN = boxSum(mask(onPage), w, h, rl)
    let pageTop = boxSum(zip(top, onPage).map { $1 ? $0 : 0 }, w, h, rl)
    var casts: [Double] = []
    casts.reserveCapacity(pageCount)
    for c in 0..<(w * h) where onPage[c] { casts.append(chroma[c]) }
    casts.sort()
    let cast = casts[casts.count / 2]
    // Blocks with print in them, and one block round each; blocks at the page's rim.
    var inky = [Bool](repeating: false, count: w * h)
    for c in 0..<(w * h) { inky[c] = (top[c] - low[c]) > o.inkContrast * top[c] }
    let nearInk = boxSum(mask(inky), w, h, 1)
    let nearRim = boxSum(mask(onPage.map { !$0 }), w, h, 3)
    var paper = [Bool](repeating: false, count: w * h)
    for c in 0..<(w * h) {
        let level = pageTop[c] / max(pageN[c], 1)
        paper[c] = onPage[c] && top[c] > o.paperLevel * level && abs(chroma[c] - cast) < o.colourSpan
            && nearInk[c] < 0.5 && nearRim[c] < 0.5
    }
    // Light in the small window against light in the large one, over paper only.
    let paperMask = mask(paper)
    let logLight = zip(top, paper).map { $1 ? log(max($0, 1)) : 0 }
    let nS = boxSum(paperMask, w, h, rs), sS = boxSum(logLight, w, h, rs)
    let nL = boxSum(paperMask, w, h, rl), sL = boxSum(logLight, w, h, rl)
    let fullS = Double((2 * rs + 1) * (2 * rs + 1)), fullL = Double((2 * rl + 1) * (2 * rl + 1))
    var off: [Double] = []
    for c in 0..<(w * h) where paper[c] && nL[c] > 0.3 * fullL && nS[c] > 0.6 * fullS {
        off.append(abs(sS[c] / nS[c] - sL[c] / nL[c]) * 100)
    }
    guard off.count >= o.minBlocks else { return nil }
    off.sort()
    var above = 0
    for v in off where v > o.offPercent { above += 1 }
    let score = Double(above) / Double(off.count)
    func r3(_ v: Double) -> Double { (v * 1000).rounded() / 1000 }
    return WrinkleReport(score: r3(score), typicalPercent: r3(off[off.count / 2]),
                         strongPercent: r3(off[Int(0.9 * Double(off.count - 1))]),
                         blankShare: r3(Double(off.count) / Double(w * h)),
                         likely: false)
}

fileprivate func shiftedRowByRow(_ image: RGB8Image, by field: ShiftField, mmPerPixel: Double) -> RGB8Image {
    var out = image
    let w = image.width, h = image.height, ppm = 1 / mmPerPixel
    out.pixels.withUnsafeMutableBufferPointer { o in
        for y in 0..<h {
            for x in 0..<w {
                let xm = (Double(x) + 0.5) * mmPerPixel, ym = (Double(y) + 0.5) * mmPerPixel
                let u = field.alongX ? field.at(along: xm, across: ym) : field.at(along: ym, across: xm)
                guard abs(u) > 0.01 else { continue }
                let sx = field.alongX ? Double(x) : Double(x) + u * ppm
                let sy = field.alongX ? Double(y) + u * ppm : Double(y)
                let cx = Swift.min(Double(w - 1), Swift.max(0, sx)), cy = Swift.min(Double(h - 1), Swift.max(0, sy))
                guard let c = image.sample(x: cx, y: cy) else { continue }
                let i = (y * w + x) * 3
                o[i] = UInt8(Swift.min(255, Swift.max(0, c.0.rounded())))
                o[i + 1] = UInt8(Swift.min(255, Swift.max(0, c.1.rounded())))
                o[i + 2] = UInt8(Swift.min(255, Swift.max(0, c.2.rounded())))
            }
        }
    }
    return out
}

fileprivate func boxDownsampleRowByRow(_ image: RGB8Image, factor f: Int) -> RGB8Image {
    guard f > 1 else { return image }
    let w = image.width / f, h = image.height / f
    guard w > 0, h > 0 else { return image }
    var out = RGB8Image(width: w, height: h)
    let srcW = image.width
    let half = UInt32(f * f / 2), div = UInt32(f * f)
    image.pixels.withUnsafeBufferPointer { src in
        out.pixels.withUnsafeMutableBufferPointer { dst in
            var acc = [UInt32](repeating: 0, count: w * 3)
            acc.withUnsafeMutableBufferPointer { a in
                for y in 0..<h {
                    for i in 0..<(w * 3) { a[i] = 0 }
                    for dy in 0..<f {
                        var p = ((y * f + dy) * srcW) * 3
                        for x in 0..<w {
                            var r: UInt32 = 0, g: UInt32 = 0, b: UInt32 = 0
                            for _ in 0..<f {
                                r += UInt32(src[p]); g += UInt32(src[p + 1]); b += UInt32(src[p + 2])
                                p += 3
                            }
                            a[x * 3] += r; a[x * 3 + 1] += g; a[x * 3 + 2] += b
                        }
                    }
                    let o = y * w * 3
                    for i in 0..<(w * 3) { dst[o + i] = UInt8((a[i] + half) / div) }
                }
            }
        }
    }
    return out
}
