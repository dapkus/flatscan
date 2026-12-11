import Foundation

// Tier-2 page model: flat panels joined at parallel straight creases, and the
// isometric map between that surface and the flat page.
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
    /// Unit vector along the creases.
    public let creaseDirection: Vec3
    /// Unit vector across the creases (perpendicular to `creaseDirection`).
    public let profileAxis: Vec3
    /// Unit vector completing the frame; the side the panel normals face.
    public let normalAxis: Vec3
    /// Profile vertices. `alphas` strictly increase. Vertices 1…count−2 are creases;
    /// the first and last only mark the extent of the data.
    public let alphas: [Double]
    public let betas: [Double]
    /// Arc length along the profile at each vertex (`arc[0] == 0`).
    public let arc: [Double]
    private let ux: [Double]
    private let uy: [Double]

    public init(origin: Vec3, creaseDirection: Vec3, profileAxis: Vec3, normalAxis: Vec3,
                alphas: [Double], betas: [Double]) {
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
        self.arc = arc; self.ux = ux; self.uy = uy
    }

    public var panelCount: Int { alphas.count - 1 }
    public var creaseCount: Int { alphas.count - 2 }

    /// Unit normal of panel `k`, on the `normalAxis` side.
    public func panelNormal(_ k: Int) -> Vec3 {
        profileAxis * (-uy[k]) + normalAxis * ux[k]
    }

    /// Signed fold at crease `j` (1…creaseCount), degrees away from flat. Positive
    /// means the paper bends toward `normalAxis`: a valley when seen from that side.
    public func foldAngleDeg(crease j: Int) -> Double {
        let a0 = atan2(uy[j - 1], ux[j - 1]), a1 = atan2(uy[j], ux[j])
        return (a1 - a0) * 180 / Double.pi
    }

    @inline(__always)
    private func panel(forAlpha alpha: Double) -> Int {
        var k = 0
        let last = alphas.count - 2
        while k < last && alpha >= alphas[k + 1] { k += 1 }
        return k
    }

    /// Flat page coordinates of a 3D point. A point off the surface is dropped onto the
    /// panel it sits over; `height` says how far it was.
    public func unfold(_ p: Vec3) -> FlatPoint {
        let q = p - origin
        let alpha = q.dot(profileAxis), beta = q.dot(normalAxis)
        let k = panel(forAlpha: alpha)
        let da = alpha - alphas[k], db = beta - betas[k]
        return FlatPoint(s: arc[k] + da * ux[k] + db * uy[k],
                         t: q.dot(creaseDirection),
                         height: db * ux[k] - da * uy[k])
    }

    /// The surface point at flat coordinates (s, t). Inverse of `unfold` on the surface.
    public func surfacePoint(s: Double, t: Double) -> Vec3 {
        var k = 0
        let last = alphas.count - 2
        while k < last && s >= arc[k + 1] { k += 1 }
        let ds = s - arc[k]
        let alpha = alphas[k] + ds * ux[k], beta = betas[k] + ds * uy[k]
        return origin + profileAxis * alpha + normalAxis * beta + creaseDirection * t
    }

    /// First intersection of the ray `origin + λ·direction` (λ > 0) with the surface.
    public func intersect(rayOrigin: Vec3, direction: Vec3) -> (lambda: Double, s: Double, t: Double)? {
        let q = rayOrigin - origin
        let qa = q.dot(profileAxis), qb = q.dot(normalAxis)
        let va = direction.dot(profileAxis), vb = direction.dot(normalAxis)
        var best: (Double, Double)?
        let n = panelCount
        for k in 0..<n {
            let det = ux[k] * vb - uy[k] * va
            if abs(det) < 1e-14 { continue }
            let ea = alphas[k] - qa, eb = betas[k] - qb
            let lambda = (ux[k] * eb - uy[k] * ea) / det
            let mu = (va * eb - vb * ea) / det
            if lambda <= 0 { continue }
            if k > 0 && mu < 0 { continue }
            if k < n - 1 && mu > arc[k + 1] - arc[k] { continue }
            if best == nil || lambda < best!.0 { best = (lambda, arc[k] + mu) }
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
                  alphas: alphas, betas: betas)
    }
}
