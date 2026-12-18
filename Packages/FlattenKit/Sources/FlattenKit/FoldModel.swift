import Foundation

// Tier-2 page model: flat panels joined at parallel straight creases, and the
// isometric map between that surface and the flat page. The same model, with many
// profile vertices of which few or none are creases, is a page that curves one way
// and is straight the other: a curl, a roll, a sag, an arch from a book's spine.
//
// The surface is a "folded strip": a 2D polyline (the profile) swept along the crease
// direction. With unit vectors d (along the creases), a (across them) and b (roughly the
// page normal), a surface point is
//
//     origin + α·a + β·b + t·d,     (α, β) on the profile polyline.
//
// Unfolding straightens the polyline: s is arc length along it, t is unchanged. That
// keeps every distance measured along the paper, which is what "hinge each panel flat
// about its crease" means. The first and last panels extend without limit, so points
// slightly off the fitted page still unfold sensibly.

public struct FlatPoint: Equatable {
    /// Across the creases, meters of paper from profile vertex 0.
    public var s: Double
    /// Along the creases, meters.
    public var t: Double
    /// Signed distance off the surface, along the panel normal.
    public var height: Double
    public init(s: Double, t: Double, height: Double) { self.s = s; self.t = t; self.height = height }
}

public struct FoldModel: Equatable {
    public let origin: Vec3
    /// Unit vector along the creases (the page's rulings: it is straight this way).
    public let creaseDirection: Vec3
    /// Unit vector across the creases (perpendicular to `creaseDirection`).
    public let profileAxis: Vec3
    /// Unit vector completing the frame; the side the panel normals face.
    public let normalAxis: Vec3
    /// Profile vertices. `alphas` strictly increase. The first and last only mark the
    /// extent of the data. Of those between, the ones listed in `creaseVertices` are
    /// creases; any others only trace a curve (a curled or sagging page has many).
    public let alphas: [Double]
    public let betas: [Double]
    /// Indices into `alphas` of the vertices that are creases, ascending.
    public let creaseVertices: [Int]
    /// Arc length along the profile at each vertex (`vertexArc[0] == 0`).
    public let vertexArc: [Double]
    /// Arc length at each panel's start and at the last panel's end: 0, the creases, the
    /// profile's whole length. `arc[j]` is crease j's place across the flat page.
    public let arc: [Double]
    private let ux: [Double]
    private let uy: [Double]

    /// `creaseVertices` nil: every vertex between the first and last is a crease, which
    /// is the folded sheet of flat panels.
    public init(origin: Vec3, creaseDirection: Vec3, profileAxis: Vec3, normalAxis: Vec3,
                alphas: [Double], betas: [Double], creaseVertices: [Int]? = nil) {
        precondition(alphas.count >= 2 && alphas.count == betas.count)
        self.origin = origin
        self.creaseDirection = creaseDirection
        self.profileAxis = profileAxis
        self.normalAxis = normalAxis
        self.alphas = alphas
        self.betas = betas
        var arc = [0.0], ux: [Double] = [], uy: [Double] = []
        for k in 0..<(alphas.count - 1) {
            let da = alphas[k + 1] - alphas[k], db = betas[k + 1] - betas[k]
            let len = (da * da + db * db).squareRoot()
            precondition(da > 0, "profile must advance along the profile axis")
            ux.append(da / len); uy.append(db / len)
            arc.append(arc[k] + len)
        }
        let creases = (creaseVertices ?? Array(1..<(alphas.count - 1)))
            .filter { $0 >= 1 && $0 <= alphas.count - 2 }.sorted()
        self.creaseVertices = creases
        self.vertexArc = arc; self.ux = ux; self.uy = uy
        self.arc = [0.0] + creases.map { arc[$0] } + [arc[arc.count - 1]]
    }

    public var panelCount: Int { creaseVertices.count + 1 }
    public var creaseCount: Int { creaseVertices.count }
    /// True when the profile is a curve: it has vertices that are not creases.
    public var isCurved: Bool { creaseVertices.count < alphas.count - 2 }

    /// Unit normal of panel `k`, on the `normalAxis` side. For a curved panel, the
    /// normal of the chord from its start to its end.
    public func panelNormal(_ k: Int) -> Vec3 {
        let v0 = k == 0 ? 0 : creaseVertices[k - 1]
        let v1 = k == panelCount - 1 ? alphas.count - 1 : creaseVertices[k]
        let da = alphas[v1] - alphas[v0], db = betas[v1] - betas[v0]
        let len = (da * da + db * db).squareRoot()
        return profileAxis * (-db / len) + normalAxis * (da / len)
    }

    /// Signed fold at crease `j` (1…creaseCount), degrees away from flat: the turn
    /// between the two profile segments that meet there. Positive means the paper
    /// bends toward `normalAxis`: a valley when seen from that side.
    public func foldAngleDeg(crease j: Int) -> Double {
        let v = creaseVertices[j - 1]
        let a0 = Maths.atan2(uy[v - 1], ux[v - 1]), a1 = Maths.atan2(uy[v], ux[v])
        return (a1 - a0) * 180 / Double.pi
    }

    /// How far the profile stands off the straight line from its first vertex to its
    /// last, at most, meters, signed toward `normalAxis`. Zero for a flat sheet.
    public var bulge: Double {
        let n = alphas.count
        let da = alphas[n - 1] - alphas[0], db = betas[n - 1] - betas[0]
        let len = (da * da + db * db).squareRoot()
        var worst = 0.0
        for k in 1..<(n - 1) {
            let h = ((betas[k] - betas[0]) * da - (alphas[k] - alphas[0]) * db) / len
            if abs(h) > abs(worst) { worst = h }
        }
        return worst
    }

    /// The segment over `alpha`: the last whose start is at or before it.
    @inline(__always)
    private func panel(forAlpha alpha: Double) -> Int {
        var lo = 0, hi = alphas.count - 2
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if alpha >= alphas[mid] { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    @inline(__always)
    private func segment(forArc s: Double) -> Int {
        var lo = 0, hi = alphas.count - 2
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if s >= vertexArc[mid] { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    /// Flat page coordinates of a 3D point. A point off the surface is dropped onto the
    /// panel it sits over; `height` says how far it was.
    public func unfold(_ p: Vec3) -> FlatPoint {
        let q = p - origin
        let alpha = q.dot(profileAxis), beta = q.dot(normalAxis)
        let k = panel(forAlpha: alpha)
        let da = alpha - alphas[k], db = beta - betas[k]
        return FlatPoint(s: vertexArc[k] + da * ux[k] + db * uy[k],
                         t: q.dot(creaseDirection),
                         height: db * ux[k] - da * uy[k])
    }

    /// The surface point at flat coordinates (s, t). Inverse of `unfold` on the surface.
    public func surfacePoint(s: Double, t: Double) -> Vec3 {
        let k = segment(forArc: s)
        let ds = s - vertexArc[k]
        let alpha = alphas[k] + ds * ux[k], beta = betas[k] + ds * uy[k]
        return origin + profileAxis * alpha + normalAxis * beta + creaseDirection * t
    }

    /// First intersection of the ray `origin + λ·direction` (λ > 0) with the surface.
    public func intersect(rayOrigin: Vec3, direction: Vec3) -> (lambda: Double, s: Double, t: Double)? {
        let q = rayOrigin - origin
        let qa = q.dot(profileAxis), qb = q.dot(normalAxis)
        let va = direction.dot(profileAxis), vb = direction.dot(normalAxis)
        var best: (Double, Double)?
        let n = alphas.count - 1
        for k in 0..<n {
            let det = ux[k] * vb - uy[k] * va
            if abs(det) < 1e-14 { continue }
            let ea = alphas[k] - qa, eb = betas[k] - qb
            let lambda = (ux[k] * eb - uy[k] * ea) / det
            let mu = (va * eb - vb * ea) / det
            if lambda <= 0 { continue }
            if k > 0 && mu < 0 { continue }
            if k < n - 1 && mu > vertexArc[k + 1] - vertexArc[k] { continue }
            if best == nil || lambda < best!.0 { best = (lambda, vertexArc[k] + mu) }
        }
        guard let b = best else { return nil }
        return (b.0, b.1, q.dot(creaseDirection) + b.0 * direction.dot(creaseDirection))
    }

    /// The same surface expressed in another coordinate system (`m` must be rigid).
    public func transformed(by m: Mat4) -> FoldModel {
        FoldModel(origin: m.transformPoint(origin),
                  creaseDirection: m.transformDirection(creaseDirection),
                  profileAxis: m.transformDirection(profileAxis),
                  normalAxis: m.transformDirection(normalAxis),
                  alphas: alphas, betas: betas, creaseVertices: creaseVertices)
    }
}

/// A bulge under this, meters, still counts as a sheet lying flat.
let flatBulgeLimit = 0.005

extension FoldModel {
    /// A sheet found lying flat: one panel (a smooth curve counts as one only while it
    /// bulges under `flatBulgeLimit`). The driver's test for where something darker past the
    /// outline is not the page, moved whole; `paperSnapAllowance` asks a different question
    /// (the single plane's RMS, or a cusp) and keeps its own limit.
    var isFlat: Bool {
        !(panelCount > 1 || (isCurved && abs(bulge) >= flatBulgeLimit))
    }
}
