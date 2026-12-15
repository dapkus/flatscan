import Foundation
#if canImport(CoreGraphics)
import CoreGraphics // CGPoint's Equatable, on Apple platforms
#endif

/// Checks on the four corners Vision gives for a page, before they are drawn or
/// believed. Vision's document finder now and then returns corners out of order
/// (a bow tie: two sides cross) or with two corners on top of each other; such a
/// shape is no page, and its area is wrong.
public enum PageQuad {
    /// Whether four corners (in a unit square, in order round the shape) make a
    /// page-like shape: finite, convex with no crossing sides, no side shorter
    /// than `minSide`, no corner nearly straight, and an area of at least
    /// `minArea`.
    public static func isUsable(_ corners: [CGPoint], minSide: CGFloat = 0.02, minArea: CGFloat = 0.005,
                                minSine: CGFloat = 0.1) -> Bool {
        guard corners.count == 4,
              corners.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return false }
        var sign: CGFloat = 0
        for index in 0..<4 {
            let a = corners[index]
            let b = corners[(index + 1) % 4]
            let c = corners[(index + 2) % 4]
            let ab = CGPoint(x: b.x - a.x, y: b.y - a.y)
            let bc = CGPoint(x: c.x - b.x, y: c.y - b.y)
            let lengthAB = (ab.x * ab.x + ab.y * ab.y).squareRoot()
            let lengthBC = (bc.x * bc.x + bc.y * bc.y).squareRoot()
            if lengthAB < minSide { return false }
            // The turn at b: every turn the same way (convex, no crossing),
            // and none nearly straight (a corner fallen onto a side).
            let cross = ab.x * bc.y - ab.y * bc.x
            let sine = cross / max(lengthAB * lengthBC, .leastNonzeroMagnitude)
            if abs(sine) < minSine { return false }
            if sign == 0 {
                sign = cross > 0 ? 1 : -1
            } else if (cross > 0 ? 1 : -1) != sign {
                return false
            }
        }
        return abs(area(corners)) >= minArea
    }

    /// Signed area by the shoelace formula.
    public static func area(_ corners: [CGPoint]) -> CGFloat {
        var twice: CGFloat = 0
        for index in corners.indices {
            let a = corners[index]
            let b = corners[(index + 1) % corners.count]
            twice += a.x * b.y - b.x * a.y
        }
        return twice / 2
    }
}
