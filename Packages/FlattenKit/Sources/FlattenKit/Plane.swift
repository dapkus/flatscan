import Foundation

/// Summary of a set of residuals (same unit as the input, normally meters).
public struct ResidualStats: Equatable {
    public var count: Int
    public var mean: Double
    public var rms: Double
    /// 1.4826 × median absolute deviation from the median: a robust sigma.
    public var madSigma: Double
    public var medianAbs: Double
    public var p90Abs: Double
    public var p95Abs: Double
    public var p99Abs: Double
    public var maxAbs: Double

    public static let empty = ResidualStats(count: 0, mean: 0, rms: 0, madSigma: 0, medianAbs: 0,
                                            p90Abs: 0, p95Abs: 0, p99Abs: 0, maxAbs: 0)

    public init(count: Int, mean: Double, rms: Double, madSigma: Double, medianAbs: Double,
                p90Abs: Double, p95Abs: Double, p99Abs: Double, maxAbs: Double) {
        self.count = count; self.mean = mean; self.rms = rms; self.madSigma = madSigma
        self.medianAbs = medianAbs; self.p90Abs = p90Abs; self.p95Abs = p95Abs
        self.p99Abs = p99Abs; self.maxAbs = maxAbs
    }

    /// Mean, RMS and maximum use every value. The median-based figures use at most
    /// `maxOrderSample` evenly spaced values, which is plenty for a percentile and keeps
    /// large sets cheap.
    public init(_ values: [Double], maxOrderSample: Int = 4096) {
        guard !values.isEmpty else { self = .empty; return }
        let n = values.count
        var sum = 0.0, sq = 0.0, top = 0.0
        for v in values { sum += v; sq += v * v; top = max(top, abs(v)) }
        var sample: [Double]
        if n > maxOrderSample {
            let step = Double(n) / Double(maxOrderSample)
            sample = (0..<maxOrderSample).map { values[min(n - 1, Int(Double($0) * step))] }
        } else {
            sample = values
        }
        sample.sort()
        let med = percentile(sortedValues: sample, 0.5)
        let absDev = sample.map { abs($0 - med) }.sorted()
        let absVals = sample.map { abs($0) }.sorted()
        self.init(count: n, mean: sum / Double(n), rms: (sq / Double(n)).squareRoot(),
                  madSigma: 1.4826 * percentile(sortedValues: absDev, 0.5),
                  medianAbs: percentile(sortedValues: absVals, 0.5),
                  p90Abs: percentile(sortedValues: absVals, 0.9),
                  p95Abs: percentile(sortedValues: absVals, 0.95),
                  p99Abs: percentile(sortedValues: absVals, 0.99),
                  maxAbs: top)
    }
}

/// Linear-interpolated percentile of an ascending array, `q` in 0…1.
public func percentile(sortedValues s: [Double], _ q: Double) -> Double {
    guard !s.isEmpty else { return 0 }
    let pos = min(max(q, 0), 1) * Double(s.count - 1)
    let i = Int(pos)
    let f = pos - Double(i)
    return i + 1 < s.count ? s[i] * (1 - f) + s[i + 1] * f : s[i]
}

public func median(_ values: [Double]) -> Double {
    percentile(sortedValues: values.sorted(), 0.5)
}

/// Plane `normal · p + d = 0` with unit normal.
public struct Plane: Equatable {
    public var normal: Vec3
    public var d: Double
    public init(normal: Vec3, d: Double) { self.normal = normal; self.d = d }
    public init(normal: Vec3, point: Vec3) {
        let n = normal.normalized
        self.normal = n; self.d = -n.dot(point)
    }
    public func signedDistance(_ p: Vec3) -> Double { normal.dot(p) + d }
    public var flipped: Plane { Plane(normal: -normal, d: -d) }
}

/// Total-least-squares plane: passes through the (weighted) centroid, normal is the
/// eigenvector of the scatter matrix with the smallest eigenvalue.
public func fitPlane(_ points: [Vec3], weights: [Double]? = nil) -> Plane? {
    guard points.count >= 3 else { return nil }
    var sw = 0.0
    var c = Vec3.zero
    for i in 0..<points.count {
        let w = weights?[i] ?? 1
        sw += w; c += points[i] * w
    }
    guard sw > 0 else { return nil }
    c = c / sw
    var xx = 0.0, xy = 0.0, xz = 0.0, yy = 0.0, yz = 0.0, zz = 0.0
    for i in 0..<points.count {
        let w = weights?[i] ?? 1
        let p = points[i] - c
        xx += w * p.x * p.x; xy += w * p.x * p.y; xz += w * p.x * p.z
        yy += w * p.y * p.y; yz += w * p.y * p.z; zz += w * p.z * p.z
    }
    let e = symmetricEigen(Mat3(xx, xy, xz, xy, yy, yz, xz, yz, zz))
    // Degenerate (collinear) sets have two near-zero eigenvalues.
    guard e.values[1] > 1e-18 * max(e.values[2], 1e-300) else { return nil }
    return Plane(normal: e.vectors[0], point: c)
}

public struct RansacPlaneResult {
    public var plane: Plane
    public var inliers: [Bool]
    public var inlierCount: Int
}

/// RANSAC plane, then least-squares refits on the inliers. Hypotheses are scored on at
/// most `maxScorePoints` evenly spaced points to keep it cheap.
public func fitPlaneRANSAC(_ points: [Vec3], threshold: Double, iterations: Int = 200,
                           rng: inout SeededRNG, maxScorePoints: Int = 3000) -> RansacPlaneResult? {
    let n = points.count
    guard n >= 3 else { return nil }
    let step = max(1, n / maxScorePoints)
    var best: Plane?
    var bestScore = -1
    for _ in 0..<iterations {
        let a = points[rng.int(below: n)], b = points[rng.int(below: n)], c = points[rng.int(below: n)]
        let nrm = (b - a).cross(c - a)
        let len = nrm.length
        if len < 1e-12 { continue }
        let pl = Plane(normal: nrm / len, point: a)
        var score = 0
        var i = 0
        while i < n {
            if abs(pl.signedDistance(points[i])) <= threshold { score += 1 }
            i += step
        }
        if score > bestScore { bestScore = score; best = pl }
    }
    guard var plane = best else { return nil }
    var inliers = [Bool](repeating: false, count: n)
    var count = 0
    for _ in 0..<3 {
        var sel: [Vec3] = []
        sel.reserveCapacity(n)
        for i in 0..<n {
            let ok = abs(plane.signedDistance(points[i])) <= threshold
            inliers[i] = ok
            if ok { sel.append(points[i]) }
        }
        count = sel.count
        guard let refit = fitPlane(sel) else { break }
        plane = refit.normal.dot(plane.normal) < 0 ? refit.flipped : refit
    }
    count = 0
    for i in 0..<n {
        inliers[i] = abs(plane.signedDistance(points[i])) <= threshold
        if inliers[i] { count += 1 }
    }
    return RansacPlaneResult(plane: plane, inliers: inliers, inlierCount: count)
}

/// Orthonormal frame on a plane: `e1`, `e2` in the plane, `n` its normal.
/// Local coordinates are (x along e1, y along e2, h along n).
public struct PlaneFrame: Equatable {
    public var origin: Vec3
    public var e1: Vec3
    public var e2: Vec3
    public var n: Vec3

    public init(origin: Vec3, e1: Vec3, e2: Vec3, n: Vec3) {
        self.origin = origin; self.e1 = e1; self.e2 = e2; self.n = n
    }

    /// Frame on `plane` centred at the projection of `origin`. The normal is flipped to
    /// face `toward` (e.g. the camera position) and `e1` follows `xHint` projected into
    /// the plane, when given.
    public init(plane: Plane, origin: Vec3, toward: Vec3? = nil, xHint: Vec3? = nil) {
        var n = plane.normal
        let o = origin - n * plane.signedDistance(origin)
        if let t = toward, (t - o).dot(n) < 0 { n = -n }
        var e1: Vec3
        if let h = xHint {
            let proj = h - n * h.dot(n)
            e1 = proj.length > 1e-6 ? proj.normalized : anyPerpendicular(to: n)
        } else {
            e1 = anyPerpendicular(to: n)
        }
        e1 = e1.normalized
        self.init(origin: o, e1: e1, e2: n.cross(e1).normalized, n: n)
    }

    public func toLocal(_ p: Vec3) -> Vec3 {
        let q = p - origin
        return Vec3(q.dot(e1), q.dot(e2), q.dot(n))
    }
    public func toWorld(_ q: Vec3) -> Vec3 {
        origin + e1 * q.x + e2 * q.y + n * q.z
    }
    public var localToWorld: Mat4 { Mat4(r: Mat3(columns: e1, e2, n), t: origin) }
}
