import Foundation

// Which depth pixels belong to the page.
//
// Phase 0 keeps this simple. Either the caller gives a rectangle in depth pixels, or we
// take the dominant surface near the image centre:
//
//   1. RANSAC a plane through the valid pixels in the central window.
//   2. Keep every pixel within a generous band of that plane. Folded paper leaves its
//      own average plane by a few centimetres, so the band is wide (4 cm by default).
//   3. Keep the connected blob nearest the image centre. Two neighbours are connected
//      when both are in the band and their depths differ by less than `maxDepthStep`.
//   4. Fill pinholes, then shave `erodePixels` off the rim, where LiDAR mixes page and
//      background.
//
// Limits, stated plainly: depth alone cannot separate a page from the desk it lies on;
// both sit inside the band. For a page on a desk, fill the frame with the page or pass
// a rectangle. The real app will take the outline from the photo.

public struct PixelRect: Equatable, Codable {
    public var x: Int, y: Int, width: Int, height: Int
    public init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }
}

public struct PageRegionOptions {
    // MARK: Sensor facts: measured once (1)
    /// Pixels with confidence below this are ignored (ARKit: 0 low, 1 medium, 2 high).
    public var minConfidence: UInt8 = 0
    public init() {}
}

/// Settled numbers beside `PageRegionOptions`: no caller sets them.
enum PageRegionLimits {
    // MARK: Sensor facts: measured once
    /// Half-width of the slab around the dominant plane that counts as page, meters.
    static let band = SensorFacts.pageSlabHalfWidth
    /// Inlier distance for the RANSAC plane, meters.
    static let ransacThreshold = SensorFacts.planeInlierDistance
    /// Neighbouring pixels further apart in depth than this are not connected, meters.
    static let maxDepthStep = SensorFacts.connectedDepthStep
    static let minDepth = 0.05
    static let maxDepth = 3.0
    // MARK: Weights: limits and terms of a score or an energy
    /// Fraction of the image (each axis) used as the central window.
    static let centerFraction = 0.4
    // MARK: Method: a step size, a count or a grid of the arithmetic
    static let ransacIterations = 200
    static let erodePixels = 1
}

public struct PageRegion {
    public var width: Int
    public var height: Int
    /// True for page pixels, row-major.
    public var mask: [Bool]
    public var count: Int
    /// Dominant plane in camera space.
    public var plane: Plane
    public var usedROI: Bool
}

public func findPageRegion(depth: [Float], confidence: [UInt8]? = nil, width: Int, height: Int,
                           intrinsics k: Intrinsics, roi: PixelRect? = nil,
                           options: PageRegionOptions = PageRegionOptions(),
                           seed: UInt64 = 1) -> PageRegion? {
    let n = width * height
    guard depth.count == n else { return nil }
    var valid = [Bool](repeating: false, count: n)
    var pts = [Vec3](repeating: .zero, count: n)
    for v in 0..<height {
        for u in 0..<width {
            let i = v * width + u
            let d = depth[i]
            guard isValidDepth(d), Double(d) >= PageRegionLimits.minDepth, Double(d) <= PageRegionLimits.maxDepth else { continue }
            if let c = confidence, c.count == n, c[i] < options.minConfidence { continue }
            valid[i] = true
            pts[i] = k.lift(u: Double(u), v: Double(v), depth: Double(d))
        }
    }

    // Window whose pixels seed the plane.
    let win: PixelRect
    if let r = roi {
        let x0 = max(0, r.x), y0 = max(0, r.y)
        let x1 = min(width, r.x + r.width), y1 = min(height, r.y + r.height)
        guard x1 > x0, y1 > y0 else { return nil }
        win = PixelRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    } else {
        let w = max(8, Int(Double(width) * PageRegionLimits.centerFraction))
        let h = max(8, Int(Double(height) * PageRegionLimits.centerFraction))
        win = PixelRect(x: (width - w) / 2, y: (height - h) / 2, width: min(w, width), height: min(h, height))
    }
    var seedPts: [Vec3] = []
    for v in win.y..<(win.y + win.height) {
        for u in win.x..<(win.x + win.width) where valid[v * width + u] {
            seedPts.append(pts[v * width + u])
        }
    }
    guard seedPts.count >= 50 else { return nil }
    var rng = SeededRNG(seed: seed)
    guard let ransac = fitPlaneRANSAC(seedPts, threshold: PageRegionLimits.ransacThreshold,
                                      iterations: PageRegionLimits.ransacIterations, rng: &rng) else { return nil }
    var plane = ransac.plane
    // Refit on everything in the band inside the window, so folds on both sides of the
    // dominant plane pull it to their average.
    for _ in 0..<2 {
        let sel = seedPts.filter { abs(plane.signedDistance($0)) <= PageRegionLimits.band }
        guard let p = fitPlane(sel) else { break }
        plane = p
    }
    if plane.normal.z > 0 { plane = plane.flipped }   // face the camera

    var inBand = [Bool](repeating: false, count: n)
    for i in 0..<n where valid[i] {
        inBand[i] = abs(plane.signedDistance(pts[i])) <= PageRegionLimits.band
    }

    var mask = [Bool](repeating: false, count: n)
    if roi != nil {
        for v in win.y..<(win.y + win.height) {
            for u in win.x..<(win.x + win.width) {
                let i = v * width + u
                mask[i] = inBand[i]
            }
        }
    } else {
        // Seed: the in-band pixel nearest the image centre.
        var seedIndex = -1
        var bestD = Int.max
        let cu = width / 2, cv = height / 2
        for v in win.y..<(win.y + win.height) {
            for u in win.x..<(win.x + win.width) where inBand[v * width + u] {
                let d2 = (u - cu) * (u - cu) + (v - cv) * (v - cv)
                if d2 < bestD { bestD = d2; seedIndex = v * width + u }
            }
        }
        guard seedIndex >= 0 else { return nil }
        // Flood fill, 8-connected, limited by depth steps.
        var comp = [Bool](repeating: false, count: n)
        var stack = [seedIndex]
        comp[seedIndex] = true
        let maxStep = Float(PageRegionLimits.maxDepthStep)
        while let i = stack.popLast() {
            let u = i % width, v = i / width
            for dv in -1...1 {
                for du in -1...1 where du != 0 || dv != 0 {
                    let uu = u + du, vv = v + dv
                    guard uu >= 0, uu < width, vv >= 0, vv < height else { continue }
                    let j = vv * width + uu
                    if comp[j] || !inBand[j] { continue }
                    if abs(depth[j] - depth[i]) > maxStep { continue }
                    comp[j] = true
                    stack.append(j)
                }
            }
        }
        // Fill pinholes (dropouts) so they do not eat into the page when eroding.
        var filled = comp
        for v in 1..<(height - 1) {
            for u in 1..<(width - 1) where !comp[v * width + u] {
                var c = 0
                for dv in -1...1 { for du in -1...1 where comp[(v + dv) * width + u + du] { c += 1 } }
                if c >= 5 { filled[v * width + u] = true }
            }
        }
        var eroded = filled
        for _ in 0..<max(0, PageRegionLimits.erodePixels) {
            var next = eroded
            for v in 0..<height {
                for u in 0..<width where eroded[v * width + u] {
                    if u == 0 || v == 0 || u == width - 1 || v == height - 1 { next[v * width + u] = false; continue }
                    let i = v * width + u
                    if !eroded[i - 1] || !eroded[i + 1] || !eroded[i - width] || !eroded[i + width] {
                        next[i] = false
                    }
                }
            }
            eroded = next
        }
        for i in 0..<n { mask[i] = eroded[i] && comp[i] }
    }
    var count = 0
    for i in 0..<n where mask[i] { count += 1 }
    guard count >= 50 else { return nil }
    return PageRegion(width: width, height: height, mask: mask, count: count, plane: plane, usedROI: roi != nil)
}
