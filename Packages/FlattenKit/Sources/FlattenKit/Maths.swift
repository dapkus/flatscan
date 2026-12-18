import PortableMaths

/// The maths functions the pipeline uses, the same on every platform.
///
/// Each one calls the vendored musl routine in PortableMaths (see its README), never
/// the platform's libm: Apple's and glibc's differ in the last bit for all of these,
/// and the pipeline's borderline decisions turn that into different pictures. Call
/// `Maths.sin(x)`, never a bare `sin(x)`; `MathsTests` checks the sources for it.
/// sqrt is exact by IEEE 754 everywhere, so `.squareRoot()` needs no wrapper.
public enum Maths {
    @inline(__always) public static func sin(_ x: Double) -> Double { fk_sin(x) }
    @inline(__always) public static func cos(_ x: Double) -> Double { fk_cos(x) }
    @inline(__always) public static func tan(_ x: Double) -> Double { fk_tan(x) }
    @inline(__always) public static func asin(_ x: Double) -> Double { fk_asin(x) }
    @inline(__always) public static func acos(_ x: Double) -> Double { fk_acos(x) }
    @inline(__always) public static func atan(_ x: Double) -> Double { fk_atan(x) }
    @inline(__always) public static func atan2(_ y: Double, _ x: Double) -> Double { fk_atan2(y, x) }
    @inline(__always) public static func exp(_ x: Double) -> Double { fk_exp(x) }
    @inline(__always) public static func log(_ x: Double) -> Double { fk_log(x) }
    @inline(__always) public static func pow(_ x: Double, _ y: Double) -> Double { fk_pow(x, y) }
    @inline(__always) public static func hypot(_ x: Double, _ y: Double) -> Double { fk_hypot(x, y) }

    // Float: worked in Double by the same routine, then rounded to Float. Named apart
    // (not overloads) to keep long expressions quick to type-check. Used by the edge
    // orientation field in PageEdges.swift.
    @inline(__always) public static func sinf(_ x: Float) -> Float { Float(fk_sin(Double(x))) }
    @inline(__always) public static func cosf(_ x: Float) -> Float { Float(fk_cos(Double(x))) }
    @inline(__always) public static func atan2f(_ y: Float, _ x: Float) -> Float { Float(fk_atan2(Double(y), Double(x))) }
}
