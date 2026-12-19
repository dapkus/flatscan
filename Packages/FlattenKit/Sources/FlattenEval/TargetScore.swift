import Foundation
import FlattenKit

// The yardstick. A printed page of dots at known places (docs/target), scanned and
// flattened, says how good the flattening is: each dot should land where it was printed.
//
//   1. Find the dots in the flattened picture and give each its place in the grid.
//   2. Compare where they are with where they should be, five ways:
//        absolute    against the true grid laid on the picture's own page rectangle
//        similarity  after the best turn, shift and one scale (what is left is shape)
//        homography  after the best projective map: what no flat-page scanner can remove
//        straight    how far each row and column of dots is from a straight line
//        spacing     neighbouring dots against 20 mm: stretch and squeeze, and where
//
// The same score on three pictures of one capture (flattened, single plane, photo only)
// says what depth unfolding buys.

// MARK: - The target

/// The printed target: US Letter, black dots 3 mm across on a 20 mm pitch, 10 across by
/// 13 down, centred on the page. A ring round the top-left dot and a square round the
/// top-right one say which way up it is. Between dot rows a hairline and a row of small
/// text; between dot columns a pale line. Millimetres from the page's top-left corner.
public enum TargetGeometry {
    public static let pageWidth = 215.9
    public static let pageHeight = 279.4
    public static let pitch = 20.0
    public static let columns = 10
    public static let rows = 13
    public static let dotRadius = 1.5
    public static let firstX = (pageWidth - Double(columns - 1) * pitch) / 2    // 17.95
    public static let firstY = (pageHeight - Double(rows - 1) * pitch) / 2      // 19.7
    /// Radius of the ring, and half the side of the square, round the two top corner dots.
    public static let markRadius = 4.0
    public static let markLineWidth = 0.508
    public static let dotCount = columns * rows

    public static func dot(_ i: Int, _ j: Int) -> Vec2 {
        Vec2(firstX + Double(i) * pitch, firstY + Double(j) * pitch)
    }

    /// Ink density 0…1 at a point of the page. Edges are softened over `soft` mm, so a
    /// picture sampled from this is not jagged.
    public static func ink(x: Double, y: Double, soft: Double = 0.12) -> Double {
        func edge(_ d: Double) -> Double { max(0, min(1, 0.5 - d / soft)) }   // d < 0 inside
        guard x >= 0, y >= 0, x <= pageWidth, y <= pageHeight else { return 0 }
        var ink = 0.0
        // Dots.
        let fi = ((x - firstX) / pitch).rounded(), fj = ((y - firstY) / pitch).rounded()
        if fi >= 0, fi <= Double(columns - 1), fj >= 0, fj <= Double(rows - 1) {
            let dx = x - (firstX + fi * pitch), dy = y - (firstY + fj * pitch)
            let r = (dx * dx + dy * dy).squareRoot()
            ink = max(ink, edge(r - dotRadius))
            if fj == 0, fi == 0 {
                ink = max(ink, edge(abs(r - markRadius) - markLineWidth / 2))
            } else if fj == 0, fi == Double(columns - 1) {
                let d = max(abs(dx), abs(dy))
                ink = max(ink, edge(abs(d - markRadius) - markLineWidth / 2))
            }
        }
        let x1 = firstX + Double(columns - 1) * pitch, y1 = firstY + Double(rows - 1) * pitch
        // Hairlines half way between dot rows, and small text under each.
        let rj = ((y - firstY) / pitch - 0.5).rounded()
        if rj >= 0, rj <= Double(rows - 2), x >= firstX, x <= x1 {
            let ly = firstY + (rj + 0.5) * pitch
            ink = max(ink, edge(abs(y - ly) - 0.085))
            ink = max(ink, text(x: x - firstX - 2, y: y - ly - 1.9, length: 128, row: Int(rj)))
        }
        // Pale lines half way between dot columns.
        let ci = ((x - firstX) / pitch - 0.5).rounded()
        if ci >= 0, ci <= Double(columns - 2), y >= firstY, y <= y1 {
            let lx = firstX + (ci + 0.5) * pitch
            ink = max(ink, 0.37 * edge(abs(x - lx) - 0.045))
        }
        // Header and footer text.
        ink = max(ink, text(x: x - firstX - 8, y: y - 4.9, length: 170, row: 101))
        ink = max(ink, text(x: x - firstX - 8, y: y - (pageHeight - 7.1), length: 105, row: 102))
        return ink
    }

    /// Stand-in for a row of small print: strokes about 0.3 mm thick in a band 2 mm
    /// tall, in "words". `x`, `y` are from the row's left end and its middle.
    static func text(x: Double, y: Double, length: Double, row: Int) -> Double {
        guard x >= 0, x <= length, abs(y) <= 1.0 else { return 0 }
        let cell = Int(x / 1.3)
        var h = UInt64(bitPattern: Int64(cell &* 7919 &+ row &* 104_729 &+ 12_345))
        h = (h ^ (h >> 13)) &* 0x9E37_79B9_7F4A_7C15
        h ^= h >> 29
        if cell > 0, (h >> 8) % 6 == 0 { return 0 }          // a space between words
        let fx = x - Double(cell) * 1.3
        let kind = (h >> 16) % 3
        // An upright stroke, and a bar at the top, middle or bottom.
        var ink = 0.0
        if abs(fx - 0.3) < 0.16 { ink = 1 }
        let barY = kind == 0 ? -0.8 : (kind == 1 ? 0.0 : 0.8)
        if fx < 1.0, abs(y - barY) < 0.16 { ink = 1 }
        if abs(fx - 0.85) < 0.16, y > -0.3 { ink = 1 }
        return ink
    }

    /// The target as a picture at `dpi`, the page filling it. `turns` quarter turns
    /// clockwise.
    public static func render(dpi: Double, paper: UInt8 = 240, inkLevel: UInt8 = 28) -> RGB8Image {
        let ppm = dpi / 25.4
        let w = Int((pageWidth * ppm).rounded()), h = Int((pageHeight * ppm).rounded())
        var img = RGB8Image(width: w, height: h, fill: (paper, paper, paper))
        let sub = [0.25, 0.75]
        img.pixels.withUnsafeMutableBufferPointer { p in
            for y in 0..<h {
                for x in 0..<w {
                    var a = 0.0
                    for sy in sub { for sx in sub {
                        a += ink(x: (Double(x) + sx) / ppm, y: (Double(y) + sy) / ppm, soft: 0.5 / ppm)
                    } }
                    a /= 4
                    let v = UInt8((Double(paper) + (Double(inkLevel) - Double(paper)) * a).rounded())
                    let i = (y * w + x) * 3
                    p[i] = v; p[i + 1] = v; p[i + 2] = v
                }
            }
        }
        return img
    }
}

// MARK: - Results

public struct ScoreStats: Codable, Equatable {
    public var rms = 0.0
    public var median = 0.0
    public var max = 0.0
    public var count = 0

    init(_ values: [Double]) {
        count = values.count
        guard !values.isEmpty else { return }
        rms = (values.reduce(0) { $0 + $1 * $1 } / Double(values.count)).squareRoot()
        let s = values.sorted()
        median = s.count % 2 == 1 ? s[s.count / 2] : 0.5 * (s[s.count / 2 - 1] + s[s.count / 2])
        max = s[s.count - 1]
    }
    var words: String { String(format: "%.2f / %.2f / %.2f", rms, median, max) }
}

/// How straight the rows, or the columns, of dots are.
public struct StraightnessStats: Codable, Equatable {
    /// RMS over all the dots of their distance from their own line's best straight fit.
    public var rms = 0.0
    /// The worst single line's RMS, and which line (row or column index).
    public var worstLineRms = 0.0
    public var worstLine = -1
    public var max = 0.0
    public var lines = 0
}

/// Distances between neighbouring dots along one axis of the grid, against 20 mm.
public struct SpacingStats: Codable, Equatable {
    public var mean = 0.0
    public var sd = 0.0
    public var min = 0.0
    public var max = 0.0
    /// The widest and the narrowest gap, percent over or under 20 mm, and the grid
    /// index (i, j) of the first of the two dots.
    public var worstStretchPercent = 0.0
    public var worstStretchAt: [Int] = []
    public var worstSqueezePercent = 0.0
    public var worstSqueezeAt: [Int] = []
    public var count = 0
}

public struct TargetDot: Codable, Equatable {
    /// Place in the grid: column 0…9 from the page's left, row 0…12 from its top.
    public var i: Int
    public var j: Int
    /// Where it was found, pixels of the picture.
    public var x: Double
    public var y: Double
    /// What is left after the best projective fit, millimetres, in the page's own axes.
    public var residualX = 0.0
    public var residualY = 0.0
}

public struct TargetScore: Codable, Equatable {
    public var dotsFound = 0
    public var dotsExpected = TargetGeometry.dotCount
    public var mmPerPixel = 0.0
    /// Quarter turns clockwise by which the picture shows the page turned.
    public var quarterTurns = 0
    /// False when neither the ring nor the square was clear: the page may be upside
    /// down in the picture. The numbers do not depend on it (the grid is the same
    /// either way up); the grid indices do.
    public var orientationCertain = false
    /// Against the true grid laid on the picture's middle. When the page does not fill
    /// the picture (`absoluteAnchored` false) the mean shift is taken out first.
    public var absolute = ScoreStats([])
    public var absoluteAnchored = true
    /// After the best turn, shift and uniform scale.
    public var similarity = ScoreStats([])
    /// The picture's size against the truth: 1.03 means everything is 3% too big.
    public var scale = 1.0
    /// The size the sheet was printed at, as given by the caller (1 is true size;
    /// 0.954 when "fit to page" shrank it). Every millimetre here is measured against
    /// the sheet at that size.
    public var printScale = 1.0
    /// The picture's size against a true-size sheet: `scale × printScale`. If the
    /// picture's own scale can be trusted (depth gives it), this is a measure of the
    /// printer's scale, to hold against the ruler's reading of the scale bars.
    public var sizeAgainstTrueSheet: Double { scale * printScale }
    public var rotationDeg = 0.0
    /// After the best projective map (what a flat-page scanner could reach).
    public var homography = ScoreStats([])
    /// Rows run across the page (as lines of print do), columns down it.
    public var rowStraightness = StraightnessStats()
    public var columnStraightness = StraightnessStats()
    /// Neighbours along a row (across the page) and along a column (down it).
    public var spacingAcross = SpacingStats()
    public var spacingDown = SpacingStats()
    public var dots: [TargetDot] = []

    public var plainWords: String {
        var p: [String] = []
        p.append("\(dotsFound) of \(dotsExpected) dots found")
        p.append("off " + absolute.words + " mm as it lies" + (absoluteAnchored ? "" : " (shift taken out)"))
        p.append(String(format: "%@ mm after turn, shift and scale (picture %.1f%% %@)", similarity.words,
                        abs(scale - 1) * 100, scale >= 1 ? "too big" : "too small"))
        if printScale != 1 {
            p.append(String(format: "sheet taken as printed at %.1f%%; against a true-size sheet the picture is %.1f%%",
                            printScale * 100, sizeAgainstTrueSheet * 100))
        } else if abs(scale - 1) > 0.015 {
            p.append(String(format: "if the picture's scale is right the sheet was printed at %.1f%%: measure its scale bars and give --print-scale",
                            scale * 100))
        }
        p.append("\(homography.words) mm after the best flat-page correction")
        p.append(String(format: "rows bend %.2f mm, columns %.2f mm", rowStraightness.rms, columnStraightness.rms))
        p.append(String(format: "gaps %.1f%% to %+.1f%% across, %.1f%% to %+.1f%% down",
                        spacingAcross.worstSqueezePercent, spacingAcross.worstStretchPercent,
                        spacingDown.worstSqueezePercent, spacingDown.worstStretchPercent))
        return p.joined(separator: "; ") + " (RMS / median / max)"
    }
}

public struct TargetScoreOptions {
    /// A pixel is ink when darker than this share of the light around it.
    public var darkShare = 0.62
    /// Fewest dots that make a score.
    public var minDots = 12
    /// The size the sheet was printed at: the ruler's reading of a scale bar over its
    /// nominal length (200 mm bar reading 190.8 mm: 0.954). The grid is taken to be
    /// that much smaller or larger, about the page's middle.
    public var printScale = 1.0
    public init() {}
}

// MARK: - Small numerics

/// A 3 × 3 projective map, row by row.
struct Projective {
    var h: [Double]
    func apply(_ p: Vec2) -> Vec2 {
        let w = h[6] * p.x + h[7] * p.y + h[8]
        return Vec2((h[0] * p.x + h[1] * p.y + h[2]) / w, (h[3] * p.x + h[4] * p.y + h[5]) / w)
    }

    /// Least-squares fit of `from` onto `to` (four points or more).
    static func fit(from a: [Vec2], to b: [Vec2]) -> Projective? {
        guard a.count == b.count, a.count >= 4 else { return nil }
        // Work in coordinates centred and scaled, for a well-conditioned solve.
        func norm(_ p: [Vec2]) -> (c: Vec2, s: Double) {
            let n = Double(p.count)
            let c = Vec2(p.reduce(0) { $0 + $1.x } / n, p.reduce(0) { $0 + $1.y } / n)
            let d = p.reduce(0) { $0 + (($1.x - c.x) * ($1.x - c.x) + ($1.y - c.y) * ($1.y - c.y)).squareRoot() } / n
            return (c, d > 0 ? 1.4142 / d : 1)
        }
        let na = norm(a), nb = norm(b)
        let p = a.map { Vec2(($0.x - na.c.x) * na.s, ($0.y - na.c.y) * na.s) }
        let q = b.map { Vec2(($0.x - nb.c.x) * nb.s, ($0.y - nb.c.y) * nb.s) }
        // Linear start with h8 = 1.
        var ata = [Double](repeating: 0, count: 64), atb = [Double](repeating: 0, count: 8)
        func add(_ row: [Double], _ rhs: Double) {
            for i in 0..<8 where row[i] != 0 {
                atb[i] += row[i] * rhs
                for j in 0..<8 { ata[i * 8 + j] += row[i] * row[j] }
            }
        }
        for (s, d) in zip(p, q) {
            add([s.x, s.y, 1, 0, 0, 0, -d.x * s.x, -d.x * s.y], d.x)
            add([0, 0, 0, s.x, s.y, 1, -d.y * s.x, -d.y * s.y], d.y)
        }
        guard var h = solveLinearSystem(ata, atb, n: 8) else { return nil }
        // A few Gauss–Newton steps on the true distances.
        for _ in 0..<4 {
            ata = [Double](repeating: 0, count: 64); atb = [Double](repeating: 0, count: 8)
            for (s, d) in zip(p, q) {
                let w = h[6] * s.x + h[7] * s.y + 1
                let x = (h[0] * s.x + h[1] * s.y + h[2]) / w, y = (h[3] * s.x + h[4] * s.y + h[5]) / w
                add([s.x / w, s.y / w, 1 / w, 0, 0, 0, -x * s.x / w, -x * s.y / w], d.x - x)
                add([0, 0, 0, s.x / w, s.y / w, 1 / w, -y * s.x / w, -y * s.y / w], d.y - y)
            }
            for i in 0..<8 { ata[i * 8 + i] *= 1 + 1e-9 }
            guard let step = solveLinearSystem(ata, atb, n: 8) else { break }
            for i in 0..<8 { h[i] += step[i] }
        }
        // Undo the scaling: H = Tb⁻¹ · Hn · Ta.
        let hn = [h[0], h[1], h[2], h[3], h[4], h[5], h[6], h[7], 1]
        let ta = [na.s, 0, -na.s * na.c.x, 0, na.s, -na.s * na.c.y, 0, 0, 1]
        let tbi = [1 / nb.s, 0, nb.c.x, 0, 1 / nb.s, nb.c.y, 0, 0, 1]
        func mul(_ a: [Double], _ b: [Double]) -> [Double] {
            var o = [Double](repeating: 0, count: 9)
            for r in 0..<3 { for c in 0..<3 { for k in 0..<3 { o[r * 3 + c] += a[r * 3 + k] * b[k * 3 + c] } } }
            return o
        }
        return Projective(h: mul(tbi, mul(hn, ta)))
    }
}

/// Best turn, shift and uniform scale taking `a` onto `b`: b ≈ s·R·a + t.
func fitSimilarity(from a: [Vec2], to b: [Vec2]) -> (scale: Double, angle: Double, apply: (Vec2) -> Vec2)? {
    guard a.count == b.count, a.count >= 2 else { return nil }
    let n = Double(a.count)
    let ca = Vec2(a.reduce(0) { $0 + $1.x } / n, a.reduce(0) { $0 + $1.y } / n)
    let cb = Vec2(b.reduce(0) { $0 + $1.x } / n, b.reduce(0) { $0 + $1.y } / n)
    var sxx = 0.0, sxy = 0.0, saa = 0.0
    for (p, q) in zip(a, b) {
        let px = p.x - ca.x, py = p.y - ca.y, qx = q.x - cb.x, qy = q.y - cb.y
        sxx += px * qx + py * qy
        sxy += px * qy - py * qx
        saa += px * px + py * py
    }
    guard saa > 0 else { return nil }
    let angle = Maths.atan2(sxy, sxx)
    let scale = (sxx * sxx + sxy * sxy).squareRoot() / saa
    let c = Maths.cos(angle) * scale, s = Maths.sin(angle) * scale
    return (scale, angle, { p in
        let x = p.x - ca.x, y = p.y - ca.y
        return Vec2(c * x - s * y + cb.x, s * x + c * y + cb.y)
    })
}

// MARK: - Finding the dots

/// Centres of the round dark blobs of a dot's size, pixels, to a fraction of a pixel.
func findDotCentres(_ light: LightMap, mmPerPixel: Double, options: TargetScoreOptions) -> [Vec2] {
    let w = light.width, h = light.height
    let ppm = 1 / mmPerPixel
    let window = max(3, Int((6 * ppm).rounded()))
    // Ink: darker than a share of the light around.
    var dark = [Bool](repeating: false, count: w * h)
    // The local mean costs four lookups; take it on a coarse lattice and reuse.
    let step = max(1, Int(ppm / 2))
    let gw = (w + step - 1) / step, gh = (h + step - 1) / step
    var local = [Double](repeating: 0, count: gw * gh)
    for gy in 0..<gh { for gx in 0..<gw {
        local[gy * gw + gx] = light.mean(x: min(w - 1, gx * step + step / 2), y: min(h - 1, gy * step + step / 2), radius: window)
    } }
    for y in 0..<h {
        let gy = y / step
        for x in 0..<w where light.lum[y * w + x] < options.darkShare * local[gy * gw + x / step] {
            dark[y * w + x] = true
        }
    }
    // Blobs of ink, by flood fill.
    let dotArea = Double.pi * TargetGeometry.dotRadius * TargetGeometry.dotRadius * ppm * ppm
    let minSide = 2.0 * ppm, maxSide = 4.6 * ppm
    var seen = [Bool](repeating: false, count: w * h)
    var stack: [Int] = []
    var centres: [Vec2] = []
    for start in 0..<(w * h) where dark[start] && !seen[start] {
        stack.removeAll(keepingCapacity: true)
        stack.append(start); seen[start] = true
        var n = 0, sx = 0.0, sy = 0.0, sxx = 0.0, syy = 0.0, sxy = 0.0
        var x0 = w, x1 = -1, y0 = h, y1 = -1
        var tooBig = false
        while let p = stack.popLast() {
            let x = p % w, y = p / w
            n += 1; sx += Double(x); sy += Double(y)
            sxx += Double(x * x); syy += Double(y * y); sxy += Double(x * y)
            x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
            if Double(n) > 4 * dotArea { tooBig = true }
            for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                let nx = x + dx, ny = y + dy
                guard nx >= 0, ny >= 0, nx < w, ny < h else { continue }
                let q = ny * w + nx
                if dark[q] && !seen[q] { seen[q] = true; stack.append(q) }
            }
        }
        if tooBig { continue }
        let bw = Double(x1 - x0 + 1), bh = Double(y1 - y0 + 1)
        guard Double(n) >= 0.5 * dotArea, Double(n) <= 1.8 * dotArea,
              bw >= minSide, bh >= minSide, bw <= maxSide, bh <= maxSide,
              max(bw, bh) <= 1.4 * min(bw, bh) else { continue }
        // Round and solid: a disc's area is 4π times the root of its second moments'
        // determinant, and nothing else of that area is as compact. Letters are not.
        let mx = sx / Double(n), my = sy / Double(n)
        let vxx = sxx / Double(n) - mx * mx + 1.0 / 12, vyy = syy / Double(n) - my * my + 1.0 / 12
        let vxy = sxy / Double(n) - mx * my
        let det = vxx * vyy - vxy * vxy
        guard det > 0, Double(n) >= 0.9 * 4 * Double.pi * det.squareRoot() else { continue }
        let tr = vxx + vyy, disc = max(0, tr * tr / 4 - det).squareRoot()
        guard tr / 2 + disc <= 1.6 * (tr / 2 - disc) else { continue }
        // The centre, weighted by how dark each pixel is, within the dot's own circle.
        var c = Vec2(sx / Double(n), sy / Double(n))
        let reach = 2.3 * ppm
        let bg = light.mean(x: Int(c.x), y: Int(c.y), radius: window) * 1.04
        var lowest = 255.0
        for y in y0...y1 { for x in x0...x1 { lowest = min(lowest, light.lum[y * w + x]) } }
        let cut = bg - 0.2 * (bg - lowest)
        for _ in 0..<2 {
            var ws = 0.0, wx = 0.0, wy = 0.0
            let ax = max(0, Int(c.x - reach)), bx = min(w - 1, Int(c.x + reach) + 1)
            let ay = max(0, Int(c.y - reach)), by = min(h - 1, Int(c.y + reach) + 1)
            for y in ay...by { for x in ax...bx {
                let dx = Double(x) - c.x, dy = Double(y) - c.y
                guard dx * dx + dy * dy <= reach * reach else { continue }
                let wt = cut - light.lum[y * w + x]
                if wt > 0 { ws += wt; wx += wt * Double(x); wy += wt * Double(y) }
            } }
            if ws > 0 { c = Vec2(wx / ws, wy / ws) }
        }
        centres.append(c)
    }
    return centres
}

/// Gives each dot centre whole-number lattice coordinates (a along the picture's x,
/// b along its y), following the grid from dot to dot so that it may bend.
func assignLattice(_ pts: [Vec2], pitch: Double, centre: Vec2) -> [(a: Int, b: Int, p: Vec2)] {
    guard pts.count >= 4 else { return [] }
    let lo = 0.6 * pitch, hi = 1.4 * pitch
    func neighbour(of k: Int, alongX: Bool) -> Vec2? {
        var best: Vec2?, bestLen = Double.infinity
        for (m, q) in pts.enumerated() where m != k {
            var d = Vec2(q.x - pts[k].x, q.y - pts[k].y)
            let len = (d.x * d.x + d.y * d.y).squareRoot()
            guard len >= lo, len <= hi, len < bestLen else { continue }
            if alongX { guard abs(d.x) > 1.5 * abs(d.y) else { continue }; if d.x < 0 { d = Vec2(-d.x, -d.y) } }
            else { guard abs(d.y) > 1.5 * abs(d.x) else { continue }; if d.y < 0 { d = Vec2(-d.x, -d.y) } }
            best = d; bestLen = len
        }
        return best
    }
    // Start from the dot nearest the middle that has a neighbour each way.
    let order = pts.indices.sorted {
        let a = pts[$0], b = pts[$1]
        return (a.x - centre.x) * (a.x - centre.x) + (a.y - centre.y) * (a.y - centre.y)
            < (b.x - centre.x) * (b.x - centre.x) + (b.y - centre.y) * (b.y - centre.y)
    }
    // The grid's two steps: the median of every dot's step to its nearest neighbour each
    // way. One stray blob beside the starting dot must not set them.
    func median(_ v: [Double]) -> Double { let s = v.sorted(); return s[s.count / 2] }
    var us: [Vec2] = [], vs: [Vec2] = []
    for k in pts.indices {
        if let u = neighbour(of: k, alongX: true) { us.append(u) }
        if let v = neighbour(of: k, alongX: false) { vs.append(v) }
    }
    guard us.count >= 3, vs.count >= 3 else { return [] }
    let u0 = Vec2(median(us.map { $0.x }), median(us.map { $0.y })), v0 = Vec2(median(vs.map { $0.x }), median(vs.map { $0.y }))
    var seed = -1
    for k in order {
        guard let u = neighbour(of: k, alongX: true), let v = neighbour(of: k, alongX: false) else { continue }
        if Maths.hypot(u.x - u0.x, u.y - u0.y) < 0.15 * pitch, Maths.hypot(v.x - v0.x, v.y - v0.y) < 0.15 * pitch { seed = k; break }
    }
    guard seed >= 0 else { return [] }

    struct Node { var a: Int, b: Int, u: Vec2, v: Vec2 }
    var node = [Node?](repeating: nil, count: pts.count)
    var taken: [Int: Int] = [:]                       // a·1000 + b → point
    func key(_ a: Int, _ b: Int) -> Int { a * 1000 + b }
    node[seed] = Node(a: 0, b: 0, u: u0, v: v0); taken[key(0, 0)] = seed
    var queue = [seed], head = 0
    let tol = 0.3 * pitch
    func nearestFree(to q: Vec2, within r: Double) -> Int? {
        var best = -1, bestD = r * r
        for (m, p) in pts.enumerated() where node[m] == nil {
            let d = (p.x - q.x) * (p.x - q.x) + (p.y - q.y) * (p.y - q.y)
            if d < bestD { bestD = d; best = m }
        }
        return best >= 0 ? best : nil
    }
    while head < queue.count {
        let k = queue[head]; head += 1
        guard let n = node[k] else { continue }
        let p = pts[k]
        for (da, db) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
            let a = n.a + da, b = n.b + db
            guard taken[key(a, b)] == nil else { continue }
            let stepV = da != 0 ? Vec2(n.u.x * Double(da), n.u.y * Double(da)) : Vec2(n.v.x * Double(db), n.v.y * Double(db))
            guard let m = nearestFree(to: Vec2(p.x + stepV.x, p.y + stepV.y), within: tol) else { continue }
            let got = Vec2(pts[m].x - p.x, pts[m].y - p.y)
            var next = Node(a: a, b: b, u: n.u, v: n.v)
            // Carry the step as found, half and half with the old one: the grid may bend.
            if da != 0 { next.u = Vec2(0.5 * (n.u.x + got.x * Double(da)), 0.5 * (n.u.y + got.y * Double(da))) }
            else { next.v = Vec2(0.5 * (n.v.x + got.x * Double(db)), 0.5 * (n.v.y + got.y * Double(db))) }
            node[m] = next; taken[key(a, b)] = m; queue.append(m)
        }
    }
    // Dots cut off from the rest by a gap: place each from its nearest placed dot.
    var changed = true
    while changed {
        changed = false
        for (m, p) in pts.enumerated() where node[m] == nil {
            var best = -1, bestD = Double.infinity
            for (k, q) in pts.enumerated() where node[k] != nil {
                let d = (p.x - q.x) * (p.x - q.x) + (p.y - q.y) * (p.y - q.y)
                if d < bestD { bestD = d; best = k }
            }
            guard best >= 0, let n = node[best], bestD <= (3.6 * pitch) * (3.6 * pitch) else { continue }
            let d = Vec2(p.x - pts[best].x, p.y - pts[best].y)
            let det = n.u.x * n.v.y - n.u.y * n.v.x
            guard abs(det) > 1e-9 else { continue }
            let fa = (d.x * n.v.y - d.y * n.v.x) / det, fb = (n.u.x * d.y - n.u.y * d.x) / det
            let ra = fa.rounded(), rb = fb.rounded()
            let off = Vec2((fa - ra) * n.u.x + (fb - rb) * n.v.x, (fa - ra) * n.u.y + (fb - rb) * n.v.y)
            let steps = abs(ra) + abs(rb)
            guard steps >= 1, (off.x * off.x + off.y * off.y).squareRoot() <= tol * min(1.5, 0.75 + 0.25 * steps) else { continue }
            let a = n.a + Int(ra), b = n.b + Int(rb)
            guard taken[key(a, b)] == nil else { continue }
            node[m] = Node(a: a, b: b, u: n.u, v: n.v); taken[key(a, b)] = m
            changed = true
        }
    }
    return pts.indices.compactMap { k in node[k].map { ($0.a, $0.b, pts[k]) } }
}

// MARK: - The score

/// Scores a picture of the target. `mmPerPixel` is the picture's stated scale.
/// `pageFillsPicture` says the picture is the page and no more (a flattened picture
/// whose page was found); otherwise the picture's middle means nothing and the absolute
/// score has its mean shift taken out. Nil when too few dots are found to place the grid.
public func scoreTarget(_ image: RGB8Image, mmPerPixel: Double, pageFillsPicture: Bool = true,
                        options: TargetScoreOptions = TargetScoreOptions()) -> TargetScore? {
    let f = options.printScale
    guard f > 0, f != 1 else { return scoreTrueSizeTarget(image, mmPerPixel: mmPerPixel, pageFillsPicture: pageFillsPicture, options: options) }
    // A sheet printed at f, seen at m mm a pixel, is the true-size sheet seen at m / f:
    // score that, then put every length back into real millimetres.
    guard var s = scoreTrueSizeTarget(image, mmPerPixel: mmPerPixel / f, pageFillsPicture: pageFillsPicture, options: options) else { return nil }
    func back(_ v: inout ScoreStats) { v.rms *= f; v.median *= f; v.max *= f }
    func back(_ v: inout StraightnessStats) { v.rms *= f; v.worstLineRms *= f; v.max *= f }
    func back(_ v: inout SpacingStats) { v.mean *= f; v.sd *= f; v.min *= f; v.max *= f }
    back(&s.absolute); back(&s.similarity); back(&s.homography)
    back(&s.rowStraightness); back(&s.columnStraightness)
    back(&s.spacingAcross); back(&s.spacingDown)
    for k in s.dots.indices { s.dots[k].residualX *= f; s.dots[k].residualY *= f }
    s.mmPerPixel = mmPerPixel
    s.printScale = f
    return s
}

/// The score against the sheet at its true size.
func scoreTrueSizeTarget(_ image: RGB8Image, mmPerPixel: Double, pageFillsPicture: Bool,
                         options: TargetScoreOptions) -> TargetScore? {
    guard mmPerPixel > 0, image.width > 8, image.height > 8 else { return nil }
    typealias G = TargetGeometry
    let light = LightMap(image)
    let centres = findDotCentres(light, mmPerPixel: mmPerPixel, options: options)
    let pitchPx = G.pitch / mmPerPixel
    let mid = Vec2(Double(image.width - 1) / 2, Double(image.height - 1) / 2)
    var lattice = assignLattice(centres, pitch: pitchPx, centre: mid)
    guard lattice.count >= options.minDots else { return nil }

    // The grid is 10 by 13 one way or 13 by 10 the other. Rows or columns that stick
    // out beyond that are not dots: drop the thinner end until it fits.
    func range() -> (a0: Int, a1: Int, b0: Int, b1: Int) {
        (lattice.map { $0.a }.min()!, lattice.map { $0.a }.max()!, lattice.map { $0.b }.min()!, lattice.map { $0.b }.max()!)
    }
    func fits(_ r: (a0: Int, a1: Int, b0: Int, b1: Int)) -> (even: Bool, odd: Bool) {
        let na = r.a1 - r.a0 + 1, nb = r.b1 - r.b0 + 1
        return (na <= G.columns && nb <= G.rows, na <= G.rows && nb <= G.columns)
    }
    var r = range()
    var guardCount = 0
    while !fits(r).even && !fits(r).odd && guardCount < 40 {
        guardCount += 1
        let na = r.a1 - r.a0 + 1, nb = r.b1 - r.b0 + 1
        if na > G.rows || (na > G.columns && nb <= G.rows && na - G.columns >= nb - G.columns) || nb <= G.columns {
            let lowN = lattice.filter { $0.a == r.a0 }.count, highN = lattice.filter { $0.a == r.a1 }.count
            lattice.removeAll { $0.a == (lowN <= highN ? r.a0 : r.a1) }
        } else {
            let lowN = lattice.filter { $0.b == r.b0 }.count, highN = lattice.filter { $0.b == r.b1 }.count
            lattice.removeAll { $0.b == (lowN <= highN ? r.b0 : r.b1) }
        }
        guard lattice.count >= options.minDots else { return nil }
        r = range()
    }
    let fit = fits(r)
    guard fit.even || fit.odd else { return nil }
    let upright = fit.even && fit.odd ? image.width <= image.height : fit.even
    let nA = upright ? G.columns : G.rows, nB = upright ? G.rows : G.columns

    // Where the picture's stated scale and middle put lattice point (a′, b′), mm.
    let picMid = Vec2(Double(image.width) * mmPerPixel / 2, Double(image.height) * mmPerPixel / 2)
    func mm(_ p: Vec2) -> Vec2 { Vec2((p.x + 0.5) * mmPerPixel, (p.y + 0.5) * mmPerPixel) }
    func relTruth(_ a: Int, _ b: Int) -> Vec2 {
        Vec2((Double(a) - Double(nA - 1) / 2) * G.pitch, (Double(b) - Double(nB - 1) / 2) * G.pitch)
    }
    // When dots are missing at an end, which end? Take the shift that best agrees with
    // the picture's middle (or, when that means nothing, centres the dots found).
    func bestShift(low: Int, high: Int, full: Int, alongA: Bool) -> Int {
        let n = high - low + 1
        guard n < full else { return low }
        let candidates = Array((high - (full - 1))...low)
        guard pageFillsPicture else { return candidates[candidates.count / 2] }
        var best = low, bestErr = Double.infinity
        for c in candidates {
            var errs: [Double] = []
            for d in lattice {
                let f = mm(d.p)
                let t = alongA ? picMid.x + (Double(d.a - c) - Double(full - 1) / 2) * G.pitch
                               : picMid.y + (Double(d.b - c) - Double(full - 1) / 2) * G.pitch
                errs.append(abs((alongA ? f.x : f.y) - t))
            }
            errs.sort()
            let m = errs[errs.count / 2]
            if m < bestErr { bestErr = m; best = c }
        }
        return best
    }
    let a0 = bestShift(low: r.a0, high: r.a1, full: nA, alongA: true)
    let b0 = bestShift(low: r.b0, high: r.b1, full: nB, alongA: false)

    let found = lattice.map { mm($0.p) }
    let truthRel = lattice.map { relTruth($0.a - a0, $0.b - b0) }

    // Which way up: look for the ring and the square round the corner dots.
    // Grid index of lattice point (a′, b′) for a page shown turned q quarter turns clockwise.
    func grid(_ a: Int, _ b: Int, _ q: Int) -> (i: Int, j: Int) {
        switch q {
        case 0: return (a, b)
        case 1: return (b, G.rows - 1 - a)
        case 2: return (G.columns - 1 - a, G.rows - 1 - b)
        default: return (G.columns - 1 - b, a)
        }
    }
    let toPicture = Projective.fit(from: truthRel, to: lattice.map { $0.p })   // truth (mm about the middle) → pixels
    var pixelAt: [Int: Vec2] = [:]
    for d in lattice { pixelAt[(d.a - a0) * 100 + d.b - b0] = d.p }
    /// Where a point `dx`, `dy` millimetres from grid point (a, b) lies in the picture:
    /// by the dot itself and its neighbours when they were found (the page may be bent
    /// there), else by the best projective fit.
    func placer(_ a: Int, _ b: Int) -> ((Double, Double) -> Vec2)? {
        if let p = pixelAt[a * 100 + b],
           let pa = pixelAt[(a + 1) * 100 + b] ?? pixelAt[(a - 1) * 100 + b].map({ Vec2(2 * p.x - $0.x, 2 * p.y - $0.y) }),
           let pb = pixelAt[a * 100 + b + 1] ?? pixelAt[a * 100 + b - 1].map({ Vec2(2 * p.x - $0.x, 2 * p.y - $0.y) }) {
            let ua = Vec2((pa.x - p.x) / G.pitch, (pa.y - p.y) / G.pitch), ub = Vec2((pb.x - p.x) / G.pitch, (pb.y - p.y) / G.pitch)
            return { dx, dy in Vec2(p.x + dx * ua.x + dy * ub.x, p.y + dx * ua.y + dy * ub.y) }
        }
        guard let h = toPicture else { return nil }
        let c = relTruth(a, b)
        return { dx, dy in h.apply(Vec2(c.x + dx, c.y + dy)) }
    }
    func markEvidence(_ q: Int) -> Double {
        var e = 0.0
        for a in 0..<nA { for b in 0..<nB {
            let g = grid(a, b, q)
            guard g.j == 0, g.i == 0 || g.i == G.columns - 1, let place = placer(a, b) else { continue }
            func darkness(_ dx: Double, _ dy: Double) -> Double {
                // Darkest of a few samples across the line's width, as a share of the light around.
                var best = 0.0
                let len = (dx * dx + dy * dy).squareRoot()
                for k in -2...2 {
                    let f = 1 + Double(k) * 0.3 / len
                    let p = place(dx * f, dy * f)
                    guard let v = light.at(p.x, p.y) else { continue }
                    let bg = light.mean(x: Int(p.x), y: Int(p.y), radius: max(3, Int(3 / mmPerPixel)))
                    best = max(best, max(0, min(1, (bg - v) / max(1, 0.5 * bg))))
                }
                return best
            }
            // On the ring and not on the square: the circle's diagonal directions.
            // On the square and not on the ring: its sides near the corners.
            var ring = 0.0, square = 0.0, n = 0.0
            let m = G.markRadius
            for quarter in 0..<4 {
                let base = Double(quarter) * Double.pi / 2
                for off in [-0.2, 0.0, 0.2] {
                    let t = base + Double.pi / 4 + off
                    ring += darkness(m * Maths.cos(t), m * Maths.sin(t))
                    n += 1
                }
                let (cx, sx) = (Maths.cos(base), Maths.sin(base))
                for along in [-3.4, -2.9, 2.9] {
                    // A point on the side that faces direction `base`, `along` from its middle.
                    square += darkness(m * cx - along * sx, m * sx + along * cx)
                }
            }
            ring /= n; square /= n
            e += g.i == 0 ? ring - square : square - ring
        } }
        return e
    }
    let q0 = upright ? 0 : 1
    let e0 = markEvidence(q0), e1 = markEvidence(q0 + 2)
    let turns = e1 > e0 ? q0 + 2 : q0
    let certain = max(e0, e1) > 0.5 && abs(e0 - e1) > 0.3

    var score = TargetScore()
    score.dotsFound = lattice.count
    score.mmPerPixel = mmPerPixel
    score.quarterTurns = turns
    score.orientationCertain = certain
    score.absoluteAnchored = pageFillsPicture

    // (a) As it lies.
    var shift = Vec2(0, 0)
    if !pageFillsPicture {
        let n = Double(found.count)
        shift = Vec2(zip(found, truthRel).reduce(0) { $0 + $1.0.x - picMid.x - $1.1.x } / n,
                     zip(found, truthRel).reduce(0) { $0 + $1.0.y - picMid.y - $1.1.y } / n)
    }
    score.absolute = ScoreStats(zip(found, truthRel).map { f, t in
        let dx = f.x - picMid.x - t.x - shift.x, dy = f.y - picMid.y - t.y - shift.y
        return (dx * dx + dy * dy).squareRoot()
    })
    // (b) After turn, shift and scale.
    if let sim = fitSimilarity(from: found, to: truthRel) {
        score.similarity = ScoreStats(zip(found, truthRel).map { f, t in
            let p = sim.apply(f)
            return ((p.x - t.x) * (p.x - t.x) + (p.y - t.y) * (p.y - t.y)).squareRoot()
        })
        score.scale = 1 / sim.scale
        score.rotationDeg = -sim.angle * 180 / Double.pi
    }
    // (c) After the best projective map.
    var residuals = [Vec2](repeating: Vec2(0, 0), count: found.count)
    if let h = Projective.fit(from: found, to: truthRel) {
        residuals = zip(found, truthRel).map { f, t in
            let p = h.apply(f)
            return Vec2(p.x - t.x, p.y - t.y)
        }
        score.homography = ScoreStats(residuals.map { ($0.x * $0.x + $0.y * $0.y).squareRoot() })
    }
    // Dots by grid index.
    var byIndex: [Int: Vec2] = [:]
    for (k, d) in lattice.enumerated() {
        let g = grid(d.a - a0, d.b - b0, turns)
        byIndex[g.j * G.columns + g.i] = found[k]
        // The residual in the page's own axes.
        let rr = residuals[k]
        let (rx, ry): (Double, Double)
        switch turns {
        case 0: (rx, ry) = (rr.x, rr.y)
        case 1: (rx, ry) = (rr.y, -rr.x)
        case 2: (rx, ry) = (-rr.x, -rr.y)
        default: (rx, ry) = (-rr.y, rr.x)
        }
        score.dots.append(TargetDot(i: g.i, j: g.j, x: d.p.x, y: d.p.y, residualX: rx, residualY: ry))
    }
    score.dots.sort { ($0.j, $0.i) < ($1.j, $1.i) }

    // (d) Straightness of each row and column.
    func straightness(rows: Bool) -> StraightnessStats {
        var out = StraightnessStats()
        var all: [Double] = []
        let lines = rows ? G.rows : G.columns, per = rows ? G.columns : G.rows
        for l in 0..<lines {
            var p: [Vec2] = []
            for m in 0..<per { if let v = byIndex[rows ? l * G.columns + m : m * G.columns + l] { p.append(v) } }
            guard p.count >= 4 else { continue }
            let dev = deviationsFromLine(p)
            let rms = (dev.reduce(0) { $0 + $1 * $1 } / Double(dev.count)).squareRoot()
            out.lines += 1
            if rms > out.worstLineRms { out.worstLineRms = rms; out.worstLine = l }
            all += dev
        }
        if !all.isEmpty {
            out.rms = (all.reduce(0) { $0 + $1 * $1 } / Double(all.count)).squareRoot()
            out.max = all.map { abs($0) }.max() ?? 0
        }
        return out
    }
    score.rowStraightness = straightness(rows: true)
    score.columnStraightness = straightness(rows: false)

    // (e) Gaps between neighbours.
    func spacing(across: Bool) -> SpacingStats {
        var out = SpacingStats()
        var d: [(Double, Int, Int)] = []
        for j in 0..<G.rows { for i in 0..<G.columns {
            let i2 = across ? i + 1 : i, j2 = across ? j : j + 1
            guard i2 < G.columns, j2 < G.rows, let p = byIndex[j * G.columns + i], let q = byIndex[j2 * G.columns + i2] else { continue }
            d.append((((p.x - q.x) * (p.x - q.x) + (p.y - q.y) * (p.y - q.y)).squareRoot(), i, j))
        } }
        guard !d.isEmpty else { return out }
        let n = Double(d.count)
        out.count = d.count
        out.mean = d.reduce(0) { $0 + $1.0 } / n
        out.sd = (d.reduce(0) { $0 + ($1.0 - out.mean) * ($1.0 - out.mean) } / n).squareRoot()
        let lo = d.min { $0.0 < $1.0 }!, hi = d.max { $0.0 < $1.0 }!
        out.min = lo.0; out.max = hi.0
        out.worstStretchPercent = (hi.0 / G.pitch - 1) * 100; out.worstStretchAt = [hi.1, hi.2]
        out.worstSqueezePercent = (lo.0 / G.pitch - 1) * 100; out.worstSqueezeAt = [lo.1, lo.2]
        return out
    }
    score.spacingAcross = spacing(across: true)
    score.spacingDown = spacing(across: false)
    return score
}

/// Signed distances of points from their best straight line (total least squares).
func deviationsFromLine(_ p: [Vec2]) -> [Double] {
    let n = Double(p.count)
    guard p.count >= 2 else { return [Double](repeating: 0, count: p.count) }
    let cx = p.reduce(0) { $0 + $1.x } / n, cy = p.reduce(0) { $0 + $1.y } / n
    var sxx = 0.0, sxy = 0.0, syy = 0.0
    for q in p { sxx += (q.x - cx) * (q.x - cx); sxy += (q.x - cx) * (q.y - cy); syy += (q.y - cy) * (q.y - cy) }
    let angle = 0.5 * Maths.atan2(2 * sxy, sxx - syy)
    let nx = -Maths.sin(angle), ny = Maths.cos(angle)
    return p.map { ($0.x - cx) * nx + ($0.y - cy) * ny }
}

/// The picture with each dot found marked in green and what the best flat-page
/// correction leaves drawn from it in red, `exaggeration` times its size.
public func targetDebugPicture(_ image: RGB8Image, score: TargetScore, exaggeration: Double = 5) -> RGB8Image {
    var out = image
    func plot(_ x: Int, _ y: Int, _ c: (UInt8, UInt8, UInt8)) {
        guard x >= 0, y >= 0, x < out.width, y < out.height else { return }
        out.setPixel(x, y, c)
    }
    for d in score.dots {
        var (rx, ry) = (d.residualX, d.residualY)
        switch score.quarterTurns {
        case 1: (rx, ry) = (-d.residualY, d.residualX)
        case 2: (rx, ry) = (-d.residualX, -d.residualY)
        case 3: (rx, ry) = (d.residualY, -d.residualX)
        default: break
        }
        let ex = d.x + rx * exaggeration / score.mmPerPixel, ey = d.y + ry * exaggeration / score.mmPerPixel
        let steps = max(1, Int(max(abs(ex - d.x), abs(ey - d.y)).rounded()))
        for s in 0...steps {
            let f = Double(s) / Double(steps)
            let x = Int((d.x + (ex - d.x) * f).rounded()), y = Int((d.y + (ey - d.y) * f).rounded())
            plot(x, y, (255, 40, 40)); plot(x + 1, y, (255, 40, 40)); plot(x, y + 1, (255, 40, 40))
        }
        let cx = Int(d.x.rounded()), cy = Int(d.y.rounded())
        for k in -4...4 { plot(cx + k, cy, (40, 230, 60)); plot(cx, cy + k, (40, 230, 60)) }
    }
    return out
}

// MARK: - The baseline without depth

/// What a scanner with no depth makes of a photo: the page's four corners taken to the
/// corners of a rectangle `widthMM` by `heightMM`. `corners` are [x, y] in the photo's
/// pixels, clockwise from the one that is to be the picture's top-left.
public func photoOnlyRectified(still: RGB8Image, corners: [[Double]], widthMM: Double, heightMM: Double,
                               dpi: Double, background: (UInt8, UInt8, UInt8) = (255, 255, 255)) -> RGB8Image? {
    guard corners.count == 4, corners.allSatisfy({ $0.count == 2 }), widthMM > 0, heightMM > 0, dpi > 0 else { return nil }
    let w = max(1, Int((widthMM * dpi / 25.4).rounded())), h = max(1, Int((heightMM * dpi / 25.4).rounded()))
    let rect = [Vec2(-0.5, -0.5), Vec2(Double(w) - 0.5, -0.5), Vec2(Double(w) - 0.5, Double(h) - 0.5), Vec2(-0.5, Double(h) - 0.5)]
    guard let map = Projective.fit(from: rect, to: corners.map { Vec2($0[0], $0[1]) }) else { return nil }
    var out = RGB8Image(width: w, height: h, fill: background)
    out.pixels.withUnsafeMutableBufferPointer { dst in
        for y in 0..<h {
            for x in 0..<w {
                let p = map.apply(Vec2(Double(x), Double(y)))
                guard let c = still.sample(x: p.x, y: p.y) else { continue }
                let i = (y * w + x) * 3
                dst[i] = UInt8(max(0, min(255, c.0.rounded())))
                dst[i + 1] = UInt8(max(0, min(255, c.1.rounded())))
                dst[i + 2] = UInt8(max(0, min(255, c.2.rounded())))
            }
        }
    }
    return out
}

/// Paints white everything outside a four-sided outline (pixel coordinates, either
/// winding): for scoring a picture that shows more than the page.
public func whitenedOutside(_ image: RGB8Image, quad: [Vec2]) -> RGB8Image {
    guard quad.count == 4 else { return image }
    var area = 0.0
    for i in 0..<4 { area += quad[i].x * quad[(i + 1) % 4].y - quad[(i + 1) % 4].x * quad[i].y }
    guard abs(area) > 1 else { return image }
    let sign = area > 0 ? 1.0 : -1.0
    var out = image
    for y in 0..<image.height {
        for x in 0..<image.width {
            var outside = false
            for i in 0..<4 {
                let p = quad[i], q = quad[(i + 1) % 4]
                if ((q.x - p.x) * (Double(y) - p.y) - (q.y - p.y) * (Double(x) - p.x)) * sign < 0 { outside = true; break }
            }
            if outside { out.setPixel(x, y, (255, 255, 255)) }
        }
    }
    return out
}

// MARK: - Three pictures of one capture

/// One of the pictures a capture is scored on.
public struct ScoringPicture {
    /// "flattened", "plain" or "photo-only".
    public var name: String
    public var image: RGB8Image
    public var mmPerPixel: Double
    /// True when the picture is the page and no more.
    public var pageFills: Bool
    public init(name: String, image: RGB8Image, mmPerPixel: Double, pageFills: Bool) {
        self.name = name; self.image = image; self.mmPerPixel = mmPerPixel; self.pageFills = pageFills
    }
}

/// The pictures to compare for one capture: the flattened one; the single-plane one
/// (`plain`), with everything outside the page painted white when the page was found;
/// and what a scanner with no depth would make, the photo with the page's four corners
/// pulled to a rectangle the size of the flattened picture. The last needs the page's
/// corners; the plain one needs `plain` in the result.
public func scoringPictures(result: FlattenResult, still: RGB8Image, manifest: CaptureManifest,
                            stillIndex: Int, options: FlattenOptions) -> [ScoringPicture] {
    let s = result.summary
    let mm = 25.4 / s.dpi
    var out = [ScoringPicture(name: "flattened", image: result.flattened, mmPerPixel: mm, pageFills: s.pageFound == true)]
    let corners = s.pageFound == true ? s.pageCorners : nil
    if let plain = result.plain, let layout = result.plainLayout, let model = result.plainModel {
        var image = plain
        if let c = corners, c.count == 4, let rec = manifest.stills.first(where: { $0.index == stillIndex }) {
            let k = rec.intrinsics(forWidth: still.width, height: still.height,
                                   pixelCenterOffset: options.analysis.pixelCenterOffset)
            let c2w = result.worldToCamera.inverseRigid
            var quad: [Vec2] = []
            for p in c {
                guard let hit = model.intersect(rayOrigin: c2w.t, direction: c2w.r * k.ray(u: p[0], v: p[1])) else { break }
                let q = layout.pixel(s: hit.s, t: hit.t)
                quad.append(Vec2(q.x, q.y))
            }
            if quad.count == 4 {
                // A little room, so the page's own edge is not cut.
                let cx = quad.reduce(0) { $0 + $1.x } / 4, cy = quad.reduce(0) { $0 + $1.y } / 4
                image = whitenedOutside(plain, quad: quad.map { Vec2(cx + ($0.x - cx) * 1.01, cy + ($0.y - cy) * 1.01) })
            }
        }
        out.append(ScoringPicture(name: "plain", image: image, mmPerPixel: 1000 / layout.pixelsPerMeter, pageFills: false))
    }
    if let c = corners,
       let photo = photoOnlyRectified(still: still, corners: c, widthMM: Double(result.flattened.width) * mm,
                                      heightMM: Double(result.flattened.height) * mm, dpi: s.dpi) {
        out.append(ScoringPicture(name: "photo-only", image: photo, mmPerPixel: mm, pageFills: true))
    }
    return out
}
