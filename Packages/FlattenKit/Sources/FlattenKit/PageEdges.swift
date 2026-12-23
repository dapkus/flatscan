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
//   3. In that picture (`findPageOutline`): colour gradients → edge pixels → straight
//      line candidates in two perpendicular families (Hough) → every choice of four
//      lines that encloses the centre is scored. The score rewards edge pixels along the
//      four sides, one paper colour just inside all round, another colour just outside,
//      a step down in depth across a side, a common paper size, and size. It counts
//      against a side with the page's own paper colour beyond it and no depth step (a
//      printed line), and throws out an outline with a cliff in height inside it (two
//      things, not one sheet).
//   4. The depth pixels inside the outline are the page. The fold model is fitted to
//      those only.
//   5. With the fold model fitted, each side is looked for again in the unfolded page,
//      in the full photo, in a narrow band (`refinePageInFlat`). The outline is then
//      checked: is it a rectangle, does the sheet fit the depth inside it, and does the
//      page go on beyond a side (`sideThePageRunsPast`)? If not sure, it is dropped.
//
// A page that is wavy rather than folded has sides that wander. Each candidate line may
// therefore follow the edge pixels a little to either side, changing its offset slowly
// (`tracePath`); straight sides are tried first. Kinks are not used to find creases.
//
// Depth confirms a side (a step down outside it), and stands in for the photo where
// white paper lies over white paper, but it never places a side: at 256×192 it is far
// too coarse. Depth also vetoes (a step up outside a side, a cliff inside the outline).

public struct PageEdgeOptions {
    // MARK: Switches: an on/off for a rule (6)
    /// A sheet carries on across a band of colour or a spine: a larger outline is taken
    /// when the smaller one's two neighbouring sides run straight on to its corners as
    /// edges, the surface does not step at the line, and no table lies between.
    public var carriesOnPastABand = true
    /// When no page is found with sides along the commonest direction of the picture's
    /// edges, the next commonest directions are tried (three at most).
    public var triesOtherDirections = true
    /// Of two outlines one inside the other, the inner is the page when it holds the
    /// middle of the view, is an edge all round, and what lies between them is one
    /// plain colour darker than it (a note on an envelope, a sheet on a folder).
    public var sheetOnALargerThing = true
    /// Steps in height along one line down the middle of an outline (the gutter of an open
    /// book, the fold of a card) do not make it two things.
    public var boundDownTheMiddle = true
    /// Steps in height that all lie in one small patch of an outline do not make it two things.
    public var stepsInOnePatch = true
    /// Rules and score terms of the outline search switched off, by name, to measure what
    /// each one does (`tools/ablate.py`, docs/STOCKTAKE.md). Empty, the default: all on.
    /// The names are `PageEdgeOptions.rules`.
    public var without: Set<String> = []
    // MARK: Physics: fixed (1)
    /// Smaller sheets (a banknote, a card) are looked for too, down to this side, meters.
    /// Their outlines are kept apart from the others', so that none of those is crowded
    /// out of the search by them.
    public var smallSide = 0.05
    /// What `without` may name. Rules of the search, then terms of the score (`t-`), then
    /// the checks made once the sheet is fitted (`check-`), then the mark of a thin margin
    /// of the one judge (`thin-margin`, which moves no outline), then the judge's own choice
    /// where its first outline is a spread (`judge-spread`). Last, the judge weighing everything the search
    /// formed (`weigh-pool`: the judge's first outline is the page, whatever the rules chose), and two of the
    /// sources it weighs: the rules' own outline (`pool-rules`) and the outlines of every edge direction
    /// (`pool-edges`, EdgeOutlines.swift).
    public static let rules = ["cliff", "cliff-patch", "patch", "middle", "cut-short", "band", "carry", "print-block",
                               "whole-sheet", "runs-past", "leaning", "inner", "prior", "kinked", "directions",
                               "t-step-down", "t-paper-outside", "t-runs-on", "t-unproven", "t-rim", "t-depth",
                               "t-paper-size", "t-area", "t-angle",
                               "check-rectangle", "check-one-sheet", "check-runs-past", "thin-margin", "judge-spread",
                               "weigh-pool", "pool-rules", "pool-edges"]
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
    /// The page is accepted when its confidence (0…1) reaches this.
    static let minConfidence = 0.5
    /// The confidence of an outline the judge chose with no lead over the next different one; with a lead of
    /// `OutlinePool.sureMargin` or more it is 1. Above `minConfidence` by enough that one check after the fit
    /// (Stages/JudgeOutline.swift) marks the page and does not drop it.
    static let leastJudgedConfidence = 0.65
    /// The judge's first outline is the page only when each of its sides is supported as an edge, by the
    /// photo or by a step down in the depth, along this share of it or more.
    static let leastSideSupport = 0.4
    /// The rules' outline stands, unweighed, when its confidence reaches this: its line score is 0.8 or more.
    /// Under it the judge chooses. Of 0.5 (only where the rules find no page), 0.6, 0.7, 0.8, 0.9, 1 and
    /// "never", chosen leaving each document of the dev set out (docs/STAGES.md section 6).
    static let rulesSure = 1.0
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

private struct LineCandidate {
    var family: Int
    var nx: Double, ny: Double
    var rho: Double
    var votes: Float
    var tMin = 0
    /// Offset of the traced path from the line at each step along it, pixels.
    var offset: [Int8] = []
    /// Number of covered steps before each step (one longer than `offset`): along the
    /// traced path, and along the straight line itself.
    var cum: [Int32] = []
    var cumStraight: [Int32] = []
    /// Colour a few pixels to the +normal and −normal side of the path at each step.
    var plus: [Float] = []
    var minus: [Float] = []

    func point(t: Double, offset o: Double = 0) -> Vec2 {
        Vec2((rho + o) * nx - t * ny, (rho + o) * ny + t * nx)
    }
}

@inline(__always) private func angleDiff180(_ a: Double, _ b: Double) -> Double {
    var d = (a - b).truncatingRemainder(dividingBy: Double.pi)
    if d > Double.pi / 2 { d -= Double.pi } else if d <= -Double.pi / 2 { d += Double.pi }
    return d
}

/// Looks for the page in the rectified photo. `heights` is optional depth evidence.
///
/// `prior` is an outline already chosen in another picture of the same scene (the first
/// search, on the plane of the middle of the view), as pixels of this picture. Two
/// searches that each weigh a whole page against the page cut short at a line of print
/// can come down on different sides, on score differences of a hundredth. So with a
/// prior: if this search takes the same outline, its sides are the lines nearest the
/// prior's; if it takes a smaller one, the prior stands; if it takes a larger one, or
/// nothing here is close to the prior or scores near the best, this search's stands.
///
/// `direction` sets the direction of the page's sides (radians) in place of the commonest
/// edge direction: the search tries others itself when the commonest gives no page.
func findPageOutline(rect: RectifiedPhoto, heights: HeightMap?, options: PageEdgeOptions,
                     wantDebug: Bool, prior: [Vec2]? = nil, direction: Double? = nil) -> PageSearch {
    var result = PageSearch()
    // Read once: looking up the environment is slow.
    let verbose = ProcessInfo.processInfo.environment["FLATSCAN_EDGE_VERBOSE"] != nil
    let without = options.without
    let prior = without.contains("prior") ? nil : prior
    /// A rule or score term is on unless `options.without` names it.
    func on(_ rule: String) -> Bool { without.isEmpty || !without.contains(rule) }
    let w = rect.width, h = rect.height, n = w * h
    let scale = rect.pixelsPerMeter / 1000        // pixels per millimetre
    let centre = rect.pixel(Vec2(0, 0))
    let cx = centre.x, cy = centre.y

    // Usable pixels: valid, and not next to the rim of the photo.
    var ok = rect.valid
    for _ in 0..<2 {
        var next = ok
        for y in 0..<h {
            for x in 0..<w where ok[y * w + x] {
                if x == 0 || y == 0 || x == w - 1 || y == h - 1
                    || !ok[y * w + x - 1] || !ok[y * w + x + 1] || !ok[(y - 1) * w + x] || !ok[(y + 1) * w + x] {
                    next[y * w + x] = false
                }
            }
        }
        ok = next
    }

    // Blur a little (3×3), then colour gradients (Sobel on each channel, joined as the
    // largest eigenvector of their structure tensor: Di Zenzo).
    // Each pixel of both passes is worked out alone: the rows run in bands at once.
    var blur = [Float](repeating: 0, count: n * 3)
    if h > 2 {
        rect.rgb.withUnsafeBufferPointer { src in
            blur.withUnsafeMutableBufferPointer { dst in
                concurrentBands(h - 2, minBand: 8) { band in
                    for y in (band.lowerBound + 1)..<(band.upperBound + 1) {
                        for x in 1..<(w - 1) {
                            let i = (y * w + x) * 3
                            for c in 0..<3 {
                                let up = i - w * 3 + c, here = i + c, down = i + w * 3 + c
                                let a: Float = src[up - 3] + src[up + 3] + src[down - 3] + src[down + 3]
                                let b: Float = src[up] + src[down] + src[here - 3] + src[here + 3]
                                dst[here] = (a + 2 * b + 4 * src[here]) / 16
                            }
                        }
                    }
                }
            }
        }
    }
    var mag = [Float](repeating: 0, count: n)
    var ang = [Float](repeating: 0, count: n)
    if h > 4 {
        blur.withUnsafeBufferPointer { b in
            ok.withUnsafeBufferPointer { ok in
                mag.withUnsafeMutableBufferPointer { mag in
                    ang.withUnsafeMutableBufferPointer { ang in
                        concurrentBands(h - 4, minBand: 8) { band in
                            for y in (band.lowerBound + 2)..<(band.upperBound + 2) {
                                for x in 2..<(w - 2) where ok[y * w + x] {
                                    let i = (y * w + x) * 3
                                    var gxx: Float = 0, gyy: Float = 0, gxy: Float = 0
                                    for c in 0..<3 {
                                        let up = i - w * 3 + c, here = i + c, down = i + w * 3 + c
                                        let tl: Float = b[up - 3], tc: Float = b[up], tr: Float = b[up + 3]
                                        let ml: Float = b[here - 3], mr: Float = b[here + 3]
                                        let bl: Float = b[down - 3], bc: Float = b[down], br: Float = b[down + 3]
                                        let right: Float = tr + 2 * mr + br, left: Float = tl + 2 * ml + bl
                                        let lower: Float = bl + 2 * bc + br, upper: Float = tl + 2 * tc + tr
                                        let gx: Float = (right - left) / 8
                                        let gy: Float = (lower - upper) / 8
                                        gxx += gx * gx; gyy += gy * gy; gxy += gx * gy
                                    }
                                    let d = ((gxx - gyy) * (gxx - gyy) + 4 * gxy * gxy).squareRoot()
                                    mag[y * w + x] = (0.5 * (gxx + gyy + d)).squareRoot()
                                    ang[y * w + x] = 0.5 * Maths.atan2f(2 * gxy, gxx - gyy)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    // Threshold from the picture itself: a multiple of the median gradient.
    var sampleMags: [Float] = []
    var i = 0
    while i < n { if ok[i] { sampleMags.append(mag[i]) }; i += 7 }
    guard sampleMags.count > 200 else { result.log.append("too little of the photo falls on the plane"); return result }
    sampleMags.sort()
    let medianMag = sampleMags[sampleMags.count / 2]
    let threshold = max(1.5, 2.0 * medianMag)

    // Edge pixels: gradient above the threshold and largest along its own direction.
    var edgeAngle = [Float](repeating: .nan, count: n)
    var edges: [(x: Int, y: Int, a: Double)] = []
    for y in 2..<(h - 2) {
        for x in 2..<(w - 2) {
            let m = mag[y * w + x]
            guard m >= threshold else { continue }
            let a = ang[y * w + x]
            let dx = Int((Maths.cosf(a)).rounded()), dy = Int((Maths.sinf(a)).rounded())
            guard m >= mag[(y + dy) * w + x + dx], m > mag[(y - dy) * w + x - dx] else { continue }
            edgeAngle[y * w + x] = a
            edges.append((x, y, Double(a)))
        }
    }
    result.log.append("rectified \(w)x\(h) at \(scale) px/mm; \(edges.count) edge pixels; gradient threshold \(threshold)")
    guard edges.count >= 100 else { result.log.append("hardly any edges in the photo"); return result }

    // The page's direction: the commonest edge direction, taken modulo a quarter turn
    // and counted more near the centre.
    let rad = Double.pi / 180
    var hist = [Double](repeating: 0, count: 180)
    let sigma = 100 * scale
    for e in edges {
        let d2 = (Double(e.x) - cx) * (Double(e.x) - cx) + (Double(e.y) - cy) * (Double(e.y) - cy)
        var a = e.a.truncatingRemainder(dividingBy: Double.pi / 2)
        if a < 0 { a += Double.pi / 2 }
        hist[min(179, Int(a / rad * 2))] += Maths.exp(-d2 / (2 * sigma * sigma)) + 0.15
    }
    var bestBin = 0
    var bestVal = -1.0
    for b in 0..<180 {
        var s = 0.0
        for d in -3...3 { s += hist[(b + d + 180) % 180] }
        if s > bestVal { bestVal = s; bestBin = b }
    }
    var num = 0.0, den = 0.0
    for d in -4...4 { let v = hist[(bestBin + d + 180) % 180]; num += v * Double(d); den += v }
    var theta0 = (Double(bestBin) + 0.5 + (den > 0 ? num / den : 0)) / 2 * rad
    if theta0 > Double.pi / 4 { theta0 -= Double.pi / 2 }
    // Other directions the picture's edges run in, most edges first: tried when the
    // commonest gives no page. A small page on a table with a grain, or beside larger
    // things, is not what most of the edges belong to.
    var otherDirections: [Double] = []
    if direction == nil, options.triesOtherDirections, !options.without.contains("directions") {
        var sums = [Double](repeating: 0, count: 180)
        for b in 0..<180 { for d in -3...3 { sums[b] += hist[(b + d + 180) % 180] } }
        func apart(_ a: Int, _ b: Int) -> Int { let d = abs(a - b) % 180; return min(d, 180 - d) }
        var taken = [bestBin]
        while otherDirections.count < 3 {
            var top = -1.0, at = -1
            for b in 0..<180 where sums[b] > top && taken.allSatisfy({ apart($0, b) >= 20 })
                && sums[b] >= sums[(b + 179) % 180] && sums[b] >= sums[(b + 1) % 180] { top = sums[b]; at = b }
            guard at >= 0, top >= 0.15 * bestVal else { break }
            taken.append(at)
            var n2 = 0.0, d2 = 0.0
            for d in -4...4 { let v = hist[(at + d + 180) % 180]; n2 += v * Double(d); d2 += v }
            var t = (Double(at) + 0.5 + (d2 > 0 ? n2 / d2 : 0)) / 2 * rad
            if t > Double.pi / 4 { t -= Double.pi / 2 }
            otherDirections.append(t)
        }
    }
    if let d = direction { theta0 = d }

    // Hough transform, two families of lines: normals near theta0 and a quarter turn on.
    let spread = 8.0, stepDeg = 0.5
    let nAngles = Int(2 * spread / stepDeg) + 1
    let diag = Int((Double(w * w + h * h)).squareRoot().rounded(.up)) + 2
    let nRho = 2 * diag + 1
    var acc = [Float](repeating: 0, count: 2 * nAngles * nRho)
    var cosT = [Double](repeating: 0, count: 2 * nAngles), sinT = cosT
    for f in 0..<2 {
        for j in 0..<nAngles {
            let a = theta0 + Double(f) * Double.pi / 2 + (Double(j) * stepDeg - spread) * rad
            cosT[f * nAngles + j] = Maths.cos(a); sinT[f * nAngles + j] = Maths.sin(a)
        }
    }
    let voteTol = 10.0
    for e in edges {
        let x = Double(e.x) - cx, y = Double(e.y) - cy
        for f in 0..<2 {
            let diff = angleDiff180(e.a, theta0 + Double(f) * Double.pi / 2) / rad
            guard abs(diff) <= spread + voteTol else { continue }
            let j0 = max(0, Int(((diff - voteTol + spread) / stepDeg).rounded(.up)))
            let j1 = min(nAngles - 1, Int(((diff + voteTol + spread) / stepDeg).rounded(.down)))
            guard j0 <= j1 else { continue }
            for j in j0...j1 {
                let q = f * nAngles + j
                let r = Int((x * cosT[q] + y * sinT[q]).rounded()) + diag
                acc[q * nRho + r] += 1
            }
        }
    }
    // Peaks, strongest first; near-duplicates of a stronger line are dropped.
    struct Peak { var v: Float; var q: Int; var r: Int }
    var peaks: [Peak] = []
    let minVotes = Float(max(12, 20 * scale))
    for q in 0..<(2 * nAngles) {
        let base = q * nRho
        for r in 2..<(nRho - 2) {
            let v = acc[base + r - 1] + acc[base + r] + acc[base + r + 1]
            guard v >= minVotes, acc[base + r] >= acc[base + r - 1], acc[base + r] >= acc[base + r + 1] else { continue }
            peaks.append(Peak(v: v, q: q, r: r))
        }
    }
    peaks.sort { $0.v > $1.v }
    let minHalf = 12 * scale
    var groups = [[LineCandidate]](repeating: [], count: 4)
    let span = 60 * scale
    for p in peaks {
        let f = p.q / nAngles
        let rho = Double(p.r - diag)
        guard abs(rho) >= minHalf else { continue }
        let g = f * 2 + (rho > 0 ? 1 : 0)
        guard groups[g].count < PageEdgeLimits.candidatesPerSide else { continue }
        let cand = LineCandidate(family: f, nx: cosT[p.q], ny: sinT[p.q], rho: rho, votes: p.v)
        let a = cand.point(t: -span), b = cand.point(t: span)
        var duplicate = false
        for o in groups[g] {
            if abs(a.x * o.nx + a.y * o.ny - o.rho) < 4.5 && abs(b.x * o.nx + b.y * o.ny - o.rho) < 4.5 { duplicate = true; break }
        }
        if !duplicate { groups[g].append(cand) }
    }
    result.log.append(String(format: "page direction %.1f°; line candidates %d/%d/%d/%d", theta0 / rad,
                             groups[0].count, groups[1].count, groups[2].count, groups[3].count))

    var scene = OutlineScene(width: w, height: h, pixelsPerMM: scale, usable: ok, colour: blur,
                             edgeAngle: edgeAngle, heights: heights)
    scene.regions = RegionGrid(scene: scene)
    result.scene = scene
    let candidates = groups
    var debugLines: [[(Double, Double, Double, Int, [Int8])]] = []
    /// One search over the line candidates. `reach` is how far, in pixels, a side may
    /// wander from its line; `maxAngle` how far a corner may be from square, degrees.
    // The outlines the rules turned down as more than one thing (a step in height inside): the judge does
    // not weigh them, or others that are the same outline.
    var turnedDown: [[Vec2]] = []
    func attempt(reach: Int, maxAngle: Double) -> CoarsePage? {
        var groups = candidates
        // Trace each candidate: follow the edge pixels near the line, and note the colours
        // on either side.
        // Real paper is never quite straight: an edge within this of the line is on it.
        let wave = min(reach, max(1, Int((2 * scale).rounded())))
        func tracePath(_ c: inout LineCandidate) {
            var tMin = Int.max, tMax = Int.min
            for t in -diag...diag {
                let p = c.point(t: Double(t))
                let x = Int((p.x + cx).rounded()), y = Int((p.y + cy).rounded())
                if x >= 2 && y >= 2 && x < w - 2 && y < h - 2 { tMin = min(tMin, t); tMax = max(tMax, t) }
            }
            guard tMin <= tMax else { return }
            let len = tMax - tMin + 1
            let no = 2 * reach + 1
            let lineAngle = Maths.atan2(c.ny, c.nx)
            // hit[t][o]: an edge pixel of the right direction at offset o − reach.
            var hit = [Bool](repeating: false, count: len * (no + 2))
            for ti in 0..<len {
                for oi in 0..<(no + 2) {
                    let p = c.point(t: Double(tMin + ti), offset: Double(oi - reach - 1))
                    let x = Int((p.x + cx).rounded()), y = Int((p.y + cy).rounded())
                    guard x >= 0, y >= 0, x < w, y < h else { continue }
                    let a = edgeAngle[y * w + x]
                    if !a.isNaN && abs(angleDiff180(Double(a), lineAngle)) < 0.35 { hit[ti * (no + 2) + oi] = true }
                }
            }
            @inline(__always) func covered(_ ti: Int, _ oi: Int) -> Bool {
                let b = ti * (no + 2) + oi
                return hit[b] || hit[b + 1] || hit[b + 2]
            }
            // Blocks of a few steps share one offset; the offset may change by one pixel
            // from block to block, at a price. Best path by dynamic programming.
            let block = 5
            let nb = (len + block - 1) / block
            var best = [Float](repeating: 0, count: nb * no)
            var from = [Int8](repeating: 0, count: nb * no)
            let shiftCost: Float = 1.5
            for b in 0..<nb {
                for oi in 0..<no {
                    var reward: Float = 0
                    for ti in (b * block)..<min(len, (b + 1) * block) where covered(ti, oi) { reward += 1 }
                    reward -= 0.04 * Float(abs(oi - reach))
                    if b > 0 {
                        var top = best[(b - 1) * no + oi]
                        var arg: Int8 = 0
                        if oi > 0, best[(b - 1) * no + oi - 1] - shiftCost > top { top = best[(b - 1) * no + oi - 1] - shiftCost; arg = -1 }
                        if oi < no - 1, best[(b - 1) * no + oi + 1] - shiftCost > top { top = best[(b - 1) * no + oi + 1] - shiftCost; arg = 1 }
                        reward += top
                        from[b * no + oi] = arg
                    }
                    best[b * no + oi] = reward
                }
            }
            var oi = reach
            var top = -Float.infinity
            for o in 0..<no where best[(nb - 1) * no + o] > top { top = best[(nb - 1) * no + o]; oi = o }
            var blockOffset = [Int](repeating: 0, count: nb)
            var b = nb - 1
            while b >= 0 {
                blockOffset[b] = oi
                oi += Int(from[b * no + oi])
                b -= 1
            }
            c.tMin = tMin
            c.offset = [Int8](repeating: 0, count: len)
            c.cum = [Int32](repeating: 0, count: len + 1)
            c.cumStraight = [Int32](repeating: 0, count: len + 1)
            c.plus = [Float](repeating: .nan, count: len * 3)
            c.minus = [Float](repeating: .nan, count: len * 3)
            let inset = [max(3.0, 4 * scale), max(4.0, 6.5 * scale)]
            for ti in 0..<len {
                let o = blockOffset[ti / block]
                c.offset[ti] = Int8(o - reach)
                c.cum[ti + 1] = c.cum[ti] + (covered(ti, o) ? 1 : 0)
                var onLine = false
                for q in max(0, reach - wave)...min(no - 1, reach + wave) where covered(ti, q) { onLine = true; break }
                c.cumStraight[ti + 1] = c.cumStraight[ti] + (onLine ? 1 : 0)
                for side in 0..<2 {
                    var s: (Float, Float, Float) = (0, 0, 0)
                    var good = true
                    for d in inset {
                        let p = c.point(t: Double(tMin + ti), offset: Double(o - reach) + (side == 0 ? d : -d))
                        let x = Int((p.x + cx).rounded()), y = Int((p.y + cy).rounded())
                        guard x >= 0, y >= 0, x < w, y < h, rect.valid[y * w + x] else { good = false; break }
                        let q = (y * w + x) * 3
                        s.0 += rect.rgb[q]; s.1 += rect.rgb[q + 1]; s.2 += rect.rgb[q + 2]
                    }
                    guard good else { continue }
                    let k = Float(inset.count)
                    if side == 0 { c.plus[ti * 3] = s.0 / k; c.plus[ti * 3 + 1] = s.1 / k; c.plus[ti * 3 + 2] = s.2 / k }
                    else { c.minus[ti * 3] = s.0 / k; c.minus[ti * 3 + 1] = s.1 / k; c.minus[ti * 3 + 2] = s.2 / k }
                }
            }
        }
        // Each candidate is traced alone: they run in bands at once.
        for g in 0..<4 {
            groups[g].withUnsafeMutableBufferPointer { cands in
                concurrentBands(cands.count, minBand: 2) { range in
                    for q in range { tracePath(&cands[q]) }
                }
            }
        }
        for g in 0..<4 { groups[g].removeAll { $0.offset.isEmpty } }
        // Two candidates that ended up following the same edge pixels are one edge: keep the
        // one that covers more.
        func samePath(_ a: LineCandidate, as b: LineCandidate) -> Bool {
            var on = 0, total = 0
            var ti = 0
            while ti < a.offset.count {
                defer { ti += 6 }
                guard a.cum[ti + 1] > a.cum[ti] else { continue }
                total += 1
                let p = a.point(t: Double(a.tMin + ti), offset: Double(a.offset[ti]))
                let tb = Int((-p.x * b.ny + p.y * b.nx).rounded()) - b.tMin
                guard tb >= 0, tb < b.offset.count else { continue }
                if abs(p.x * b.nx + p.y * b.ny - b.rho - Double(b.offset[tb])) <= 1.6 { on += 1 }
            }
            return total > 0 && Double(on) >= 0.7 * Double(total)
        }
        for g in 0..<4 {
            let byCover = groups[g].sorted { ($0.cumStraight.last ?? 0) > ($1.cumStraight.last ?? 0) }
            var keep: [LineCandidate] = []
            for c in byCover where !keep.contains(where: { samePath(c, as: $0) }) { keep.append(c) }
            groups[g] = keep
        }
        if wantDebug { debugLines = groups.map { $0.map { ($0.nx, $0.ny, $0.rho, $0.tMin, $0.offset) } } }
        if verbose {
            for g in 0..<4 {
                result.log.append("  DBG group \(g): " + groups[g].map { String(format: "%.0f(%d/%d)", $0.rho, $0.cumStraight.last ?? 0, $0.offset.count) }.joined(separator: " "))
            }
        }
        guard groups.allSatisfy({ !$0.isEmpty }) else {
            result.log.append("no line on at least one side of the centre")
            return nil
        }

        // Every choice of one line per side.
        func intersect(_ a: LineCandidate, _ b: LineCandidate) -> Vec2? {
            let det = a.nx * b.ny - a.ny * b.nx
            guard abs(det) > 0.2 else { return nil }
            return Vec2((a.rho * b.ny - b.rho * a.ny) / det, (b.rho * a.nx - a.rho * b.nx) / det)
        }
        @inline(__always) func along(_ l: LineCandidate, _ p: Vec2) -> Double { -p.x * l.ny + p.y * l.nx }
        let cornerSkip = Int((4 * scale).rounded())
        let kinkWeight = 0.85
        /// Share of the side between t0 and t1 on line `l` that has edge pixels.
        func coverage(_ l: LineCandidate, _ ta: Double, _ tb: Double) -> Double {
            let lo = Int(min(ta, tb).rounded()) + cornerSkip, hi = Int(max(ta, tb).rounded()) - cornerSkip
            guard hi > lo else { return 0 }
            let a = max(lo, l.tMin) - l.tMin, b = min(hi, l.tMin + l.offset.count - 1) - l.tMin
            guard b > a else { return 0 }
            // A straight side counts in full. A side that has to be followed round kinks (a
            // folded page) counts for less, so that a flat page gets straight sides.
            let straight = Double(l.cumStraight[b + 1] - l.cumStraight[a]), path = Double(l.cum[b + 1] - l.cum[a])
            return max(straight, kinkWeight * path) / Double(hi - lo + 1)
        }
        let fullPx = PageEdgeLimits.minSide * rect.pixelsPerMeter, maxPx = PageEdgeLimits.maxSide * rect.pixelsPerMeter
        let minPx = min(PageEdgeLimits.minSide, options.smallSide) * rect.pixelsPerMeter
        // The four coverages are kept as plain numbers, so that a quad holds nothing on
        // the heap: there may be hundreds of thousands of them to sort.
        struct Quad {
            var a0: Int; var a1: Int; var b0: Int; var b1: Int; var quick: Double
            var c0: Double, c1: Double, c2: Double, c3: Double
            /// A side shorter than `minSide`: a small sheet's outline.
            var small = false
            var cov: [Double] { [c0, c1, c2, c3] }
        }
        var quads: [Quad] = []
        let A0 = groups[0], A1 = groups[1], B0 = groups[2], B1 = groups[3]
        // Corner tables: every family-0 line against every family-1 line.
        func corners(_ a: [LineCandidate], _ b: [LineCandidate]) -> [Vec2?] {
            var out: [Vec2?] = []
            for la in a { for lb in b { out.append(intersect(la, lb)) } }
            return out
        }
        let c00 = corners(A0, B0), c10 = corners(A1, B0), c01 = corners(A0, B1), c11 = corners(A1, B1)
        // Each pair of family-0 lines is worked out alone, so the pairs run in bands at
        // once; their quads are joined in the pairs' order, the order of the loops as before.
        let pairs = A0.count * A1.count
        var quadsOfPair = [[Quad]](repeating: [], count: pairs)
        quadsOfPair.withUnsafeMutableBufferPointer { out in
            concurrentBands(pairs, minBand: 4) { range in
                for pair in range {
                    let ia0 = pair / A1.count, ia1 = pair % A1.count
                    let la0 = A0[ia0], la1 = A1[ia1]
                    var found: [Quad] = []
                    for ib0 in B0.indices {
                        guard let p00 = c00[ia0 * B0.count + ib0], let p10 = c10[ia1 * B0.count + ib0] else { continue }
                        let lb0 = B0[ib0]
                        let lenB0 = abs(along(lb0, p10) - along(lb0, p00))
                        guard lenB0 >= minPx, lenB0 <= maxPx else { continue }
                        let covB0 = coverage(lb0, along(lb0, p00), along(lb0, p10))
                        for ib1 in B1.indices {
                            guard let p01 = c01[ia0 * B1.count + ib1], let p11 = c11[ia1 * B1.count + ib1] else { continue }
                            let lb1 = B1[ib1]
                            let lenA0 = abs(along(la0, p01) - along(la0, p00))
                            let lenA1 = abs(along(la1, p11) - along(la1, p10))
                            let lenB1 = abs(along(lb1, p11) - along(lb1, p01))
                            guard lenA0 >= minPx, lenA0 <= maxPx, lenA1 >= minPx, lenA1 <= maxPx,
                                  lenB1 >= minPx, lenB1 <= maxPx else { continue }
                            let cov0 = coverage(la0, along(la0, p00), along(la0, p01))
                            let cov1 = coverage(la1, along(la1, p10), along(la1, p11))
                            let cov3 = coverage(lb1, along(lb1, p01), along(lb1, p11))
                            // (The least of the four as Array.min() finds it: none is NaN.)
                            var least = cov0
                            if cov1 < least { least = cov1 }
                            if covB0 < least { least = covB0 }
                            if cov3 < least { least = cov3 }
                            let quick = 0.5 * (cov0 + cov1 + covB0 + cov3) / 4 + 0.5 * least
                            guard quick > 0.25 else { continue }
                            let small = lenB0 < fullPx || lenA0 < fullPx || lenA1 < fullPx || lenB1 < fullPx
                            found.append(Quad(a0: ia0, a1: ia1, b0: ib0, b1: ib1, quick: quick,
                                              c0: cov0, c1: cov1, c2: covB0, c3: cov3, small: small))
                        }
                    }
                    out[pair] = found
                }
            }
        }
        for q in quadsOfPair { quads.append(contentsOf: q) }
        guard !quads.isEmpty else { result.log.append("no four lines make a page-sized outline"); return nil }
        // The 3000 best, best first, as a stable sort of them all would leave them: the
        // 3000th best value is found first, and only the quads above it (and as many of
        // those equal to it as are needed, the earliest first) are sorted.
        func best(_ quads: [Quad], keep: Int) -> [Quad] {
            var quads = quads
            if quads.count > keep {
                var values = quads.map(\.quick)
                values.sort(by: >)
                let cut = values[keep - 1]
                var equalLeft = keep - values.prefix(keep).filter { $0 > cut }.count
                var kept: [Quad] = []
                kept.reserveCapacity(keep)
                for q in quads {
                    if q.quick > cut {
                        kept.append(q)
                    } else if q.quick == cut && equalLeft > 0 {
                        kept.append(q); equalLeft -= 1
                    }
                }
                quads = kept
            }
            quads.sort { $0.quick > $1.quick }
            return quads
        }
        // Small sheets' outlines are many (every box of print is one): the best of them
        // are kept beside the others, not in place of any.
        quads = best(quads.filter { !$0.small }, keep: 3000) + best(quads.filter { $0.small }, keep: 1500)
        guard !quads.isEmpty else { result.log.append("no four lines make a page-sized outline"); return nil }

        // Full score of the most promising.
        struct Scored { var quad: Quad; var score: Double; var corners: [Vec2]; var area: Double; var depthOK: Int
                        var numbers: [Double]
                        /// For each side, whether its edge runs on past its first and its second corner.
                        var runsOn: [Bool]
                        /// The paper's colour along the inside of the rim, and the colour of
                        /// what lies outside it where that is not paper (nil when too little is).
                        var paperColour: (Float, Float, Float) = (0, 0, 0)
                        var tableColour: (Float, Float, Float)? = nil
                        /// For each side: the share of what lies just outside it that is the
                        /// page's paper, and whether depth steps down across it.
                        var paperOutside: [Double] = []
                        var stepDown: [Bool] = [] }
        func colour(_ l: LineCandidate, _ ti: Int, inside: Bool) -> (Float, Float, Float)? {
            // The centre is on the +normal side of a line with negative rho.
            let plusIsInside = l.rho < 0
            let src = (inside == plusIsInside) ? l.plus : l.minus
            let v = src[ti * 3]
            return v.isNaN ? nil : (v, src[ti * 3 + 1], src[ti * 3 + 2])
        }
        // Outlines a little further from square are scored too, but only ever taken as a
        // larger page around the one chosen (see "a crumpled sheet" below): a crumpled or
        // curled sheet seen from above leans at its corners.
        let angleLimit = maxAngle < 6 ? 6.0 : maxAngle
        // Scratch for one scorer: each band of quads below has its own.
        struct ScoreScratch {
            var inner: [(Float, Float, Float)] = [], outer: [(Float, Float, Float)?] = []
            var sideOf: [Int] = []
            var channel = [[Float]](repeating: [], count: 3)
        }
        func score(_ q: Quad, _ inner: inout [(Float, Float, Float)], _ outer: inout [(Float, Float, Float)?],
                   _ sideOf: inout [Int], _ channel: inout [[Float]]) -> Scored? {
            let lines = [A0[q.a0], A1[q.a1], B0[q.b0], B1[q.b1]]
            guard let p00 = intersect(lines[0], lines[2]), let p10 = intersect(lines[1], lines[2]),
                  let p11 = intersect(lines[1], lines[3]), let p01 = intersect(lines[0], lines[3]) else { return nil }
            let ends: [(Vec2, Vec2)] = [(p00, p01), (p10, p11), (p00, p10), (p01, p11)]
            // Colours just inside and just outside, every few pixels along each side.
            inner.removeAll(keepingCapacity: true); outer.removeAll(keepingCapacity: true)
            sideOf.removeAll(keepingCapacity: true)
            for s in 0..<4 {
                let l = lines[s]
                let ta = along(l, ends[s].0), tb = along(l, ends[s].1)
                var t = Int(min(ta, tb).rounded()) + cornerSkip + 2
                let hi = Int(max(ta, tb).rounded()) - cornerSkip - 2
                while t <= hi {
                    let ti = t - l.tMin
                    if ti >= 0, ti < l.offset.count, let ci = colour(l, ti, inside: true) {
                        inner.append(ci); outer.append(colour(l, ti, inside: false)); sideOf.append(s)
                    }
                    t += 5
                }
            }
            guard inner.count >= 12 else { return nil }
            // The paper's colour: the median of the inside colours (of a sample of them).
            let stride = max(1, inner.count / 64)
            for c in 0..<3 { channel[c].removeAll(keepingCapacity: true) }
            var qi = 0
            while qi < inner.count {
                channel[0].append(inner[qi].0); channel[1].append(inner[qi].1); channel[2].append(inner[qi].2)
                qi += stride
            }
            for c in 0..<3 { channel[c].sort() }
            let half = channel[0].count / 2
            let m = (channel[0][half], channel[1][half], channel[2][half])
            let lum = 0.299 * m.0 + 0.587 * m.1 + 0.114 * m.2
            let unit = max(50, lum)
            func dist(_ a: (Float, Float, Float), _ b: (Float, Float, Float)) -> Float {
                max(abs(a.0 - b.0), abs(a.1 - b.1), abs(a.2 - b.2))
            }
            var same = 0, differs = 0, outerSeen = 0
            var paperBySide = [Int](repeating: 0, count: 4), seenBySide = [Int](repeating: 0, count: 4)
            var samplesBySide = [Int](repeating: 0, count: 4)
            for i in inner.indices {
                samplesBySide[sideOf[i]] += 1
                if dist(inner[i], m) < 0.22 * unit { same += 1 }
                if let o = outer[i] {
                    outerSeen += 1
                    seenBySide[sideOf[i]] += 1
                    if dist(o, m) > 0.16 * unit { differs += 1 } else { paperBySide[sideOf[i]] += 1 }
                }
            }
            let cIn = Double(same) / Double(inner.count)
            let cOut = outerSeen > 0 ? Double(differs) / Double(outerSeen) : 0
            // What lies around the page: the median of the outside colours that are not paper.
            var table: (Float, Float, Float)?
            do {
                var t0: [Float] = [], t1: [Float] = [], t2: [Float] = []
                for o in outer { if let o = o, dist(o, m) > 0.16 * unit { t0.append(o.0); t1.append(o.1); t2.append(o.2) } }
                if t0.count >= 8 {
                    t0.sort(); t1.sort(); t2.sort()
                    table = (t0[t0.count / 2], t1[t1.count / 2], t2[t2.count / 2])
                }
            }
            // Depth: a page stands at or above what is around it.
            var confirmed = 0, against = 0
            var stepDown = [Bool](repeating: false, count: 4)
            if let hm = heights {
                let d = max(6.0, 9 * scale)
                for s in 0..<4 {
                    let l = lines[s]
                    let sign = l.rho < 0 ? 1.0 : -1.0     // toward the inside
                    let ta = along(l, ends[s].0), tb = along(l, ends[s].1)
                    var steps: [Double] = []
                    var t = min(ta, tb) + 2 * d
                    var total = 0
                    while t <= max(ta, tb) - 2 * d {
                        total += 1
                        // Two heights on each side, carried to the line: a step shows, the
                        // slope of a panel folded up or down beyond a crease does not.
                        let pin = l.point(t: t, offset: sign * d), pout = l.point(t: t, offset: -sign * d)
                        let pin2 = l.point(t: t, offset: sign * 2 * d), pout2 = l.point(t: t, offset: -sign * 2 * d)
                        if let hi = hm.height(x: pin.x + cx, y: pin.y + cy), let ho = hm.height(x: pout.x + cx, y: pout.y + cy),
                           let hi2 = hm.height(x: pin2.x + cx, y: pin2.y + cy), let ho2 = hm.height(x: pout2.x + cx, y: pout2.y + cy) {
                            steps.append((2 * hi - hi2) - (2 * ho - ho2))
                        }
                        t += Double(hm.cell)
                    }
                    guard total > 0, steps.count * 2 >= total else { continue }
                    let step = median(steps)
                    if step > 0.003 { confirmed += 1; stepDown[s] = true } else if step < -0.005 { against += 1 }
                }
            }
            // A side with the page's own paper colour beyond it is poor evidence of an edge,
            // even with edge pixels all along it: it may be a crease, a printed rule, or a
            // box on the page. Discount each side by how much of its outside looks like paper.
            var cov = q.cov
            var paperBeyond = [Bool](repeating: false, count: 4)
            var paperOut = [Double](repeating: 0, count: 4)
            for s in 0..<4 {
                if stepDown[s], on("t-step-down") {
                    // Depth steps down across this side: an edge, even where the photo
                    // cannot show it (white paper over white paper).
                    cov[s] = max(cov[s], 0.75)
                    continue
                }
                // Where the outside is off the photo (a page that reaches the rim of the
                // picture) nothing is known about it: that part is not held against the side.
                let paper = samplesBySide[s] > 0 ? Double(paperBySide[s]) / Double(samplesBySide[s]) : 1
                paperOut[s] = paper
                if on("t-paper-outside") { cov[s] *= 1 - 0.6 * paper }
                paperBeyond[s] = paper >= 0.7
            }
            let edge = 0.5 * (cov[0] + cov[1] + cov[2] + cov[3]) / 4 + 0.5 * cov.min()!

            // Shape: corners near right angles, opposite sides near equal.
            func sub(_ a: Vec2, _ b: Vec2) -> Vec2 { Vec2(a.x - b.x, a.y - b.y) }
            func len(_ a: Vec2) -> Double { (a.x * a.x + a.y * a.y).squareRoot() }
            let ring = [p00, p10, p11, p01]
            var worstAngle = 0.0
            for i in 0..<4 {
                let u = sub(ring[(i + 1) % 4], ring[i]), v = sub(ring[(i + 3) % 4], ring[i])
                let c = (u.x * v.x + u.y * v.y) / max(1e-9, len(u) * len(v))
                worstAngle = max(worstAngle, abs(Maths.acos(max(-1, min(1, c))) / rad - 90))
            }
            guard worstAngle <= angleLimit else { return nil }
            let sideA = 0.5 * (len(sub(p01, p00)) + len(sub(p11, p10))) / rect.pixelsPerMeter
            let sideB = 0.5 * (len(sub(p10, p00)) + len(sub(p11, p01))) / rect.pixelsPerMeter
            let area = sideA * sideB
            let paper = nearestPaperSize(sideA, sideB, tolerance: 0.007) != nil

            // Paper of the page's own colour all along the outside of a side, and no step
            // down in depth there: most likely a line on the page, not its edge.
            let unproven = paperBeyond.filter { $0 }.count
            // A side whose edge runs on well past the corner belongs to something longer
            // than this outline: a larger page, a frame, a column of print.
            var runsOn = 0
            var runsOnAt = [Bool](repeating: false, count: 8)
            let beyond = Int((15 * scale).rounded())
            for s in 0..<4 {
                let l = lines[s]
                let ta = along(l, ends[s].0), tb = along(l, ends[s].1)
                let lo = Int(min(ta, tb).rounded()), hi = Int(max(ta, tb).rounded())
                for (k, (a, b)) in [(lo - cornerSkip - beyond, lo - cornerSkip), (hi + cornerSkip, hi + cornerSkip + beyond)].enumerated() {
                    let ia = a - l.tMin, ib = b - l.tMin
                    guard ia >= 0, ib < l.offset.count else { continue }
                    if Double(l.cum[ib + 1] - l.cum[ia]) >= 0.75 * Double(ib - ia + 1) {
                        runsOn += 1
                        runsOnAt[s * 2 + ((k == 0) == (ta <= tb) ? 0 : 1)] = true
                    }
                }
            }
            var total = 0.55 * edge + 0.15 * cIn + 0.20 * cOut
            if on("t-runs-on") { total -= 0.01 * Double(runsOn) }
            if on("t-unproven") { total -= 0.12 * Double(unproven) }
            // The rim of a page is mostly one colour, its paper's. An outline whose rim is
            // many colours is likely pieced together from the sides of several things.
            if on("t-rim") { total -= 0.4 * max(0, 0.5 - cIn) }
            if on("t-depth") { total += 0.025 * Double(confirmed) - 0.06 * Double(against) }
            if on("t-paper-size") { total += paper ? 0.02 : 0 }
            if on("t-area") { total += 0.06 * min(1, area.squareRoot() / 0.25) }
            if on("t-angle") { total -= 0.025 * max(0, worstAngle - 1.5) }
            return Scored(quad: q, score: total, corners: ring, area: area, depthOK: confirmed,
                          numbers: [edge, cIn, cOut, Double(confirmed), Double(against), worstAngle, sideA * 1000, sideB * 1000,
                                    paper ? 1 : 0] + cov + [Double(runsOn)], runsOn: runsOnAt,
                          paperColour: m, tableColour: table, paperOutside: paperOut, stepDown: stepDown)
        }
        func describe(_ s: Scored) -> String {
            let v = s.numbers, c = s.quad.cov
            return String(format: "edge %.2f (sides %.2f %.2f %.2f %.2f, after paper-outside discount %.2f %.2f %.2f %.2f) inside-same %.2f outside-differs %.2f depth +%d −%d angle %.1f° size %.0f×%.0f mm%@, %d side ends run on",
                          v[0], c[0], c[1], c[2], c[3], v[9], v[10], v[11], v[12], v[1], v[2], Int(v[3]), Int(v[4]), v[5], v[6], v[7],
                          v[8] > 0 ? " (paper size)" : "", Int(v[13]))
        }
        // Each quad is scored alone, so the quads run in bands at once; the scores are
        // gathered in the quads' order.
        var scoredAt = [Scored?](repeating: nil, count: quads.count)
        quads.withUnsafeBufferPointer { qs in
            scoredAt.withUnsafeMutableBufferPointer { out in
                concurrentBands(qs.count, minBand: 16) { range in
                    var k = ScoreScratch()
                    for i in range { out[i] = score(qs[i], &k.inner, &k.outer, &k.sideOf, &k.channel) }
                }
            }
        }
        var scored: [Scored] = []
        for s in scoredAt { if let s = s { scored.append(s) } }
        guard !scored.isEmpty else { result.log.append("no outline has four right angles"); return nil }
        scored.sort { $0.score > $1.score }
        // Small outlines (a side under `minSide`) are kept apart: on a table of other
        // things many a small patch has four sides, so one is taken only as a sheet lying
        // on a larger thing (see `sheetOnALargerThing`), never in its own right.
        let smallOnes = scored.filter { $0.quad.small }
        scored = scored.filter { !$0.quad.small }
        guard !scored.isEmpty else { result.log.append("no outline has four right angles"); return nil }
        // One sheet has no cliffs in it. An outline with a long step in height inside it
        // takes in more than one thing (a page and the sheet behind its edge, say). A small
        // patch standing off the rest (a lifted scrap or corner, a pen, a glitch in the
        // depth) is not a second thing: the outline round it is still one sheet. So steps
        // are not counted when what stands off the sheet's middle height is a patch, under
        // a fifth of the outline, that does not run along much of any side (along more of
        // one when the patch is mostly the paper's own shade: a corner lifted off the desk).
        func cliffCells(_ q: Scored) -> Int { cliffCells(corners: q.corners, paper: q.paperColour) }
        func cliffCells(corners: [Vec2], paper: (Float, Float, Float)? = nil, tell: Bool = false) -> Int {
            guard on("cliff"), let hm = heights else { return 0 }
            let inset = 6 * scale
            var sides: [(Double, Double, Double)] = []
            var mx = 0.0, my = 0.0
            for p in corners { mx += p.x / 4; my += p.y / 4 }
            var x0 = Double.infinity, x1 = -Double.infinity, y0 = Double.infinity, y1 = -Double.infinity
            for i in 0..<4 {
                let a = corners[i], b = corners[(i + 1) % 4]
                var nx = -(b.y - a.y), ny = b.x - a.x
                let len = max(1e-9, (nx * nx + ny * ny).squareRoot())
                nx /= len; ny /= len
                if nx * (mx - a.x) + ny * (my - a.y) < 0 { nx = -nx; ny = -ny }
                sides.append((nx, ny, nx * a.x + ny * a.y + inset))
                x0 = min(x0, a.x + cx); x1 = max(x1, a.x + cx); y0 = min(y0, a.y + cy); y1 = max(y1, a.y + cy)
            }
            let c = Double(hm.cell)
            let i0 = max(0, Int(x0 / c)), i1 = min(hm.nx - 2, Int(x1 / c)), j0 = max(0, Int(y0 / c)), j1 = min(hm.ny - 2, Int(y1 / c))
            guard i0 <= i1, j0 <= j1 else { return 0 }
            var count = 0
            var steps: [(x: Double, y: Double)] = []
            var cells: [(x: Double, y: Double, h: Float)] = []
            for j in j0...j1 {
                for i in i0...i1 {
                    let x = (Double(i) + 0.5) * c - cx, y = (Double(j) + 0.5) * c - cy
                    var inside = true
                    for sd in sides where sd.0 * x + sd.1 * y < sd.2 { inside = false; break }
                    guard inside else { continue }
                    let h = hm.smooth[j * hm.nx + i]
                    cells.append((x, y, h))
                    if abs(hm.smooth[j * hm.nx + i + 1] - h) > 0.006 || abs(hm.smooth[(j + 1) * hm.nx + i] - h) > 0.006 {
                        count += 1
                        steps.append((x, y))
                    }
                }
            }
            // Something bound or folded down its middle (an open book, a booklet, a card) has
            // a step or a steep valley there, and is still one thing. So steps that lie along
            // one straight line across the outline, square to two of its sides, from one of
            // them to the other and about half way between the other two, are not counted.
            // Steps that all lie in one small patch (a hand on the page's edge, a pen) divide
            // nothing: a second thing would have a step running along much of the outline.
            // (The rule further down asks the same of what stands off the sheet's middle
            // height, which only works for a sheet lying about flat.)
            if options.stepsInOnePatch, on("patch"), count >= 10 {
                var small = true
                for k in 0..<2 {
                    let a = sides[k], b = sides[k + 2]
                    let width = -(a.2 - inset) - (b.2 - inset)
                    let across = steps.map { $0.x * a.0 + $0.y * a.1 }
                    if width <= 0 || across.max()! - across.min()! > 0.15 * width { small = false }
                }
                if verbose, tell { result.log.append("     DBG steps \(count) in one patch: \(small)") }
                if small { return 0 }
            }
            if options.boundDownTheMiddle, on("middle"), count >= 10 {
                for k in 0..<2 {
                    let a = sides[k], b = sides[k + 2]
                    // How far across, from side k (0) to the side facing it (1).
                    let width = -(a.0 * b.0 + a.1 * b.1) > 0.9 ? -(a.2 - inset) - (b.2 - inset) : 0
                    guard width > 60 * scale else { continue }
                    let across = steps.map { ($0.x * a.0 + $0.y * a.1 - (a.2 - inset)) }
                    let mid = across.sorted()[across.count / 2]
                    if verbose, tell { result.log.append(String(format: "     DBG steps %d, across side %d: middle at %.2f of %.0f", count, k, mid / width, width)) }
                    guard mid > 0.35 * width, mid < 0.65 * width else { continue }
                    let band = 15 * scale
                    var along: [Double] = []
                    var outside = 0
                    for (i, p) in steps.enumerated() {
                        if abs(across[i] - mid) <= band { along.append(-a.1 * p.x + a.0 * p.y) } else { outside += 1 }
                    }
                    if verbose, tell {
                        let alongHigh: Double = along.max() ?? 0, alongLow: Double = along.min() ?? 0
                        let alongShare: Double = (alongHigh - alongLow) / max(1, width)
                        result.log.append(String(format: "     DBG   %d off the line; along it %.2f of the side", outside, alongShare))
                    }
                    guard outside < 10, let lo = along.min(), let hi = along.max() else { continue }
                    let c0 = corners[k], c1 = corners[(k + 1) % 4]
                    let length = ((c1.x - c0.x) * (c1.x - c0.x) + (c1.y - c0.y) * (c1.y - c0.y)).squareRoot()
                    if hi - lo >= 0.6 * length { return outside }
                }
            }
            guard count >= 10, cells.count >= 40, on("cliff-patch") else { return count }
            let middle = cells.map { $0.h }.sorted()[cells.count / 2]
            let off = cells.filter { abs($0.h - middle) > 0.006 }
            guard Double(off.count) < 0.2 * Double(cells.count) else { return count }
            // A patch of the page's own paper (a lifted corner) may run further along a side
            // than something else would be let.
            var reach = 0.4
            if let m = paper, Double(off.count) < 0.15 * Double(cells.count) {
                let lm = 0.299 * m.0 + 0.587 * m.1 + 0.114 * m.2
                var same = 0
                for p in off {
                    let x = Int(p.x + cx), y = Int(p.y + cy)
                    guard x >= 0, y >= 0, x < w, y < h else { continue }
                    let q = (y * w + x) * 3
                    let lc = 0.299 * blur[q] + 0.587 * blur[q + 1] + 0.114 * blur[q + 2]
                    if lc >= 0.6 * lm, lc <= 1.3 * lm { same += 1 }
                }
                if Double(same) >= 0.7 * Double(off.count) { reach = 0.7 }
            }
            let near = 15 * scale + inset
            for (k, sd) in sides.enumerated() {
                let a = corners[k], b = corners[(k + 1) % 4]
                let len = max(1, ((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y)).squareRoot())
                var lo = Double.infinity, hi = -Double.infinity
                for p in off where sd.0 * p.x + sd.1 * p.y - sd.2 <= near {
                    let t = -sd.1 * p.x + sd.0 * p.y
                    lo = min(lo, t); hi = max(hi, t)
                }
                if hi - lo > reach * len { return count }
            }
            return 0
        }
        /// Square enough to be chosen in its own right.
        func upright(_ s: Scored) -> Bool { s.numbers[5] <= maxAngle }
        /// Puts this attempt's candidates into the pool, each measured by the judge. It reads
        /// the candidates and changes nothing the rules look at.
        func fillPool() {
            // Each attempt is a proposer of its own: its sides straight or kinked, along its direction.
            let name = (maxAngle < 6 ? "lines-straight" : "lines-kinked") + (direction == nil ? "" : String(format: "-%.0f", theta0 / rad))
            // Its best outlines by its own score, and the best of its small sheets' outlines.
            let rings = (scored.prefix(OutlinePool.mostFromLines) + smallOnes.prefix(OutlinePool.mostSmallFromLines))
                .map { s in s.corners.map { Vec2($0.x + cx, $0.y + cy) } }
            var measured = [OutlineEvidence?](repeating: nil, count: rings.count)
            rings.withUnsafeBufferPointer { rs in
                measured.withUnsafeMutableBufferPointer { out in
                    concurrentBands(rs.count, minBand: 8) { range in
                        for i in range { out[i] = scene.evidence(ring: rs[i]) }
                    }
                }
            }
            for (i, ring) in rings.enumerated() {
                result.pool.candidates.append(OutlineCandidate(proposer: name, ring: ring, evidence: measured[i]!))
            }
        }
        // The best square enough and without a step in height inside it. The others stay
        // in the list: the rules below may take a larger outline around the choice.
        var skipped = 0, at: Int?
        for (i, s) in scored.enumerated() where upright(s) {
            if cliffCells(s) < 10 { at = i; break }
            if skipped == 0 { result.log.append("  the best outline has a step in height inside it: more than one thing. Trying the next.") }
            skipped += 1
            turnedDown.append(s.corners.map { Vec2($0.x + cx, $0.y + cy) })
            if verbose {
                result.log.append("     DBG skipped: " + describe(s))
                _ = cliffCells(corners: s.corners, paper: s.paperColour, tell: true)
            }
            if skipped > 12 { break }
        }
        guard let first = at else {
            result.log.append(skipped > 0 ? "  every likely outline has a step in height inside it" : "no outline has four right angles")
            fillPool()
            return nil
        }
        var pick = scored.remove(at: first)
        scored.insert(pick, at: 0)
        // An outline that is a larger one cut short at a line across the page (a rule, a
        // grid line, a crease) can score a shade higher than the whole page. Where the
        // larger one shares the other three sides, is nearly as good overall, and its own
        // fourth side is the better edge, the larger one is the page.
        for _ in 0..<3 {
            var better: Scored?
            var carriedOn: Scored?
            for s in scored {
                guard s.score >= pick.score - 0.08 else { break }
                let a = [pick.quad.a0, pick.quad.a1, pick.quad.b0, pick.quad.b1]
                let b = [s.quad.a0, s.quad.a1, s.quad.b0, s.quad.b1]
                let differing = (0..<4).filter { a[$0] != b[$0] }
                guard differing.count == 1, s.area > pick.area * 1.08 else { continue }
                let side = differing[0]
                // The two sides that meet the one in question, and their ends there.
                let n0 = (side < 2 ? 2 : 0) * 2 + side % 2, n1 = n0 + 2
                if s.score >= pick.score - 0.03 {
                    guard on("cut-short"), cliffCells(s) < 10 else { continue }
                    // …and its rim is as much one colour as the shorter one's (two sheets side
                    // by side are not).
                    guard s.numbers[9 + side] >= pick.numbers[9 + side], s.numbers[1] >= pick.numbers[1] - 0.05 else { continue }
                    if s.area > (better?.area ?? 0) { better = s }
                } else if on("band"), carriedOn == nil, pick.runsOn[n0], pick.runsOn[n1], !s.runsOn[n0], !s.runsOn[n1],
                          s.numbers[9 + side] >= 0.6, s.numbers[1] >= pick.numbers[1] - 0.25,
                          cliffCells(s) < 10 {
                    // A band of print along one side of a page (a coloured margin, a header)
                    // ends in a line as straight and long as the page's edge, and the band
                    // makes the true rim two colours, so the whole page scores well below
                    // the page less its band. But the two sides that meet that line give it
                    // away: both run on past it, and stop together at the larger outline's
                    // corners, where there is an edge with something other than paper beyond.
                    carriedOn = s
                }
            }
            guard let b = better ?? carriedOn else { break }
            result.log.append(String(format: "  the first choice looks cut short; taking the longer outline (score %.3f, not %.3f)", b.score, pick.score))
            result.pool.rulesTaken.append(better != nil ? "cut-short" : "band")
            pick = b
        }
        // MARK: the whole sheet, not one panel of it
        //
        // A folded sheet's crease is as straight and as long as an edge, and the panel
        // beyond it, tilted to the light another way, is another shade. So one panel can
        // outscore the whole sheet. What tells them apart: beyond a crease there is more
        // paper and the surface carries on, bent; beyond an edge there is the table.

        /// Signed distance of a point inside a convex ring from its nearest side (pixels;
        /// negative outside). Ring in centred pixel coordinates, either winding.
        func depthInside(_ p: Vec2, _ ring: [Vec2]) -> Double {
            var mx = 0.0, my = 0.0
            for c in ring { mx += c.x / 4; my += c.y / 4 }
            var least = Double.infinity
            for i in 0..<4 {
                let a = ring[i], b = ring[(i + 1) % 4]
                var nx = -(b.y - a.y), ny = b.x - a.x
                let len = max(1e-9, (nx * nx + ny * ny).squareRoot())
                nx /= len; ny /= len
                if nx * (mx - a.x) + ny * (my - a.y) < 0 { nx = -nx; ny = -ny }
                least = min(least, nx * (p.x - a.x) + ny * (p.y - a.y))
            }
            return least
        }
        func paperInAnyLight(_ c: (Float, Float, Float), paper m: (Float, Float, Float)) -> Bool {
            PaperModel.outlinePaperInAnyLight(c, paper: m)
        }
        /// Of the picture between a smaller outline and a larger one around it: the share
        /// that could be the page's paper, the share that is the table's colour, and how
        /// many pixels were looked at. Nil when the table cannot be told from paper (unless
        /// `anyTable`: then only the table's share means anything).
        func between(_ small: [Vec2], _ large: [Vec2], paper m: (Float, Float, Float),
                     table: (Float, Float, Float)?, sameLight: Bool = false,
                     anyTable: Bool = false) -> (paper: Double, table: Double, count: Int)? {
            let lm = max(50, 0.299 * m.0 + 0.587 * m.1 + 0.114 * m.2)
            guard let tb = table, anyTable || !paperInAnyLight(tb, paper: m) else { return nil }
            let lt = max(50, 0.299 * tb.0 + 0.587 * tb.1 + 0.114 * tb.2)
            var x0 = Double.infinity, x1 = -Double.infinity, y0 = Double.infinity, y1 = -Double.infinity
            for c in large { x0 = min(x0, c.x + cx); x1 = max(x1, c.x + cx); y0 = min(y0, c.y + cy); y1 = max(y1, c.y + cy) }
            let ix0 = max(0, Int(x0)), ix1 = min(w - 1, Int(x1)), iy0 = max(0, Int(y0)), iy1 = min(h - 1, Int(y1))
            guard ix0 < ix1, iy0 < iy1 else { return nil }
            let margin = 3 * scale
            var count = 0, paperLike = 0, tableLike = 0
            var y = iy0
            while y <= iy1 {
                var x = ix0
                while x <= ix1 {
                    let p = Vec2(Double(x) - cx, Double(y) - cy)
                    if ok[y * w + x], depthInside(p, large) >= margin, depthInside(p, small) <= -margin {
                        let i = (y * w + x) * 3
                        let c = (blur[i], blur[i + 1], blur[i + 2])
                        count += 1
                        if PaperModel.outlineTableLike(c, table: tb, lt: lt) { tableLike += 1 }
                        else if sameLight ? PaperModel.outlineSameLightPaper(c, paper: m, lm: lm)
                                          : paperInAnyLight(c, paper: m) { paperLike += 1 }
                    }
                    x += 2
                }
                y += 2
            }
            guard count >= 40 else { return nil }
            return (Double(paperLike) / Double(count), Double(tableLike) / Double(count), count)
        }
        /// How sharply the surface bends across a side of an outline (the change in slope
        /// from just inside to just outside, as a tangent), and whether it steps there.
        /// Nil where depth does not reach both sides.
        func bend(across a: Vec2, _ b: Vec2, ring: [Vec2]) -> (bend: Double, step: Double)? {
            guard let hm = heights else { return nil }
            var dx = b.x - a.x, dy = b.y - a.y
            let len = (dx * dx + dy * dy).squareRoot()
            guard len > 1 else { return nil }
            dx /= len; dy /= len
            var nx = -dy, ny = dx      // toward the inside
            var mx = 0.0, my = 0.0
            for c in ring { mx += c.x / 4; my += c.y / 4 }
            if nx * (mx - a.x) + ny * (my - a.y) < 0 { nx = -nx; ny = -ny }
            let d = max(6.0, 9 * scale)
            var bends: [Double] = [], steps: [Double] = []
            var t = 2 * d, total = 0
            while t <= len - 2 * d {
                total += 1
                let px = a.x + dx * t + cx, py = a.y + dy * t + cy
                if let hi = hm.height(x: px + nx * d, y: py + ny * d), let hi2 = hm.height(x: px + nx * 2 * d, y: py + ny * 2 * d),
                   let ho = hm.height(x: px - nx * d, y: py - ny * d), let ho2 = hm.height(x: px - nx * 2 * d, y: py - ny * 2 * d) {
                    // Going outward: the slope inside, then outside, in metres per metre.
                    let run = d / rect.pixelsPerMeter
                    bends.append((ho2 - ho) / run - (hi - hi2) / run)
                    steps.append((2 * hi - hi2) - (2 * ho - ho2))
                }
                t += Double(hm.cell)
            }
            guard total > 0, bends.count * 2 >= total, bends.count >= 4 else { return nil }
            return (median(bends), median(steps))
        }
        // One panel of a folded sheet: a larger outline holds this one, the picture between
        // them is paper and not table, the surface bends where this one stops and does
        // not step anywhere inside the larger, and the larger one's own sides are edges.
        // The score of a part set aside for the whole: its evidence is the whole's too.
        var partScore = 0.0
        // MARK: a block of print, not the page
        //
        // A block of print (a picture, a table, a field of text) has four straight sides
        // with one colour inside and another, the paper's, all round outside: it looks as
        // much like a page as the page does, and the two can score within a hundredth of
        // each other, so the pixels alone decide between them. The page around it is told
        // by its margin: a larger outline holds the block, what lies between the two is
        // all one plain colour, the same as the larger one's own rim, with no table in it,
        // and beyond the larger one there is something else. Then the larger one is the page.
        if on("print-block") {
            var page: Scored?
            for s in scored {
                guard s.score >= pick.score - 0.12 else { break }
                guard s.area > pick.area * 1.15, s.score > (page?.score ?? -1) else { continue }
                guard pick.corners.allSatisfy({ depthInside($0, s.corners) >= 2 * scale }) else { continue }
                guard s.numbers[1] >= 0.6, s.numbers[2] >= 0.7, cliffCells(s) < 10 else { continue }
                guard let strip = between(pick.corners, s.corners, paper: s.paperColour,
                                          table: s.tableColour ?? pick.tableColour, sameLight: true),
                      strip.paper >= 0.6, strip.table <= 0.10 else { continue }
                page = s
            }
            if let s = page {
                result.log.append(String(format: "  the first choice is a block of print with a margin of paper round it; taking the page (score %.3f, not %.3f)", s.score, pick.score))
                result.pool.rulesTaken.append("print-block")
                partScore = max(partScore, pick.score)
                pick = s
            }
        }
        if verbose {
            // What the rule below makes of the larger outlines round the choice.
            var told = 0
            for s in scored where told < 6 {
                guard s.score >= pick.score - 0.25 else { break }
                guard s.area > pick.area * 1.08, pick.corners.allSatisfy({ depthInside($0, s.corners) >= -8 * scale }) else { continue }
                told += 1
                var text = String(format: "     DBG whole-sheet %.0f×%.0f mm (score %.3f, least side %.2f, inside-same %.2f against %.2f):", s.numbers[6], s.numbers[7], s.score, s.numbers[9...12].min()!, s.numbers[1], pick.numbers[1])
                for i in 0..<4 {
                    let a = pick.corners[i], b = pick.corners[(i + 1) % 4]
                    guard depthInside(Vec2((a.x + b.x) / 2, (a.y + b.y) / 2), s.corners) > 8 * scale else { continue }
                    if let k = bend(across: a, b, ring: pick.corners) { text += String(format: " side left behind bends %.2f, steps %.1f mm;", k.bend, k.step * 1000) }
                    else { text += " side left behind: no depth;" }
                }
                if let strip = between(pick.corners, s.corners, paper: pick.paperColour, table: pick.tableColour ?? s.tableColour) {
                    text += String(format: " between: %.0f%% paper, %.0f%% table;", strip.paper * 100, strip.table * 100)
                } else { text += " between: table not told from paper;" }
                text += " steps inside: \(cliffCells(s))"
                result.log.append(text)
            }
        }
        for _ in 0..<(on("whole-sheet") ? 3 : 0) {
            var whole: Scored?
            for s in scored {
                guard s.score >= pick.score - 0.14 else { break }
                guard s.area > pick.area * 1.08, s.area > (whole?.area ?? 0) else { continue }
                guard pick.corners.allSatisfy({ depthInside($0, s.corners) >= -8 * scale }) else { continue }
                guard s.numbers[9...12].min()! >= 0.4, s.numbers[1] >= pick.numbers[1] - 0.25 else { continue }
                // The sides of the smaller one that the larger leaves behind.
                var creased = 0, left = 0
                for i in 0..<4 {
                    let a = pick.corners[i], b = pick.corners[(i + 1) % 4]
                    let mid = Vec2((a.x + b.x) / 2, (a.y + b.y) / 2)
                    guard depthInside(mid, s.corners) > 8 * scale else { continue }
                    left += 1
                    if let k = bend(across: a, b, ring: pick.corners), abs(k.bend) >= 0.07, abs(k.step) < 0.004 + 0.012 * abs(k.bend) { creased += 1 }
                }
                guard left > 0, creased == left else { continue }
                guard let strip = between(pick.corners, s.corners, paper: pick.paperColour, table: pick.tableColour ?? s.tableColour),
                      strip.table <= 0.12, strip.paper >= 0.6 else { continue }
                guard cliffCells(s) < 10 else { continue }
                whole = s
            }
            guard let s = whole else { break }
            result.log.append(String(format: "  the first choice stops at a fold with more of the sheet beyond it; taking the whole sheet (score %.3f, not %.3f)", s.score, pick.score))
            result.pool.rulesTaken.append("whole-sheet")
            partScore = max(partScore, pick.score)
            pick = s
        }
        // MARK: the page goes on past a side
        //
        // A side drawn along a line of print (a rule, the rim of a picture or a table on the
        // page) has some of the page's paper just beyond it, and no step down in depth. If a
        // larger outline that differs from the choice in that side alone scores near it, and
        // what lies between the two is the same paper in the same light, with no table and no
        // step in height, while beyond the larger one's side there is something other than
        // paper, the larger one is the page. Paper of another shade beside the page (a second
        // sheet, a panel in shadow) does not count: that is the fold rule's business above.
        for _ in 0..<(on("runs-past") ? 2 : 0) {
            var wider: Scored?
            for s in scored {
                guard s.score >= pick.score - 0.12 else { break }
                guard s.area > pick.area * 1.08, s.score > (wider?.score ?? -1) else { continue }
                let a = [pick.quad.a0, pick.quad.a1, pick.quad.b0, pick.quad.b1]
                let b = [s.quad.a0, s.quad.a1, s.quad.b0, s.quad.b1]
                let differing = (0..<4).filter { a[$0] != b[$0] }
                guard differing.count == 1 else { continue }
                let side = differing[0]
                guard !pick.stepDown[side], pick.paperOutside[side] >= 0.2 else { continue }
                guard s.stepDown[side] || s.paperOutside[side] < 0.3, s.numbers[9 + side] >= 0.5 else { continue }
                // The surface carries on across the choice's side, with no step there. (A
                // bump inside the larger outline, something lying on the page or a lifted
                // corner, is not two things; a step all along the side would be.)
                let ends: [(Int, Int)] = [(0, 3), (1, 2), (0, 1), (3, 2)]
                guard let k = bend(across: pick.corners[ends[side].0], pick.corners[ends[side].1], ring: pick.corners),
                      abs(k.step) < 0.003 else { continue }
                guard let strip = between(pick.corners, s.corners, paper: pick.paperColour,
                                          table: pick.tableColour ?? s.tableColour, sameLight: true),
                      strip.table <= 0.10, strip.paper >= 0.5 else { continue }
                wider = s
            }
            guard let s = wider else { break }
            result.log.append(String(format: "  the page goes on past a side of the first choice; taking the larger outline (score %.3f, not %.3f)", s.score, pick.score))
            result.pool.rulesTaken.append("runs-past")
            partScore = max(partScore, pick.score)
            pick = s
        }
        // MARK: the sheet carries on across a band of colour
        //
        // A band of colour along one side of a sheet (a spine, a coloured margin), or the
        // other half of a spread beyond its spine, is not the page's paper, so the rule
        // above does not see it; and the page less the band has the cleaner rim, so it
        // scores higher by any margin. What shows that the sheet carries on: the two sides
        // that meet the line run straight on past it as edges, with something else beyond
        // them, as far as a side that is itself an edge; the surface carries on across
        // the line with no step in height; and none of what lies between is the table.
        // Two things lying side by side seldom line up on both sides with no gap.
        if options.carriesOnPastABand, on("carry") {
            for _ in 0..<3 {
                var whole: Scored?
                var why: [String] = []
                for s in scored {
                    guard s.score >= pick.score - 0.25 else { break }
                    guard s.area > pick.area * 1.05, s.score > (whole?.score ?? -1) else { continue }
                    let pl = [A0[pick.quad.a0], A1[pick.quad.a1], B0[pick.quad.b0], B1[pick.quad.b1]]
                    let sl = [A0[s.quad.a0], A1[s.quad.a1], B0[s.quad.b0], B1[s.quad.b1]]
                    let pickEnds: [(Int, Int)] = [(0, 3), (1, 2), (0, 1), (3, 2)]
                    // The same side: the same line, or one that lies along it.
                    let close = 3 * scale
                    var differing: [Int] = []
                    for i in 0..<4 {
                        let a = pick.corners[pickEnds[i].0], b = pick.corners[pickEnds[i].1], l = sl[i]
                        if abs(a.x * l.nx + a.y * l.ny - l.rho) > close || abs(b.x * l.nx + b.y * l.ny - l.rho) > close { differing.append(i) }
                    }
                    guard differing.count == 1 else { continue }
                    let side = differing[0]
                    func note(_ text: String) { if verbose { why.append(String(format: "     DBG carry-on %.0f×%.0f mm (score %.3f): ", s.numbers[6], s.numbers[7], s.score) + text) } }
                    // The larger one's own side there is an edge, with something else beyond.
                    guard s.numbers[9 + side] >= 0.5, s.stepDown[side] || s.paperOutside[side] < 0.3 else {
                        note(String(format: "its far side is no edge (%.2f, paper beyond %.2f)", s.numbers[9 + side], s.paperOutside[side])); continue
                    }
                    // The two sides that meet the line run on as edges to the larger one's corners.
                    var runsOn = true
                    for nb in (side < 2 ? [2, 3] : [0, 1]) {
                        let l = sl[nb]
                        guard let from = intersect(pl[side], l), let to = intersect(sl[side], l) else { runsOn = false; break }
                        let ta = along(l, from), tb = along(l, to)
                        let cov = coverage(l, ta, tb)
                        var seen = 0, differs = 0
                        var t = Int(min(ta, tb).rounded()) + cornerSkip
                        let hi = Int(max(ta, tb).rounded()) - cornerSkip
                        while t <= hi {
                            let ti = t - l.tMin
                            if ti >= 0, ti < l.offset.count, let ci = colour(l, ti, inside: true), let co = colour(l, ti, inside: false) {
                                seen += 1
                                let unit = max(50, 0.299 * ci.0 + 0.587 * ci.1 + 0.114 * ci.2)
                                if max(abs(ci.0 - co.0), abs(ci.1 - co.1), abs(ci.2 - co.2)) > 0.16 * unit { differs += 1 }
                            }
                            t += 3
                        }
                        if cov < 0.6 || seen < 3 || Double(differs) < 0.6 * Double(seen) {
                            note(String(format: "side %d does not run on as an edge (covered %.2f, %d of %d places differ across it)", nb, cov, differs, seen))
                            runsOn = false; break
                        }
                    }
                    guard runsOn else { continue }
                    // The surface carries on across the line, with no step there.
                    guard let k = bend(across: pick.corners[pickEnds[side].0], pick.corners[pickEnds[side].1], ring: pick.corners) else {
                        note("depth does not reach both sides of the line"); continue
                    }
                    guard abs(k.step) < 0.003 + 0.012 * abs(k.bend) else { note(String(format: "a step of %.1f mm at the line", k.step * 1000)); continue }
                    // No table between the two.
                    guard let strip = between(pick.corners, s.corners, paper: pick.paperColour, table: pick.tableColour ?? s.tableColour,
                                              anyTable: true) else {
                        note("the table's colour is not known"); continue
                    }
                    guard strip.table <= 0.15 else { note(String(format: "%.0f%% of what lies between is table", strip.table * 100)); continue }
                    guard cliffCells(s) < 10 else { note("a step in height inside it"); continue }
                    note(String(format: "taken (step %.1f mm, %.0f%% table between)", k.step * 1000, strip.table * 100))
                    whole = s
                }
                result.log += why
                guard let s = whole else { break }
                result.log.append(String(format: "  the sheet carries on across a line of the first choice (a band of colour or a spine): its sides run on past it and the surface does not step; taking the larger outline (score %.3f, not %.3f)", s.score, pick.score))
                result.pool.rulesTaken.append("carry")
                partScore = max(partScore, pick.score)
                pick = s
            }
        }
        // MARK: a crumpled sheet
        //
        // A crumpled or curled sheet seen from above leans at its corners, more than a flat
        // one may. Its whole outline can then outscore the part of it that is square enough
        // to be chosen (cut at a line of print). An outline that leans a little more is
        // taken when it holds the choice, scores better even with its lean counted against
        // it, has no step in height inside it, and adds no table.
        if on("leaning") {
            var whole: Scored?
            for s in scored where !upright(s) {
                guard s.score > pick.score, s.score > (whole?.score ?? -1), s.area > pick.area * 1.05 else { continue }
                guard pick.corners.allSatisfy({ depthInside($0, s.corners) >= -8 * scale }) else { continue }
                guard s.numbers[1] >= pick.numbers[1] - 0.05, cliffCells(s) < 10 else { continue }
                if let strip = between(pick.corners, s.corners, paper: pick.paperColour, table: pick.tableColour ?? s.tableColour),
                   strip.table > 0.12 { continue }
                whole = s
            }
            if let s = whole {
                result.log.append(String(format: "  a larger outline, a little off square (%.1f°), holds the first choice and scores better; taking it (score %.3f, not %.3f)", s.numbers[5], s.score, pick.score))
                result.pool.rulesTaken.append("leaning")
                pick = s
            }
        }
        // MARK: a sheet lying on a larger thing
        //
        // A sheet on an envelope, a folder or a mat: two outlines, one inside the other,
        // and the larger, with the cleaner rim, scores higher. The page is the inner one
        // when it holds the middle of the view, has an edge on all four sides with one
        // other colour beyond them, and what lies between the two is one plain colour
        // darker than the sheet: paper is lighter than what it is laid on. (A block of
        // print on a page is the other way about: the margin round it is the lighter.)
        if options.sheetOnALargerThing, on("inner") {
            var inner: Scored?
            var why: [String] = []
            for s in (scored + smallOnes).sorted(by: { $0.score > $1.score }) {
                guard s.score >= pick.score - 0.2 else { break }
                guard upright(s), s.area < pick.area * 0.75, s.area > pick.area * 0.1, s.score > (inner?.score ?? -1) else { continue }
                guard s.corners.allSatisfy({ depthInside($0, pick.corners) >= 6 * scale }),
                      depthInside(Vec2(0, 0), s.corners) >= 0 else { continue }
                func note(_ text: String) { if verbose { why.append(String(format: "     DBG inner %.0f×%.0f mm (score %.3f): ", s.numbers[6], s.numbers[7], s.score) + text) } }
                guard s.numbers[9...12].min()! >= 0.7, s.numbers[2] >= 0.9 else {
                    note(String(format: "not an edge all round (least side %.2f, outside differs %.2f)", s.numbers[9...12].min()!, s.numbers[2])); continue
                }
                // What lies between the two outlines.
                var x0 = Double.infinity, x1 = -Double.infinity, y0 = Double.infinity, y1 = -Double.infinity
                for c in pick.corners { x0 = min(x0, c.x + cx); x1 = max(x1, c.x + cx); y0 = min(y0, c.y + cy); y1 = max(y1, c.y + cy) }
                let ix0 = max(0, Int(x0)), ix1 = min(w - 1, Int(x1)), iy0 = max(0, Int(y0)), iy1 = min(h - 1, Int(y1))
                guard ix0 < ix1, iy0 < iy1 else { continue }
                let margin = 3 * scale
                var ring: [(Float, Float, Float)] = []
                var y = iy0
                while y <= iy1 {
                    var x = ix0
                    while x <= ix1 {
                        let p = Vec2(Double(x) - cx, Double(y) - cy)
                        if ok[y * w + x], depthInside(p, pick.corners) >= margin, depthInside(p, s.corners) <= -margin {
                            let i = (y * w + x) * 3
                            ring.append((blur[i], blur[i + 1], blur[i + 2]))
                        }
                        x += 2
                    }
                    y += 2
                }
                guard ring.count >= 40 else { continue }
                let r0 = ring.map { $0.0 }.sorted(), r1 = ring.map { $0.1 }.sorted(), r2 = ring.map { $0.2 }.sorted()
                let mid = (r0[ring.count / 2], r1[ring.count / 2], r2[ring.count / 2])
                let lr = 0.299 * mid.0 + 0.587 * mid.1 + 0.114 * mid.2
                let m = s.paperColour
                let lm = 0.299 * m.0 + 0.587 * m.1 + 0.114 * m.2
                // One colour, to within a fifth of what the sheet stands out from it by.
                let tol = 0.2 * max(50, lm - lr)
                let plain = Double(ring.filter { max(abs($0.0 - mid.0), abs($0.1 - mid.1), abs($0.2 - mid.2)) < tol }.count) / Double(ring.count)
                var dark = 0
                for c in ring {
                    let l: Float = 0.299 * c.0 + 0.587 * c.1 + 0.114 * c.2
                    if l <= 0.6 * lm { dark += 1 }
                }
                let darker = Double(dark) / Double(ring.count)
                guard plain >= 0.6, darker >= 0.9 else {
                    note(String(format: "what lies round it is not one darker colour (%.0f%% one colour, %.0f%% darker; %.0f against the sheet's %.0f)", plain * 100, darker * 100, lr, lm)); continue
                }
                note(String(format: "taken (%.0f%% of what lies round it one colour, %.0f%% darker; %.0f against the sheet's %.0f)", plain * 100, darker * 100, lr, lm))
                inner = s
            }
            result.log += why
            if let s = inner {
                result.log.append(String(format: "  the first choice holds a lighter sheet with one darker colour all round it: the sheet lies on a larger thing; taking the sheet (score %.3f, not %.3f)", s.score, pick.score))
                result.pool.rulesTaken.append("inner")
                partScore = max(partScore, pick.score)
                pick = s
            }
        }
        // The first search's outline, kept as it is when this search would stop short of it
        // with nothing but the sheet's own paper between the two.
        var keepPrior: [Vec2]?
        // The outline the first search chose, as it lies in this picture: of the outlines
        // that come near all four of its corners, the nearest.
        if let prior = prior, prior.count == 4 {
            let reach = 6 * scale
            func miss(_ s: Scored) -> (worst: Double, sum: Double) {
                var worst = 0.0, sum = 0.0
                for p in prior {
                    var d = Double.infinity
                    for c in s.corners { d = min(d, ((c.x + cx - p.x) * (c.x + cx - p.x) + (c.y + cy - p.y) * (c.y + cy - p.y)).squareRoot()) }
                    worst = max(worst, d); sum += d
                }
                return (worst, sum)
            }
            var bestMiss = Double.infinity
            var nearest: Scored?
            for s in scored {
                guard s.score >= pick.score - 0.08 else { break }
                let m = miss(s)
                guard m.worst <= reach, m.sum < bestMiss, cliffCells(s) < 10 else { continue }
                bestMiss = m.sum; nearest = s
            }
            if let s = nearest {
                let off = bestMiss / 4 / scale
                if miss(pick).worst <= reach {
                    // The same outline both times. Of the lines a millimetre or two apart
                    // that could be its sides, take those nearest the first search's.
                    result.log.append(String(format: "  the outline of the first search is here (corners %.1f mm off on average, score %.3f)", off, s.score))
                    pick = s
                } else if s.area > pick.area * 1.05 {
                    // The two searches disagree, and the first one's outline is the larger.
                    // An outline that is a whole page cut short at a line of print is the
                    // usual wrong answer, and the two score within a few hundredths of each
                    // other, so which one a search takes can turn on noise. A larger outline
                    // that won a whole search, has no step in height inside it and still
                    // scores close to the best here is the page.
                    result.log.append(String(format: "  this search would cut the first one's outline short (%.0f cm², not %.0f; score %.3f, not %.3f); the first stands",
                                             pick.area * 1e4, s.area * 1e4, pick.score, s.score))
                    pick = s
                } else {
                    result.log.append(String(format: "  the first search's outline is here too (score %.3f), but this search finds a larger or better one (score %.3f)", s.score, pick.score))
                }
            } else {
                // No outline scoring near the best lies where the first search's did. It
                // still stands if this search's choice is a part of it and what lies
                // between them is the sheet's own paper, with no step in height: then
                // this search stopped at a line on the page (print, a crease, the foot of
                // a panel that stands up steeply).
                let first = prior.map { Vec2($0.x - cx, $0.y - cy) }
                func area(_ r: [Vec2]) -> Double {
                    var a = 0.0
                    for i in 0..<4 { a += r[i].x * r[(i + 1) % 4].y - r[(i + 1) % 4].x * r[i].y }
                    return abs(a) / 2
                }
                let pickRing = pick.corners
                if area(first) > area(pickRing) * 1.05,
                   pickRing.allSatisfy({ depthInside($0, first) >= -8 * scale }),
                   let strip = between(pickRing, first, paper: pick.paperColour, table: pick.tableColour),
                   strip.table <= 0.12, strip.paper >= 0.6, cliffCells(corners: first) < 10 {
                    result.log.append(String(format: "  this search stops short of the first one's outline, with paper between them (%.0f%% paper, %.0f%% table); the first stands",
                                             strip.paper * 100, strip.table * 100))
                    keepPrior = first
                } else {
                    result.log.append("  nothing here matches the outline of the first search; choosing afresh")
                }
            }
        }
        // For the log: the best few outlines that are really different from each other.
        var shown: [Scored] = []
        for s in scored {
            let isNew = shown.allSatisfy { o in (0..<4).contains { abs(o.corners[$0].x - s.corners[$0].x) + abs(o.corners[$0].y - s.corners[$0].y) > 30 * scale } }
            if isNew { shown.append(s) }
            if shown.count == (verbose ? 12 : 3) { break }
        }
        for (rank, s) in shown.enumerated() {
            result.log.append(String(format: "  #%d score %.3f: ", rank + 1, s.score) + describe(s))
            if verbose {
                let l = [A0[s.quad.a0], A1[s.quad.a1], B0[s.quad.b0], B1[s.quad.b1]]
                result.log.append(String(format: "     DBG rho %.0f %.0f %.0f %.0f", l[0].rho, l[1].rho, l[2].rho, l[3].rho))
            }
        }

        // Straighten each side to the edge pixels it followed, then take the corners again.
        var lines = [A0[pick.quad.a0], A1[pick.quad.a1], B0[pick.quad.b0], B1[pick.quad.b1]]
        let ends: [(Vec2, Vec2)] = [(pick.corners[0], pick.corners[3]), (pick.corners[1], pick.corners[2]),
                                    (pick.corners[0], pick.corners[1]), (pick.corners[3], pick.corners[2])]
        for s in 0..<4 {
            let l = lines[s]
            let ta = along(l, ends[s].0), tb = along(l, ends[s].1)
            var pts: [Vec2] = []
            var t = Int(min(ta, tb).rounded()) + cornerSkip
            while t <= Int(max(ta, tb).rounded()) - cornerSkip {
                let ti = t - l.tMin
                if ti >= 0, ti < l.offset.count, l.cum[ti + 1] > l.cum[ti] {
                    pts.append(l.point(t: Double(t), offset: Double(l.offset[ti])))
                }
                t += 1
            }
            guard pts.count >= 20 else { continue }
            // Mostly on the line already? Then the rest are other things the path strayed
            // to. Only a kinked side uses every point.
            let near = pts.filter { abs($0.x * l.nx + $0.y * l.ny - l.rho) <= Double(wave) + 0.5 }
            if Double(near.count) >= 0.6 * Double(pts.count) { pts = near }
            var mx = 0.0, my = 0.0
            for p in pts { mx += p.x; my += p.y }
            mx /= Double(pts.count); my /= Double(pts.count)
            var sxx = 0.0, sxy = 0.0, syy = 0.0
            for p in pts { sxx += (p.x - mx) * (p.x - mx); sxy += (p.x - mx) * (p.y - my); syy += (p.y - my) * (p.y - my) }
            let dirAngle = 0.5 * Maths.atan2(2 * sxy, sxx - syy)
            var nx = -Maths.sin(dirAngle), ny = Maths.cos(dirAngle)
            if nx * l.nx + ny * l.ny < 0 { nx = -nx; ny = -ny }
            guard nx * l.nx + ny * l.ny > 0.97 else { continue }
            lines[s].nx = nx; lines[s].ny = ny; lines[s].rho = mx * nx + my * ny
        }
        var ring = pick.corners
        if let p00 = intersect(lines[0], lines[2]), let p10 = intersect(lines[1], lines[2]),
           let p11 = intersect(lines[1], lines[3]), let p01 = intersect(lines[0], lines[3]) {
            ring = [p00, p10, p11, p01]
        }
        if let first = keepPrior { ring = first }
        let pixels = ring.map { Vec2($0.x + cx, $0.y + cy) }
        let planeCorners = pixels.map { rect.plane(px: $0.x, py: $0.y) }
        // Confidence: how far the score is above what clutter reaches.
        let confidence = max(0, min(1, (max(pick.score, partScore) - 0.50) / 0.30))
        let page = CoarsePage(cornersPixel: pixels, cornersPlane: planeCorners, cornersWorld: planeCorners.map { rect.world($0) },
                              confidence: (confidence * 100).rounded() / 100, coverage: pick.quad.cov,
                              depthConfirmed: pick.depthOK, score: pick.score)
        fillPool()
        return page
    }

    // Straight sides first: that is a flat page, and in clutter the stricter search is the
    // safer one. Only if that finds nothing sure are the sides allowed to kink, as a
    // folded page's do in this picture.
    let waveReach = max(1, Int((2 * scale).rounded()))
    let kinkReach = max(waveReach, Int((PageEdgeLimits.kinkTolerance * rect.pixelsPerMeter).rounded()))
    result.log.append("straight sides:")
    var page = attempt(reach: waveReach, maxAngle: 4)
    var lines = debugLines
    if (page?.confidence ?? 0) < PageEdgeLimits.minConfidence && kinkReach > waveReach && on("kinked") {
        result.log.append("sides that may kink (a folded page):")
        if let kinked = attempt(reach: kinkReach, maxAngle: 9), kinked.confidence > (page?.confidence ?? 0) {
            page = kinked
            lines = debugLines
        }
    }
    if wantDebug { result.debug = debugPicture(rect: rect, groups: lines) }
    if let page = page {
        result.best = page
        if page.confidence >= PageEdgeLimits.minConfidence { result.page = page }
        if result.debug != nil {
            drawPolygon(&result.debug!, page.cornersPixel.map { Vec2($0.x * debugScale, $0.y * debugScale) },
                        colour: result.page != nil ? (40, 255, 60) : (255, 60, 60), thickness: 3)
        }
    }
    // No page along the commonest direction: the page may lie another way.
    if result.page == nil {
        for other in otherDirections {
            let again = findPageOutline(rect: rect, heights: heights, options: options, wantDebug: wantDebug,
                                        prior: prior, direction: other)
            result.log.append(String(format: "no page along the commonest edge direction; along %.1f°:", other / rad))
            result.log += again.log.dropFirst(2).map { "  " + $0 }
            result.pool.candidates += again.pool.candidates
            guard let found = again.page, found.confidence > (result.page?.confidence ?? 0) else { continue }
            result.page = found; result.best = found
            if again.debug != nil { result.debug = again.debug }
        }
    }
    // The outline the first search chose is a candidate here too, from a proposer of its own.
    if direction == nil, let p = prior, p.count == 4 {
        result.pool.candidates.append(OutlineCandidate(proposer: "first-search", ring: p, evidence: scene.evidence(ring: p)))
    }
    if direction == nil {
        result.pool.pixelsPerMM = scale
        let weigh = on("weigh-pool")
        // What the rules chose is one more outline for the judge, from a proposer of its own; so are the
        // outlines of every direction the photo's edges run in, which the search above forms only when it
        // finds no page along the commonest.
        if weigh, on("pool-rules"), let b = result.best {
            result.pool.candidates.append(OutlineCandidate(proposer: OutlinePool.rulesProposer, ring: b.cornersPixel,
                                                           evidence: scene.evidence(ring: b.cornersPixel)))
        }
        if weigh, on("pool-edges") {
            var quiet: [String] = []
            if let picture = readEdges(rect: rect, heights: heights, log: &quiet) {
                var rings: [[Vec2]] = []
                for way in picture.directions {
                    var none: [[(Double, Double, Double, Int, [Int8])]] = []
                    let found = edgeOutlines(picture, rect: rect, direction: way, smallSide: options.smallSide,
                                             log: &quiet, debugLines: &none)
                    rings += found.full + found.small
                }
                var measured = [OutlineEvidence?](repeating: nil, count: rings.count)
                rings.withUnsafeBufferPointer { rs in
                    measured.withUnsafeMutableBufferPointer { out in
                        concurrentBands(rs.count, minBand: 8) { range in
                            for i in range { out[i] = scene.evidence(ring: rs[i]) }
                        }
                    }
                }
                for (i, ring) in rings.enumerated() {
                    result.pool.candidates.append(OutlineCandidate(proposer: OutlinePool.edgeProposer, ring: ring, evidence: measured[i]!))
                }
            }
        }
        result.pool.proposeRegions(scene: scene)
        result.pool.judge(chosen: result.best.map { scene.evidence(ring: $0.cornersPixel) }, ring: result.best?.cornersPixel,
                          accepted: result.page != nil)
        // Where the rules found no page, or are not sure of theirs, the judge weighs everything the search
        // formed: its first outline is the page, and how far it leads the next different outline is how sure
        // the search is. No page only when a side of it is no edge. Where the rules are sure, theirs stands.
        let rulesSure = (result.page?.confidence ?? 0) >= PageEdgeLimits.rulesSure
        var judged = result.pool.best
        if weigh, !rulesSure, !turnedDown.isEmpty {
            let pool = result.pool
            let down = turnedDown
            let allowed = pool.candidates.indices.filter { i in
                !down.contains { outlineOverlap($0, pool.candidates[i].ring) >= OutlinePool.sameOutlineOverlap }
            }
            judged = allowed.max { pool.candidates[$0].score < pool.candidates[$1].score }
            if judged == nil { result.log.append("  every outline the judge has is one the rules turned down for a step in height inside it: no page") }
        }
        if weigh, !rulesSure, var i = judged {
            let rules = result.best?.cornersPixel
            if let r = result.pool.candidates.firstIndex(where: { $0.proposer == OutlinePool.rulesProposer }),
               outlineOverlap(result.pool.candidates[r].ring, result.pool.candidates[i].ring) >= OutlinePool.samePlacingOverlap {
                i = r
            }
            let c = result.pool.candidates[i]
            result.pool.judge(chosen: c.evidence, ring: c.ring, accepted: true)
            result.pool.judgeChose = rules.map { outlineOverlap($0, c.ring) < OutlinePool.sameOutlineOverlap } ?? true
            let e = c.evidence
            let confidence = OutlinePool.confidence(margin: result.pool.margin, least: PageEdgeLimits.leastJudgedConfidence)
            let planeCorners = c.ring.map { rect.plane(px: $0.x, py: $0.y) }
            let page = CoarsePage(cornersPixel: c.ring, cornersPlane: planeCorners, cornersWorld: planeCorners.map { rect.world($0) },
                                  confidence: (confidence * 100).rounded() / 100, coverage: [e.edgeShare[3], e.edgeShare[1], e.edgeShare[0], e.edgeShare[2]],
                                  depthConfirmed: e.stepDownMM.filter { ($0 ?? 0) >= OutlineWeight.stepDownMM }.count, score: c.score)
            result.log.append("  the judge's first of \(result.pool.candidates.count) outlines (from \(c.proposer)): "
                              + String(format: "%.0f × %.0f mm, the one score %.3f, ahead of the best different outline by %.3f",
                                       e.sidesMM[0], e.sidesMM[1], c.score, result.pool.margin ?? 0))
            result.best = page
            let worst = e.terms.first { $0.name == "worstSideSupport" }?.value ?? 0
            if worst >= PageEdgeLimits.leastSideSupport {
                result.page = page
            } else {
                result.page = nil
                result.pool.accepted = false
                result.log.append(String(format: "  its least supported side is an edge along %.0f%% of it: no page", worst * 100))
            }
            return result
        }
        // A spread is the judge's to choose (OutlineJudge.swift, "Who chooses"): where the outline the judge puts
        // first is a spread, and is another outline than the rules', it is the search's outline.
        if on("judge-spread"), let i = result.pool.spreadToTake(inPlaceOf: result.best?.cornersPixel) {
            let c = result.pool.candidates[i]
            result.pool.judge(chosen: c.evidence, ring: c.ring, accepted: true)
            result.pool.judgeChose = true
            let confidence = OutlinePool.confidence(margin: result.pool.margin, least: PageEdgeLimits.minConfidence)
            let planeCorners = c.ring.map { rect.plane(px: $0.x, py: $0.y) }
            let e = c.evidence
            let page = CoarsePage(cornersPixel: c.ring, cornersPlane: planeCorners, cornersWorld: planeCorners.map { rect.world($0) },
                                  confidence: (confidence * 100).rounded() / 100, coverage: [e.edgeShare[3], e.edgeShare[1], e.edgeShare[0], e.edgeShare[2]],
                                  depthConfirmed: e.stepDownMM.filter { ($0 ?? 0) >= OutlineWeight.stepDownMM }.count, score: c.score)
            result.log.append(String(format: "  the judge's first outline is a spread (a gutter along %.0f%% of its middle) and not the outline above; taking it (%.0f × %.0f mm, the one score %.3f, ahead by %.3f)",
                                     e.gutterValley * 100, e.sidesMM[0], e.sidesMM[1], c.score, result.pool.margin ?? 0))
            result.best = page
            result.page = page
        }
    }
    return result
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

private let debugScale = 2.0

private func debugPicture(rect: RectifiedPhoto,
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
