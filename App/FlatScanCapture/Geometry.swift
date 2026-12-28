// simd → capture-format conversions. simd is column-major; the format is
// row-major, so every matrix is transposed on the way out.

import Foundation
import simd

enum Geometry {
    /// 3×3, row-major: fx, 0, cx, 0, fy, cy, 0, 0, 1.
    static func rowMajor(_ m: simd_float3x3) -> [Double] {
        var out: [Double] = []
        out.reserveCapacity(9)
        for row in 0..<3 {
            for column in 0..<3 {
                out.append(Double(m[column][row]))
            }
        }
        return out
    }

    /// 4×4, row-major; translation lands in elements 3, 7 and 11.
    static func rowMajor(_ m: simd_float4x4) -> [Double] {
        var out: [Double] = []
        out.reserveCapacity(16)
        for row in 0..<4 {
            for column in 0..<4 {
                out.append(Double(m[column][row]))
            }
        }
        return out
    }

    /// Back from nine numbers row by row.
    static func matrix3(rowMajor m: [Double]) -> simd_float3x3 {
        var out = simd_float3x3()
        for row in 0..<3 {
            for column in 0..<3 { out[column][row] = Float(m[row * 3 + column]) }
        }
        return out
    }

    /// Back from sixteen numbers row by row.
    static func matrix4(rowMajor m: [Double]) -> simd_float4x4 {
        var out = simd_float4x4()
        for row in 0..<4 {
            for column in 0..<4 { out[column][row] = Float(m[row * 4 + column]) }
        }
        return out
    }

    /// ARKit's camera space is +x right, +y up, +z toward the viewer. The
    /// format's is +x right, +y down, +z forward. A point p in the format's
    /// space is diag(1, −1, −1) · p in ARKit's, so
    /// cameraToWorld = arkitTransform · diag(1, −1, −1, 1).
    static func cameraToWorldRowMajor(arkitTransform: simd_float4x4) -> [Double] {
        let flipYZ = simd_float4x4(diagonal: SIMD4<Float>(1, -1, -1, 1))
        return rowMajor(simd_mul(arkitTransform, flipYZ))
    }
}
