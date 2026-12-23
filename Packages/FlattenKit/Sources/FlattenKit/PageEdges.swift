import Foundation

// Finding the page's edges from the photo and the depth together.
//
// Depth alone takes in everything near the page's depth: the desk a page lies on, the
// board a flyer is pinned to. The photo shows where the paper ends. So:
//
//   1. The depth gives one plane near the middle of the view (PageRegion.swift).
//   2. The photo is redrawn as seen from straight above that plane, at a coarse metric
//      scale (1 pixel per millimetre by default): `rectifyPhoto`. Each point is put
//      where the depth map says the surface is, not where its ray meets the plane. A
//      flat page is then a true rectangle of its real size, and a folded page with
//      parallel creases is a true rectangle too, only shorter across the folds.
//   3. In that picture the outline is searched for (OutlineSearch.swift): a closed set of proposers put up
//      outlines (the photo's straight edges, the paper's colour, the depth's surface), and one judge gives
//      each a number from the same evidence (OutlineJudge.swift). The judge's first is the outline.
//   4. The depth pixels inside the outline are the page. The fold model is fitted to
//      those only.
//   5. With the fold model fitted, each side is looked for again in the unfolded page,
//      in the full photo, in a narrow band (`refinePageInFlat`). The outline is then
//      checked: is it a rectangle, does the sheet fit the depth inside it, and does the
//      page go on beyond a side (`sideThePageRunsPast`)? If not sure, it is dropped.
//
// Depth confirms a side (a step down outside it), and stands in for the photo where
// white paper lies over white paper, but it never places a side: at 256×192 it is far
// too coarse.

public struct PageEdgeOptions {
    /// Checks made once the sheet is fitted, switched off by name, to measure what each one does
    /// (`tools/ablate.py`). Empty, the default: all on. The names are `PageEdgeOptions.rules`.
    public var without: Set<String> = []
    // MARK: Physics: fixed (1)
    /// Smaller sheets (a banknote, a card) are looked for too, down to this side, meters.
    /// Their outlines are kept apart from the others', so that none of those is crowded
    /// out of the search by them.
    public var smallSide = 0.05
    /// What `without` may name: the checks made once the sheet is fitted.
    public static let rules = ["check-rectangle", "check-one-sheet", "check-runs-past"]
    public init() {}
}

/// Settled numbers beside `PageEdgeOptions`: no caller sets them.
enum PageEdgeLimits {
    // MARK: Choices: what the person asked for
    /// What lies beyond the page's edges shown in the pictures, meters.
    static let cropMargin = 0.0
    // MARK: Physics: fixed
    /// Shortest and longest side a page may have, meters.
    static let minSide = 0.07
    static let maxSide = 0.45
    /// A page size is named when both sides are within this of it, meters.
    static let paperSizeTolerance = 0.004
    // MARK: Sensor facts: measured once
    /// Depth points nearer than this to the outline found are left out of the fit, meters.
    static let shrink = SensorFacts.outlineShrink
    /// Depth readings within this of the page's plane lift the photo before the search
    /// (so a folded page's outline comes out straight) and count as page inside the
    /// outline, meters.
    static let reliefBand = SensorFacts.reliefBand
    // MARK: Weights: limits and terms of a score or an energy
    /// The page is kept when its confidence (0…1) is this or more once the checks after the fit have had their say.
    static let minConfidence = 0.5
    /// The confidence of the judge's first outline when it is no further ahead than the next different one:
    /// above `minConfidence` by enough that one doubt of the checks after the fit (the outline is no clean
    /// rectangle once unfolded, a cut to 0.8) marks the page to check and does not take it away.
    static let leastJudgedConfidence = 0.65
    /// How far a side may wander from its straight line (a folded page), meters.
    static let kinkTolerance = 0.008
    // MARK: Method: a step size, a count or a grid of the arithmetic
    /// Scale of the picture the edges are looked for in, pixels per millimetre of paper.
    static let pixelsPerMM = 1.0
    /// Line candidates kept on each of the four sides.
    static let candidatesPerSide = 28
}

/// Common paper sizes, short side first, meters.
public let standardPaperSizes: [(name: String, short: Double, long: Double)] = [
    ("Letter", 0.2159, 0.2794), ("A4", 0.210, 0.297), ("Legal", 0.2159, 0.3556),
    ("A5", 0.148, 0.210), ("Half Letter", 0.1397, 0.2159), ("A3", 0.297, 0.420),
    ("Tabloid", 0.2794, 0.4318), ("A6", 0.105, 0.148), ("5×7 in", 0.127, 0.1778),
    ("4×6 in", 0.1016, 0.1524),
]

/// The standard size nearest to a page of the given sides, if both are within `tolerance`.
public func nearestPaperSize(_ a: Double, _ b: Double, tolerance: Double) -> String? {
    let s = min(a, b), l = max(a, b)
    var best: String?
    var bestErr = tolerance
    for p in standardPaperSizes {
        let e = max(abs(p.short - s), abs(p.long - l))
        if e <= bestErr { bestErr = e; best = p.name }
    }
    return best
}

// MARK: - The photo on the plane

/// A photo resampled at a metric scale as if seen from straight above a plane, far away
/// (an orthophoto). Where the depth map shows the surface standing off the plane, each
/// point is put where it is, not where the camera's ray through it meets the plane. That
/// matters for a folded page: seen this way its outline is a true rectangle (shortened
/// across the folds), where on the plane alone its sides bend at every crease.
/// Plane coordinates (x, y) are meters from where the middle of the photo meets the
/// plane; x runs to the photo's right and y down it.
struct RectifiedPhoto {
    var width: Int
    var height: Int
    var pixelsPerMeter: Double
    /// Plane coordinates of pixel (0, 0).
    var x0: Double
    var y0: Double
    /// World position of plane point (0, 0) and the world directions of x and y.
    var origin: Vec3
    var ex: Vec3
    var ey: Vec3
    /// Unit normal, toward the camera.
    var normal: Vec3
    /// Where the photo was taken from, world.
    var eye: Vec3
    /// Red, green, blue per pixel, 0…255.
    var rgb: [Float]
    var valid: [Bool]
    /// Height of the surface above the plane, smoothed, on a grid of `reliefCell` pixels
    /// (empty for a picture made on the plane alone).
    var relief: [Float] = []
    var reliefCell = 1
    var reliefNX = 0
    var reliefNY = 0

    func pixel(_ p: Vec2) -> Vec2 { Vec2((p.x - x0) * pixelsPerMeter, (p.y - y0) * pixelsPerMeter) }
    func plane(px: Double, py: Double) -> Vec2 { Vec2(x0 + px / pixelsPerMeter, y0 + py / pixelsPerMeter) }
    /// Height of the surface above the plane at a pixel, meters.
    func lift(px: Double, py: Double) -> Double {
        guard reliefNX > 1, reliefNY > 1 else { return 0 }
        let c = Double(reliefCell)
        let gx = max(0, min(Double(reliefNX - 1) - 1e-6, px / c - 0.5)), gy = max(0, min(Double(reliefNY - 1) - 1e-6, py / c - 0.5))
        let i = Int(gx), j = Int(gy)
        let fx = Float(gx - Double(i)), fy = Float(gy - Double(j))
        let a = relief[j * reliefNX + i], b = relief[j * reliefNX + i + 1]
        let d = relief[(j + 1) * reliefNX + i], e = relief[(j + 1) * reliefNX + i + 1]
        return Double((a * (1 - fx) + b * fx) * (1 - fy) + (d * (1 - fx) + e * fx) * fy)
    }
    /// The point of the surface shown at plane position `p`.
    func world(_ p: Vec2) -> Vec3 {
        let pix = pixel(p)
        return origin + ex * p.x + ey * p.y + normal * lift(px: pix.x, py: pix.y)
    }
    /// Pixel under a world point (looking straight down on the plane).
    func pixel(under p: Vec3) -> Vec2 {
        let q = p - origin
        return pixel(Vec2(q.dot(ex), q.dot(ey)))
    }
}

/// The image made smaller by a whole factor, each output pixel the mean of a block.
func boxDownsample(_ image: RGB8Image, factor f: Int) -> RGB8Image {
    guard f > 1 else { return image }
    let w = image.width / f, h = image.height / f
    guard w > 0, h > 0 else { return image }
    var out = RGB8Image(width: w, height: h)
    let srcW = image.width
    let half = UInt32(f * f / 2), div = UInt32(f * f)
    image.pixels.withUnsafeBufferPointer { src in
        out.pixels.withUnsafeMutableBufferPointer { dst in
            // Each output row is summed alone: the rows run in bands at once.
            concurrentBands(h, minBand: 4) { rows in
                var acc = [UInt32](repeating: 0, count: w * 3)
                acc.withUnsafeMutableBufferPointer { a in
                    for y in rows {
                        for i in 0..<(w * 3) { a[i] = 0 }
                        for dy in 0..<f {
                            var p = ((y * f + dy) * srcW) * 3
                            for x in 0..<w {
                                var r: UInt32 = 0, g: UInt32 = 0, b: UInt32 = 0
                                for _ in 0..<f {
                                    r += UInt32(src[p]); g += UInt32(src[p + 1]); b += UInt32(src[p + 2])
                                    p += 3
                                }
                                a[x * 3] += r; a[x * 3 + 1] += g; a[x * 3 + 2] += b
                            }
                        }
                        let o = y * w * 3
                        for i in 0..<(w * 3) { dst[o + i] = UInt8((a[i] + half) / div) }
                    }
                }
            }
        }
    }
    return out
}

/// One depth reading, for lifting the rectified photo off the plane.
struct DepthReading {
    var depth: [Float]
    var width: Int
    var height: Int
    var intrinsics: Intrinsics
    var cameraToWorld: Mat4
    /// Readings further than this from the plane are left out, meters.
    var band: Double
}

/// Resamples `still` over `plane` (world coordinates), and lays `depth` over the same
/// picture. Nil when the camera does not look at the plane, or the photo is too coarse
/// for the scale asked for.
/// `shrunk` keeps the photo made smaller between calls (it is the slow part).
func rectifyPhoto(still: RGB8Image, intrinsics k: Intrinsics, worldToCamera w2c: Mat4, plane: Plane,
                  pixelsPerMM: Double, depth: DepthReading?,
                  shrunk: inout (factor: Int, image: RGB8Image)?) -> (photo: RectifiedPhoto, heights: HeightMap?)? {
    let c2w = w2c.inverseRigid
    let eye = c2w.t
    var n = plane.normal
    if (eye - (eye - n * plane.signedDistance(eye))).dot(n) < 0 { n = -n }
    let height = abs(plane.signedDistance(eye))
    guard height > 0.02 else { return nil }
    func hit(u: Double, v: Double) -> Vec3? {
        let dir = c2w.r * k.ray(u: u, v: v)
        let denom = dir.dot(n)
        guard denom < -0.05 else { return nil }
        return eye + dir * (-height / denom)
    }
    let W = Double(still.width - 1), H = Double(still.height - 1)
    guard let origin = hit(u: W / 2, v: H / 2) else { return nil }
    let camX = c2w.r * Vec3(1, 0, 0), camY = c2w.r * Vec3(0, 1, 0)
    let exRaw = camX - n * camX.dot(n)
    guard exRaw.length > 1e-6 else { return nil }
    let ex = exRaw.normalized
    var ey = n.cross(ex).normalized
    if ey.dot(camY) < 0 { ey = -ey }
    let dist = (origin - eye).length
    // The photo must resolve the scale: no point looking for edges in a thumbnail.
    let photoPerMM = k.fx / dist / 1000
    guard photoPerMM >= 0.8 * pixelsPerMM else { return nil }

    var xMin = Double.infinity, xMax = -Double.infinity, yMin = Double.infinity, yMax = -Double.infinity
    let limit = 0.6
    for (fu, fv) in [(0.0, 0.0), (0.5, 0.0), (1.0, 0.0), (1.0, 0.5), (1.0, 1.0), (0.5, 1.0), (0.0, 1.0), (0.0, 0.5)] {
        if let p = hit(u: fu * W, v: fv * H) {
            let q = p - origin
            let x = max(-limit, min(limit, q.dot(ex))), y = max(-limit, min(limit, q.dot(ey)))
            xMin = min(xMin, x); xMax = max(xMax, x); yMin = min(yMin, y); yMax = max(yMax, y)
        } else {
            // The ray misses the plane: that side runs to the limit.
            let sx = fu < 0.5 ? -limit : (fu > 0.5 ? limit : 0), sy = fv < 0.5 ? -limit : (fv > 0.5 ? limit : 0)
            xMin = min(xMin, sx); xMax = max(xMax, sx); yMin = min(yMin, sy); yMax = max(yMax, sy)
        }
    }
    let ppm = pixelsPerMM * 1000
    let w = Int(((xMax - xMin) * ppm).rounded(.up)) + 1, h = Int(((yMax - yMin) * ppm).rounded(.up)) + 1
    guard w >= 40, h >= 40, w * h <= 4_000_000 else { return nil }

    // Shrink the photo first so that each sample averages the pixels it stands for.
    let f = max(1, Int(photoPerMM / (pixelsPerMM * 1.5)))
    if shrunk?.factor != f { shrunk = (f, boxDownsample(still, factor: f)) }
    let small = shrunk!.image
    let fo = Double(f - 1) / 2, fs = 1 / Double(f)

    var out = RectifiedPhoto(width: w, height: h, pixelsPerMeter: ppm, x0: xMin, y0: yMin, origin: origin,
                             ex: ex, ey: ey, normal: n, eye: eye,
                             rgb: [Float](repeating: 0, count: w * h * 3), valid: [Bool](repeating: false, count: w * h))
    var heights: HeightMap?
    if let d = depth {
        let hm = makeHeightMap(rect: out, reading: d)
        out.relief = hm.smooth; out.reliefCell = hm.cell; out.reliefNX = hm.nx; out.reliefNY = hm.ny
        heights = hm
    }
    let lifted = !out.relief.isEmpty
    // World → camera of a plane point is affine in (x, y, height): work it out once.
    let o = w2c.transformPoint(origin + ex * xMin + ey * yMin)
    let dx = w2c.transformDirection(ex) / ppm, dy = w2c.transformDirection(ey) / ppm
    let dn = w2c.transformDirection(n)
    let frame = out
    out.rgb.withUnsafeMutableBufferPointer { rgb in
        out.valid.withUnsafeMutableBufferPointer { valid in
            // Each pixel is worked out alone: the rows run in bands at once.
            concurrentBands(h, minBand: 8) { rows in
                for j in rows {
                    let row = o + dy * Double(j)
                    for i in 0..<w {
                        var cam = row + dx * Double(i)
                        if lifted { cam = cam + dn * frame.lift(px: Double(i), py: Double(j)) }
                        guard cam.z > 1e-6 else { continue }
                        let u = (k.fx * cam.x / cam.z + k.cx - fo) * fs, v = (k.fy * cam.y / cam.z + k.cy - fo) * fs
                        guard let c = small.sample(x: u, y: v) else { continue }
                        let q = (j * w + i) * 3
                        rgb[q] = Float(c.0); rgb[q + 1] = Float(c.1); rgb[q + 2] = Float(c.2)
                        valid[j * w + i] = true
                    }
                }
            }
        }
    }
    return (out, heights)
}

/// Where points of a search's picture lie in the photo it was made from: for scoring, by
/// script, an outline marked on the photo against the outlines of the pool
/// (tools/outline_judge.py). Nothing in the kit reads it.
public struct PhotoMap: Codable, Equatable {
    /// The grid's spacing in pixels of the search's picture, and its size.
    var step: Int
    var columns: Int
    var rows: Int
    /// The photo's size in pixels.
    var photoWidth: Int
    var photoHeight: Int
    /// For grid point (i, j), at picture pixel (i·step, j·step), the photo pixel it shows,
    /// row by row; nil where the point is behind the camera.
    var x: [Float?]
    var y: [Float?]
}

/// Grid spacing of `PhotoMap`, in pixels of the search's picture.
private let photoMapStepPixels = 8

/// The photo pixel each grid point of `rect` shows, worked out as `rectifyPhoto` samples it
/// (the surface lifted off the plane, the photo at full size).
func photoMap(of rect: RectifiedPhoto, intrinsics k: Intrinsics, worldToCamera w2c: Mat4,
              photoWidth: Int, photoHeight: Int) -> PhotoMap {
    let step = photoMapStepPixels
    let cols = (rect.width - 1) / step + 1, rows = (rect.height - 1) / step + 1
    var xs: [Float?] = [], ys: [Float?] = []
    xs.reserveCapacity(cols * rows); ys.reserveCapacity(cols * rows)
    for j in 0..<rows {
        for i in 0..<cols {
            let px = Double(i * step), py = Double(j * step)
            let p = rect.plane(px: px, py: py)
            let world = rect.origin + rect.ex * p.x + rect.ey * p.y + rect.normal * rect.lift(px: px, py: py)
            let cam = w2c.transformPoint(world)
            if cam.z > 1e-6 {
                xs.append(Float(k.fx * cam.x / cam.z + k.cx)); ys.append(Float(k.fy * cam.y / cam.z + k.cy))
            } else {
                xs.append(nil); ys.append(nil)
            }
        }
    }
    return PhotoMap(step: step, columns: cols, rows: rows, photoWidth: photoWidth, photoHeight: photoHeight, x: xs, y: ys)
}

// MARK: - Depth, laid over the same picture

/// Height above the plane as the depth map has it, on a coarse grid over the rectified
/// photo, and where each depth pixel falls in that picture.
struct HeightMap {
    var cell: Int
    var nx: Int
    var ny: Int
    var mean: [Float]     // NaN where no depth pixel landed
    /// The same with holes filled from their neighbours and smoothed; 0 far from any reading.
    var smooth: [Float]
    /// Rectified-photo pixel coordinates of each depth pixel (NaN for no reading).
    var px: [Float]
    var py: [Float]
    /// Height of each depth pixel above the plane (NaN for no reading).
    var above: [Float]

    func height(x: Double, y: Double) -> Double? {
        let i = Int(x) / cell, j = Int(y) / cell
        guard x >= 0, y >= 0, i < nx, j < ny else { return nil }
        let v = mean[j * nx + i]
        return v.isNaN ? nil : Double(v)
    }
}

func makeHeightMap(rect: RectifiedPhoto, reading: DepthReading) -> HeightMap {
    let width = reading.width, height = reading.height, k = reading.intrinsics, pose = reading.cameraToWorld
    // One depth pixel covers about distance / fx meters; the grid is a little coarser.
    let dist = (rect.origin - rect.eye).length
    let footprint = dist / k.fx * rect.pixelsPerMeter
    let cell = max(2, Int((footprint * 1.5).rounded(.up)))
    let nx = rect.width / cell + 1, ny = rect.height / cell + 1
    var sum = [Float](repeating: 0, count: nx * ny)
    var cnt = [Float](repeating: 0, count: nx * ny)
    var px = [Float](repeating: .nan, count: width * height), py = px, above = px
    for v in 0..<height {
        for u in 0..<width {
            let d = reading.depth[v * width + u]
            guard isValidDepth(d) else { continue }
            let p = pose.transformPoint(k.lift(u: Double(u), v: Double(v), depth: Double(d)))
            let pix = rect.pixel(under: p)
            px[v * width + u] = Float(pix.x); py[v * width + u] = Float(pix.y)
            let hgt = (p - rect.origin).dot(rect.normal)
            above[v * width + u] = Float(hgt)
            guard abs(hgt) <= reading.band, pix.x >= 0, pix.y >= 0 else { continue }
            let i = Int(pix.x) / cell, j = Int(pix.y) / cell
            guard i < nx, j < ny else { continue }
            sum[j * nx + i] += Float(hgt); cnt[j * nx + i] += 1
        }
    }
    var mean = [Float](repeating: .nan, count: nx * ny)
    for i in 0..<(nx * ny) where cnt[i] > 0 { mean[i] = sum[i] / cnt[i] }

    // Fill holes outward from the readings, a cell at a time, so that the rim of a page
    // with nothing measured beyond it is still lifted with the page.
    var filled = mean
    for _ in 0..<8 {
        var next = filled
        var changed = false
        for j in 0..<ny {
            for i in 0..<nx where filled[j * nx + i].isNaN {
                var s: Float = 0, c: Float = 0
                for (di, dj) in [(-1, 0), (1, 0), (0, -1), (0, 1), (-1, -1), (1, -1), (-1, 1), (1, 1)] {
                    let a = i + di, b = j + dj
                    guard a >= 0, b >= 0, a < nx, b < ny else { continue }
                    let v = filled[b * nx + a]
                    if !v.isNaN { s += v; c += 1 }
                }
                if c > 0 { next[j * nx + i] = s / c; changed = true }
            }
        }
        filled = next
        if !changed { break }
    }
    for i in filled.indices where filled[i].isNaN { filled[i] = 0 }
    // Smooth: depth noise would otherwise shake the photo about. Cells much higher or
    // lower than the one being smoothed are left out, so that a page standing off what
    // is behind it keeps its step.
    let gate: Float = 0.008
    for _ in 0..<2 {
        var next = filled
        for j in 0..<ny {
            for i in 0..<nx {
                let centre = filled[j * nx + i]
                var s: Float = 0, c: Float = 0
                for dj in -2...2 {
                    let b = j + dj
                    guard b >= 0, b < ny else { continue }
                    for di in -2...2 {
                        let a = i + di
                        guard a >= 0, a < nx else { continue }
                        let v = filled[b * nx + a]
                        if abs(v - centre) <= gate { s += v; c += 1 }
                    }
                }
                next[j * nx + i] = s / c
            }
        }
        filled = next
    }
    // At a step the nearer surface hides the further one, and its edge is what the photo
    // shows there: let the higher side win for a cell around, then round the corner off.
    for pass in 0..<2 {
        var next = filled
        for j in 0..<ny {
            for i in 0..<nx {
                var top = -Float.infinity, s: Float = 0, c: Float = 0
                for dj in -1...1 {
                    let b = j + dj
                    guard b >= 0, b < ny else { continue }
                    for di in -1...1 {
                        let a = i + di
                        guard a >= 0, a < nx else { continue }
                        let v = filled[b * nx + a]
                        top = max(top, v); s += v; c += 1
                    }
                }
                next[j * nx + i] = pass == 0 ? top : s / c
            }
        }
        filled = next
    }
    return HeightMap(cell: cell, nx: nx, ny: ny, mean: mean, smooth: filled, px: px, py: py, above: above)
}

// MARK: - The page as first found, on the plane

/// The page outline found in the rectified photo.
struct CoarsePage {
    /// Corners in rectified-photo pixels, going round: the corner between sides 0 and 2,
    /// 2 and 1, 1 and 3, 3 and 0.
    var cornersPixel: [Vec2]
    /// The same in plane coordinates (meters) and in the world.
    var cornersPlane: [Vec2]
    var cornersWorld: [Vec3]
    /// 0…1.
    var confidence: Double
    /// Share of each side's length that has edge pixels: sides 0 and 1 are opposite each
    /// other, as are 2 and 3.
    var coverage: [Double]
    /// Sides across which the depth steps down going outward.
    var depthConfirmed: Int
    var score: Double
}

struct PageSearch {
    var page: CoarsePage?
    /// The best outline seen, whether or not it was accepted.
    var best: CoarsePage?
    var debug: RGB8Image?
    var log: [String] = []
    /// Every candidate outline this search weighed, from all its attempts, measured by
    /// the judge (OutlineJudge.swift), with the outline the rules chose.
    var pool = OutlinePool()
    /// The picture and depth the search looked at, for measuring an outline that comes
    /// from elsewhere (a proposer outside the line search, a test). Nil when the search
    /// stopped before it had edges to look at.
    var scene: OutlineScene?
}

/// Depth pixels that lie inside the outline (seen from straight above the plane), `shrink` pixels clear of
/// its sides.
func depthMask(inside corners: [Vec2], heights: HeightMap, shrink: Double) -> [Bool] {
    var out = [Bool](repeating: false, count: heights.px.count)
    // Inward normals of the four sides.
    var sides: [(nx: Double, ny: Double, c: Double)] = []
    var mx = 0.0, my = 0.0
    for p in corners { mx += p.x / 4; my += p.y / 4 }
    for i in 0..<4 {
        let a = corners[i], b = corners[(i + 1) % 4]
        var nx = -(b.y - a.y), ny = b.x - a.x
        let len = max(1e-9, (nx * nx + ny * ny).squareRoot())
        nx /= len; ny /= len
        if nx * (mx - a.x) + ny * (my - a.y) < 0 { nx = -nx; ny = -ny }
        sides.append((nx, ny, nx * a.x + ny * a.y))
    }
    for i in out.indices {
        let x = Double(heights.px[i]), y = Double(heights.py[i])
        guard !x.isNaN else { continue }
        var inside = true
        for s in sides where s.nx * x + s.ny * y - s.c < shrink { inside = false; break }
        out[i] = inside
    }
    return out
}

// MARK: - Debug picture

let debugScale = 2.0

func debugPicture(rect: RectifiedPhoto,
                          groups: [[(Double, Double, Double, Int, [Int8])]]) -> RGB8Image {
    let s = Int(debugScale)
    var img = RGB8Image(width: rect.width * s, height: rect.height * s, fill: (40, 40, 40))
    for y in 0..<(rect.height * s) {
        for x in 0..<(rect.width * s) {
            let i = (y / s) * rect.width + x / s
            guard rect.valid[i] else { continue }
            img.setPixel(x, y, (UInt8(max(0, min(255, rect.rgb[i * 3]))), UInt8(max(0, min(255, rect.rgb[i * 3 + 1]))),
                                UInt8(max(0, min(255, rect.rgb[i * 3 + 2])))))
        }
    }
    let c = rect.pixel(Vec2(0, 0))
    let colours: [(UInt8, UInt8, UInt8)] = [(60, 140, 255), (0, 220, 255), (255, 160, 40), (255, 90, 200)]
    for (g, lines) in groups.enumerated() {
        for l in lines {
            // The traced path, one dot per step.
            for (ti, o) in l.4.enumerated() {
                let t = Double(l.3 + ti)
                let x = ((l.2 + Double(o)) * l.0 - t * l.1 + c.x) * debugScale
                let y = ((l.2 + Double(o)) * l.1 + t * l.0 + c.y) * debugScale
                let xi = Int(x.rounded()), yi = Int(y.rounded())
                if xi >= 0, yi >= 0, xi < img.width, yi < img.height { img.setPixel(xi, yi, colours[g]) }
            }
        }
    }
    // The centre the page must enclose.
    drawSegment(&img, Vec2(c.x * debugScale - 8, c.y * debugScale), Vec2(c.x * debugScale + 8, c.y * debugScale), (255, 0, 0), 1)
    drawSegment(&img, Vec2(c.x * debugScale, c.y * debugScale - 8), Vec2(c.x * debugScale, c.y * debugScale + 8), (255, 0, 0), 1)
    return img
}

func drawSegment(_ img: inout RGB8Image, _ a: Vec2, _ b: Vec2, _ colour: (UInt8, UInt8, UInt8), _ thickness: Int) {
    let steps = max(1, Int(max(abs(b.x - a.x), abs(b.y - a.y)).rounded(.up)))
    guard steps < 100_000 else { return }
    let r = (thickness - 1) / 2
    for i in 0...steps {
        let f = Double(i) / Double(steps)
        let x = Int((a.x + (b.x - a.x) * f).rounded()), y = Int((a.y + (b.y - a.y) * f).rounded())
        for dy in -r...(thickness - 1 - r) {
            for dx in -r...(thickness - 1 - r) {
                let xx = x + dx, yy = y + dy
                if xx >= 0, yy >= 0, xx < img.width, yy < img.height { img.setPixel(xx, yy, colour) }
            }
        }
    }
}

func drawPolygon(_ img: inout RGB8Image, _ pts: [Vec2], colour: (UInt8, UInt8, UInt8), thickness: Int) {
    for i in pts.indices { drawSegment(&img, pts[i], pts[(i + 1) % pts.count], colour, thickness) }
}

// MARK: - The page in the unfolded sheet

/// The page outline in the flat coordinates of a fold model.
struct FlatPage {
    /// Corners (s, t), in the order of `CoarsePage.cornersPixel`.
    var corners: [Vec2]
    /// Turn of the page's sides against the model's s axis, radians, within ±45°.
    var rotation: Double
    /// The page's box in coordinates turned by `rotation` (see `FlattenLayout.rotation`).
    var bounds: FlatBounds
    /// Lengths of the two pairs of sides: those running along s′, and those along t′.
    var lengthAlongS: Double
    var lengthAlongT: Double
    /// Sides found again in the unfolded sheet (0…4).
    var refinedSides: Int
    /// Largest departure of a corner from a right angle, degrees.
    var worstAngleDeg: Double
    /// Largest difference between opposite sides, as a fraction of their length.
    var sideMismatch: Double
}

/// Step 5: looks for each side again in the unfolded sheet, where it is straight, in a
/// narrow band about where the first search put it. The photo is read at full detail.
func refinePageInFlat(coarse: CoarsePage, eye: Vec3, model: FoldModel, still: RGB8Image, intrinsics k: Intrinsics,
                      worldToCamera w2c: Mat4, wideSearch: Bool = false, log: inout [String]) -> FlatPage {
    // Where each corner is on the sheet: follow its ray from the camera to the model.
    var flat: [Vec2] = coarse.cornersWorld.map { c in
        if let hit = model.intersect(rayOrigin: eye, direction: c - eye) { return Vec2(hit.s, hit.t) }
        let u = model.unfold(c)
        return Vec2(u.s, u.t)
    }
    var mid = Vec2(0, 0)
    for p in flat { mid.x += p.x / 4; mid.y += p.y / 4 }

    // Read the photo at about 4 pixels per millimetre: finer adds noise, not detail.
    let centreCam = w2c.transformPoint(model.surfacePoint(s: mid.x, t: mid.y))
    let photoPerMM = k.fx / max(0.05, centreCam.z) / 1000
    let f = max(1, Int(photoPerMM / 4))
    let small = boxDownsample(still, factor: f)
    let fo = Double(f - 1) / 2, fs = 1 / Double(f)
    func colour(_ s: Double, _ t: Double) -> (Double, Double, Double)? {
        guard let uv = k.project(w2c.transformPoint(model.surfacePoint(s: s, t: t))) else { return nil }
        return small.sample(x: (uv.x - fo) * fs, y: (uv.y - fo) * fs)
    }

    struct Line { var px: Double; var py: Double; var dx: Double; var dy: Double }
    var lines: [Line] = []
    var refined = 0
    // How far to look: the first search placed each side to a millimetre or two, folded
    // page or flat. A wider band would only take in lines printed near the edge. A folded
    // page's sides may be turned a little more, where the fold fit is a little off.
    var folding = 0.0
    for j in 1..<max(1, model.panelCount) { folding += abs(model.foldAngleDeg(crease: j)) }
    let du = 0.001, dv = 0.00025
    /// The side from corner i to the next as it stands (`found` false), or as found
    /// again within `reach` of there, turned by `maxTurnDeg` at most.
    func side(_ i: Int, reach: Double, maxTurnDeg: Double, wide: Bool) -> (line: Line, found: Bool) {
        let nv = Int((2 * reach / dv).rounded()) + 1
        let a = flat[i], b = flat[(i + 1) % 4]
        let len = ((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y)).squareRoot()
        guard len > 0.02 else { return (Line(px: a.x, py: a.y, dx: 1, dy: 0), false) }
        let ux = (b.x - a.x) / len, uy = (b.y - a.y) / len
        // Normal pointing out of the page.
        var nx = -uy, ny = ux
        if nx * (mid.x - a.x) + ny * (mid.y - a.y) > 0 { nx = -nx; ny = -ny }
        var line = Line(px: a.x, py: a.y, dx: ux, dy: uy)
        let skip = max(0.008, 0.05 * len)
        let nu = Int(((len - 2 * skip) / du).rounded(.down))
        guard nu >= 30 else { return (line, false) }
        // Edge points: across each cut through the side, where the colour changes most.
        var pts: [(u: Int, v: Int)] = []
        var cutsSeen = 0, cutsWithEdge = 0
        var profile = [(Double, Double, Double)?](repeating: nil, count: nv)
        var g = [Double](repeating: 0, count: nv)
        for iu in 0..<nu {
            let along = skip + (Double(iu) + 0.5) * du
            let bx = a.x + ux * along, by = a.y + uy * along
            var seen = 0
            for iv in 0..<nv {
                let off = -reach + Double(iv) * dv
                profile[iv] = colour(bx + nx * off, by + ny * off)
                if profile[iv] != nil { seen += 1 }
            }
            // Looking further off, part of a cut may fall outside the photo (a page that
            // reaches the photo's rim): the part that is seen will do.
            guard seen == nv || (wide && seen * 2 >= nv) else { continue }
            cutsSeen += 1
            var top = 0.0
            for iv in 0..<nv {
                g[iv] = 0
                guard iv >= 3, iv < nv - 3, let p = profile[iv - 3], let q = profile[iv + 3] else { continue }
                g[iv] = abs(p.0 - q.0) + abs(p.1 - q.1) + abs(p.2 - q.2)
                top = max(top, g[iv])
            }
            let floor = max(18, 0.5 * top)
            var any = false
            for iv in 3..<(nv - 3) where g[iv] >= floor && g[iv] >= g[iv - 1] && g[iv] > g[iv + 1]
                && g[iv] >= g[iv - 2] && g[iv] >= g[iv + 2] {
                pts.append((iu, iv)); any = true
            }
            if any { cutsWithEdge += 1 }
        }
        guard cutsSeen >= 30, pts.count >= 15 else {
            if wide { log.append("  side \(i), looked for further off: too little of it shows (\(cutsSeen) cuts of \(nu), \(pts.count) edge points)") }
            return (line, false)
        }
        // The straight line with the most edge points: offset and slope, by voting.
        let maxSlope = Maths.tan(maxTurnDeg * Double.pi / 180) * du / dv   // v steps per u step
        let nk = max(3, 2 * Int((maxSlope * Double(nu)).rounded(.up)) + 1)
        let uc = Double(nu) / 2
        var acc = [Float](repeating: 0, count: nk * nv)
        for p in pts {
            for ik in 0..<nk {
                let slope = -maxSlope + 2 * maxSlope * Double(ik) / Double(nk - 1)
                let v0 = Int((Double(p.v) - slope * (Double(p.u) - uc)).rounded())
                guard v0 >= 0, v0 < nv else { continue }
                acc[ik * nv + v0] += 1
            }
        }
        var bestScore = 0.0, bestK = 0, bestV = 0, bestCount = 0.0
        for ik in 0..<nk {
            for iv in 1..<(nv - 1) {
                let count = Double(acc[ik * nv + iv - 1] + acc[ik * nv + iv] + acc[ik * nv + iv + 1])
                let offMM = abs(-reach + Double(iv) * dv) * 1000
                let sc = count * (1 - (wide ? 0.004 : 0.03) * offMM)
                if sc > bestScore { bestScore = sc; bestK = ik; bestV = iv; bestCount = count }
            }
        }
        guard bestCount >= 0.55 * Double(wide ? max(cutsWithEdge, cutsSeen / 2) : cutsSeen) else {
            if wide { log.append("  side \(i), looked for further off: no one line (\(Int(bestCount)) of \(cutsSeen) cuts agree, \(cutsWithEdge) show an edge)") }
            return (line, false)
        }
        // Polish: least squares through the points near that line.
        let slope0 = -maxSlope + 2 * maxSlope * Double(bestK) / Double(nk - 1)
        var su = 0.0, sv = 0.0, suu = 0.0, suv = 0.0, cnt = 0.0
        for p in pts {
            let pred = Double(bestV) + slope0 * (Double(p.u) - uc)
            guard abs(Double(p.v) - pred) <= 2.5 else { continue }
            let uu = Double(p.u) - uc
            su += uu; sv += Double(p.v); suu += uu * uu; suv += uu * Double(p.v); cnt += 1
        }
        let det = cnt * suu - su * su
        guard cnt >= 10, abs(det) > 1e-9 else { return (line, false) }
        let slope = (cnt * suv - su * sv) / det
        let v0 = (sv - slope * su) / cnt
        let off = -reach + v0 * dv
        let along = skip + (uc + 0.5) * du
        let tilt = slope * dv / du
        line.px = a.x + ux * along + nx * off
        line.py = a.y + uy * along + ny * off
        let dl = (1 + tilt * tilt).squareRoot()
        line.dx = (ux + nx * tilt) / dl; line.dy = (uy + ny * tilt) / dl
        log.append(String(format: "  side %d%@: moved %.1f mm, turned %.2f°, %d of %d cuts agree", i, wide ? ", looked for further off" : "",
                          off * 1000, Maths.atan(tilt) * 180 / Double.pi, Int(bestCount), cutsSeen))
        return (line, true)
    }
    /// The four corners where the lines meet: corner i is where side i−1 meets side i.
    func meet(_ lines: [Line]) -> [Vec2]? {
        var out = flat
        for i in 0..<4 {
            let l1 = lines[(i + 3) % 4], l2 = lines[i]
            let det = l1.dx * l2.dy - l1.dy * l2.dx
            guard abs(det) > 0.3 else { return nil }
            let t = ((l2.px - l1.px) * l2.dy - (l2.py - l1.py) * l2.dx) / det
            out[i] = Vec2(l1.px + l1.dx * t, l1.py + l1.dy * t)
        }
        return out
    }
    let narrowTurn = min(3.0, 1.0 + 0.07 * folding)
    var foundAt = [Bool](repeating: false, count: 4)
    for i in 0..<4 {
        let r = side(i, reach: 0.004, maxTurnDeg: narrowTurn, wide: false)
        lines.append(r.line); foundAt[i] = r.found
        if r.found { refined += 1 }
    }
    // A side not found within the narrow band, in an outline that is not a rectangle:
    // the first search may have put that side well off (a page that bulges has sides
    // that lean in the picture seen from above). Look for it further off, and keep what
    // is found only if it makes the unfolded outline more nearly a rectangle. A sheet of
    // paper is one; a line of print a centimetre inside its edge rarely completes one.
    if wideSearch {
        func unsquare(_ l: [Line]) -> Double? {
            guard let c = meet(l) else { return nil }
            let fp = flatPage(corners: c, refinedSides: 0)
            return fp.worstAngleDeg + 100 * fp.sideMismatch
        }
        for i in 0..<4 where !foundAt[i] {
            guard let before = unsquare(lines), before > 3.0 else { break }
            let r = side(i, reach: 0.016, maxTurnDeg: 6, wide: true)
            guard r.found else { continue }
            var trial = lines
            trial[i] = r.line
            if let after = unsquare(trial), after < 0.6 * before {
                lines = trial; foundAt[i] = true; refined += 1
                log.append(String(format: "    kept: the outline is nearer a rectangle (%.1f, was %.1f; degrees off square plus percent of side mismatch)", after, before))
            } else {
                log.append("    not kept: the outline is no nearer a rectangle")
            }
        }
    }
    // Corners again: corner i is where side i−1 meets side i.
    if refined > 0, let out = meet(lines) { flat = out }
    return flatPage(corners: flat, refinedSides: refined)
}

/// Measures a four-cornered outline in flat coordinates: its turn, box and squareness.
func flatPage(corners flat: [Vec2], refinedSides: Int) -> FlatPage {
    func side(_ i: Int) -> Vec2 { Vec2(flat[(i + 1) % 4].x - flat[i].x, flat[(i + 1) % 4].y - flat[i].y) }
    func len(_ v: Vec2) -> Double { (v.x * v.x + v.y * v.y).squareRoot() }
    // Direction modulo a quarter turn: average the angles times four.
    var sx = 0.0, sy = 0.0
    for i in 0..<4 {
        let v = side(i)
        let a = Maths.atan2(v.y, v.x) * 4
        sx += Maths.cos(a) * len(v); sy += Maths.sin(a) * len(v)
    }
    let rotation = Maths.atan2(sy, sx) / 4        // within ±45°
    let c = Maths.cos(rotation), sn = Maths.sin(rotation)
    var b = FlatBounds(sMin: .infinity, sMax: -.infinity, tMin: .infinity, tMax: -.infinity)
    for p in flat {
        let s = p.x * c + p.y * sn, t = -p.x * sn + p.y * c
        b.sMin = min(b.sMin, s); b.sMax = max(b.sMax, s); b.tMin = min(b.tMin, t); b.tMax = max(b.tMax, t)
    }
    var alongS: [Double] = [], alongT: [Double] = []
    var worst = 0.0
    for i in 0..<4 {
        let v = side(i), u = side((i + 1) % 4)
        let cosA = (v.x * u.x + v.y * u.y) / max(1e-12, len(v) * len(u))
        worst = max(worst, abs(Maths.acos(max(-1, min(1, cosA))) * 180 / Double.pi - 90))
        if abs(v.x * c + v.y * sn) >= abs(-v.x * sn + v.y * c) { alongS.append(len(v)) } else { alongT.append(len(v)) }
    }
    func mean(_ v: [Double]) -> Double { v.isEmpty ? 0 : v.reduce(0, +) / Double(v.count) }
    func mismatch(_ v: [Double]) -> Double { v.count == 2 ? abs(v[0] - v[1]) / max(1e-9, mean(v)) : 1 }
    return FlatPage(corners: flat, rotation: rotation, bounds: b, lengthAlongS: mean(alongS), lengthAlongT: mean(alongT),
                    refinedSides: refinedSides, worstAngleDeg: worst,
                    sideMismatch: max(mismatch(alongS), mismatch(alongT)))
}

/// A check on the outline once the sheet is fitted: does the page go on beyond one of
/// its sides? It does when the depth readings just outside that side lie on the sheet's
/// own surface carried on, and the photo there looks as much like the paper as it does
/// just inside. Then the side is likely a line printed on the page (or a crease), and
/// the page's true edge was not seen. Returns such a side's index, or nil.
func sideThePageRunsPast(page: FlatPage, model: FoldModel, depth: DepthReading, still: RGB8Image,
                         intrinsics k: Intrinsics, worldToCamera w2c: Mat4, log: inout [String]) -> Int? {
    let c = page.corners
    guard c.count == 4 else { return nil }
    var mid = Vec2(0, 0)
    for p in c { mid.x += p.x / 4; mid.y += p.y / 4 }
    struct Side { var ax: Double; var ay: Double; var ux: Double; var uy: Double; var nx: Double; var ny: Double; var len: Double }
    var sides: [Side] = []
    for i in 0..<4 {
        let a = c[i], b = c[(i + 1) % 4]
        let len = max(1e-9, ((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y)).squareRoot())
        let ux = (b.x - a.x) / len, uy = (b.y - a.y) / len
        var nx = -uy, ny = ux
        if nx * (mid.x - a.x) + ny * (mid.y - a.y) > 0 { nx = -nx; ny = -ny }     // outward
        sides.append(Side(ax: a.x, ay: a.y, ux: ux, uy: uy, nx: nx, ny: ny, len: len))
    }
    // Every depth reading near the sheet: where it is on the sheet, and its colour.
    struct Sample { var side: Int; var outside: Bool; var height: Double; var colour: (Double, Double, Double) }
    let near = 0.006, far = 0.030
    // Each reading is worked out alone: the rows run in bands at once, and what each row
    // finds is joined in the rows' order.
    var rowSamples = [[Sample]](repeating: [], count: depth.height)
    var rowInner = [[(Double, Double, Double)]](repeating: [], count: depth.height)
    rowSamples.withUnsafeMutableBufferPointer { rowSamples in
        rowInner.withUnsafeMutableBufferPointer { rowInner in
            concurrentBands(depth.height, minBand: 4) { rows in
                for v in rows {
                    var samples: [Sample] = []
                    var inner: [(Double, Double, Double)] = []
                    for u in 0..<depth.width {
                        let d = depth.depth[v * depth.width + u]
                        guard isValidDepth(d) else { continue }
                        let p = depth.cameraToWorld.transformPoint(depth.intrinsics.lift(u: Double(u), v: Double(v), depth: Double(d)))
                        let f = model.unfold(p)
                        guard abs(f.height) < 0.05 else { continue }
                        // Signed distance outside each side; the reading belongs to the side it is furthest outside of.
                        var worst = -Double.infinity, which = 0, along = 0.0
                        for (i, sd) in sides.enumerated() {
                            let o = (f.s - sd.ax) * sd.nx + (f.t - sd.ay) * sd.ny
                            if o > worst { worst = o; which = i; along = (f.s - sd.ax) * sd.ux + (f.t - sd.ay) * sd.uy }
                        }
                        guard let uv = k.project(w2c.transformPoint(p)), let col = still.sample(x: uv.x, y: uv.y) else { continue }
                        if worst < -far {
                            if (u + v) % 3 == 0 { inner.append(col) }
                            continue
                        }
                        let sd = sides[which]
                        guard along > 0.12 * sd.len, along < 0.88 * sd.len else { continue }
                        if worst >= near && worst <= far {
                            samples.append(Sample(side: which, outside: true, height: f.height, colour: col))
                        } else if worst <= -near {
                            // Just inside: nearest side by the same measure.
                            samples.append(Sample(side: which, outside: false, height: f.height, colour: col))
                        }
                    }
                    rowSamples[v] = samples
                    rowInner[v] = inner
                }
            }
        }
    }
    let samples = rowSamples.flatMap { $0 }
    let inner = rowInner.flatMap { $0 }
    guard inner.count >= 30 else { return nil }
    func med(_ v: [Double]) -> Double { let s = v.sorted(); return s[s.count / 2] }
    let paper = (med(inner.map { $0.0 }), med(inner.map { $0.1 }), med(inner.map { $0.2 }))
    let unit = max(50, 0.299 * paper.0 + 0.587 * paper.1 + 0.114 * paper.2)
    func isPaper(_ a: (Double, Double, Double)) -> Bool {
        PaperModel.runsPastPaper(a, paper: paper, unit: unit)
    }
    var found: Int?
    for i in 0..<4 {
        var outN = 0, outPaper = 0, inN = 0, inPaper = 0
        var heights: [Double] = []
        for s in samples where s.side == i {
            if s.outside {
                outN += 1
                heights.append(s.height)
                if isPaper(s.colour) { outPaper += 1 }
            } else {
                inN += 1
                if isPaper(s.colour) { inPaper += 1 }
            }
        }
        guard outN >= 30, inN >= 30 else { continue }
        // The middle height, so that depth noise does not hide a surface that carries on.
        let off = med(heights)
        let po = Double(outPaper) / Double(outN), pi = Double(inPaper) / Double(inN)
        log.append(String(format: "  beyond side %d: depth %.1f mm off the sheet carried on; paper colour %.0f%% outside, %.0f%% inside",
                          i, off * 1000, po * 100, pi * 100))
        if abs(off) <= 0.002 && po >= 0.4 && po >= pi - 0.25 && found == nil { found = i }
    }
    return found
}
