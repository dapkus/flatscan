import Foundation

/// Deterministic generator (xoshiro256**, seeded through SplitMix64) so synthetic data
/// and RANSAC give the same answer on every run and platform.
public struct SeededRNG: RandomNumberGenerator {
    private var s0: UInt64, s1: UInt64, s2: UInt64, s3: UInt64
    private var spare: Double?

    public init(seed: UInt64) {
        var z = seed
        func next(_ z: inout UInt64) -> UInt64 {
            z &+= 0x9E37_79B9_7F4A_7C15
            var r = z
            r = (r ^ (r >> 30)) &* 0xBF58_476D_1CE4_E5B9
            r = (r ^ (r >> 27)) &* 0x94D0_49BB_1331_11EB
            return r ^ (r >> 31)
        }
        s0 = next(&z); s1 = next(&z); s2 = next(&z); s3 = next(&z)
    }

    public mutating func next() -> UInt64 {
        let result = ((s1 &* 5) << 7 | (s1 &* 5) >> 57) &* 9
        let t = s1 << 17
        s2 ^= s0; s3 ^= s1; s1 ^= s2; s0 ^= s3
        s2 ^= t
        s3 = (s3 << 45) | (s3 >> 19)
        return result
    }

    /// Uniform in [0, 1).
    public mutating func uniform() -> Double {
        Double(next() >> 11) * (1.0 / 9_007_199_254_740_992.0)
    }

    /// Standard normal (Box–Muller).
    public mutating func gaussian() -> Double {
        if let s = spare { spare = nil; return s }
        var u = uniform()
        if u < 1e-300 { u = 1e-300 }
        let v = uniform()
        let r = (-2 * Maths.log(u)).squareRoot()
        spare = r * Maths.sin(2 * Double.pi * v)
        return r * Maths.cos(2 * Double.pi * v)
    }

    public mutating func int(below n: Int) -> Int {
        Int(next() % UInt64(max(1, n)))
    }
}
