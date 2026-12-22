import Foundation

// Merging a burst of depth frames.
//
// All work happens in a page frame (PlaneFrame): x, y across the page's average plane,
// h off it. Each frame's points are brought there with that frame's reported camera
// pose. Then:
//
//   buildHeightField   grid the plane; per cell, average the heights from all frames
//                      after rejecting outliers.
//   fineAlign          tracked pose is only good to millimetres. Nudge each frame by a
//                      small rigid motion so its points sit on the merged surface
//                      (point-to-plane ICP against the smoothed height field), rebuild,
//                      repeat a few times.
//   checkPageMotion    did the page move during the burst?
//   stackingCurve      noise against number of frames, with and without fineAlign.

public struct GridSpec: Equatable {
    public var x0: Double, y0: Double
    public var cell: Double
    public var nx: Int, ny: Int

    public init(x0: Double, y0: Double, cell: Double, nx: Int, ny: Int) {
        self.x0 = x0; self.y0 = y0; self.cell = cell; self.nx = nx; self.ny = ny
    }

    /// Grid covering the (x, y) extent of `points`, plus `margin` cells all round.
    public init(covering points: [Vec3], cell: Double, margin: Int = 3) {
        var xmin = Double.infinity, ymin = Double.infinity, xmax = -Double.infinity, ymax = -Double.infinity
        for p in points {
            xmin = min(xmin, p.x); xmax = max(xmax, p.x)
            ymin = min(ymin, p.y); ymax = max(ymax, p.y)
        }
        if points.isEmpty { xmin = 0; xmax = 0; ymin = 0; ymax = 0 }
        self.cell = cell
        x0 = xmin - Double(margin) * cell
        y0 = ymin - Double(margin) * cell
        nx = Int(((xmax - xmin) / cell).rounded(.up)) + 2 * margin + 1
        ny = Int(((ymax - ymin) / cell).rounded(.up)) + 2 * margin + 1
    }

    @inline(__always)
    public func cellIndex(x: Double, y: Double) -> Int {
        let fx = (x - x0) / cell, fy = (y - y0) / cell
        if !(fx >= 0) || !(fy >= 0) { return -1 }
        let i = Int(fx), j = Int(fy)
        if i >= nx || j >= ny { return -1 }
        return j * nx + i
    }
    public var center: Vec3 {
        Vec3(x0 + 0.5 * Double(nx) * cell, y0 + 0.5 * Double(ny) * cell, 0)
    }
}

public enum CellCombine {
    case mean
    /// Mean after dropping samples more than `clipSigma` standard deviations out (twice).
    case sigmaClippedMean
    case median
}

public struct StackOptions {
    // MARK: Method: a step size, a count or a grid of the arithmetic (1)
    public var combine = CellCombine.sigmaClippedMean
    public init() {}
}

/// Settled numbers beside `StackOptions`: no caller sets them.
enum StackLimits {
    // MARK: Weights: limits and terms of a score or an energy
    static let clipSigma = 2.5
}

public struct HeightField {
    public var grid: GridSpec
    /// Samples kept per cell (0 = empty).
    public var count: [Int]
    /// Mean height and mean position of the kept samples. Using the mean position, not
    /// the cell centre, keeps a tilted panel exactly planar.
    public var h: [Double]
    public var x: [Double]
    public var y: [Double]
    /// Standard deviation of the kept samples in the cell (0 with fewer than 2).
    public var sigma: [Double]

    /// One point per non-empty cell, with its sample count as weight.
    public func points(minCount: Int = 1) -> (points: [Vec3], weights: [Double]) {
        var pts: [Vec3] = [], w: [Double] = []
        for i in 0..<count.count where count[i] >= minCount {
            pts.append(Vec3(x[i], y[i], h[i])); w.append(Double(count[i]))
        }
        return (pts, w)
    }

    /// Median over well-filled cells of the per-cell sample scatter: the noise of one
    /// reading, including whatever pose error is left.
    public func medianCellSigma(minCount: Int = 4) -> Double {
        var s: [Double] = []
        for i in 0..<count.count where count[i] >= minCount { s.append(sigma[i]) }
        return s.isEmpty ? 0 : median(s)
    }
}

public func buildHeightField(frames: [[Vec3]], grid: GridSpec,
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
    var count = [Int](repeating: 0, count: nc), sigma = [Double](repeating: 0, count: nc)
    var hs = [Double](repeating: .nan, count: nc), xs = hs, ys = hs
    // Each cell is worked out alone from its own samples and written to its own place:
    // the cells run in bands at once, the same bit for bit as one after another.
    count.withUnsafeMutableBufferPointer { count in
        sigma.withUnsafeMutableBufferPointer { sigma in
            hs.withUnsafeMutableBufferPointer { h in
                xs.withUnsafeMutableBufferPointer { x in
                    ys.withUnsafeMutableBufferPointer { y in
                        concurrentBands(nc, minBand: 64) { cells in
                            var scratch: [Float] = []
                            for c in cells {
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
                                            lo = Float(mean - StackLimits.clipSigma * sd)
                                            hi = Float(mean + StackLimits.clipSigma * sd)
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
                                count[c] = k
                                h[c] = mean
                                x[c] = mx / Double(k)
                                y[c] = my / Double(k)
                                sigma[c] = k >= 2 ? (max(0, ss / Double(k) - mean * mean) * Double(k) / Double(k - 1)).squareRoot() : 0
                            }
                        }
                    }
                }
            }
        }
    }
    let hf = HeightField(grid: grid, count: count, h: hs, x: xs, y: ys, sigma: sigma)
    return hf
}

/// The height field averaged over a (2r+1)² window, with its gradient. A cell is valid
/// only if every cell in its window has data, so a tilted plane is reproduced exactly
/// and nothing is extrapolated past the page edge.
public struct SmoothSurface {
    public var grid: GridSpec
    public var s: [Double]
    public var gx: [Double]
    public var gy: [Double]

    public init(_ hf: HeightField, radius: Int) {
        let g = hf.grid
        grid = g
        let nx = g.nx, ny = g.ny
        // Integral images of height and of validity.
        var ih = [Double](repeating: 0, count: (nx + 1) * (ny + 1))
        var iv = [Int32](repeating: 0, count: (nx + 1) * (ny + 1))
        for j in 0..<ny {
            var rowH = 0.0
            var rowV: Int32 = 0
            for i in 0..<nx {
                let c = j * nx + i
                if hf.count[c] > 0 { rowH += hf.h[c]; rowV += 1 }
                ih[(j + 1) * (nx + 1) + i + 1] = ih[j * (nx + 1) + i + 1] + rowH
                iv[(j + 1) * (nx + 1) + i + 1] = iv[j * (nx + 1) + i + 1] + rowV
            }
        }
        s = [Double](repeating: .nan, count: nx * ny)
        gx = s; gy = s
        let full = Int32((2 * radius + 1) * (2 * radius + 1))
        if nx > 2 * radius && ny > 2 * radius {
            for j in radius..<(ny - radius) {
                for i in radius..<(nx - radius) {
                    let a = (j - radius) * (nx + 1) + (i - radius)
                    let b = (j - radius) * (nx + 1) + (i + radius + 1)
                    let c = (j + radius + 1) * (nx + 1) + (i - radius)
                    let d = (j + radius + 1) * (nx + 1) + (i + radius + 1)
                    if iv[d] - iv[b] - iv[c] + iv[a] == full {
                        s[j * nx + i] = (ih[d] - ih[b] - ih[c] + ih[a]) / Double(full)
                    }
                }
            }
        }
        if nx >= 3 && ny >= 3 {
            for j in 1..<(ny - 1) {
                for i in 1..<(nx - 1) {
                    let c = j * nx + i
                    let l = s[c - 1], r = s[c + 1], u = s[c - nx], d = s[c + nx]
                    if l.isNaN || r.isNaN || u.isNaN || d.isNaN { continue }
                    gx[c] = (r - l) / (2 * g.cell)
                    gy[c] = (d - u) / (2 * g.cell)
                }
            }
        }
    }

    /// Height and gradient at (x, y) by bilinear interpolation between cell centres.
    /// Nil outside the valid interior.
    @inline(__always)
    public func sample(x: Double, y: Double) -> (h: Double, gx: Double, gy: Double)? {
        let fx = (x - grid.x0) / grid.cell - 0.5, fy = (y - grid.y0) / grid.cell - 0.5
        if !(fx >= 0) || !(fy >= 0) { return nil }
        let i = Int(fx), j = Int(fy)
        if i + 1 >= grid.nx || j + 1 >= grid.ny { return nil }
        let c = j * grid.nx + i
        let c1 = c + 1, c2 = c + grid.nx, c3 = c2 + 1
        let g0 = gx[c], g1 = gx[c1], g2 = gx[c2], g3 = gx[c3]
        if g0.isNaN || g1.isNaN || g2.isNaN || g3.isNaN { return nil }
        let tx = fx - Double(i), ty = fy - Double(j)
        let w0 = (1 - tx) * (1 - ty), w1 = tx * (1 - ty), w2 = (1 - tx) * ty, w3 = tx * ty
        let hv: Double = w0 * s[c] + w1 * s[c1] + w2 * s[c2] + w3 * s[c3]
        let gxv: Double = w0 * g0 + w1 * g1 + w2 * g2 + w3 * g3
        let gyv: Double = w0 * gy[c] + w1 * gy[c1] + w2 * gy[c2] + w3 * gy[c3]
        return (hv, gxv, gyv)
    }
}

/// Small rigid motion about a pivot: q → R(rotation)·(q − pivot) + pivot + translation.
public struct RigidCorrection: Equatable {
    /// Rotation vector, radians.
    public var rotation: Vec3
    public var translation: Vec3
    public init(rotation: Vec3 = .zero, translation: Vec3 = .zero) {
        self.rotation = rotation; self.translation = translation
    }
    public static let identity = RigidCorrection()

    public func apply(_ pts: [Vec3], pivot: Vec3) -> [Vec3] {
        if self == .identity { return pts }
        let r = Mat3.rotation(rotation)
        let shift = pivot + translation
        return pts.map { r * ($0 - pivot) + shift }
    }
    /// As a transform in the same coordinates as the points.
    public func matrix(pivot: Vec3) -> Mat4 {
        let r = Mat3.rotation(rotation)
        return Mat4(r: r, t: pivot + translation - r * pivot)
    }
    public var rotationDeg: Double { rotation.length * 180 / Double.pi }
}

public struct FineAlignOptions {
    // MARK: Weights: limits and terms of a score or an energy (2)
    /// Prior on how wrong tracked pose can be. It mainly pins the directions depth
    /// cannot see (sliding along a flat panel or along a crease).
    public var priorTranslationSigma = 0.005
    public var priorRotationSigmaDeg = 0.5
    // MARK: Method: a step size, a count or a grid of the arithmetic (1)
    /// Rounds of "rebuild merged surface, re-fit every frame to it".
    public var iterations = 4
    public init() {}
}

/// Settled numbers beside `FineAlignOptions`: no caller sets them.
enum FineAlignLimits {
    // MARK: Weights: limits and terms of a score or an energy
    /// Huber threshold, in robust sigmas of the frame's residuals.
    static let huberK = 2.5
    /// A direction of motion is corrected only if the depth data constrains it at least
    /// this fraction as well as it would a fully visible shift. 0.01 corresponds to a
    /// surface tilted about 6° to that direction.
    static let minObservability = 0.01
    // MARK: Method: a step size, a count or a grid of the arithmetic
    /// Window radius, in cells, of the smoothing applied to the merged surface.
    static let smoothingRadius = 2
    /// Use every `stride`-th point of each frame when solving (speed).
    static let stride = 1
}

public struct FineAlignResult {
    public var corrections: [RigidCorrection]
    public var pivot: Vec3
    /// The input frames with their corrections applied.
    public var frames: [[Vec3]]
}

public func fineAlign(frames: [[Vec3]], grid: GridSpec, stack: StackOptions = StackOptions(),
                      options: FineAlignOptions = FineAlignOptions()) -> FineAlignResult {
    let pivot = grid.center
    var corr = [RigidCorrection](repeating: .identity, count: frames.count)
    var cur = frames
    guard frames.count >= 3 else { return FineAlignResult(corrections: corr, pivot: pivot, frames: cur) }
    let pt = 1 / (options.priorTranslationSigma * options.priorTranslationSigma)
    let prs = options.priorRotationSigmaDeg * Double.pi / 180
    let pr = 1 / (prs * prs)
    let step = max(1, FineAlignLimits.stride)
    let reach = max(grid.cell, 0.5 * (Double(grid.nx * grid.nx + grid.ny * grid.ny)).squareRoot() * grid.cell)
    for _ in 0..<options.iterations {
        let surf = SmoothSurface(buildHeightField(frames: cur, grid: grid, options: stack),
                                 radius: FineAlignLimits.smoothingRadius)
        /// One frame's correction, worked out alone from the same surface.
        func correct(_ pts: [Vec3], _ c: inout RigidCorrection) {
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
            guard absr.count >= 50 else { return }
            let sigma = max(1e-6, 1.4826 * median(absr))
            let clip = FineAlignLimits.huberK * sigma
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
            guard used >= 50 else { return }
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
            let floor = FineAlignLimits.minObservability * Double(used) * s2
            let basis = (0..<6).filter { eig.values[$0] >= floor }.map { eig.vectors[$0] }
            let kdim = basis.count
            if kdim == 0 { return }
            // Prior on the total correction, in the same units.
            let rv = c.rotation, tv = c.translation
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
            guard let y = solveLinearSystem(ra, rg, n: kdim) else { return }
            var d = [Double](repeating: 0, count: 6)
            for i in 0..<kdim { for r in 0..<6 { d[r] += basis[i][r] * y[i] } }
            for r in 0..<6 { d[r] *= unit[r] }
            c.rotation += Vec3(d[0], d[1], d[2])
            c.translation += Vec3(d[3], d[4], d[5])
        }
        // The frames run in bands at once, each writing only its own correction: the
        // same, bit for bit, as one after another.
        let now = cur
        corr.withUnsafeMutableBufferPointer { cp in
            concurrentBands(frames.count, minBand: 1) { which in
                for f in which { correct(now[f], &cp[f]) }
            }
        }
        cur.withUnsafeMutableBufferPointer { out in
            concurrentBands(frames.count, minBand: 1) { which in
                for f in which { out[f] = corr[f].apply(frames[f], pivot: pivot) }
            }
        }
    }
    return FineAlignResult(corrections: corr, pivot: pivot, frames: cur)
}

// MARK: - Did the page move?

enum MotionLimits {
    // MARK: Sensor facts: measured once
    /// Tracked pose drifts as the phone travels, and alignment takes the drift out. For
    /// each meter the camera spreads past `stillCameraSpread`, a consecutive chunk may be
    /// shifted this much further before the shift counts as the page's.
    static let driftPerMeter = 0.15
    /// Depth read from another spot differs a little (fill-in between the projected
    /// dots, light bouncing in a fold). The part of each reading's misfit that follows the
    /// camera's position is taken out before the shape test. Camera offsets under about
    /// this size, meters, are not trusted to explain anything.
    static let viewRidge = 0.003
    /// What is left after that still differs between viewpoints, on a page with deep
    /// folds by up to 0.5 mm in the bursts measured, and depth cannot tell it from a page
    /// that crept. So with the phone moving the shape test's floor is this, meters. It is
    /// set by what the other choice costs: one reading alone is off by 0.7 mm and more
    /// (RMS over 10 mm patches) on such pages, so a stack blurred by less is still the
    /// better picture of the page.
    static let movingShapeFloor = 0.0008
    // MARK: Weights: limits and terms of a score or an energy
    /// Flag a shape change when time-ordered chunks disagree this many times more than
    /// interleaved chunks do…
    static let ratioThreshold = 2.0
    /// …and by at least this much, meters.
    static let minShapeChange = 0.0003
    /// Flag a rigid move when the alignment had to shift one consecutive chunk of the
    /// burst this far from the burst average, meters, and `ratioThreshold` times further
    /// than it shifted interleaved chunks (frame-to-frame jitter moves both alike; a move
    /// in time moves only the first). Depth cannot tell a moved page from a tracking jump
    /// or drift of the same size; either way the burst is not one consistent view.
    static let rigidShiftThreshold = 0.0025
    /// The phone counts as held still while no camera position lies further than this from
    /// their mean, meters. Hand-held bursts stay within a few millimetres; a burst taken
    /// while circling the phone on purpose spreads 15 mm and more.
    static let stillCameraSpread = 0.012
    /// A reading is left out of the stack when it sits this many times further from the
    /// merged surface than the median reading does, and at least `misfitFloor` further.
    static let misfitRatio = 3.0
    static let misfitFloor = 0.0005
    // MARK: Method: a step size, a count or a grid of the arithmetic
    /// Residuals are averaged over blocks of this many cells a side.
    static let blockCells = 8
    /// The burst is cut into this many consecutive chunks.
    static let chunks = 4
}

public struct MotionCheck {
    /// False when the burst is too short to judge.
    public var evaluated = false
    /// RMS disagreement between consecutive chunks of the burst and the whole, meters.
    public var shapeChange = 0.0
    /// The same for interleaved chunks: what noise alone produces.
    public var control = 0.0
    public var ratio = 1.0
    /// Largest shift fine alignment applied to a consecutive chunk relative to the burst
    /// mean, meters; and the same for interleaved chunks.
    public var rigidShift = 0.0
    public var rigidControl = 0.0
    public var shapeMoved = false
    public var rigidMoved = false
    public var pageMoved: Bool { shapeMoved || rigidMoved }
    /// Furthest camera position from the mean camera position, meters (0 when the camera
    /// path was not given).
    public var cameraSpread = 0.0
    /// True when the camera moved enough to be allowed for.
    public var phoneMoved = false
    /// Shape change in time order before the part that follows the camera was taken out
    /// (equal to `shapeChange` when the phone was held still).
    public var shapeChangeAsRead = 0.0
    /// The floors actually applied, meters.
    public var shapeFloor = 0.0
    public var rigidFloor = 0.0
    public init() {}
}

/// How far each reading sits from the merged surface, over patches of `blockCells` cells:
/// the RMS of its patch-averaged residuals, meters. Patch averages leave out pixel noise,
/// so what remains is the reading as a whole not fitting. Nil for a reading with too few
/// points on the surface.
public func frameMisfits(frames: [[Vec3]], grid: GridSpec, stack: StackOptions = StackOptions(),
                         smoothingRadius: Int = 2, blockCells: Int = 8) -> [Double?] {
    let surf = SmoothSurface(buildHeightField(frames: frames, grid: grid, options: stack), radius: smoothingRadius)
    let bc = max(1, blockCells)
    let bnx = (grid.nx + bc - 1) / bc, bny = (grid.ny + bc - 1) / bc
    let nb = bnx * bny
    var out: [Double?] = []
    var sum = [Double](repeating: 0, count: nb)
    var cnt = [Int](repeating: 0, count: nb)
    for f in frames {
        for b in 0..<nb { sum[b] = 0; cnt[b] = 0 }
        for q in f {
            guard let sm = surf.sample(x: q.x, y: q.y) else { continue }
            let i = Int((q.x - grid.x0) / grid.cell) / bc, j = Int((q.y - grid.y0) / grid.cell) / bc
            sum[j * bnx + i] += q.z - sm.h; cnt[j * bnx + i] += 1
        }
        var acc = 0.0, terms = 0
        for b in 0..<nb where cnt[b] >= 20 {
            let d = sum[b] / Double(cnt[b])
            acc += d * d; terms += 1
        }
        out.append(terms >= 4 ? (acc / Double(terms)).squareRoot() : nil)
    }
    return out
}

/// Readings that do not fit the rest: indices of those to leave out. `keep` is never
/// left out (the reading the photo goes with).
public func misfitFrames(_ misfits: [Double?], keep: Int) -> [Int] {
    let known = misfits.compactMap { $0 }
    guard known.count >= 5 else { return [] }
    let med = median(known)
    let limit = max(MotionLimits.misfitRatio * med, med + MotionLimits.misfitFloor)
    return misfits.indices.filter { $0 != keep && (misfits[$0] ?? 0) > limit }
}

/// `frames` are the frames after fine alignment (or as tracked, if alignment is off),
/// in time order. `corrections` are what fine alignment applied.
///
/// `cameraPositions`, when given, are where the camera was for each frame, in the frames'
/// own coordinates. A phone moved on purpose leaves two marks that a moved page also
/// leaves: tracked pose drifts with the travel, so alignment shifts the later frames; and
/// the depth itself changes a little with the viewpoint. Both follow the camera. With the
/// camera path known they are allowed for; without it, or with the phone held still, the
/// check is as strict as it ever was.
public func checkPageMotion(frames: [[Vec3]], corrections: [RigidCorrection], pivot: Vec3,
                            grid: GridSpec, stack: StackOptions = StackOptions(),
                            smoothingRadius: Int = 2,
                            cameraPositions: [Vec3]? = nil) -> MotionCheck {
    var out = MotionCheck()
    let nf = frames.count
    let chunks = MotionLimits.chunks
    guard nf >= 2 * chunks else { return out }
    out.evaluated = true
    var camera: [Vec3]?
    if let cp = cameraPositions, cp.count == nf {
        var mean = Vec3.zero
        for c in cp { mean += c }
        mean = mean / Double(nf)
        let off = cp.map { $0 - mean }
        out.cameraSpread = off.map { $0.length }.max() ?? 0
        if out.cameraSpread > MotionLimits.stillCameraSpread { camera = off; out.phoneMoved = true }
    }
    let excess = max(0, out.cameraSpread - MotionLimits.stillCameraSpread)
    out.shapeFloor = out.phoneMoved ? max(MotionLimits.minShapeChange, MotionLimits.movingShapeFloor) : MotionLimits.minShapeChange
    out.rigidFloor = MotionLimits.rigidShiftThreshold + (out.phoneMoved ? MotionLimits.driftPerMeter * excess : 0)

    // Shape: block-averaged residuals per frame against the merged surface.
    let surf = SmoothSurface(buildHeightField(frames: frames, grid: grid, options: stack), radius: smoothingRadius)
    let bc = max(1, MotionLimits.blockCells)
    let bnx = (grid.nx + bc - 1) / bc, bny = (grid.ny + bc - 1) / bc
    let nb = bnx * bny
    var sum = [Double](repeating: 0, count: nf * nb)
    var cnt = [Int](repeating: 0, count: nf * nb)
    for f in 0..<nf {
        for q in frames[f] {
            guard let sm = surf.sample(x: q.x, y: q.y) else { continue }
            let i = Int((q.x - grid.x0) / grid.cell) / bc, j = Int((q.y - grid.y0) / grid.cell) / bc
            let b = f * nb + j * bnx + i
            sum[b] += q.z - sm.h; cnt[b] += 1
        }
    }
    func disagreement(_ chunkOf: (Int) -> Int) -> Double {
        var acc = 0.0
        var terms = 0
        var cs = [Double](repeating: 0, count: chunks), cn = [Int](repeating: 0, count: chunks)
        for b in 0..<nb {
            for c in 0..<chunks { cs[c] = 0; cn[c] = 0 }
            var ts = 0.0
            var tn = 0
            for f in 0..<nf {
                let c = chunkOf(f)
                cs[c] += sum[f * nb + b]; cn[c] += cnt[f * nb + b]
                ts += sum[f * nb + b]; tn += cnt[f * nb + b]
            }
            guard tn >= 40 * chunks else { continue }
            let mean = ts / Double(tn)
            for c in 0..<chunks where cn[c] >= 20 {
                let d = cs[c] / Double(cn[c]) - mean
                acc += d * d; terms += 1
            }
        }
        return terms > 0 ? (acc / Double(terms)).squareRoot() : 0
    }
    out.shapeChange = disagreement { min(chunks - 1, $0 * chunks / nf) }
    out.shapeChangeAsRead = out.shapeChange
    if let cam = camera {
        // Per patch, the part of each frame's residual that is a straight-line function of
        // where the camera was. A page that moves does not know where the camera is; the
        // sensor's own change with viewpoint does. The slope is read only from how
        // residual and camera vary together inside each quarter of the burst, about that
        // quarter's own means: a page that jumps between quarters then cannot pass for a
        // change that follows the camera, however the camera happened to move meanwhile.
        let ridge = MotionLimits.viewRidge * MotionLimits.viewRidge
        let chunkOf = { (f: Int) in min(chunks - 1, f * chunks / nf) }
        for b in 0..<nb {
            var cw = [Double](repeating: 0, count: chunks), cr = cw
            var cc = [Vec3](repeating: .zero, count: chunks)
            for f in 0..<nf where cnt[f * nb + b] > 0 {
                let w = Double(cnt[f * nb + b]), c = chunkOf(f)
                cw[c] += w; cr[c] += sum[f * nb + b]; cc[c] += cam[f] * w
            }
            var a = [Double](repeating: 0, count: 9), g = [Double](repeating: 0, count: 3)
            var wsum = 0.0
            for f in 0..<nf where cnt[f * nb + b] > 0 {
                let w = Double(cnt[f * nb + b]), c = chunkOf(f)
                let r = sum[f * nb + b] / w - cr[c] / cw[c]
                let d = cam[f] - cc[c] / cw[c]
                let x = [d.x, d.y, d.z]
                for i in 0..<3 {
                    g[i] += w * x[i] * r
                    for j in 0..<3 { a[i * 3 + j] += w * x[i] * x[j] }
                }
                wsum += w
            }
            guard wsum > 0 else { continue }
            for i in 0..<3 { a[i * 3 + i] += wsum * ridge }
            guard let c = solveLinearSystem(a, g, n: 3) else { continue }
            for f in 0..<nf where cnt[f * nb + b] > 0 {
                let follows = c[0] * cam[f].x + c[1] * cam[f].y + c[2] * cam[f].z
                sum[f * nb + b] -= follows * Double(cnt[f * nb + b])
            }
        }
        // Slopes read from noisy readings carry noise of their own, which also runs in
        // time order. Taking the part out may never make the page look worse.
        out.shapeChange = min(out.shapeChangeAsRead, disagreement { min(chunks - 1, $0 * chunks / nf) })
    }
    out.control = disagreement { $0 % chunks }
    out.ratio = out.control > 0 ? out.shapeChange / out.control : 1
    out.shapeMoved = out.ratio > MotionLimits.ratioThreshold && out.shapeChange > out.shapeFloor

    // Rigid: how far alignment moved each chunk's corner points, relative to the mean.
    if corrections.count == nf {
        let x1 = grid.x0 + Double(grid.nx) * grid.cell, y1 = grid.y0 + Double(grid.ny) * grid.cell
        let corners = [Vec3(grid.x0, grid.y0, 0), Vec3(x1, grid.y0, 0), Vec3(grid.x0, y1, 0), Vec3(x1, y1, 0)]
        var totalSum = [Vec3](repeating: .zero, count: 4)
        var moves = [Vec3](repeating: .zero, count: nf * 4)
        for f in 0..<nf {
            let m = corrections[f].matrix(pivot: pivot)
            for k in 0..<4 {
                let d = m.transformPoint(corners[k]) - corners[k]
                moves[f * 4 + k] = d; totalSum[k] += d
            }
        }
        func worstChunkShift(_ chunkOf: (Int) -> Int) -> Double {
            var chunkSum = [Vec3](repeating: .zero, count: chunks * 4)
            var chunkN = [Int](repeating: 0, count: chunks)
            for f in 0..<nf {
                let c = chunkOf(f)
                chunkN[c] += 1
                for k in 0..<4 { chunkSum[c * 4 + k] += moves[f * 4 + k] }
            }
            var worst = 0.0
            for c in 0..<chunks where chunkN[c] > 0 {
                for k in 0..<4 {
                    worst = max(worst, (chunkSum[c * 4 + k] / Double(chunkN[c]) - totalSum[k] / Double(nf)).length)
                }
            }
            return worst
        }
        out.rigidShift = worstChunkShift { min(chunks - 1, $0 * chunks / nf) }
        out.rigidControl = worstChunkShift { $0 % chunks }
        out.rigidMoved = out.rigidShift > out.rigidFloor
            && out.rigidShift > MotionLimits.ratioThreshold * out.rigidControl
    }
    return out
}

// MARK: - Noise against number of frames

public struct StackCurveEntry {
    public var frames: Int
    public var cells: Int
    /// Residual of the stacked cells to a model fitted to that same stack, meters,
    /// weighted by samples per cell. This is the number that should fall as 1/√N.
    public var cellRMS: Double
    public var cellMadSigma: Double
    /// Residual of the individual depth samples to that model, meters: one reading's
    /// noise plus whatever misalignment is left.
    public var sampleRMS: Double
    public var sampleMadSigma: Double
    public var panels: Int
}

/// Stacks the first N frames for each N in `counts` and reports the residual to a fold
/// model with `panels` panels fitted to that stack. With `align`, each subset is fine-
/// aligned on its own, as it would be if only N frames had been captured.
public func stackingCurve(frames: [[Vec3]], grid: GridSpec, counts: [Int], panels: Int, align: Bool,
                          toward: Vec3? = nil, cellFactor: Int = 2, stack: StackOptions = StackOptions(),
                          alignOptions: FineAlignOptions = FineAlignOptions(),
                          fold: FoldFitOptions = FoldFitOptions()) -> [StackCurveEntry] {
    var out: [StackCurveEntry] = []
    var foldOptions = fold
    foldOptions.forcePanels = panels
    // Measure on cells `cellFactor` times wider than the stacking grid. At one sample
    // per cell a single frame leaves many cells empty, and "noise per filled cell" then
    // stops meaning the same thing from one N to the next.
    let f = max(1, cellFactor)
    let coarse = GridSpec(x0: grid.x0, y0: grid.y0, cell: grid.cell * Double(f),
                          nx: (grid.nx + f - 1) / f, ny: (grid.ny + f - 1) / f)
    for n in counts where n >= 1 && n <= frames.count {
        var subset = Array(frames[0..<n])
        if align { subset = fineAlign(frames: subset, grid: grid, stack: stack, options: alignOptions).frames }
        let hf = buildHeightField(frames: subset, grid: coarse, options: stack)
        let cells = hf.points(minCount: max(1, n / 4))
        guard let fit = fitFoldModel(points: cells.points, weights: cells.weights, toward: toward,
                                     options: foldOptions) else { continue }
        var samples: [Double] = []
        var total = 0
        for f in subset { total += f.count }
        let step = max(1, total / 60000)
        var k = 0
        for f in subset {
            while k < f.count { samples.append(fit.model.unfold(f[k]).height); k += step }
            k -= f.count
        }
        let st = ResidualStats(samples)
        // Weight each cell by its sample count, as the fit does. Unweighted, the few
        // cells that caught a single reading would dominate and hide the 1/√N law.
        var sw = 0.0, swr = 0.0
        for (p, w) in zip(cells.points, cells.weights) {
            let e = fit.model.unfold(p).height
            sw += w; swr += w * e * e
        }
        out.append(StackCurveEntry(frames: n, cells: cells.points.count, cellRMS: (swr / max(sw, 1e-300)).squareRoot(),
                                   cellMadSigma: fit.residuals.madSigma, sampleRMS: st.rms,
                                   sampleMadSigma: st.madSigma, panels: fit.panelCount))
    }
    return out
}
