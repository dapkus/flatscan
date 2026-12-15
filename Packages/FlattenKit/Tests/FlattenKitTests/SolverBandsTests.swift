import XCTest
@testable import FlattenKit

/// The mesh's least-squares solver works out J·p and Jᵀ·(J·p) a band at a time on every
/// core, Jᵀ gathered one unknown at a time. It must give the same answer, bit for bit,
/// as the rows scattered one after another.
final class SolverBandsTests: XCTestCase {
    /// Random rows shaped like the mesh's: two to twelve entries, some all zero (so J·p is
    /// zero there), an unknown now and then twice in a row, the odd negative zero.
    private func problem(unknowns n: Int, rows m: Int, seed: UInt64) -> SparseRows {
        var rng = SeededRNG(seed: seed)
        var rows = SparseRows()
        for i in 0..<m {
            let count = Int.random(in: 2...12, using: &rng)
            let zero = i % 37 == 0
            let base = Int.random(in: 0..<n, using: &rng)
            for q in 0..<count {
                // Mostly near one another, as the net's neighbours are; now and then far.
                let c = Int.random(in: 0..<10, using: &rng) == 0 ? Int.random(in: 0..<n, using: &rng)
                    : min(n - 1, base + Int.random(in: 0..<24, using: &rng))
                let v = zero ? (q % 2 == 0 ? 0.0 : -0.0) : Double.random(in: -3...3, using: &rng)
                rows.put(c, v)
                if q == 0, i % 53 == 0 { rows.put(c, Double.random(in: -1...1, using: &rng)) }
            }
            rows.end(i % 41 == 0 ? -0.0 : Double.random(in: -0.01...0.01, using: &rng))
        }
        return rows
    }

    func testSolverIsTheSameAsRowByRow() {
        for (n, m, seed) in [(1, 1, 1 as UInt64), (5, 3, 2), (60, 200, 3), (3 * 900, 4 * 900 + 9 * 900, 4),
                             (3 * 2500, 14 * 2500, 5)] {
            let rows = problem(unknowns: n, rows: m, seed: seed)
            for (damping, steps) in [(1 / (0.002 * 0.002), 60), (1e-6, 200), (0.0, 25)] {
                let a = rows.solve(unknowns: n, damping: damping, steps: steps)
                let b = rows.solveRowByRow(unknowns: n, damping: damping, steps: steps)
                XCTAssertEqual(a.map(\.bitPattern), b.map(\.bitPattern), "n \(n), m \(m), damping \(damping)")
            }
        }
    }

    func testSolverWithNoRowsOrNoUnknowns() {
        XCTAssertEqual(SparseRows().solve(unknowns: 4, damping: 1, steps: 10), [0, 0, 0, 0])
        XCTAssertEqual(SparseRows().solve(unknowns: 0, damping: 1, steps: 10), [])
    }
}

extension SparseRows {
    /// `solve` as it was written before the bands: the rows one after another.
    func solveRowByRow(unknowns n: Int, damping: Double, steps: Int, tolerance: Double = 1e-6) -> [Double] {
        let m = rows
        var x = [Double](repeating: 0, count: n)
        guard m > 0, n > 0 else { return x }
        var diag = [Double](repeating: damping, count: n)
        var g = [Double](repeating: 0, count: n)
        rowStart.withUnsafeBufferPointer { rs in
            col.withUnsafeBufferPointer { cc in
                val.withUnsafeBufferPointer { vv in
                    for i in 0..<m {
                        let r = rhs[i]
                        for e in Int(rs[i])..<Int(rs[i + 1]) {
                            let c = Int(cc[e]), v = vv[e]
                            diag[c] += v * v
                            g[c] -= v * r
                        }
                    }
                }
            }
        }
        var z = [Double](repeating: 0, count: n)
        var p = [Double](repeating: 0, count: n)
        var ap = [Double](repeating: 0, count: n)
        var jp = [Double](repeating: 0, count: m)
        var gz = 0.0
        for c in 0..<n { z[c] = g[c] / diag[c]; p[c] = z[c]; gz += g[c] * z[c] }
        let start = gz
        guard start > 0 else { return x }
        for _ in 0..<steps {
            rowStart.withUnsafeBufferPointer { rs in
                col.withUnsafeBufferPointer { cc in
                    val.withUnsafeBufferPointer { vv in
                        p.withUnsafeBufferPointer { pp in
                            jp.withUnsafeMutableBufferPointer { out in
                                for i in 0..<m {
                                    var acc = 0.0
                                    for e in Int(rs[i])..<Int(rs[i + 1]) { acc += vv[e] * pp[Int(cc[e])] }
                                    out[i] = acc
                                }
                            }
                            ap.withUnsafeMutableBufferPointer { out in
                                for c in 0..<n { out[c] = damping * pp[c] }
                                jp.withUnsafeBufferPointer { jj in
                                    for i in 0..<m {
                                        let a = jj[i]
                                        if a == 0 { continue }
                                        for e in Int(rs[i])..<Int(rs[i + 1]) { out[Int(cc[e])] += vv[e] * a }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            var pap = 0.0
            for c in 0..<n { pap += p[c] * ap[c] }
            guard pap > 0 else { break }
            let alpha = gz / pap
            var next = 0.0
            for c in 0..<n {
                x[c] += alpha * p[c]
                g[c] -= alpha * ap[c]
                z[c] = g[c] / diag[c]
                next += g[c] * z[c]
            }
            if next <= tolerance * tolerance * start { break }
            let beta = next / gz
            gz = next
            for c in 0..<n { p[c] = z[c] + beta * p[c] }
        }
        return x
    }
}
