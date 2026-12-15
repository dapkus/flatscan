import Foundation

/// Luminance of every pixel, and the mean light in a square window round each.
public struct LightMap {
    public let width: Int, height: Int
    public var lum: [Double]
    private var integral: [Double]

    public init(_ image: RGB8Image) {
        width = image.width; height = image.height
        let w = image.width, h = image.height
        var l = [Double](repeating: 0, count: w * h)
        image.pixels.withUnsafeBufferPointer { p in
            l.withUnsafeMutableBufferPointer { l in
                // Each pixel alone: the rows run in bands at once (Flatten.swift).
                concurrentBands(h) { rows in
                    for i in (rows.lowerBound * w)..<(rows.upperBound * w) {
                        l[i] = luma(Double(p[i * 3]), Double(p[i * 3 + 1]), Double(p[i * 3 + 2]))
                    }
                }
            }
        }
        var integ = [Double](repeating: 0, count: (w + 1) * (h + 1))
        for y in 0..<h {
            var row = 0.0
            for x in 0..<w {
                row += l[y * w + x]
                integ[(y + 1) * (w + 1) + x + 1] = integ[y * (w + 1) + x + 1] + row
            }
        }
        lum = l; integral = integ
    }

    public func mean(x: Int, y: Int, radius r: Int) -> Double {
        let x0 = max(0, x - r), x1 = min(width, x + r + 1), y0 = max(0, y - r), y1 = min(height, y + r + 1)
        let w = width + 1
        let sum = integral[y1 * w + x1] - integral[y0 * w + x1] - integral[y1 * w + x0] + integral[y0 * w + x0]
        return sum / Double(max(1, (x1 - x0) * (y1 - y0)))
    }

    /// Bilinear luminance; nil outside.
    public func at(_ x: Double, _ y: Double) -> Double? {
        guard x >= 0, y >= 0, x <= Double(width - 1), y <= Double(height - 1) else { return nil }
        let x0 = min(Int(x), max(0, width - 2)), y0 = min(Int(y), max(0, height - 2))
        let x1 = min(x0 + 1, width - 1), y1 = min(y0 + 1, height - 1)
        let tx = x - Double(x0), ty = y - Double(y0)
        return (lum[y0 * width + x0] * (1 - tx) + lum[y0 * width + x1] * tx) * (1 - ty)
            + (lum[y1 * width + x0] * (1 - tx) + lum[y1 * width + x1] * tx) * ty
    }
}

/// Bare paper's level from a histogram: the first bin of `hist[base ..< base + bins]` by
/// which more than `want` counts have been passed (the last bin if none). With `want` a
/// high share of the count (0.8 to 0.85), print, which is darker, falls below it. The
/// one reading of a level shared by the light evening (`evenShading`,
/// `creasesFromLight`), the seams (SeamLight.swift) and the trim's fill (`paperColour`);
/// each still chooses its own cells, bins and share (see docs/PLAN.md, cleanup).
@inline(__always)
func paperBin<T: BinaryInteger>(_ hist: [T], base: Int, bins: Int, want: Int) -> Int {
    var acc = 0, b = 0
    while b < bins - 1 {
        acc += Int(hist[base + b])
        if acc > want { break }
        b += 1
    }
    return b
}
