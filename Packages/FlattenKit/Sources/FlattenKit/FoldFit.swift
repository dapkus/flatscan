import Foundation

// Fitting the tier-2 model (FoldModel) to noisy points.
//
// Method
//   1. Fit one plane to all points and work in its frame: (x, y) in the plane, h off it.
//      A sheet with parallel creases is then h = f(x') + c·y', where x' is the in-plane
//      axis across the creases (at angle φ), f is a continuous piecewise-linear profile,
//      and c allows for the creases not lying exactly in the fitted plane.
//   2. Find φ by a coarse scan: for each candidate angle, bin the points by x' and
//      measure how much of h the bins fail to explain. Along the true fold direction
//      the height depends on x' only, so the leftover is smallest.
//   3. For each crease count K = 1…maxPanels−1, place the creases on a fine 1D grid by
//      coordinate descent on the continuous profile (cheap: sums per bin), then polish
//      every parameter at once (φ, c, slopes, crease positions) with Levenberg–Marquardt
//      on the points themselves.
//   4. Pick K with a BIC-style score, so a flat sheet gives one panel. The sample count
//      in the score is deflated by the measured spatial correlation of the residuals
//      (LiDAR noise is not independent pixel to pixel; treating it as such would
//      "discover" creases in every smooth ripple). Creases flatter than
//      `minFoldAngleDeg` are not accepted.
//   5. Trim gross outliers against that fit and repeat 3–4 once.
//
// Continuity at the creases is built in: the profile is one polyline.

public struct FoldFitOptions {
    /// Most panels considered (1…4 for letter folds).
    public var maxPanels = 4
    /// If set, skip model selection and fit exactly this many panels.
    public var forcePanels: Int? = nil
    /// Narrowest panel allowed, meters.
    public var minPanelWidth = 0.02
    /// Folds shallower than this are treated as not there, degrees from flat.
    public var minFoldAngleDeg = 1.5
    /// Grid for the first placement of creases, meters.
    public var binSize = 0.002
    /// Step and bin width of the fold-direction scan.
    public var scanStepDeg = 2.0
    public var scanBinSize = 0.004
    /// Multiplier on the BIC penalty. Above 1 is conservative (fewer creases).
    public var penalty = 2.0
    /// Square size used to measure spatial correlation of residuals, meters.
    public var blockSize = 0.02
    /// Points further than this many robust sigmas from the first fit are dropped.
    public var trimSigma = 3.5
    /// Depth falls off at a lifted free edge: the sensor smooths the cliff between the
    /// raised paper and the table into a slope, which reads as a last narrow panel folded
    /// steeply down. Such an end is not fitted: its points are left out and the panel
    /// before it carries on straight to the sheet's end.
    public var edgeFallOff = true
    /// An end panel no wider than this (along the profile, meters) may be fall-off.
    public var fallOffWidth = 0.06
    /// It turns down from the panel before it by at least this much, degrees.
    public var fallOffAngleDeg = 20.0
    /// The panel before it climbs toward the end by at least this slope, and the crease
    /// between them stands at least this far above the sheet's lowest part, meters.
    public var fallOffClimb = 0.05
    public var fallOffLift = 0.008
    /// Points this far before the crease are left out too: the smoothing reaches them. Meters.
    public var fallOffReach = 0.008
    public var maxIterations = 20
    /// Polishing stops when a step improves the squared error by less than this fraction.
    public var convergence = 1e-7
    /// If set and not empty, the creases are these and no others: each a line through
    /// two points, in the coordinates of the points fitted. Their direction (one for
    /// all, the mean) and their places are taken as given; only the fold at each, the
    /// sheet's tilt and its height are fitted, which is a linear problem. For creases
    /// placed by something sharper than depth, such as the light on the paper. A line
    /// that would leave a panel narrower than `minPanelWidth` is left out; a fold may
    /// come out at any angle, however small.
    public var creaseLines: [(Vec3, Vec3)]? = nil
    /// If set, the creases (and a curve's rulings) run this way and no other: a vector
    /// in the coordinates of the points fitted, of which the part in the sheet's plane
    /// is used. How many creases, where, and how far each is folded are fitted as ever.
    /// For a direction named by something that sees it better than depth does. Depth
    /// alone gets it wrong by several degrees on real folded sheets: their panels are
    /// twisted (one corner stands higher than the other), and the heights far from a
    /// crease, which are the largest, then decide the direction, not the crease's own
    /// line. Nothing sets this yet: see docs/PLAN.md, "Crease direction in the quick pass".
    public var creaseDirection: Vec3? = nil
    /// Also try a smooth curve for the profile (a curl, a roll, a sag, the roll of the
    /// paper beside a crease), and use it when it fits clearly better than flat
    /// panels for the freedom it takes. See SmoothProfile.swift. Not tried when the
    /// panel count or the creases are given.
    public var smoothProfile = true
    /// The curve is used when it scores better than the panels (fit error weighed
    /// against the freedom taken) and its error is under this fraction of theirs.
    /// 1: the score decides. Lower asks for a plainer win.
    public var smoothGain = 1.0
    /// Paper that has been folded rolls up to its crease over a few centimetres,
    /// steepest at the crease itself. A curve smoothed for the page as a whole (waves
    /// of 6 cm, say) cuts that corner, and paper measured along it comes out short: a
    /// ridge of 60° rolling out over 3 cm lost 1.5 mm at each crease, so print beside
    /// it was drawn squeezed. Between 8 mm and `flankReach` from each crease the curve
    /// keeps sharp, it may therefore follow waves this short, meters, whatever the
    /// smoothing chosen for the page, but only to steepen toward the crease, never to
    /// round the crease off (see `solveFlanks`). Which curve is chosen, and where its
    /// creases are, is decided as before; only its shape beside them is fitted again.
    /// 0: one smoothing everywhere, as it was.
    /// Off until real scans show a gain: on real folded sheets it left the shortfall at
    /// the folds, enlarged a page that was already too large, and handwriting read worse.
    public var flankWavelength = 0.0
    public var flankReach = 0.03
    public init() {}
}

public struct Crease {
    /// 1-based index across the page.
    public var index: Int
    /// Signed fold, degrees from flat. Positive: valley seen from the `normalAxis` side
    /// (the camera side when the fit was given the camera position).
    public var foldAngleDeg: Double
    /// Interior angle between the two panels: 180° − |fold|.
    public var dihedralDeg: Double
    /// Position across the flat page, meters from the first profile vertex.
    public var flatS: Double
    /// Crease line in 3D: its middle and its two ends over the extent of the data.
    public var midpoint: Vec3
    public var end0: Vec3
    public var end1: Vec3
    public var direction: Vec3
}

public struct PanelStats {
    public var index: Int
    public var width: Double
    public var pointCount: Int
    public var residuals: ResidualStats
}

public struct FoldCandidate {
    public var panels: Int
    /// sqrt(weighted SSE / total weight) of height residuals, meters.
    public var weightedRMS: Double
    public var score: Double
    /// False if a crease was too shallow or the fit failed.
    public var valid: Bool
}

/// The smooth-curve fit of the profile, set beside the flat panels' fit.
public struct SmoothTrial {
    /// True when the model returned is the curve.
    public var used: Bool
    /// sqrt(weighted SSE / total weight), meters: the curve's, and the best panels'.
    public var weightedRMS: Double
    public var panelsWeightedRMS: Double
    public var score: Double
    public var panelsScore: Double
    /// Free parameters the curve took.
    public var freedom: Double
    /// The shortest wave it was let follow, meters.
    public var wavelength: Double
    /// Creases kept sharp in it.
    public var kinks: Int
    /// Panels in the flat-panel fit it was set against.
    public var panels: Int
}

public struct FlatBounds: Equatable {
    public var sMin: Double, sMax: Double, tMin: Double, tMax: Double
    public init(sMin: Double, sMax: Double, tMin: Double, tMax: Double) {
        self.sMin = sMin; self.sMax = sMax; self.tMin = tMin; self.tMax = tMax
    }
    public var length: Double { sMax - sMin }
    public var width: Double { tMax - tMin }
}

/// Depth left out at one end of the sheet: every point whose place along the model's
/// profile axis (from its origin) is beyond `alpha`, on the high side or the low.
public struct EdgeFallOff: Equatable {
    public var alpha: Double
    public var high: Bool
    /// The fold the fall-off read as, degrees, and how wide its panel was, meters.
    public var angleDeg: Double
    public var width: Double
    public func covers(_ p: Vec3, model: FoldModel) -> Bool {
        let a = (p - model.origin).dot(model.profileAxis)
        return high ? a > alpha : a < alpha
    }
}

public struct FoldFitResult {
    public var model: FoldModel
    public var creases: [Crease]
    public var panelStats: [PanelStats]
    /// Orthogonal distance of every kept point to the surface (unweighted).
    public var residuals: ResidualStats
    public var candidates: [FoldCandidate]
    /// Sample count after deflating for spatial correlation.
    public var effectiveSampleSize: Double
    /// How many times noisier block averages are than independent noise would be.
    public var designEffect: Double
    public var pointCount: Int
    public var trimmedCount: Int
    /// Extent of the input points in flat coordinates.
    public var bounds: FlatBounds
    /// How the smooth curve did against the flat panels, when it was tried.
    public var smooth: SmoothTrial? = nil
    /// Ends of the sheet whose depth was left out as fall-off at a lifted edge.
    public var fallOff: [EdgeFallOff] = []
    public var panelCount: Int { model.panelCount }
}

private struct ProfileParams {
    var phi = 0.0, c = 0.0, a0 = 0.0, s0 = 0.0
    var deltas: [Double] = []
    var knots: [Double] = []
    var paramCount: Int { knots.isEmpty ? 3 : 4 + 2 * knots.count }

    func adding(_ d: [Double]) -> ProfileParams {
        var p = self
        p.a0 += d[0]; p.s0 += d[1]; p.c += d[2]
        let k = knots.count
        if k > 0 {
            p.phi += d[3]
            for i in 0..<k { p.deltas[i] += d[4 + i]; p.knots[i] += d[4 + k + i] }
        }
        return p
    }
}

private final class ProfileFitter {
    let xs: [Double], ys: [Double], hs: [Double]
    var ws: [Double]
    let n: Int
    let options: FoldFitOptions

    init(xs: [Double], ys: [Double], hs: [Double], ws: [Double], options: FoldFitOptions) {
        self.xs = xs; self.ys = ys; self.hs = hs; self.ws = ws
        self.n = xs.count; self.options = options
    }

    // MARK: normal equations on the raw points

    /// Gauss–Newton normal equations (upper triangle mirrored), gradient and weighted SSE.
    func accumulate(_ p: ProfileParams) -> (a: [Double], g: [Double], sse: Double) {
        let k = p.knots.count
        let np = p.paramCount
        var a = [Double](repeating: 0, count: np * np)
        var g = [Double](repeating: 0, count: np)
        var j = [Double](repeating: 0, count: np)
        var sse = 0.0
        let cph = cos(p.phi), sph = sin(p.phi)
        let n = self.n
        xs.withUnsafeBufferPointer { xb in
        ys.withUnsafeBufferPointer { yb in
        hs.withUnsafeBufferPointer { hb in
        ws.withUnsafeBufferPointer { wb in
        p.knots.withUnsafeBufferPointer { kb in
        p.deltas.withUnsafeBufferPointer { db in
        a.withUnsafeMutableBufferPointer { ab in
        g.withUnsafeMutableBufferPointer { gb in
        j.withUnsafeMutableBufferPointer { jb in
            jb[0] = 1
            for i in 0..<n {
                let w = wb[i]
                if w <= 0 { continue }
                let x = xb[i], y = yb[i]
                let xp = x * cph + y * sph, yp = y * cph - x * sph
                var f = p.a0 + p.s0 * xp
                var slope = p.s0
                jb[1] = xp; jb[2] = yp
                if k > 0 {
                    for q in 0..<k {
                        let d = xp - kb[q]
                        if d > 0 {
                            f += db[q] * d; slope += db[q]
                            jb[4 + q] = d; jb[4 + k + q] = -db[q]
                        } else {
                            jb[4 + q] = 0; jb[4 + k + q] = 0
                        }
                    }
                    jb[3] = slope * yp - p.c * xp
                }
                let r = hb[i] - f - p.c * yp
                sse += w * r * r
                for r0 in 0..<np {
                    let wa = w * jb[r0]
                    if wa == 0 { continue }
                    gb[r0] += wa * r
                    let base = r0 * np
                    for c0 in r0..<np { ab[base + c0] += wa * jb[c0] }
                }
            }
            for r0 in 0..<np { for c0 in 0..<r0 { ab[r0 * np + c0] = ab[c0 * np + r0] } }
        }}}}}}}}}
        return (a, g, sse)
    }

    func knotsValid(_ p: ProfileParams, lo: Double, hi: Double) -> Bool {
        var prev = lo
        for x in p.knots {
            if !(x - prev >= options.minPanelWidth) { return false }
            prev = x
        }
        return hi - prev >= options.minPanelWidth
    }

    /// Levenberg–Marquardt polish of all parameters.
    func refine(_ start: ProfileParams, lo: Double, hi: Double, holdDirection: Bool = false) -> (ProfileParams, Double) {
        var p = start
        var (a, g, sse) = accumulate(p)
        let np = p.paramCount
        var lambda = 1e-3
        for _ in 0..<options.maxIterations {
            var m = a
            for i in 0..<np { m[i * np + i] += lambda * (a[i * np + i] + 1e-12) }
            var rhs = g
            if holdDirection, np > 3 {
                for i in 0..<np { m[3 * np + i] = 0; m[i * np + 3] = 0 }
                m[3 * np + 3] = 1; rhs[3] = 0
            }
            guard let step = solveLinearSystem(m, rhs, n: np) else {
                lambda *= 10
                if lambda > 1e9 { break }
                continue
            }
            let q = p.adding(step)
            if !knotsValid(q, lo: lo, hi: hi) {
                lambda *= 10
                if lambda > 1e9 { break }
                continue
            }
            let next = accumulate(q)
            if next.sse < sse {
                let gain = sse - next.sse
                p = q; a = next.a; g = next.g
                let done = gain <= options.convergence * sse
                sse = next.sse
                lambda = max(lambda * 0.2, 1e-10)
                if done { break }
            } else {
                lambda *= 10
                if lambda > 1e9 { break }
            }
        }
        return (p, sse)
    }

    func residual(_ p: ProfileParams, _ i: Int, cph: Double, sph: Double) -> Double {
        let xp = xs[i] * cph + ys[i] * sph, yp = ys[i] * cph - xs[i] * sph
        var f = p.a0 + p.s0 * xp
        for q in 0..<p.knots.count {
            let d = xp - p.knots[q]
            if d > 0 { f += p.deltas[q] * d }
        }
        return hs[i] - f - p.c * yp
    }

    // MARK: fold direction scan

    /// Coarse search for the fold direction. Returns φ and the matching tilt c.
    func scanDirection(only: Double? = nil) -> (phi: Double, c: Double) {
        let stride = max(1, n / 6000)
        var radius = 0.0
        var i = 0
        while i < n { radius = max(radius, (xs[i] * xs[i] + ys[i] * ys[i]).squareRoot()); i += stride }
        let bw = options.scanBinSize
        let nb = max(4, Int((2 * radius / bw).rounded(.up)) + 2)
        var best = (phi: 0.0, c: 0.0, score: Double.infinity)
        var sw = [Double](repeating: 0, count: nb), sh = sw, sy = sw, shh = sw, syy = sw, shy = sw
        var cnt = [Int](repeating: 0, count: nb)
        let steps = max(1, Int((180 / options.scanStepDeg).rounded()))
        for a in 0..<(only == nil ? steps : 1) {
            let phi = only ?? Double(a) * Double.pi / Double(steps)
            let cph = cos(phi), sph = sin(phi)
            for b in 0..<nb { sw[b] = 0; sh[b] = 0; sy[b] = 0; shh[b] = 0; syy[b] = 0; shy[b] = 0; cnt[b] = 0 }
            var used = 0
            i = 0
            while i < n {
                let w = ws[i]
                if w > 0 {
                    let xp = xs[i] * cph + ys[i] * sph, yp = ys[i] * cph - xs[i] * sph
                    let b = min(nb - 1, max(0, Int((xp + radius) / bw)))
                    let h = hs[i]
                    sw[b] += w; sh[b] += w * h; sy[b] += w * yp
                    shh[b] += w * h * h; syy[b] += w * yp * yp; shy[b] += w * h * yp
                    cnt[b] += 1; used += 1
                }
                i += stride
            }
            var whh = 0.0, wyy = 0.0, why = 0.0
            var binsUsed = 0
            for b in 0..<nb where cnt[b] >= 2 {
                binsUsed += 1
                whh += shh[b] - sh[b] * sh[b] / sw[b]
                wyy += syy[b] - sy[b] * sy[b] / sw[b]
                why += shy[b] - sh[b] * sy[b] / sw[b]
            }
            guard wyy > 0, used > binsUsed + 2 else { continue }
            let c = why / wyy
            let rss = max(0, whh - c * why)
            let score = rss / Double(used - binsUsed - 1)
            if score < best.score { best = (phi, c, score) }
        }
        return (best.phi, best.c)
    }

    // MARK: first placement of creases on a 1D grid

    struct Binned {
        var lo = 0.0, bw = 0.0
        var count = 0
        // Prefix sums over bins of w, w·x, w·x², w·z, w·x·z; and the total of w·z².
        var p0: [Double] = [], p1: [Double] = [], p2: [Double] = [], pz: [Double] = [], pxz: [Double] = []
        var zz = 0.0

        /// SSE and coefficients [a0, s0, Δ…] of the continuous profile with creases at
        /// the given bin boundaries (ascending).
        func solve(_ knots: [Int]) -> (sse: Double, theta: [Double])? {
            let k = knots.count, m = 2 + k
            var a = [Double](repeating: 0, count: m * m)
            var b = [Double](repeating: 0, count: m)
            let t0 = p0[count], t1 = p1[count], t2 = p2[count], tz = pz[count], txz = pxz[count]
            a[0] = t0; a[1] = t1; a[m] = t1; a[m + 1] = t2
            b[0] = tz; b[1] = txz
            for q in 0..<k {
                let i = knots[q]
                let xq = lo + bw * Double(i)
                let r0 = t0 - p0[i], r1 = t1 - p1[i], r2 = t2 - p2[i]
                let v0 = r1 - xq * r0, v1 = r2 - xq * r1
                a[2 + q] = v0; a[(2 + q) * m] = v0
                a[m + 2 + q] = v1; a[(2 + q) * m + 1] = v1
                b[2 + q] = (txz - pxz[i]) - xq * (tz - pz[i])
                for p in 0...q {
                    let xp = lo + bw * Double(knots[p])
                    let v = r2 - (xp + xq) * r1 + xp * xq * r0
                    a[(2 + p) * m + 2 + q] = v; a[(2 + q) * m + 2 + p] = v
                }
            }
            guard let theta = solveLinearSystem(a, b, n: m) else { return nil }
            var s = zz
            for i in 0..<m { s -= b[i] * theta[i] }
            return (max(0, s), theta)
        }
    }

    func bin(phi: Double, c: Double) -> Binned {
        let cph = cos(phi), sph = sin(phi)
        var lo = Double.infinity, hi = -Double.infinity
        for i in 0..<n where ws[i] > 0 {
            let xp = xs[i] * cph + ys[i] * sph
            lo = min(lo, xp); hi = max(hi, xp)
        }
        var b = Binned()
        b.bw = options.binSize
        b.lo = lo
        b.count = max(2, Int(((hi - lo) / b.bw).rounded(.up)))
        var s0 = [Double](repeating: 0, count: b.count), s1 = s0, s2 = s0, sz = s0, sxz = s0
        for i in 0..<n where ws[i] > 0 {
            let w = ws[i]
            let xp = xs[i] * cph + ys[i] * sph, yp = ys[i] * cph - xs[i] * sph
            let z = hs[i] - c * yp
            let k = min(b.count - 1, max(0, Int((xp - lo) / b.bw)))
            s0[k] += w; s1[k] += w * xp; s2[k] += w * xp * xp; sz[k] += w * z; sxz[k] += w * xp * z
            b.zz += w * z * z
        }
        func prefix(_ s: [Double]) -> [Double] {
            var p = [Double](repeating: 0, count: s.count + 1)
            for i in 0..<s.count { p[i + 1] = p[i] + s[i] }
            return p
        }
        b.p0 = prefix(s0); b.p1 = prefix(s1); b.p2 = prefix(s2); b.pz = prefix(sz); b.pxz = prefix(sxz)
        return b
    }

    /// Coordinate descent on crease positions (bin indices), starting from `start`.
    func descend(_ b: Binned, start: [Int], gap: Int) -> (knots: [Int], sse: Double)? {
        guard var cur = b.solve(start)?.sse else { return nil }
        var knots = start
        for _ in 0..<12 {
            var changed = false
            for q in 0..<knots.count {
                let lo = (q == 0 ? 0 : knots[q - 1]) + gap
                let hi = (q == knots.count - 1 ? b.count : knots[q + 1]) - gap
                if lo > hi { continue }
                var bestI = knots[q], bestS = cur
                var trial = knots
                for i in lo...hi where i != knots[q] {
                    trial[q] = i
                    if let s = b.solve(trial)?.sse, s < bestS { bestS = s; bestI = i }
                }
                if bestI != knots[q] { knots[q] = bestI; cur = bestS; changed = true }
            }
            if !changed { break }
        }
        return (knots, cur)
    }

    /// Best crease placement for `k` creases, given the best placement for k−1.
    func placeCreases(_ b: Binned, k: Int, previous: [Int]) -> [Int]? {
        let gap = max(1, Int((options.minPanelWidth / b.bw).rounded(.up)))
        guard b.count >= (k + 1) * gap else { return nil }
        var starts: [[Int]] = []
        // Evenly spaced.
        starts.append((1...k).map { $0 * b.count / (k + 1) })
        // Previous solution plus the single best extra crease.
        if previous.count == k - 1 {
            var bestTrial: [Int]?
            var bestS = Double.infinity
            for i in gap...(b.count - gap) {
                if previous.contains(where: { abs($0 - i) < gap }) { continue }
                let trial = (previous + [i]).sorted()
                if let s = b.solve(trial)?.sse, s < bestS { bestS = s; bestTrial = trial }
            }
            if let t = bestTrial { starts.append(t) }
        }
        var best: (knots: [Int], sse: Double)?
        for s in starts {
            if let r = descend(b, start: s, gap: gap), best == nil || r.sse < best!.sse { best = r }
        }
        return best?.knots
    }

    // MARK: spatial correlation of residuals

    /// Ratio of the variance of block sums to what independent noise would give.
    /// Measured with blocks of `blockSize` and of twice that, taking the larger: blocks
    /// smaller than the reach of the correlation underestimate it.
    func designEffect(_ p: ProfileParams) -> Double {
        max(designEffect(p, blockSize: options.blockSize), designEffect(p, blockSize: 2 * options.blockSize))
    }

    func designEffect(_ p: ProfileParams, blockSize bs: Double) -> Double {
        let cph = cos(p.phi), sph = sin(p.phi)
        var xmin = Double.infinity, ymin = Double.infinity, xmax = -Double.infinity, ymax = -Double.infinity
        for i in 0..<n where ws[i] > 0 {
            xmin = min(xmin, xs[i]); xmax = max(xmax, xs[i])
            ymin = min(ymin, ys[i]); ymax = max(ymax, ys[i])
        }
        let nx = max(1, Int((xmax - xmin) / bs) + 1), ny = max(1, Int((ymax - ymin) / bs) + 1)
        var sum = [Double](repeating: 0, count: nx * ny)
        var cnt = [Int](repeating: 0, count: nx * ny)
        var total = 0.0
        var used = 0
        for i in 0..<n where ws[i] > 0 {
            let e = residual(p, i, cph: cph, sph: sph) * ws[i].squareRoot()
            let b = min(ny - 1, Int((ys[i] - ymin) / bs)) * nx + min(nx - 1, Int((xs[i] - xmin) / bs))
            sum[b] += e; cnt[b] += 1
            total += e * e; used += 1
        }
        guard used > 0, total > 0 else { return 1 }
        var acc = 0.0
        var blocks = 0
        for b in 0..<(nx * ny) where cnt[b] >= 8 {
            acc += sum[b] * sum[b] / Double(cnt[b]); blocks += 1
        }
        guard blocks >= 4 else { return 1 }
        return max(1, (acc / Double(blocks)) / (total / Double(used)))
    }
}

/// Fits the tier-2 model. `weights` (optional) are relative precisions, e.g. samples per
/// cell for a stacked height field. `toward` (optional) is a point on the viewer's side,
/// normally the camera position: panel normals and fold signs are oriented to face it.
/// Returns nil for too few or degenerate points.
public func fitFoldModel(points: [Vec3], weights: [Double]? = nil, toward: Vec3? = nil,
                         options: FoldFitOptions = FoldFitOptions()) -> FoldFitResult? {
    guard var fit = fitFoldModelOnce(points: points, weights: weights, toward: toward, options: options) else { return nil }
    guard options.edgeFallOff, toward != nil, options.forcePanels == nil, options.creaseLines == nil else { return fit }
    var w = weights ?? [Double](repeating: 1, count: points.count)
    var cuts: [EdgeFallOff] = []
    for _ in 0..<3 {
        guard let cut = edgeFallOff(fit.model, options: options) else { break }
        var left = 0
        for i in points.indices where w[i] > 0 {
            if cut.covers(points[i], model: fit.model) { w[i] = 0 } else { left += 1 }
        }
        guard left >= 30, let again = fitFoldModelOnce(points: points, weights: w, toward: toward, options: options) else { break }
        // The cut, in the new fit's own coordinates (its origin is the mean of the points kept).
        let shift = (fit.model.origin - again.model.origin).dot(again.model.profileAxis)
        let same = fit.model.profileAxis.dot(again.model.profileAxis) >= 0
        cuts = (cuts + [cut]).map { c in
            var c = c
            c.alpha = same ? c.alpha + shift : -c.alpha + shift
            if !same { c.high.toggle() }
            return c
        }
        fit = again
    }
    fit.fallOff = cuts
    return fit
}

/// The end of `model` that reads as depth falling off at a lifted free edge, if either
/// does: a narrow last panel turned steeply down from a panel that climbs to it.
func edgeFallOff(_ model: FoldModel, options o: FoldFitOptions) -> EdgeFallOff? {
    guard model.creaseCount >= 1 else { return nil }
    let a = model.alphas, b = model.betas, last = a.count - 1
    let low = b.min() ?? 0
    func test(high: Bool) -> EdgeFallOff? {
        let v = high ? model.creaseVertices.last! : model.creaseVertices.first!
        let end = high ? last : 0, before = high ? v - 1 : v + 1
        let width = abs(a[end] - a[v])
        guard width > 1e-6, width <= o.fallOffWidth, abs(a[v] - a[before]) > 1e-9 else { return nil }
        // Slopes going outward, toward the sheet's end.
        let out = (b[end] - b[v]) / width
        let climb = (b[v] - b[before]) / abs(a[v] - a[before])
        let turn = (atan(climb) - atan(out)) * 180 / Double.pi
        guard turn >= o.fallOffAngleDeg, climb >= o.fallOffClimb, out < climb, b[v] - low >= o.fallOffLift else { return nil }
        return EdgeFallOff(alpha: a[v] + (high ? -o.fallOffReach : o.fallOffReach), high: high, angleDeg: turn, width: width)
    }
    return test(high: true) ?? test(high: false)
}

private func fitFoldModelOnce(points: [Vec3], weights: [Double]?, toward: Vec3?,
                              options: FoldFitOptions) -> FoldFitResult? {
    let n = points.count
    guard n >= 30, weights == nil || weights!.count == n,
          let plane = fitPlane(points, weights: weights) else { return nil }
    var centroid = Vec3.zero
    var wsum = 0.0
    for i in 0..<n { let w = weights?[i] ?? 1; centroid += points[i] * w; wsum += w }
    guard wsum > 0 else { return nil }
    centroid = centroid / wsum
    let frame = PlaneFrame(plane: plane, origin: centroid, toward: toward)

    var xs = [Double](repeating: 0, count: n), ys = xs, hs = xs
    for i in 0..<n {
        let q = frame.toLocal(points[i])
        xs[i] = q.x; ys[i] = q.y; hs[i] = q.z
    }
    let fitter = ProfileFitter(xs: xs, ys: ys, hs: hs, ws: weights ?? [Double](repeating: 1, count: n),
                               options: options)
    var maxCreases: Int
    var onlyCreases: Int?
    if let f = options.forcePanels {
        onlyCreases = max(0, f - 1); maxCreases = max(0, f - 1)
    } else {
        onlyCreases = nil; maxCreases = max(0, options.maxPanels - 1)
    }

    // Creases given: their common direction, and where each crosses the profile axis.
    var given: (phi: Double, knots: [Double])?
    if let lines = options.creaseLines, !lines.isEmpty {
        var c2 = 0.0, s2 = 0.0
        var mids: [(x: Double, y: Double)] = []
        for (p, q) in lines {
            let a = frame.toLocal(p), b = frame.toLocal(q)
            let dx = b.x - a.x, dy = b.y - a.y
            let len = (dx * dx + dy * dy).squareRoot()
            guard len > 1e-6 else { continue }
            let angle = atan2(dy, dx)
            c2 += len * cos(2 * angle); s2 += len * sin(2 * angle)
            mids.append((0.5 * (a.x + b.x), 0.5 * (a.y + b.y)))
        }
        if !mids.isEmpty {
            // In 0…π, as the scan of directions gives it.
            var phi = 0.5 * atan2(s2, c2) - Double.pi / 2
            while phi < 0 { phi += Double.pi }
            while phi >= Double.pi { phi -= Double.pi }
            let cph = cos(phi), sph = sin(phi)
            var lo = Double.infinity, hi = -Double.infinity
            for i in 0..<n where fitter.ws[i] > 0 {
                let xp = xs[i] * cph + ys[i] * sph
                lo = min(lo, xp); hi = max(hi, xp)
            }
            var knots: [Double] = []
            for x in mids.map({ $0.x * cph + $0.y * sph }).sorted()
            where x - (knots.last ?? lo) >= options.minPanelWidth && hi - x >= options.minPanelWidth {
                knots.append(x)
            }
            if !knots.isEmpty {
                given = (phi, knots)
                onlyCreases = knots.count; maxCreases = knots.count
            }
        }
    }

    var fits: [Int: (p: ProfileParams, sse: Double)] = [:]
    var range = (lo: 0.0, hi: 0.0)
    var scanned: (phi: Double, c: Double)?
    // The direction given: the angle of the axis across it, in 0…π as the scan gives it.
    var givenPhi: Double?
    if let d = options.creaseDirection {
        let dx = d.dot(frame.e1), dy = d.dot(frame.e2)
        if dx * dx + dy * dy > 1e-12 {
            var phi = atan2(dy, dx) - Double.pi / 2
            while phi < 0 { phi += Double.pi }
            while phi >= Double.pi { phi -= Double.pi }
            givenPhi = phi
        }
    }

    func fitAll(initial: Bool) {
        if let g = given {
            // Direction and places fixed: the rest is linear, one exact step from zero.
            let k = g.knots.count
            var p = ProfileParams()
            p.phi = g.phi; p.knots = g.knots; p.deltas = [Double](repeating: 0, count: k)
            let acc = fitter.accumulate(p)
            let np = p.paramCount
            let free = [0, 1, 2] + (0..<k).map { 4 + $0 }
            var a = [Double](repeating: 0, count: free.count * free.count)
            var g2 = [Double](repeating: 0, count: free.count)
            for (r, i) in free.enumerated() {
                g2[r] = acc.g[i]
                for (c, j) in free.enumerated() { a[r * free.count + c] = acc.a[i * np + j] }
            }
            fits = [:]
            if let sol = solveLinearSystem(a, g2, n: free.count) {
                var step = [Double](repeating: 0, count: np)
                for (r, i) in free.enumerated() { step[i] = sol[r] }
                p = p.adding(step)
                fits[k] = (p, fitter.accumulate(p).sse)
            }
            return
        }
        // K = 0: a plane; one exact Gauss–Newton step from zero.
        if onlyCreases == nil || onlyCreases == 0 {
            let acc = fitter.accumulate(ProfileParams())
            if let step = solveLinearSystem(acc.a, acc.g, n: 3) {
                let p = ProfileParams().adding(step)
                fits[0] = (p, fitter.accumulate(p).sse)
            }
        }
        guard maxCreases >= 1 else { return }
        if initial {
            let dir = fitter.scanDirection(only: givenPhi)
            scanned = dir
            let binned = fitter.bin(phi: dir.phi, c: dir.c)
            range = (binned.lo, binned.lo + binned.bw * Double(binned.count))
            var previous: [Int] = []
            for k in 1...maxCreases {
                guard let knots = fitter.placeCreases(binned, k: k, previous: previous),
                      let sol = binned.solve(knots) else { break }
                previous = knots
                if let only = onlyCreases, only != k { continue }
                var p = ProfileParams()
                p.phi = dir.phi; p.c = dir.c
                p.a0 = sol.theta[0]; p.s0 = sol.theta[1]
                p.deltas = Array(sol.theta[2...])
                p.knots = knots.map { binned.lo + binned.bw * Double($0) }
                let r = fitter.refine(p, lo: range.lo, hi: range.hi, holdDirection: givenPhi != nil)
                fits[k] = (r.0, r.1)
            }
        } else {
            for k in 1...maxCreases {
                guard let f = fits[k] else { continue }
                let r = fitter.refine(f.p, lo: range.lo, hi: range.hi, holdDirection: givenPhi != nil)
                fits[k] = (r.0, r.1)
            }
        }
    }

    func foldAngles(_ p: ProfileParams) -> [Double] {
        let scale = (1 + p.c * p.c).squareRoot()
        var slope = p.s0
        var out: [Double] = []
        for d in p.deltas {
            let a0 = atan(slope / scale)
            slope += d
            out.append((atan(slope / scale) - a0) * 180 / Double.pi)
        }
        return out
    }

    var candidates: [FoldCandidate] = []
    var nEff = 0.0, deff = 1.0

    func select() -> Int? {
        guard !fits.isEmpty else { return nil }
        var used = 0
        var wTotal = 0.0
        for i in 0..<n where fitter.ws[i] > 0 { used += 1; wTotal += fitter.ws[i] }
        // Measure correlation on the best-fitting candidate, so that model misfit is
        // not mistaken for correlated noise.
        let bestFit = fits.values.min { $0.sse < $1.sse }!
        deff = fitter.designEffect(bestFit.p)
        nEff = max(10, Double(used) / deff)
        candidates = []
        var best: Int?
        var bestScore = Double.infinity
        for k in fits.keys.sorted() {
            let f = fits[k]!
            let score = nEff * log(max(f.sse, 1e-300) / wTotal)
                + options.penalty * Double(f.p.paramCount) * log(nEff)
            let valid = foldAngles(f.p).allSatisfy { abs($0) >= options.minFoldAngleDeg }
            candidates.append(FoldCandidate(panels: k + 1, weightedRMS: (f.sse / wTotal).squareRoot(),
                                            score: score, valid: valid || onlyCreases != nil))
            if (valid || onlyCreases != nil) && score < bestScore { bestScore = score; best = k }
        }
        return best
    }

    fitAll(initial: true)
    guard var chosen = select() else { return nil }

    // One round of outlier trimming against the chosen fit.
    var trimmed = 0
    if options.trimSigma > 0 {
        let p = fits[chosen]!.p
        let cph = cos(p.phi), sph = sin(p.phi)
        var e = [Double](repeating: 0, count: n)
        var live: [Double] = []
        live.reserveCapacity(n)
        for i in 0..<n where fitter.ws[i] > 0 {
            e[i] = fitter.residual(p, i, cph: cph, sph: sph) * fitter.ws[i].squareRoot()
            live.append(e[i])
        }
        let sigma = ResidualStats(live).madSigma
        if sigma > 0 {
            let limit = options.trimSigma * sigma
            let med = median(live)
            for i in 0..<n where fitter.ws[i] > 0 && abs(e[i] - med) > limit {
                fitter.ws[i] = 0; trimmed += 1
            }
        }
        if trimmed > 0 {
            fitAll(initial: false)
            if let c = select() { chosen = c }
        }
    }

    // The smooth curve, set against the panels chosen.
    let weights0 = weights ?? [Double](repeating: 1, count: n)
    var smoothFit: SmoothProfileFit?
    var smoothTrial: SmoothTrial?
    if options.smoothProfile, options.forcePanels == nil, given == nil, options.maxPanels > 1 {
        let pc = fits[chosen]!
        let startPhi = givenPhi ?? (chosen > 0 ? pc.p.phi : (scanned ?? fitter.scanDirection()).phi)
        var so = SmoothProfileOptions()
        if givenPhi != nil { so.directionReachDeg = 0 }
        so.minPanelWidth = options.minPanelWidth
        so.maxKinks = max(0, options.maxPanels - 1)
        so.minFoldAngleDeg = options.minFoldAngleDeg
        so.trimSigma = options.trimSigma
        so.penalty = options.penalty
        so.flankWavelength = options.flankWavelength
        so.flankReach = options.flankReach
        let sets = fits.keys.sorted().filter { $0 > 0 }.map { fits[$0]!.p.knots }
        if let sf = fitSmoothProfile(xs: xs, ys: ys, hs: hs, ws: weights0, phi: startPhi, kinkSets: sets,
                                     nEff: max(10, nEff), options: so) {
            // Correlation measured on the curve's residuals: it fits best, so what is
            // left is nearest to noise alone.
            let cph = cos(sf.phi), sph = sin(sf.phi)
            var used = 0
            for i in 0..<n where sf.weights[i] > 0 { used += 1 }
            let deffS = blockDesignEffect(xs: xs, ys: ys, ws: sf.weights, blockSize: options.blockSize) { i in
                let xp = xs[i] * cph + ys[i] * sph, yp = ys[i] * cph - xs[i] * sph
                return hs[i] - sf.value(at: xp) - sf.c * yp
            }
            let nEffS = max(10, Double(used) / deffS)
            var wP = 0.0
            for i in 0..<n where fitter.ws[i] > 0 { wP += fitter.ws[i] }
            let scoreS = nEffS * log(max(sf.sse, 1e-300) / sf.wTotal) + options.penalty * sf.dof * log(nEffS)
            let scoreP = nEffS * log(max(pc.sse, 1e-300) / wP) + options.penalty * Double(pc.p.paramCount) * log(nEffS)
            let rmsS = (sf.sse / sf.wTotal).squareRoot(), rmsP = (pc.sse / wP).squareRoot()
            let use = scoreS < scoreP && rmsS < options.smoothGain * rmsP
            smoothTrial = SmoothTrial(used: use, weightedRMS: rmsS, panelsWeightedRMS: rmsP, score: scoreS,
                                      panelsScore: scoreP, freedom: sf.dof, wavelength: sf.wavelength,
                                      kinks: sf.kinks.count, panels: pc.p.knots.count + 1)
            if use {
                smoothFit = sf
                fitter.ws = sf.weights
                trimmed = sf.trimmed
                nEff = nEffS; deff = deffS
            }
        }
    }

    // Build the model in the coordinates of the input points.
    let p = fits[chosen]!.p
    let phi = smoothFit?.phi ?? p.phi, tilt = smoothFit?.c ?? p.c
    let cph = cos(phi), sph = sin(phi)
    let scale = (1 + tilt * tilt).squareRoot()
    let a = frame.e1 * cph + frame.e2 * sph
    let ey = frame.e2 * cph - frame.e1 * sph
    let d = (ey + frame.n * tilt) / scale
    let b = (frame.n - ey * tilt) / scale
    let model: FoldModel
    if let sf = smoothFit {
        model = FoldModel(origin: frame.origin, creaseDirection: d, profileAxis: a, normalAxis: b,
                          alphas: sf.knots, betas: (sf.flankValues ?? sf.values).map { $0 / scale }, creaseVertices: sf.kinks)
    } else {
        var lo = Double.infinity, hi = -Double.infinity
        for i in 0..<n where fitter.ws[i] > 0 {
            let xp = xs[i] * cph + ys[i] * sph
            lo = min(lo, xp); hi = max(hi, xp)
        }
        func profile(_ x: Double) -> Double {
            var f = p.a0 + p.s0 * x
            for q in 0..<p.knots.count where x > p.knots[q] { f += p.deltas[q] * (x - p.knots[q]) }
            return f / scale
        }
        let first = min(lo, (p.knots.first ?? lo) - options.minPanelWidth * 0.5)
        let last = max(hi, (p.knots.last ?? hi) + options.minPanelWidth * 0.5)
        let alphas = [first] + p.knots + [max(last, first + 1e-6)]
        model = FoldModel(origin: frame.origin, creaseDirection: d, profileAxis: a, normalAxis: b,
                          alphas: alphas, betas: alphas.map(profile))
    }

    // Residuals, per panel and overall, and the flat extent of the data.
    var perPanel = [[Double]](repeating: [], count: model.panelCount)
    var all: [Double] = []
    all.reserveCapacity(n)
    var bounds = FlatBounds(sMin: .infinity, sMax: -.infinity, tMin: .infinity, tMax: -.infinity)
    for i in 0..<n {
        let f = model.unfold(points[i])
        bounds.sMin = min(bounds.sMin, f.s); bounds.sMax = max(bounds.sMax, f.s)
        bounds.tMin = min(bounds.tMin, f.t); bounds.tMax = max(bounds.tMax, f.t)
        guard fitter.ws[i] > 0 else { continue }
        all.append(f.height)
        var k = 0
        while k < model.panelCount - 1 && f.s >= model.arc[k + 1] { k += 1 }
        perPanel[k].append(f.height)
    }
    var panelStats: [PanelStats] = []
    for k in 0..<model.panelCount {
        let s0 = k == 0 ? bounds.sMin : model.arc[k]
        let s1 = k == model.panelCount - 1 ? bounds.sMax : model.arc[k + 1]
        panelStats.append(PanelStats(index: k, width: s1 - s0, pointCount: perPanel[k].count,
                                     residuals: ResidualStats(perPanel[k])))
    }
    var creases: [Crease] = []
    let tMid = 0.5 * (bounds.tMin + bounds.tMax)
    for j in 1..<max(1, model.panelCount) {
        let angle = model.foldAngleDeg(crease: j)
        creases.append(Crease(index: j, foldAngleDeg: angle, dihedralDeg: 180 - abs(angle),
                              flatS: model.arc[j],
                              midpoint: model.surfacePoint(s: model.arc[j], t: tMid),
                              end0: model.surfacePoint(s: model.arc[j], t: bounds.tMin),
                              end1: model.surfacePoint(s: model.arc[j], t: bounds.tMax),
                              direction: model.creaseDirection))
    }
    return FoldFitResult(model: model, creases: creases, panelStats: panelStats,
                         residuals: ResidualStats(all), candidates: candidates,
                         effectiveSampleSize: nEff, designEffect: deff, pointCount: n,
                         trimmedCount: trimmed, bounds: bounds, smooth: smoothTrial)
}

extension FoldFitResult {
    /// The same fit expressed in another coordinate system (`m` must be rigid).
    public func transformed(by m: Mat4) -> FoldFitResult {
        var out = self
        out.model = model.transformed(by: m)
        out.creases = creases.map {
            var c = $0
            c.midpoint = m.transformPoint($0.midpoint)
            c.end0 = m.transformPoint($0.end0)
            c.end1 = m.transformPoint($0.end1)
            c.direction = m.transformDirection($0.direction)
            return c
        }
        return out
    }
}
