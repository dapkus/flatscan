import Foundation

// A page that curves: the profile across the bend as a smooth curve, not a few flat
// panels.
//
// The sheet is still h = f(x') + c·y' in the frame of its best plane (see FoldFit.swift):
// straight along y' (the rulings), any shape across. Here f is a polyline with a vertex
// every few millimetres, held smooth by a penalty on its bending, λ·∫f″². Three things
// keep that honest:
//
//   · At a kink the penalty is lifted, so a crease stays sharp, and the paper is free
//     to roll on either side of it as folded paper does (a ridge with curved flanks),
//     since nothing asks the stretches beside a kink to be straight.
//   · Beside a kink the curve is fitted once more with a lighter penalty, so that
//     paper which steepens toward its crease is followed up to it and not cut short
//     (`solveFlanks`). The lighter penalty is only for that shape, a cusp; it is not
//     for rounding the crease off.
//   · λ is one of a few values, named by the shortest wave the curve may follow, and
//     the choice among them, and between this and flat panels, is made by the same
//     score as the panel count: fit against the number of free parameters, counted
//     for a smoother as the trace of its hat matrix. Noise on a flat page does not buy
//     enough fit to pay for a wavy profile.
//   · Points are trimmed against this fit, not against the panels': a roll fitted
//     with four flat panels misses by millimetres at its ends, and those points are
//     the page, not outliers.
//
// Everything is solved from sums over 1 mm bins along x', so trying a kink at another
// place or the rulings at another angle costs a small dense solve, not a pass over
// the points.

struct SmoothProfileOptions {
    /// Distance between profile vertices, meters.
    var knotSpacing = 0.004
    /// The shortest waves the curve may follow, meters: the candidates for the
    /// smoothing. At a wavelength the fit keeps half of a wave's height.
    var wavelengths = [0.03, 0.06, 0.12, 0.24]
    /// How far a kink may be moved from where the flat-panel fit put it, meters.
    var maxKinks = 3
    var kinkReach = 0.04
    var minPanelWidth = 0.02
    var minFoldAngleDeg = 1.5
    var trimSigma = 3.5
    /// Multiplier on the BIC penalty, as for the panels.
    var penalty = 2.0
    /// Search for the rulings' direction: this far either side of the start, in steps.
    var directionReachDeg = 4.0
    var directionStepDeg = 0.5
    /// See `FoldFitOptions`.
    var flankWavelength = 0.015
    var flankReach = 0.03
}

struct SmoothProfileFit {
    var phi: Double
    var c: Double
    /// Vertices across the bend (x') and the profile's height at each.
    var knots: [Double]
    var values: [Double]
    /// Indices into `knots` where the bending penalty is lifted: creases.
    var kinks: [Int]
    var sse: Double
    var wTotal: Double
    /// Free parameters: the smoother's own (trace of the hat matrix, the tilt c
    /// included), the rulings' direction, and each kink's place.
    var dof: Double
    var wavelength: Double
    /// The weights after trimming (0 for a point dropped).
    var weights: [Double]
    var trimmed: Int
    /// The heights at `knots` fitted again with the curve freer to roll up to each kink
    /// (`FoldFitOptions.flankWavelength`): the shape to unroll. Nil when that was not
    /// asked for or there is no kink. The figures above (error, freedom) and
    /// `value(at:)` stay those of the first fit, which is the one the choice between
    /// curve and panels was made on.
    var flankValues: [Double]? = nil

    func value(at x: Double) -> Double {
        var lo = 0, hi = knots.count - 2
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if x >= knots[mid] { lo = mid } else { hi = mid - 1 }
        }
        let t = (x - knots[lo]) / (knots[lo + 1] - knots[lo])
        return values[lo] + t * (values[lo + 1] - values[lo])
    }

    /// Turn of the profile at vertex `j`, degrees, as the model's fold angle is defined
    /// (with the tilt c taken into account).
    func turnDeg(at j: Int) -> Double {
        let scale = (1 + c * c).squareRoot()
        let s0 = (values[j] - values[j - 1]) / (knots[j] - knots[j - 1])
        let s1 = (values[j + 1] - values[j]) / (knots[j + 1] - knots[j])
        return (atan(s1 / scale) - atan(s0 / scale)) * 180 / Double.pi
    }
}

/// Sums over 1 mm bins along x' for one direction of the rulings.
private struct ProfileBins {
    var lo = 0.0
    var bw = 0.001
    var count = 0
    // Prefix sums over bins: w, w·u, w·u², w·h, w·u·h, w·y, w·u·y (u = x' − lo).
    var p0: [Double] = [], p1: [Double] = [], p2: [Double] = []
    var ph: [Double] = [], puh: [Double] = [], py: [Double] = [], puy: [Double] = []
    var hh = 0.0, yy = 0.0, hy = 0.0, wTotal = 0.0

    init(xs: [Double], ys: [Double], hs: [Double], ws: [Double], phi: Double) {
        let cph = cos(phi), sph = sin(phi)
        let n = xs.count
        var lo = Double.infinity, hi = -Double.infinity
        for i in 0..<n where ws[i] > 0 {
            let xp = xs[i] * cph + ys[i] * sph
            lo = min(lo, xp); hi = max(hi, xp)
        }
        guard lo < hi else { return }
        self.lo = lo
        count = max(2, Int(((hi - lo) / bw).rounded(.up)))
        var s0 = [Double](repeating: 0, count: count), s1 = s0, s2 = s0, sh = s0, suh = s0, sy = s0, suy = s0
        for i in 0..<n where ws[i] > 0 {
            let w = ws[i]
            let u = xs[i] * cph + ys[i] * sph - lo, yp = ys[i] * cph - xs[i] * sph, h = hs[i]
            let k = min(count - 1, max(0, Int(u / bw)))
            s0[k] += w; s1[k] += w * u; s2[k] += w * u * u
            sh[k] += w * h; suh[k] += w * u * h; sy[k] += w * yp; suy[k] += w * u * yp
            hh += w * h * h; yy += w * yp * yp; hy += w * h * yp; wTotal += w
        }
        func prefix(_ s: [Double]) -> [Double] {
            var p = [Double](repeating: 0, count: s.count + 1)
            for i in 0..<s.count { p[i + 1] = p[i] + s[i] }
            return p
        }
        p0 = prefix(s0); p1 = prefix(s1); p2 = prefix(s2)
        ph = prefix(sh); puh = prefix(suh); py = prefix(sy); puy = prefix(suy)
    }

    struct Solution {
        var values: [Double]
        var c: Double
        var sse: Double
        /// sse + λ·(bending): what the solve minimises.
        var objective: Double
        var dof: Double
    }

    /// The profile with vertices at the given bin edges (ascending, first 0, last
    /// `count`), bending penalty λ lifted at `kinks` (indices into `knots`).
    func solve(knots: [Int], kinks: Set<Int>, lambda: Double, wantDof: Bool) -> Solution? {
        let m = knots.count
        guard m >= 2 else { return nil }
        let np = m + 1
        var a = [Double](repeating: 0, count: np * np)   // data part
        var b = [Double](repeating: 0, count: np)
        for j in 0..<(m - 1) {
            let i0 = knots[j], i1 = knots[j + 1]
            let u0 = bw * Double(i0), u1 = bw * Double(i1), len = u1 - u0
            let m0 = p0[i1] - p0[i0], m1 = p1[i1] - p1[i0], m2 = p2[i1] - p2[i0]
            let sh = ph[i1] - ph[i0], suh = puh[i1] - puh[i0], sy = py[i1] - py[i0], suy = puy[i1] - puy[i0]
            let l2 = len * len
            a[j * np + j] += (u1 * u1 * m0 - 2 * u1 * m1 + m2) / l2
            let cross = (-u0 * u1 * m0 + (u0 + u1) * m1 - m2) / l2
            a[j * np + j + 1] += cross; a[(j + 1) * np + j] += cross
            a[(j + 1) * np + j + 1] += (m2 - 2 * u0 * m1 + u0 * u0 * m0) / l2
            b[j] += (u1 * sh - suh) / len; b[j + 1] += (suh - u0 * sh) / len
            let g0 = (u1 * sy - suy) / len, g1 = (suy - u0 * sy) / len
            a[j * np + m] += g0; a[m * np + j] += g0
            a[(j + 1) * np + m] += g1; a[m * np + j + 1] += g1
        }
        a[m * np + m] = yy
        b[m] = hy
        var full = a
        // Bending: λ·Σ (turn of slope at vertex j)² / (mean of the two spacings).
        if m >= 3 {
            for j in 1..<(m - 1) {
                let h0 = bw * Double(knots[j] - knots[j - 1]), h1 = bw * Double(knots[j + 1] - knots[j])
                let k = (kinks.contains(j) ? 1e-6 : 1.0) * lambda / (0.5 * (h0 + h1))
                let d = [1 / h0, -1 / h0 - 1 / h1, 1 / h1]
                for r in 0..<3 { for q in 0..<3 { full[(j - 1 + r) * np + j - 1 + q] += k * d[r] * d[q] } }
            }
        }
        // A whisker on the diagonal, so that a stretch with no points cannot make the
        // system singular.
        let eps = 1e-12 * max(1e-30, wTotal)
        for i in 0..<np { full[i * np + i] += eps }
        guard let chol = cholesky(full, n: np) else { return nil }
        let theta = choleskySolve(chol, b, n: np)
        var fit = 0.0, quad = 0.0
        for i in 0..<np {
            fit += b[i] * theta[i]
            var row = 0.0
            for j in 0..<np { row += a[i * np + j] * theta[j] }
            quad += theta[i] * row
        }
        let sse = max(0, hh - 2 * fit + quad)
        var bend = 0.0
        for i in 0..<np {
            var row = 0.0
            for j in 0..<np { row += (full[i * np + j] - a[i * np + j]) * theta[j] }
            bend += theta[i] * row
        }
        var dof = 0.0
        if wantDof {
            // trace((A + λP)⁻¹ A), a column at a time.
            var col = [Double](repeating: 0, count: np)
            for j in 0..<np {
                for i in 0..<np { col[i] = a[i * np + j] }
                dof += choleskySolve(chol, col, n: np)[j]
            }
        }
        return Solution(values: Array(theta[0..<m]), c: theta[m], sse: sse, objective: sse + bend, dof: dof)
    }
}

extension ProfileBins {
    /// The profile at `knots` once more (as `solve`, with the tilt held at `tilt`), the
    /// paper freer to roll up to each kink than the page as a whole is to curve: between
    /// `clear` and `reach` from a kink the bending penalty is `lambdaNear`, not `lambda`.
    ///
    /// The freedom is for one shape only: paper that steepens toward its crease, so
    /// that the curve bends one way and the crease the other (a cusp). A vertex that
    /// uses it to bend the same way as its kink goes back to `lambda`, and the fit is
    /// made again. Bending with the kink is what a crease looks like when the sensor
    /// has rounded it off, or when the kink sits a millimetre from the true crease; a
    /// curve free to follow that takes the fold away from the crease and spreads it
    /// along the paper, which loses more length, not less. The vertices within `clear`
    /// of a kink are held for the same reason.
    ///
    /// Worked on the 1 mm bins, each taken at its middle.
    func solveFlanks(knots: [Int], kinks: Set<Int>, lambda: Double, lambdaNear: Double, clear: Double,
                     reach: Double, tilt: Double) -> [Double]? {
        let m = knots.count
        guard m >= 3, count >= 2, knots[0] == 0, knots[m - 1] == count, !kinks.isEmpty, lambdaNear < lambda else { return nil }
        // The points' part of the normal equations: each bin lies between two vertices.
        var data = [Double](repeating: 0, count: m * m)
        var b = [Double](repeating: 0, count: m)
        var seg = 0
        for i in 0..<count {
            let u = Double(i) + 0.5
            while seg < m - 2 && u >= Double(knots[seg + 1]) { seg += 1 }
            let w = p0[i + 1] - p0[i]
            guard w > 0 else { continue }
            let t = (u - Double(knots[seg])) / Double(knots[seg + 1] - knots[seg])
            let target = (ph[i + 1] - ph[i]) - tilt * (py[i + 1] - py[i])
            data[seg * m + seg] += w * (1 - t) * (1 - t)
            data[seg * m + seg + 1] += w * (1 - t) * t
            data[(seg + 1) * m + seg] += w * (1 - t) * t
            data[(seg + 1) * m + seg + 1] += w * t * t
            b[seg] += (1 - t) * target
            b[seg + 1] += t * target
        }
        // The kink each freer vertex belongs to (an index into `knots`); −1: not freer.
        var kinkOf = [Int](repeating: -1, count: m)
        for j in 1..<(m - 1) where !kinks.contains(j) {
            var nearest = -1, best = Double.infinity
            for q in kinks {
                let d = abs(Double(knots[j] - knots[q])) * bw
                if d < best { best = d; nearest = q }
            }
            if best > clear, best <= reach { kinkOf[j] = nearest }
        }
        func solve() -> [Double]? {
            var a = data
            for j in 1..<(m - 1) {
                let h0 = bw * Double(knots[j] - knots[j - 1]), h1 = bw * Double(knots[j + 1] - knots[j])
                let k = (kinks.contains(j) ? 1e-6 : 1.0) * (kinkOf[j] >= 0 ? lambdaNear : lambda) / (0.5 * (h0 + h1))
                let d = [1 / h0, -1 / h0 - 1 / h1, 1 / h1]
                for r in 0..<3 { for q in 0..<3 { a[(j - 1 + r) * m + j - 1 + q] += k * d[r] * d[q] } }
            }
            let eps = 1e-12 * max(1e-30, wTotal)
            for i in 0..<m { a[i * m + i] += eps }
            guard let chol = cholesky(a, n: m) else { return nil }
            let theta = choleskySolve(chol, b, n: m)
            return theta.allSatisfy { $0.isFinite } ? theta : nil
        }
        /// Change of slope at vertex `j` (the sign is all that is used).
        func turn(_ v: [Double], _ j: Int) -> Double {
            (v[j + 1] - v[j]) / Double(knots[j + 1] - knots[j]) - (v[j] - v[j - 1]) / Double(knots[j] - knots[j - 1])
        }
        guard var values = solve() else { return nil }
        for _ in 0..<6 {
            var held = 0
            for j in 1..<(m - 1) where kinkOf[j] >= 0 {
                if turn(values, j) * turn(values, kinkOf[j]) > 0 { kinkOf[j] = -1; held += 1 }
            }
            guard held > 0 else { break }
            guard let again = solve() else { return nil }
            values = again
        }
        return values
    }
}

/// Lower Cholesky factor of a symmetric positive definite matrix (row-major), or nil.
func cholesky(_ a: [Double], n: Int) -> [Double]? {
    var l = [Double](repeating: 0, count: n * n)
    for i in 0..<n {
        for j in 0...i {
            var s = a[i * n + j]
            for k in 0..<j { s -= l[i * n + k] * l[j * n + k] }
            if i == j {
                guard s > 0, s.isFinite else { return nil }
                l[i * n + i] = s.squareRoot()
            } else {
                l[i * n + j] = s / l[j * n + j]
            }
        }
    }
    return l
}

func choleskySolve(_ l: [Double], _ b: [Double], n: Int) -> [Double] {
    var y = b
    for i in 0..<n {
        var s = y[i]
        for k in 0..<i { s -= l[i * n + k] * y[k] }
        y[i] = s / l[i * n + i]
    }
    for i in stride(from: n - 1, through: 0, by: -1) {
        var s = y[i]
        var k = i + 1
        while k < n { s -= l[k * n + i] * y[k]; k += 1 }
        y[i] = s / l[i * n + i]
    }
    return y
}

/// How many times noisier block sums of residuals are than independent noise would
/// make them (see `ProfileFitter.designEffect`): the larger of two block sizes.
func blockDesignEffect(xs: [Double], ys: [Double], ws: [Double], blockSize: Double,
                       residual: (Int) -> Double) -> Double {
    func one(_ bs: Double) -> Double {
        let n = xs.count
        var xmin = Double.infinity, ymin = Double.infinity, xmax = -Double.infinity, ymax = -Double.infinity
        for i in 0..<n where ws[i] > 0 {
            xmin = min(xmin, xs[i]); xmax = max(xmax, xs[i])
            ymin = min(ymin, ys[i]); ymax = max(ymax, ys[i])
        }
        guard xmin < xmax, ymin < ymax else { return 1 }
        let nx = max(1, Int((xmax - xmin) / bs) + 1), ny = max(1, Int((ymax - ymin) / bs) + 1)
        var sum = [Double](repeating: 0, count: nx * ny)
        var cnt = [Int](repeating: 0, count: nx * ny)
        var total = 0.0
        var used = 0
        for i in 0..<n where ws[i] > 0 {
            let e = residual(i) * ws[i].squareRoot()
            let b = min(ny - 1, Int((ys[i] - ymin) / bs)) * nx + min(nx - 1, Int((xs[i] - xmin) / bs))
            sum[b] += e; cnt[b] += 1
            total += e * e; used += 1
        }
        guard used > 0, total > 0 else { return 1 }
        var acc = 0.0
        var blocks = 0
        for b in 0..<(nx * ny) where cnt[b] >= 8 { acc += sum[b] * sum[b] / Double(cnt[b]); blocks += 1 }
        guard blocks >= 4 else { return 1 }
        return max(1, (acc / Double(blocks)) / (total / Double(used)))
    }
    return max(one(blockSize), one(2 * blockSize))
}

/// Fits the smooth profile. `phi` is where to start looking for the rulings'
/// direction; `kinkSets` are places (x' at that direction) where creases may be, as
/// the flat-panel fits found them: each set is tried, and none. `nEff` is the
/// effective sample count used to weigh fit against freedom while choosing.
func fitSmoothProfile(xs: [Double], ys: [Double], hs: [Double], ws: [Double], phi phi0: Double,
                      kinkSets: [[Double]], nEff: Double,
                      options: SmoothProfileOptions = SmoothProfileOptions()) -> SmoothProfileFit? {
    var weights = ws
    var phi = phi0
    var bins = ProfileBins(xs: xs, ys: ys, hs: hs, ws: weights, phi: phi)
    guard bins.count >= 8, bins.wTotal > 0 else { return nil }
    let step = max(2, Int((options.knotSpacing / bins.bw).rounded()))
    let gap = max(1, Int((options.minPanelWidth / bins.bw).rounded(.up)))

    /// Vertices every `step` bins, with one exactly at each kink.
    func layout(_ b: ProfileBins, kinkBins: [Int]) -> (knots: [Int], kinks: Set<Int>) {
        var edges = Set<Int>()
        var i = 0
        while i < b.count { edges.insert(i); i += step }
        edges.insert(b.count)
        // The last regular vertex may sit too close to the end.
        if let nearEnd = edges.filter({ $0 < b.count }).max(), b.count - nearEnd < step / 2, nearEnd > 0 { edges.remove(nearEnd) }
        for k in kinkBins {
            for e in edges where e != 0 && e != b.count && abs(e - k) < max(1, step / 2) { edges.remove(e) }
            edges.insert(k)
        }
        let knots = edges.sorted()
        var kinks = Set<Int>()
        for k in kinkBins { if let j = knots.firstIndex(of: k) { kinks.insert(j) } }
        return (knots, kinks)
    }
    func lambda(_ b: ProfileBins, wavelength: Double) -> Double {
        let density = b.wTotal / (b.bw * Double(b.count))
        let omega = 2 * Double.pi / wavelength
        return density / (omega * omega * omega * omega)
    }
    func toBins(_ b: ProfileBins, _ xsKink: [Double]) -> [Int] {
        var out: [Int] = []
        for x in xsKink.sorted() {
            let k = Int(((x - b.lo) / b.bw).rounded())
            if k >= gap, k <= b.count - gap, k - (out.last ?? -gap) >= gap { out.append(k) }
        }
        return out
    }
    func score(_ sol: ProfileBins.Solution, _ b: ProfileBins, kinkCount: Int) -> Double {
        nEff * log(max(sol.sse, 1e-300) / b.wTotal)
            + options.penalty * (sol.dof + 1 + Double(kinkCount)) * log(nEff)
    }

    // 1. Where a kink might be: the creases the flat panels found, and the places where
    //    a curve with no kinks, let follow short waves, turns most sharply. A ridge shows
    //    there as a turn packed into a centimetre.
    var pool: [Int] = []
    func offer(_ k: Int) {
        guard k >= gap, k <= bins.count - gap else { return }
        if !pool.contains(where: { abs($0 - k) < max(2, gap / 2) }) { pool.append(k) }
    }
    if let wl = options.wavelengths.min() {
        let lay = layout(bins, kinkBins: [])
        if let sol = bins.solve(knots: lay.knots, kinks: lay.kinks, lambda: lambda(bins, wavelength: wl), wantDof: false),
           lay.knots.count >= 5 {
            let v = sol.values, kn = lay.knots
            var turn = [Double](repeating: 0, count: kn.count)
            for j in 1..<(kn.count - 1) {
                turn[j] = (v[j + 1] - v[j]) / (Double(kn[j + 1] - kn[j]) * bins.bw)
                    - (v[j] - v[j - 1]) / (Double(kn[j] - kn[j - 1]) * bins.bw)
            }
            var packed = [Double](repeating: 0, count: kn.count)
            for j in 1..<(kn.count - 1) { packed[j] = abs(turn[j - 1] + turn[j] + turn[j + 1]) }
            var peaks: [Int] = []
            for j in 2..<(kn.count - 2) where packed[j] >= packed[j - 1] && packed[j] > packed[j + 1] { peaks.append(j) }
            for j in peaks.sorted(by: { packed[$0] > packed[$1] }).prefix(4) { offer(kn[j]) }
        }
    }
    for s in kinkSets { for k in toBins(bins, s) { offer(k) } }
    pool = Array(pool.prefix(7)).sorted()

    // 2. The smoothing and the set of kinks, by score: every set of up to `maxKinks` from
    //    the pool, at each smoothing; then the best few with each kink moved to where it
    //    serves best (a kink a centimetre off its ridge is worth little).
    var sets: [[Int]] = [[]]
    for s in kinkSets {
        let kb = toBins(bins, s)
        if !kb.isEmpty, !sets.contains(kb) { sets.append(kb) }
    }
    func grow(_ from: Int, _ cur: [Int]) {
        if !cur.isEmpty, !sets.contains(cur) { sets.append(cur) }
        guard cur.count < options.maxKinks else { return }
        for i in from..<pool.count where cur.isEmpty || pool[i] - cur[cur.count - 1] >= gap { grow(i + 1, cur + [pool[i]]) }
    }
    grow(0, [])
    var trials: [(wavelength: Double, kinkBins: [Int], score: Double)] = []
    for wl in options.wavelengths {
        let lam = lambda(bins, wavelength: wl)
        // Sets with the same number of kinks take nearly the same freedom, so among them
        // the lowest objective wins; only that one is scored in full (the freedom taken
        // is the costly part to work out).
        var bestOfCount: [Int: (kb: [Int], objective: Double)] = [:]
        for kb in sets {
            let lay = layout(bins, kinkBins: kb)
            guard let sol = bins.solve(knots: lay.knots, kinks: lay.kinks, lambda: lam, wantDof: false) else { continue }
            if bestOfCount[kb.count] == nil || sol.objective < bestOfCount[kb.count]!.objective {
                bestOfCount[kb.count] = (kb, sol.objective)
            }
        }
        for (_, b) in bestOfCount.sorted(by: { $0.key < $1.key }) {
            let lay = layout(bins, kinkBins: b.kb)
            guard let sol = bins.solve(knots: lay.knots, kinks: lay.kinks, lambda: lam, wantDof: true) else { continue }
            trials.append((wl, b.kb, score(sol, bins, kinkCount: b.kb.count)))
        }
    }
    trials.sort { $0.score < $1.score }
    guard !trials.isEmpty else { return nil }

    func descend(_ b: ProfileBins, _ start: [Int], wavelength: Double) -> [Int] {
        var kb = start
        guard !kb.isEmpty else { return kb }
        let lam = lambda(b, wavelength: wavelength)
        func objective(_ k: [Int]) -> Double {
            let lay = layout(b, kinkBins: k)
            return b.solve(knots: lay.knots, kinks: lay.kinks, lambda: lam, wantDof: false)?.objective ?? .infinity
        }
        var cur = objective(kb)
        let reach = Int((options.kinkReach / b.bw).rounded())
        for stride in [2, 1] {
            for _ in 0..<2 {
                var moved = false
                for q in 0..<kb.count {
                    let lo = max((q == 0 ? 0 : kb[q - 1]) + gap, kb[q] - (stride == 2 ? reach : 2))
                    let hi = min((q == kb.count - 1 ? b.count : kb[q + 1]) - gap, kb[q] + (stride == 2 ? reach : 2))
                    guard lo <= hi else { continue }
                    var bestI = kb[q], bestJ = cur
                    var i = lo
                    while i <= hi {
                        if i != kb[q] {
                            var trial = kb; trial[q] = i
                            let j = objective(trial)
                            if j < bestJ { bestJ = j; bestI = i }
                        }
                        i += stride
                    }
                    if bestI != kb[q] { kb[q] = bestI; cur = bestJ; moved = true }
                }
                if !moved { break }
            }
        }
        return kb
    }
    var chosen = trials[0]
    for t in trials.prefix(4) where !t.kinkBins.isEmpty {
        let kb = descend(bins, t.kinkBins, wavelength: t.wavelength)
        let lay = layout(bins, kinkBins: kb)
        guard let sol = bins.solve(knots: lay.knots, kinks: lay.kinks, lambda: lambda(bins, wavelength: t.wavelength),
                                   wantDof: true) else { continue }
        let sc = score(sol, bins, kinkCount: kb.count)
        if sc < chosen.score { chosen = (t.wavelength, kb, sc) }
    }

    // 3. The rulings' direction: a small search about the start.
    func objective(_ b: ProfileBins, kinkBins: [Int]) -> Double {
        let lay = layout(b, kinkBins: kinkBins)
        return b.solve(knots: lay.knots, kinks: lay.kinks, lambda: lambda(b, wavelength: chosen.wavelength),
                       wantDof: false)?.objective ?? .infinity
    }
    do {
        let kinkX = chosen.kinkBins.map { bins.lo + bins.bw * Double($0) }
        var bestPhi = phi, bestJ = objective(bins, kinkBins: chosen.kinkBins)
        let steps = Int((options.directionReachDeg / options.directionStepDeg).rounded())
        if steps > 0 {
            for k in -steps...steps where k != 0 {
                let p = phi0 + Double(k) * options.directionStepDeg * Double.pi / 180
                let b = ProfileBins(xs: xs, ys: ys, hs: hs, ws: weights, phi: p)
                guard b.count >= 8 else { continue }
                let j = objective(b, kinkBins: toBins(b, kinkX))
                if j < bestJ { bestJ = j; bestPhi = p }
            }
        }
        if bestPhi != phi {
            phi = bestPhi
            bins = ProfileBins(xs: xs, ys: ys, hs: hs, ws: weights, phi: phi)
            chosen.kinkBins = descend(bins, toBins(bins, kinkX), wavelength: chosen.wavelength)
        }
    }

    func build(_ b: ProfileBins, kinkBins: [Int]) -> SmoothProfileFit? {
        let lay = layout(b, kinkBins: kinkBins)
        guard let sol = b.solve(knots: lay.knots, kinks: lay.kinks, lambda: lambda(b, wavelength: chosen.wavelength),
                                wantDof: true) else { return nil }
        return SmoothProfileFit(phi: phi, c: sol.c, knots: lay.knots.map { b.lo + b.bw * Double($0) },
                                values: sol.values, kinks: lay.kinks.sorted(), sse: sol.sse, wTotal: b.wTotal,
                                dof: sol.dof + 1 + Double(kinkBins.count), wavelength: chosen.wavelength,
                                weights: weights, trimmed: 0)
    }
    guard var fit = build(bins, kinkBins: chosen.kinkBins) else { return nil }

    // 4. Kinks that turned out too gentle to be folds are not kinks.
    func dropGentle() -> Bool {
        let keep = fit.kinks.filter { abs(fit.turnDeg(at: $0)) >= options.minFoldAngleDeg }
        guard keep.count < fit.kinks.count else { return false }
        chosen.kinkBins = keep.map { Int(((fit.knots[$0] - bins.lo) / bins.bw).rounded()) }
        if let f = build(bins, kinkBins: chosen.kinkBins) { fit = f }
        return true
    }
    for _ in 0..<3 where dropGentle() {}

    // 5. Trim against this fit, and fit once more.
    if options.trimSigma > 0 {
        let cph = cos(phi), sph = sin(phi)
        let n = xs.count
        var e = [Double](repeating: 0, count: n)
        var live: [Double] = []
        live.reserveCapacity(n)
        for i in 0..<n where weights[i] > 0 {
            let xp = xs[i] * cph + ys[i] * sph, yp = ys[i] * cph - xs[i] * sph
            e[i] = (hs[i] - fit.value(at: xp) - fit.c * yp) * weights[i].squareRoot()
            live.append(e[i])
        }
        let sigma = ResidualStats(live).madSigma
        var trimmed = 0
        if sigma > 0 {
            let limit = options.trimSigma * sigma, med = median(live)
            for i in 0..<n where weights[i] > 0 && abs(e[i] - med) > limit { weights[i] = 0; trimmed += 1 }
        }
        if trimmed > 0 {
            let kinkX = chosen.kinkBins.map { bins.lo + bins.bw * Double($0) }
            bins = ProfileBins(xs: xs, ys: ys, hs: hs, ws: weights, phi: phi)
            guard bins.count >= 8 else { return nil }
            chosen.kinkBins = toBins(bins, kinkX)
            guard var f = build(bins, kinkBins: chosen.kinkBins) else { return nil }
            f.trimmed = trimmed
            fit = f
            for _ in 0..<3 where dropGentle() {}
            fit.trimmed = trimmed
            fit.weights = weights
        }
    }
    // 6. The shape beside each kink, fitted again with the paper freer to roll up to it.
    if options.flankWavelength > 0, options.flankWavelength < chosen.wavelength, !fit.kinks.isEmpty {
        let lay = layout(bins, kinkBins: chosen.kinkBins)
        if let v = bins.solveFlanks(knots: lay.knots, kinks: lay.kinks, lambda: lambda(bins, wavelength: chosen.wavelength),
                                    lambdaNear: lambda(bins, wavelength: options.flankWavelength),
                                    clear: 2.1 * options.knotSpacing, reach: options.flankReach, tilt: fit.c),
           v.count == fit.knots.count {
            fit.flankValues = v
        }
    }
    return fit
}
