import Foundation

// Small Double-precision vector and matrix types. No simd, so this builds on Linux.

public struct Vec2: Equatable, Codable {
    public var x: Double
    public var y: Double
    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
}

public struct Vec3: Equatable, Codable {
    public var x: Double
    public var y: Double
    public var z: Double
    public init(_ x: Double, _ y: Double, _ z: Double) { self.x = x; self.y = y; self.z = z }
    public static let zero = Vec3(0, 0, 0)

    public static func + (a: Vec3, b: Vec3) -> Vec3 { Vec3(a.x + b.x, a.y + b.y, a.z + b.z) }
    public static func - (a: Vec3, b: Vec3) -> Vec3 { Vec3(a.x - b.x, a.y - b.y, a.z - b.z) }
    public static prefix func - (a: Vec3) -> Vec3 { Vec3(-a.x, -a.y, -a.z) }
    public static func * (a: Vec3, s: Double) -> Vec3 { Vec3(a.x * s, a.y * s, a.z * s) }
    public static func * (s: Double, a: Vec3) -> Vec3 { Vec3(a.x * s, a.y * s, a.z * s) }
    public static func / (a: Vec3, s: Double) -> Vec3 { Vec3(a.x / s, a.y / s, a.z / s) }
    public static func += (a: inout Vec3, b: Vec3) { a = a + b }

    public func dot(_ b: Vec3) -> Double { x * b.x + y * b.y + z * b.z }
    public func cross(_ b: Vec3) -> Vec3 {
        Vec3(y * b.z - z * b.y, z * b.x - x * b.z, x * b.y - y * b.x)
    }
    public var lengthSquared: Double { x * x + y * y + z * z }
    public var length: Double { lengthSquared.squareRoot() }
    public var normalized: Vec3 {
        let l = length
        return l > 0 ? self / l : self
    }
    public var array: [Double] { [x, y, z] }
}

/// 3×3 matrix, row-major naming: `mRC`.
public struct Mat3: Equatable {
    public var m00, m01, m02, m10, m11, m12, m20, m21, m22: Double

    public init(_ m00: Double, _ m01: Double, _ m02: Double,
                _ m10: Double, _ m11: Double, _ m12: Double,
                _ m20: Double, _ m21: Double, _ m22: Double) {
        self.m00 = m00; self.m01 = m01; self.m02 = m02
        self.m10 = m10; self.m11 = m11; self.m12 = m12
        self.m20 = m20; self.m21 = m21; self.m22 = m22
    }
    public static let identity = Mat3(1, 0, 0, 0, 1, 0, 0, 0, 1)

    /// Nine numbers, read left to right, top to bottom.
    public init?(rowMajor a: [Double]) {
        guard a.count == 9 else { return nil }
        self.init(a[0], a[1], a[2], a[3], a[4], a[5], a[6], a[7], a[8])
    }
    public init(columns c0: Vec3, _ c1: Vec3, _ c2: Vec3) {
        self.init(c0.x, c1.x, c2.x, c0.y, c1.y, c2.y, c0.z, c1.z, c2.z)
    }
    public var rowMajor: [Double] { [m00, m01, m02, m10, m11, m12, m20, m21, m22] }
    public var column0: Vec3 { Vec3(m00, m10, m20) }
    public var column1: Vec3 { Vec3(m01, m11, m21) }
    public var column2: Vec3 { Vec3(m02, m12, m22) }

    public static func * (a: Mat3, v: Vec3) -> Vec3 {
        Vec3(a.m00 * v.x + a.m01 * v.y + a.m02 * v.z,
             a.m10 * v.x + a.m11 * v.y + a.m12 * v.z,
             a.m20 * v.x + a.m21 * v.y + a.m22 * v.z)
    }
    public static func * (a: Mat3, b: Mat3) -> Mat3 {
        Mat3(columns: a * b.column0, a * b.column1, a * b.column2)
    }
    public var transposed: Mat3 { Mat3(m00, m10, m20, m01, m11, m21, m02, m12, m22) }
    public var determinant: Double {
        m00 * (m11 * m22 - m12 * m21) - m01 * (m10 * m22 - m12 * m20) + m02 * (m10 * m21 - m11 * m20)
    }

    /// Rotation from a rotation vector (axis × angle in radians), Rodrigues' formula.
    public static func rotation(_ rv: Vec3) -> Mat3 {
        let angle = rv.length
        if angle < 1e-12 {
            // First-order form; exact enough below 1e-12 rad.
            return Mat3(1, -rv.z, rv.y, rv.z, 1, -rv.x, -rv.y, rv.x, 1)
        }
        let k = rv / angle
        let c = Maths.cos(angle), s = Maths.sin(angle), v = 1 - c
        return Mat3(c + k.x * k.x * v, k.x * k.y * v - k.z * s, k.x * k.z * v + k.y * s,
                    k.y * k.x * v + k.z * s, c + k.y * k.y * v, k.y * k.z * v - k.x * s,
                    k.z * k.x * v - k.y * s, k.z * k.y * v + k.x * s, c + k.z * k.z * v)
    }
    public static func rotation(axis: Vec3, angle: Double) -> Mat3 {
        rotation(axis.normalized * angle)
    }
}

/// 4×4 transform restricted to the affine case (bottom row 0 0 0 1), which is all a
/// camera pose needs. Stored as a 3×3 block and a translation.
public struct Mat4: Equatable {
    public var r: Mat3
    public var t: Vec3
    public init(r: Mat3, t: Vec3) { self.r = r; self.t = t }
    public static let identity = Mat4(r: .identity, t: .zero)

    /// Sixteen numbers, row-major: translation is elements 3, 7 and 11.
    public init?(rowMajor a: [Double]) {
        guard a.count == 16 else { return nil }
        r = Mat3(a[0], a[1], a[2], a[4], a[5], a[6], a[8], a[9], a[10])
        t = Vec3(a[3], a[7], a[11])
    }
    public var rowMajor: [Double] {
        [r.m00, r.m01, r.m02, t.x,
         r.m10, r.m11, r.m12, t.y,
         r.m20, r.m21, r.m22, t.z,
         0, 0, 0, 1]
    }
    public func transformPoint(_ p: Vec3) -> Vec3 { r * p + t }
    public func transformDirection(_ d: Vec3) -> Vec3 { r * d }
    public static func * (a: Mat4, b: Mat4) -> Mat4 {
        Mat4(r: a.r * b.r, t: a.r * b.t + a.t)
    }
    /// Inverse assuming `r` is a rotation (orthonormal).
    public var inverseRigid: Mat4 {
        let rt = r.transposed
        return Mat4(r: rt, t: -(rt * t))
    }
}

/// Eigen-decomposition of a symmetric 3×3 matrix by cyclic Jacobi rotations.
/// Only the upper triangle is read. Eigenvalues come back ascending, with matching
/// unit eigenvectors.
public func symmetricEigen(_ m: Mat3) -> (values: [Double], vectors: [Vec3]) {
    var a = [[m.m00, m.m01, m.m02], [m.m01, m.m11, m.m12], [m.m02, m.m12, m.m22]]
    var v = [[1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]]
    let scale = abs(a[0][0]) + abs(a[1][1]) + abs(a[2][2]) + abs(a[0][1]) + abs(a[0][2]) + abs(a[1][2])
    if scale > 0 {
        for _ in 0..<60 {
            let off = a[0][1] * a[0][1] + a[0][2] * a[0][2] + a[1][2] * a[1][2]
            if off <= 1e-30 * scale * scale { break }
            for (p, q) in [(0, 1), (0, 2), (1, 2)] {
                let apq = a[p][q]
                if abs(apq) <= 1e-300 { continue }
                let theta = (a[q][q] - a[p][p]) / (2 * apq)
                let t = (theta >= 0 ? 1.0 : -1.0) / (abs(theta) + (theta * theta + 1).squareRoot())
                let c = 1 / (t * t + 1).squareRoot()
                let s = t * c
                for k in 0..<3 {
                    let akp = a[k][p], akq = a[k][q]
                    a[k][p] = c * akp - s * akq
                    a[k][q] = s * akp + c * akq
                }
                for k in 0..<3 {
                    let apk = a[p][k], aqk = a[q][k]
                    a[p][k] = c * apk - s * aqk
                    a[q][k] = s * apk + c * aqk
                }
                for k in 0..<3 {
                    let vkp = v[k][p], vkq = v[k][q]
                    v[k][p] = c * vkp - s * vkq
                    v[k][q] = s * vkp + c * vkq
                }
            }
        }
    }
    let order = [0, 1, 2].sorted { a[$0][$0] < a[$1][$1] }
    return (order.map { a[$0][$0] },
            order.map { Vec3(v[0][$0], v[1][$0], v[2][$0]).normalized })
}

/// Eigen-decomposition of a symmetric n×n matrix (row-major) by cyclic Jacobi
/// rotations. Eigenvalues ascending; `vectors[i]` is the unit eigenvector of `values[i]`.
public func symmetricEigen(_ matrix: [Double], n: Int) -> (values: [Double], vectors: [[Double]]) {
    precondition(matrix.count == n * n)
    var a = matrix
    var v = [Double](repeating: 0, count: n * n)
    for i in 0..<n { v[i * n + i] = 1 }
    var scale = 0.0
    for x in a { scale += abs(x) }
    if scale > 0 && n > 1 {
        for _ in 0..<100 {
            var off = 0.0
            for p in 0..<n { for q in (p + 1)..<n { off += a[p * n + q] * a[p * n + q] } }
            if off <= 1e-30 * scale * scale { break }
            for p in 0..<(n - 1) {
                for q in (p + 1)..<n {
                    let apq = a[p * n + q]
                    if abs(apq) <= 1e-300 { continue }
                    let theta = (a[q * n + q] - a[p * n + p]) / (2 * apq)
                    let t = (theta >= 0 ? 1.0 : -1.0) / (abs(theta) + (theta * theta + 1).squareRoot())
                    let c = 1 / (t * t + 1).squareRoot()
                    let s = t * c
                    for k in 0..<n {
                        let akp = a[k * n + p], akq = a[k * n + q]
                        a[k * n + p] = c * akp - s * akq
                        a[k * n + q] = s * akp + c * akq
                    }
                    for k in 0..<n {
                        let apk = a[p * n + k], aqk = a[q * n + k]
                        a[p * n + k] = c * apk - s * aqk
                        a[q * n + k] = s * apk + c * aqk
                    }
                    for k in 0..<n {
                        let vkp = v[k * n + p], vkq = v[k * n + q]
                        v[k * n + p] = c * vkp - s * vkq
                        v[k * n + q] = s * vkp + c * vkq
                    }
                }
            }
        }
    }
    let order = (0..<n).sorted { a[$0 * n + $0] < a[$1 * n + $1] }
    return (order.map { a[$0 * n + $0] },
            order.map { col in (0..<n).map { v[$0 * n + col] } })
}

/// Solves the dense n×n system `a·x = b` (row-major `a`) by Gaussian elimination with
/// partial pivoting. Returns nil if the matrix is singular to working precision.
public func solveLinearSystem(_ a: [Double], _ b: [Double], n: Int) -> [Double]? {
    precondition(a.count == n * n && b.count == n)
    var m = a
    var x = b
    for col in 0..<n {
        var pivot = col
        var best = abs(m[col * n + col])
        for row in (col + 1)..<max(col + 1, n) where abs(m[row * n + col]) > best {
            best = abs(m[row * n + col]); pivot = row
        }
        if best < 1e-300 || !best.isFinite { return nil }
        if pivot != col {
            for k in 0..<n { m.swapAt(col * n + k, pivot * n + k) }
            x.swapAt(col, pivot)
        }
        let d = m[col * n + col]
        for row in (col + 1)..<max(col + 1, n) {
            let f = m[row * n + col] / d
            if f == 0 { continue }
            for k in col..<n { m[row * n + k] -= f * m[col * n + k] }
            x[row] -= f * x[col]
        }
    }
    for row in stride(from: n - 1, through: 0, by: -1) {
        var s = x[row]
        for k in (row + 1)..<max(row + 1, n) { s -= m[row * n + k] * x[k] }
        x[row] = s / m[row * n + row]
        if !x[row].isFinite { return nil }
    }
    return x
}

/// Any unit vector perpendicular to `n`.
public func anyPerpendicular(to n: Vec3) -> Vec3 {
    let helper = abs(n.x) < 0.9 ? Vec3(1, 0, 0) : Vec3(0, 1, 0)
    return n.cross(helper).normalized
}
